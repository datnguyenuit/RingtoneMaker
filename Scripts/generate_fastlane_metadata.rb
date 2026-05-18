#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "yaml"

root = File.expand_path("..", __dir__)
source_path = File.join(root, "fastlane", "metadata_source.yml")
output_root = File.join(root, "fastlane", "metadata")

fields = %w[
  name
  subtitle
  description
  keywords
  promotional_text
  release_notes
  support_url
  marketing_url
  privacy_url
]

data = YAML.safe_load(File.read(source_path), aliases: true)
shared_urls = data.fetch("shared_urls", {})
locales = data.fetch("locales")

FileUtils.rm_rf(output_root)

locales.each do |locale, values|
  locale_dir = File.join(output_root, locale)
  FileUtils.mkdir_p(locale_dir)

  fields.each do |field|
    value = values[field] || shared_urls[field]
    next if value.nil? || value.to_s.strip.empty?

    File.write(File.join(locale_dir, "#{field}.txt"), "#{value.to_s.strip}\n")
  end
end

puts "Generated #{locales.count} localized metadata folders in #{output_root}"
