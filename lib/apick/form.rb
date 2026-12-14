# frozen_string_literal: true

require 'securerandom'
require 'uri'

module Apick
  # 매개변수를 쿼리 문자열이나 멀티파트 본문으로 바꿉니다. 중첩 값은 name[key][key] 형식으로 펼칩니다.
  module Form
    FORBIDDEN = %w[__proto__ prototype constructor].freeze
    module_function

    def query(params)
      flatten(params, false).map do |name, value|
        raise ArgumentError, 'Files cannot be sent in a query string.' if value.is_a?(FilePart)

        "#{URI.encode_www_form_component(name).gsub('+', '%20')}=#{URI.encode_www_form_component(value.to_s).gsub('+', '%20')}"
      end.join('&')
    end

    # Content-Type 과 본문을 돌려줍니다.
    def multipart(params, endpoint)
      boundary = "----apick#{SecureRandom.hex(12)}"
      body = String.new(encoding: Encoding::BINARY)
      flatten(params, endpoint == '/rest/json_to_excel').each do |name, value|
        body << "--#{boundary}\r\n".b
        if value.is_a?(FilePart)
          body << "Content-Disposition: form-data; name=\"#{escape(name)}\"; filename=\"#{escape(value.filename)}\"\r\n".b
          body << "Content-Type: #{value.content_type}\r\n\r\n".b
          body << value.bytes.b << "\r\n".b
        else
          body << "Content-Disposition: form-data; name=\"#{escape(name)}\"\r\n\r\n".b
          body << value.to_s.b << "\r\n".b
        end
      end
      body << "--#{boundary}--\r\n".b
      ["multipart/form-data; boundary=#{boundary}", body]
    end

    def escape(text)
      text.to_s.gsub('"', '%22').gsub("\r", '%0D').gsub("\n", '%0A')
    end

    def flatten(params, typed)
      out = []
      (params || {}).each { |key, value| visit(value, [key.to_s], typed, out) }
      out
    end

    def brackets(path)
      path.map { |key| "[#{key}]" }.join
    end

    def visit(value, path, typed, out)
      raise ArgumentError, 'Invalid form field path.' if path.length > 12
      path.each do |key|
        raise ArgumentError, 'Invalid form field path.' if FORBIDDEN.include?(key) || key.match?(/[\[\]]/)
      end
      name = path[0] + brackets(path[1..])
      marker = "__apick_type#{brackets(path)}"
      cell = typed && path[0] == 'data_list'

      return if value.nil? && !cell
      return out << [name, value] if value.is_a?(FilePart)

      if value.is_a?(Hash) && !value.empty?
        out << [marker, 'object'] if cell
        value.each { |k, v| visit(v, path + [k.to_s], typed, out) }
        return
      end
      if value.is_a?(Array) && !value.empty?
        out << [marker, 'array'] if cell
        value.each_with_index { |v, i| visit(v, path + [i.to_s], typed, out) }
        return
      end
      if cell && !value.is_a?(String)
        type = if value.nil? then 'null'
               elsif value.is_a?(Array) || value.is_a?(Hash) then 'array'
               elsif [true, false].include?(value) then 'boolean'
               else 'number'
               end
        out << [marker, type]
      end
      return if !cell && (value.is_a?(Array) || value.is_a?(Hash))

      out << [name, value.nil? || value.is_a?(Array) || value.is_a?(Hash) ? '' : value.to_s]
    end
  end
end
