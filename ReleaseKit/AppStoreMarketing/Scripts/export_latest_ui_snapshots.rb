#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"

root = File.expand_path("../../..", __dir__)
xcresult_path = ARGV[0]
snapfile_path = File.join(root, "fastlane", "Snapfile")
scheme = ENV["SNAPSHOT_SCHEME"]

if scheme.to_s.strip.empty? && File.exist?(snapfile_path)
  scheme = File.read(snapfile_path)[/^\s*scheme\(["'](.+?)["']\)/, 1]
end

unless xcresult_path
  abort "No scheme found. Set SNAPSHOT_SCHEME or define scheme(\"...\") in fastlane/Snapfile." if scheme.to_s.strip.empty?

  candidates = Dir.glob(
    File.expand_path(
      "~/Library/Developer/Xcode/DerivedData/#{scheme}-*/Logs/Test/Test-#{scheme}-*.xcresult"
    )
  )
  xcresult_path = candidates.max_by { |path| File.mtime(path) }
end

abort "No #{scheme || "snapshot"} .xcresult bundle found. Run the UI snapshot test first." unless xcresult_path && File.directory?(xcresult_path)

export_root = File.join(root, "fastlane", "screenshots", "raw")
tmp_name = [scheme || "app", "ui_snapshot_attachments", Time.now.to_i].join("_").gsub(/[^\w\-]+/, "_")
tmp_root = File.join(Dir.tmpdir, tmp_name)

FileUtils.rm_rf(tmp_root)
FileUtils.mkdir_p(tmp_root)

system(
  "xcrun",
  "xcresulttool",
  "export",
  "attachments",
  "--path",
  xcresult_path,
  "--output-path",
  tmp_root,
  exception: true
)

manifest_path = File.join(tmp_root, "manifest.json")
manifest = JSON.parse(File.read(manifest_path))
attachments = manifest.flat_map { |entry| entry.fetch("attachments", []) }
screenshots = attachments.select { |item| item.fetch("suggestedHumanReadableName", "").start_with?("Snapshot ") }

abort "No snapshot attachments found in #{xcresult_path}" if screenshots.empty?

FileUtils.rm_rf(export_root)

screenshots.each do |item|
  suggested_name = item.fetch("suggestedHumanReadableName")
  match = suggested_name.match(/Snapshot\s+(.+?)_0_[0-9A-F-]+\.png/)
  next unless match

  device_name = item.fetch("deviceName", "Device").gsub(/[^\w\-]+/, "_")
  output_dir = File.join(export_root, device_name)
  FileUtils.mkdir_p(output_dir)

  source = File.join(tmp_root, item.fetch("exportedFileName"))
  destination = File.join(output_dir, "#{match[1]}.png")
  FileUtils.cp(source, destination)
end

puts "Exported #{screenshots.count} raw screenshots from #{xcresult_path}"
puts "Output: #{export_root}"
