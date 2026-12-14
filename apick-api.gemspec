# frozen_string_literal: true

require_relative 'lib/apick/version'

Gem::Specification.new do |spec|
  spec.name = 'apick-api'
  spec.version = Apick::VERSION
  spec.authors = ['APICK']
  spec.summary = 'APICK API client for Ruby - Korean business lookup, ID verification, OCR, web to Markdown and more'
  spec.description = 'Ruby client for the APICK RESTful API: Korean business lookup, ID verification, OCR, ' \
                     'web page to Markdown, parcel tracking, registry and more. 에이픽 RESTful API 클라이언트.'
  spec.homepage = 'https://apick.app/dev_guide'
  spec.license = 'MIT'
  spec.required_ruby_version = '>= 2.7'
  spec.metadata = {
    'homepage_uri' => spec.homepage,
    'source_code_uri' => 'https://github.com/lead788/apick-ruby',
    'bug_tracker_uri' => 'https://github.com/lead788/apick-ruby/issues',
    'changelog_uri' => 'https://github.com/lead788/apick-ruby/blob/main/CHANGELOG.md',
    'rubygems_mfa_required' => 'true'
  }
  spec.files = Dir['lib/**/*.rb'] + %w[README.md LICENSE CHANGELOG.md SECURITY.md]
  spec.require_paths = ['lib']
end
