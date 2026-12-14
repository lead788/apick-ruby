# frozen_string_literal: true

module Apick
  # API 호출 실패. code 는 APICK_AUTH_ERROR, APICK_API_ERROR, APICK_TIMEOUT,
  # APICK_NETWORK_ERROR, APICK_INVALID_RESPONSE, APICK_PDF_PREPARING 중 하나입니다.
  class Error < StandardError
    attr_reader :status, :code, :service_code, :maintenance, :retry_after, :job_id

    def initialize(message, status: 0, code: 'APICK_API_ERROR', service_code: nil,
                   maintenance: nil, retry_after: nil, job_id: nil)
      super(message)
      @status = status
      @code = code
      @service_code = service_code
      @maintenance = maintenance
      @retry_after = retry_after
      @job_id = job_id
    end
  end

  # 전송 계층에서 응답을 받지 못했을 때 사용합니다. Client 가 Apick::Error 로 바꿔 알립니다.
  class TransportError < StandardError
    def initialize(message, timeout: false)
      super(message)
      @timeout = timeout
    end

    def timeout?
      @timeout
    end
  end

  # JSON 성공 응답. data 는 응답의 data 항목, meta 는 cost(포인트)와 duration_ms 입니다.
  Result = Struct.new(:data, :meta)

  # 파일(이미지·PDF 등) 응답.
  BinaryResult = Struct.new(:bytes, :content_type, :filename, :meta) do
    def save(path)
      File.binwrite(path, bytes)
    end
  end

  # 파일 업로드 값. 매개변수 해시의 값으로 넣으면 멀티파트 파일로 전송됩니다.
  class FilePart
    TYPES = {
      'png' => 'image/png', 'jpg' => 'image/jpeg', 'jpeg' => 'image/jpeg', 'webp' => 'image/webp',
      'bmp' => 'image/bmp', 'gif' => 'image/gif', 'pdf' => 'application/pdf',
      'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'mp3' => 'audio/mpeg', 'wav' => 'audio/wav', 'mp4' => 'video/mp4'
    }.freeze

    attr_reader :bytes, :filename, :content_type

    def initialize(bytes, filename, content_type = 'application/octet-stream')
      @bytes = bytes
      @filename = filename
      @content_type = content_type
    end

    def self.from_path(path, filename = nil, content_type = nil)
      name = filename || File.basename(path)
      type = content_type || TYPES.fetch(File.extname(name).delete('.').downcase, 'application/octet-stream')
      new(File.binread(path), name, type)
    end
  end
end
