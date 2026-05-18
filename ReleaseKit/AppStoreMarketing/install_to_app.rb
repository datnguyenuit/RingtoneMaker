#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"

target_root = ARGV[0] || "."
force = ARGV.include?("--force")
kit_root = __dir__
target_root = File.expand_path(target_root)
target_kit_root = File.join(target_root, "ReleaseKit", "AppStoreMarketing")

unless Dir.exist?(target_root)
  abort "Target app repo does not exist: #{target_root}"
end

def copy_file(source, destination, force:)
  if File.expand_path(source) == File.expand_path(destination)
    puts "keep: #{destination}"
    return
  end

  if File.exist?(destination) && !force
    puts "skip existing: #{destination}"
    return
  end

  FileUtils.mkdir_p(File.dirname(destination))
  FileUtils.cp(source, destination)
  puts "write: #{destination}"
end

kit_files = Dir.glob(File.join(kit_root, "**", "*"), File::FNM_DOTMATCH)
  .reject { |path| File.directory?(path) }
  .reject { |path| File.basename(path) == ".DS_Store" }

kit_files.each do |source|
  relative = source.delete_prefix("#{kit_root}/")
  copy_file(source, File.join(target_kit_root, relative), force: force)
end

copy_file(
  File.join(kit_root, "fastlane", "marketing_config.example.json"),
  File.join(target_root, "fastlane", "marketing_config.json"),
  force: force
)

copy_file(
  File.join(kit_root, "fastlane", "Fastfile.snippet"),
  File.join(target_root, "fastlane", "Fastfile.marketing.snippet"),
  force: force
)

copy_file(
  File.join(kit_root, "fastlane", "Snapfile.template"),
  File.join(target_root, "fastlane", "Snapfile"),
  force: force
)

puts
puts "App Store Marketing Kit installed."
puts
puts "Next steps for Codex:"
puts "1. Read ReleaseKit/AppStoreMarketing/README.md."
puts "2. Edit fastlane/marketing_config.json for app name, icon path, scenes, colors, locales, and copy."
puts "3. Merge fastlane/Fastfile.marketing.snippet into fastlane/Fastfile."
puts "4. Edit fastlane/Snapfile and replace APP_PROJECT_NAME / APP_SCHEME."
puts "5. Create an app-specific UI test from ReleaseKit/AppStoreMarketing/UITests/SnapshotUITestTemplate.swift."
puts "6. Add launch arg support for -snapshotDemo and -appLanguageCode in the app."
