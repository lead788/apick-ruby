# frozen_string_literal: true

require 'json'
require 'net/http'
require 'openssl'
require 'uri'

module Apick
  # 기본 전송 계층(net/http). 리다이렉트는 따라가지 않습니다.
  # Client.new(transport: ->(request) { ... }) 로 바꿀 수 있습니다.
  class NetHttpTransport
    # request: { method:, url:, headers:, body:, timeout: } → { status:, headers:, body: }
    def call(request)
      uri = URI.parse(request[:url])
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      http.open_timeout = 15
      http.read_timeout = request[:timeout]
      http.write_timeout = request[:timeout]
      klass = request[:method] == 'GET' ? Net::HTTP::Get : Net::HTTP::Post
      req = klass.new(uri.request_uri)
      request[:headers].each { |name, value| req[name] = value }
      req.body = request[:body] if request[:body]
      res = http.request(req)
      headers = {}
      res.each_header { |name, value| headers[name.downcase] = value }
      { status: res.code.to_i, headers: headers, body: res.body.to_s }
    rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout => e
      raise TransportError.new(e.message, timeout: true)
    rescue SystemCallError, SocketError, IOError, OpenSSL::SSL::SSLError => e
      raise TransportError.new(e.message)
    end
  end

  # 에이픽 RESTful API 클라이언트.
  class Client
    DEFAULT_BASE_URL = 'https://apick.app'

    # api_key: 인증키(생략하면 환경변수 APICK_API_KEY)
    # base_url: HTTPS 주소, timeout: 초(생략하면 서비스별 기본값), transport: 직접 만든 전송 계층
    def initialize(api_key = nil, base_url: DEFAULT_BASE_URL, timeout: nil, transport: nil)
      key = (api_key || ENV['APICK_API_KEY']).to_s.strip
      raise ArgumentError, 'api_key is required. Pass it to Client.new or set APICK_API_KEY.' if key.empty?

      uri = begin
        URI.parse(base_url.to_s)
      rescue URI::InvalidURIError
        nil
      end
      unless uri && uri.scheme == 'https' && uri.host && uri.userinfo.nil?
        raise ArgumentError, 'base_url must be an HTTPS URL without embedded credentials.'
      end
      raise ArgumentError, 'timeout must be a positive number of seconds.' if timeout && (!timeout.is_a?(Numeric) || timeout <= 0)

      @api_key = key
      @base_url = base_url.to_s.sub(%r{/+\z}, '')
      @timeout = timeout
      @transport = transport || NetHttpTransport.new
    end

    # 서비스 이름(snake_case 또는 camelCase)으로 호출합니다. 매개변수는 REST 필드 이름 그대로 넣습니다.
    # idempotency_header: 를 주면 X-Idempotency-Key 헤더를 붙입니다(본문 필드 idempotency_key 는 params 에 넣습니다).
    def call(service, params = {}, **options)
      params, idempotency_key = split_options(params, options)
      definition = lookup(service)
      binary = definition[:output] == :binary
      params = (params || {}).dup
      endpoint = definition[:endpoint].gsub(/\{([A-Za-z0-9_]+)\}/) do
        name = Regexp.last_match(1)
        value = (params.delete(name) || params.delete(name.to_sym)).to_s
        raise ArgumentError, "#{name} is required and must be a plain identifier." unless value.match?(/\A[A-Za-z0-9_-]{1,128}\z/)

        value
      end
      url = @base_url + endpoint
      headers = {
        'Accept' => binary || definition[:output] == :auto ? '*/*' : 'application/json',
        'Authorization' => "Bearer #{@api_key}",
        'User-Agent' => "apick-ruby/#{VERSION}"
      }
      unless idempotency_key.nil?
        key = idempotency_key.to_s
        raise ArgumentError, 'idempotency_key must be 1 to 128 characters.' if key.empty? || key.length > 128

        headers['X-Idempotency-Key'] = key
      end

      body = nil
      if definition[:method] == :get
        query = Form.query(params)
        url += "?#{query}" unless query.empty?
      elsif definition[:json]
        headers['Content-Type'] = 'application/json'
        body = JSON.generate(params.nil? || params.empty? ? {} : params)
      else
        content_type, body = Form.multipart(params, definition[:endpoint])
        headers['Content-Type'] = content_type
      end

      timeout = @timeout || definition[:timeout]
      begin
        response = @transport.call(method: definition[:method].to_s.upcase, url: url, headers: headers, body: body, timeout: timeout)
      rescue TransportError => e
        if e.timeout?
          raise Error.new("APICK request timed out after #{(timeout * 1000).round} ms.", code: 'APICK_TIMEOUT')
        end

        raise Error.new(redact(e.message.empty? ? 'APICK network request failed.' : e.message), code: 'APICK_NETWORK_ERROR')
      end
      handle(definition, binary, response)
    end

    private

    # 중괄호 없이 넘긴 키워드 인자(url: '...')를 매개변수로 되돌립니다.
    def split_options(params, options)
      options = options.dup
      header = options.delete(:idempotency_header)
      params = (params || {}).merge(options) unless options.empty?
      [params || {}, header]
    end

    def lookup(service)
      key = service.to_s
      key = key.gsub(/([a-z0-9])([A-Z])/, '\1_\2').downcase
      SERVICES.fetch(key.to_sym) { raise ArgumentError, "Unknown APICK service: #{service}" }
    end

    def handle(definition, binary, response)
      status = response[:status].to_i
      headers = response[:headers].transform_keys { |k| k.to_s.downcase }
      ok = status >= 200 && status < 300
      content_type = headers['content-type'].to_s.downcase
      json = content_type.include?('application/json') || content_type.include?('+json')

      if (binary || definition[:output] == :auto) && !json && ok
        type = content_type.split(';').first.to_s.strip
        return BinaryResult.new(
          response[:body], type.empty? ? 'application/octet-stream' : type,
          parse_filename(headers['content-disposition'], definition[:filename]) || 'result.bin',
          meta(nil, headers)
        )
      end

      raw = response[:body].to_s
      body = nil
      unless raw.empty?
        begin
          body = JSON.parse(raw)
        rescue JSON::ParserError
          raise Error.new("APICK returned an unexpected response (HTTP #{status}).", status: status, code: 'APICK_INVALID_RESPONSE')
        end
      end
      data = body.is_a?(Hash) && body['data'].is_a?(Hash) ? body['data'] : nil
      result_node = body.is_a?(Hash) && body['result'].is_a?(Hash) ? body['result'] : nil
      api = body.is_a?(Hash) && body['api'].is_a?(Hash) ? body['api'] : nil
      failed = (data && truthy?(data['error'])) || (result_node && truthy?(result_node['error'])) || (api && api['success'] == false)

      if binary && ok && !failed && data && data['pdf'] == 'preparing'
        raise Error.new('APICK has accepted the job but the PDF is not ready yet.', status: status, code: 'APICK_PDF_PREPARING',
                                                                                  service_code: 'REGISTRY_PDF_PREPARING',
                                                                                  job_id: data['job_id'].is_a?(String) ? data['job_id'] : nil)
      end
      if !ok || failed || binary
        retry_after = headers['retry-after'].to_f
        raise Error.new(error_message(body, 'APICK request failed.'),
                        status: status, code: status == 401 ? 'APICK_AUTH_ERROR' : 'APICK_API_ERROR',
                        service_code: service_code(body), maintenance: maintenance(body),
                        retry_after: retry_after.positive? ? retry_after : nil)
      end

      Result.new(body.is_a?(Hash) && body.key?('data') ? body['data'] : body, meta(api, headers))
    end

    def truthy?(value)
      !(value.nil? || value == false || value == '' || value == 0)
    end

    def meta(api, headers)
      num = lambda do |value|
        Float(value)
      rescue ArgumentError, TypeError
        nil
      end
      { cost: num.call((api && api['cost']) || headers['cost']), duration_ms: num.call((api && api['ms']) || headers['ms']) }
    end

    def error_message(body, fallback)
      return fallback unless body.is_a?(Hash)

      candidates = [
        body.dig('data', 'error'), body.dig('result', 'error'), body['error'], body['message'], body['msg']
      ].map { |c| c.is_a?(String) ? c.strip : nil }
      candidates.find { |c| c && !c.empty? } || fallback
    rescue TypeError
      fallback
    end

    def service_code(body)
      return nil unless body.is_a?(Hash)

      data = body['data']
      if data.is_a?(Hash)
        code = data['code'] || data['error_code']
        return code if code.is_a?(String) && !code.empty?
      end
      result = body['result']
      code = result.is_a?(Hash) ? result['error_code'] : nil
      code.is_a?(String) && !code.empty? ? code : nil
    end

    def maintenance(body)
      data = body.is_a?(Hash) ? body['data'] : nil
      return nil unless data.is_a?(Hash) && data['maintenance_window'].is_a?(String) && !data['maintenance_window'].empty?

      {
        window: data['maintenance_window'],
        start_at: data['maintenance_start'].is_a?(String) ? data['maintenance_start'] : nil,
        end_at: data['maintenance_end'].is_a?(String) ? data['maintenance_end'] : nil
      }
    end

    def parse_filename(header, fallback)
      return fallback unless header

      if (m = header.match(/filename\*=UTF-8''([^;]+)/i))
        return URI.decode_www_form_component(m[1].gsub('+', '%2B')).tr('\\/', '__')
      end
      if (m = header.match(/filename="?([^";]+)"?/i))
        return m[1].strip.tr('\\/', '__')
      end

      fallback
    end

    def redact(text)
      text.to_s.gsub(@api_key, '***').gsub(/(Authorization\s*:\s*Bearer\s*)\S+/i, '\1***')
    end
  end

  # 서비스 이름을 메서드로 쓸 수 있게 합니다. 예: client.web_scrape(url: '...')
  class Client
    SERVICES.each_key do |name|
      define_method(name) do |params = {}, **options|
        call(name, params, **options)
      end
    end
  end
end
