# Fastlane Release Setup

This folder prepares App Store Connect metadata for all 16 app languages.

## First-time setup

1. Install dependencies:

```sh
bundle install
```

2. Replace placeholder URLs in `fastlane/metadata_source.yml`:

- `support_url`
- `marketing_url`
- `privacy_url`

3. Export your App Store Connect credentials:

```sh
export FASTLANE_APPLE_ID="you@example.com"
export FASTLANE_TEAM_ID="28F67448MS"
export FASTLANE_ITC_TEAM_ID="YOUR_APP_STORE_CONNECT_TEAM_ID"
```

## Useful lanes

```sh
bundle exec fastlane ios prepare_metadata
bundle exec fastlane ios metadata
bundle exec fastlane ios screenshots
bundle exec fastlane ios marketing_screenshots
bundle exec fastlane ios marketing_from_latest
bundle exec fastlane ios beta
bundle exec fastlane ios release
```

`prepare_metadata` regenerates `fastlane/metadata/<locale>/*.txt` from `metadata_source.yml`.
`screenshots` launches the UI test snapshot flow and writes images to `fastlane/screenshots`.
`marketing_screenshots` captures raw UI snapshots, then renders polished marketing artwork into `fastlane/marketing_screenshots` using `fastlane/marketing_config.json`.
`marketing_from_latest` reuses the latest `.xcresult` snapshot attachments, useful when you only want to tweak copy, colors, or layout config.
`release` uploads the IPA and metadata, but does not submit for review.

## Marketing screenshot config

The renderer is app-agnostic. Edit `fastlane/marketing_config.json` to change:

- app name and icon path
- output size
- locales
- scene IDs
- headline/subtitle copy
- gradient color palette
- fallback SF Symbol when a raw UI snapshot is missing

You can also pass another config:

```sh
bundle exec fastlane ios marketing_from_latest config:fastlane/marketing_config.json
swift ReleaseKit/AppStoreMarketing/Scripts/generate_marketing_screenshots.swift fastlane/marketing_config.json
```

For future apps, use `ReleaseKit/AppStoreMarketing` as the shared adoption checklist and template set.
