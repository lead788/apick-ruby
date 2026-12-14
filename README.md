# apick-ruby — 에이픽 API Ruby 클라이언트 / APICK API client for Ruby

[![ci](https://github.com/lead788/apick-ruby/actions/workflows/ci.yml/badge.svg)](https://github.com/lead788/apick-ruby/actions/workflows/ci.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

사업자 정보 조회, 신분증 진위확인, OCR, 웹페이지→Markdown 변환, 택배 조회, 등기 발급 등 **에이픽 RESTful API 220여 개**를 인증키만 넣어 호출하는 Ruby 클라이언트입니다. 표준 라이브러리(`net/http`)만 쓰며 외부 gem 의존성이 없습니다.

A dependency-free Ruby client for the **220+ APICK REST services**. It uses only the standard library (`net/http`).

- 인증키 발급 / Get a key: <https://apick.app>
- 개발가이드 / API docs: <https://apick.app/dev_guide>
- 요구 사항 / Requires: Ruby 2.7+

## 설치 / Install

```bash
gem install apick-api
```

Gemfile:

```ruby
gem 'apick-api'
# RubyGems 등록 전에는 / until the gem is published:
# gem 'apick-api', github: 'lead788/apick-ruby'
```

## 사용법 / Usage

```ruby
require 'apick'

apick = Apick::Client.new('발급받은_인증키')   # 또는 환경변수 APICK_API_KEY / or the APICK_API_KEY env var

# 서비스마다 snake_case 메서드가 있습니다. 매개변수는 REST 필드 이름 그대로 넣습니다.
result = apick.business_details(biz_no: '4398700761')
puts result.data
puts "차감 포인트: #{result.meta[:cost]}"      # meta: cost, duration_ms

# 웹페이지를 Markdown 으로 / Web page to Markdown
page = apick.web_scrape(url: 'https://example.com')

# 이름으로 호출할 수도 있습니다(camelCase 도 허용). / Call by name (camelCase accepted)
apick.call('trackParcelAuto', trackingNumber: '123456789012')
```

### 파일을 받는 서비스 / Services that return files

```ruby
file = apick.mask_resident_number(file: Apick::FilePart.from_path('id.jpg'))
file.save('masked.png')                     # bytes, content_type, filename
```

### 멱등키 / Idempotency key

```ruby
# 접수형 서비스는 본문 필드 idempotency_key 를 받습니다. / job services take a body field
apick.create_registry_realestate_job(pin: '...', idempotency_key: 'order-20261215-1')
# 헤더 방식(X-Idempotency-Key)이 필요한 서비스 / header form
apick.call('webScrape', { url: 'https://example.com' }, idempotency_header: 'order-20261215-2')
```

같은 멱등키는 한 번만 차감됩니다. / The same key is charged once.

### 옵션 / Options

```ruby
Apick::Client.new('...', timeout: 60, base_url: 'https://apick.app')   # 초 / seconds, HTTPS only
```

## 오류 / Errors

실패하면 `Apick::Error` 를 던집니다.

| `error.code` | 의미 / Meaning |
|---|---|
| `APICK_AUTH_ERROR` | 인증키 오류(HTTP 401) / invalid key |
| `APICK_API_ERROR` | 서비스 오류. `error.service_code` 에 기계 판독 코드 / service error with machine code |
| `APICK_TIMEOUT` | 시간 초과 / timed out |
| `APICK_NETWORK_ERROR` | 연결 실패(메시지에서 인증키는 가려집니다) / connection failure (key is redacted) |
| `APICK_INVALID_RESPONSE` | JSON 이 아닌 응답 / non-JSON response |
| `APICK_PDF_PREPARING` | PDF 준비 중. `error.job_id` 로 잠시 뒤 다시 조회 / PDF not ready yet |

```ruby
begin
  apick.business_details(biz_no: '0000000000')
rescue Apick::Error => e
  puts [e.status, e.code, e.service_code, e.message].inspect
  # e.retry_after 초, e.maintenance 점검 시간(window, start_at, end_at)
end
```

## FAQ

**서비스 목록은 어디서 보나요? / Where is the service list?** `Apick::SERVICES` 또는 [개발가이드](https://apick.app/dev_guide).

**테스트는 과금되나요? / Are test calls billed?** 각 서비스의 `/rest/<서비스>/test` 경로는 고정 응답을 돌려주며 과금되지 않습니다. / Each service has a free `/test` path that returns a fixed sample.

**사용자 지정 HTTP 클라이언트? / Custom HTTP client?** `transport:` 에 lambda 를 넘기면 됩니다(시험에서도 이렇게 씁니다). / Pass a lambda as `transport:`.

## 개발 / Development

```bash
ruby -Ilib -Itest test/client_test.rb
```

`lib/apick/services.rb` 는 자동 생성 파일입니다. 직접 고치지 마세요.

## 보안 / Security

[SECURITY.md](SECURITY.md) 를 참고하세요. 인증키는 코드에 적지 말고 환경변수로 관리하세요.

## 라이선스 / License

MIT
