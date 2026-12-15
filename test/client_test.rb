# frozen_string_literal: true

require 'minitest/autorun'
require 'json'
require_relative '../lib/apick'

class ClientTest < Minitest::Test
  KEY = 'test-key-1234567890'

  def json(body, status = 200, headers = {})
    { status: status, headers: { 'content-type' => 'application/json; charset=utf-8' }.merge(headers), body: JSON.generate(body) }
  end

  def client(response = nil, &block)
    @seen = []
    handler = block || ->(_request) { response }
    Apick::Client.new(KEY, transport: lambda { |request|
      @seen << request
      handler.call(request)
    })
  end

  def test_requires_api_key
    old = ENV.delete('APICK_API_KEY')
    assert_raises(ArgumentError) { Apick::Client.new }
  ensure
    ENV['APICK_API_KEY'] = old if old
  end

  def test_reads_key_from_environment
    ENV['APICK_API_KEY'] = 'env-key-abcdef'
    seen = nil
    c = Apick::Client.new(transport: ->(r) { seen = r; json({ 'data' => { 'ok' => true } }) })
    c.web_scrape(url: 'https://example.com')
    assert_equal 'Bearer env-key-abcdef', seen[:headers]['Authorization']
  ensure
    ENV.delete('APICK_API_KEY')
  end

  def test_rejects_insecure_base_url
    assert_raises(ArgumentError) { Apick::Client.new(KEY, base_url: 'http://apick.app') }
  end

  def test_json_service
    c = client(json({ 'data' => { 'title' => '제목' }, 'api' => { 'success' => true, 'cost' => 30, 'ms' => 840 } }))
    result = c.web_scrape({ url: 'https://example.com', formats: ['markdown'] }, idempotency_header: 'job-1')
    assert_equal '제목', result.data['title']
    assert_equal 30.0, result.meta[:cost]
    assert_equal 840.0, result.meta[:duration_ms]
    request = @seen.first
    assert_equal 'POST', request[:method]
    assert_equal 'https://apick.app/rest/web_scrape', request[:url]
    assert_equal "Bearer #{KEY}", request[:headers]['Authorization']
    assert_equal 'application/json', request[:headers]['Content-Type']
    assert_equal 'job-1', request[:headers]['X-Idempotency-Key']
    assert_equal({ 'url' => 'https://example.com', 'formats' => ['markdown'] }, JSON.parse(request[:body]))
  end

  def test_camel_case_name_is_accepted
    c = client(json({ 'data' => {} }))
    c.call('webScrape', url: 'https://example.com')
    assert_equal 'https://apick.app/rest/web_scrape', @seen.first[:url]
  end

  def test_multipart_nested_fields_and_files
    c = client(json({ 'data' => { 'ok' => 1 } }))
    c.business_details(biz_no: '1234567890', extra: { a: { b: 'c' } }, skip: nil, flag: true,
                       file: Apick::FilePart.new('PNGDATA', 'a"b.png', 'image/png'))
    request = @seen.first
    assert_match %r{\Amultipart/form-data; boundary=}, request[:headers]['Content-Type']
    body = request[:body]
    assert_includes body, "name=\"biz_no\"\r\n\r\n1234567890"
    assert_includes body, "name=\"extra[a][b]\"\r\n\r\nc"
    assert_includes body, "name=\"flag\"\r\n\r\ntrue"
    refute_includes body, 'name="skip"'
    assert_includes body, 'filename="a%22b.png"'
    assert_includes body, "Content-Type: image/png\r\n\r\nPNGDATA"
  end

  def test_excel_cells_carry_type_markers
    c = client(status: 200, headers: { 'content-type' => 'application/octet-stream' }, body: 'XLSX')
    c.json_to_excel(data_list: [[1, 'a', true]])
    body = @seen.first[:body]
    assert_includes body, 'name="__apick_type[data_list]"'
    assert_includes body, 'name="__apick_type[data_list][0][0]"'
    assert_includes body, "\r\n\r\nnumber"
    assert_includes body, "\r\n\r\nboolean"
  end

  def test_get_service_uses_query_string
    c = client(json({ 'data' => { 'status' => 'completed' } }))
    c.get_web_job(job_id: 'abc 123')
    request = @seen.first
    assert_equal 'GET', request[:method]
    assert_equal 'https://apick.app/rest/web_jobs/status?job_id=abc%20123', request[:url]
    assert_nil request[:body]
  end

  def test_binary_service_returns_file
    c = client(status: 200, headers: { 'content-type' => 'image/png', 'content-disposition' => 'attachment; filename="masked-1.png"' }, body: "\x89PNG".b)
    result = c.mask_resident_number(file: Apick::FilePart.new('x', 'id.png', 'image/png'))
    assert_kind_of Apick::BinaryResult, result
    assert_equal "\x89PNG".b, result.bytes
    assert_equal 'image/png', result.content_type
    assert_equal 'masked-1.png', result.filename
  end

  def test_auth_error
    c = client(json({ 'result' => { 'error' => 'bad key', 'error_code' => 'INVALID_KEY' } }, 401, 'retry-after' => '7'))
    error = assert_raises(Apick::Error) { c.web_scrape(url: 'https://example.com') }
    assert_equal 401, error.status
    assert_equal 'APICK_AUTH_ERROR', error.code
    assert_equal 'INVALID_KEY', error.service_code
    assert_equal 7.0, error.retry_after
  end

  def test_body_level_failure
    c = client(json({ 'data' => { 'error' => '조회 실패', 'code' => 'NOT_FOUND' }, 'api' => { 'success' => false } }))
    error = assert_raises(Apick::Error) { c.web_scrape(url: 'https://example.com') }
    assert_equal '조회 실패', error.message
    assert_equal 'APICK_API_ERROR', error.code
    assert_equal 'NOT_FOUND', error.service_code
  end

  def test_invalid_response_and_transport_errors
    c = client(status: 502, headers: { 'content-type' => 'text/html' }, body: '<html>')
    assert_equal 'APICK_INVALID_RESPONSE', assert_raises(Apick::Error) { c.web_scrape(url: 'x') }.code

    timeout = Apick::Client.new('secret-key-zzz', transport: ->(_r) { raise Apick::TransportError.new('slow', timeout: true) })
    assert_equal 'APICK_TIMEOUT', assert_raises(Apick::Error) { timeout.web_scrape(url: 'x') }.code

    network = Apick::Client.new('secret-key-zzz', transport: ->(_r) { raise Apick::TransportError, 'connect failed for secret-key-zzz' })
    error = assert_raises(Apick::Error) { network.web_scrape(url: 'x') }
    assert_equal 'APICK_NETWORK_ERROR', error.code
    refute_includes error.message, 'secret-key-zzz'
  end

  def test_unknown_service_and_table_size
    assert Apick::SERVICES.size == 217
    c = client(json({ 'data' => {} }))
    assert_raises(ArgumentError) { c.call('doesNotExist') }
    assert_empty @seen
  end
end
