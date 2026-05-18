# App Store Marketing Kit

This folder is intentionally self-contained. Copy `ReleaseKit/AppStoreMarketing` into any iOS app repo and Codex can use it to set up App Store marketing screenshots.

## What This Kit Provides

- A config-driven marketing screenshot renderer.
- A raw UI-test attachment exporter.
- Fastlane lane snippets for capture and rendering.
- A Snapfile template.
- A UI test template.
- Example marketing configs.
- An installer that copies safe defaults into the target repo without overwriting by default.

## Folder Layout

```text
ReleaseKit/AppStoreMarketing/
  README.md
  install_to_app.rb
  Scripts/
    export_latest_ui_snapshots.rb
    generate_marketing_screenshots.swift
  fastlane/
    Fastfile.snippet
    Snapfile.template
    marketing_config.example.json
  UITests/
    SnapshotUITestTemplate.swift
  examples/
    taskyhome.marketing_config.example.json
```

## Codex Quick Start For A New App

1. Copy this whole folder into the app repo:

```text
<AppRepo>/ReleaseKit/AppStoreMarketing
```

2. Run the installer from the app repo root:

```sh
ruby ReleaseKit/AppStoreMarketing/install_to_app.rb .
```

3. Edit `fastlane/marketing_config.json`:

- `app.name`
- `app.iconPath`
- `locales`
- `scenes[].id`
- `scenes[].colors`
- `scenes[].copy`

4. Edit `fastlane/Snapfile`:

- Replace `APP_PROJECT_NAME`.
- Replace `APP_SCHEME`.
- Keep `-snapshotDemo` in `launch_arguments`.

5. Merge `fastlane/Fastfile.marketing.snippet` into the app's `fastlane/Fastfile`.

6. Create an app-specific UI test from:

```text
ReleaseKit/AppStoreMarketing/UITests/SnapshotUITestTemplate.swift
```

The UI test must attach screenshots using names that match `marketing_config.json`, for example:

```swift
attachSnapshot(named: "01_Main")
```

7. Add launch argument support inside the app:

```swift
let arguments = ProcessInfo.processInfo.arguments

if let index = arguments.firstIndex(of: "-appLanguageCode"),
   arguments.indices.contains(index + 1) {
    UserDefaults.standard.set(arguments[index + 1], forKey: "<app-language-key>")
}

if arguments.contains("-snapshotDemo") {
    // Seed deterministic demo data or switch to an in-memory demo store.
}
```

8. Run:

```sh
bundle exec fastlane ios marketing_screenshots
```

Or rerender from the latest captured raw snapshots:

```sh
bundle exec fastlane ios marketing_from_latest
```

## App Contract

Every app should expose a deterministic snapshot mode:

- `-snapshotDemo`: seed polished demo content without network or user input.
- `-appLanguageCode <code>`: force app language for localized screenshots.
- Stable accessibility identifiers for important navigation targets.
- Screenshot attachment names must match the scene IDs in `fastlane/marketing_config.json`.

Recommended identifiers:

```swift
.accessibilityIdentifier("snapshot.main")
.accessibilityIdentifier("snapshot.settingsButton")
.accessibilityIdentifier("snapshot.exportButton")
```

## Config Notes

The renderer uses `fastlane/marketing_config.json`. A minimal scene looks like this:

```json
{
  "id": "01_Main",
  "fallbackSystemName": "sparkles",
  "colors": ["#6610F2", "#FF0A7A", "#FF493D"],
  "copy": {
    "en-US": {
      "title": "A focused App Store headline",
      "subtitle": "A short benefit-driven subtitle."
    },
    "vi": {
      "title": "Tieu de App Store ngan gon",
      "subtitle": "Mo ta loi ich that ro rang."
    }
  }
}
```

If a raw UI snapshot is missing, the renderer draws a branded fallback screen using `fallbackSystemName`.

## Applying To TaskyHome

TaskyHome currently needs these app-specific steps:

- Add `TaskyHomeSnapshotUITests.swift`.
- Add `-appLanguageCode` handling in `TaskyHomeApp.init()` using `taskyhome.language`.
- Map Fastlane locales to TaskyHome raw language values, for example `en-US -> english`, `vi -> vietnamese`, `zh-Hans -> simplifiedChinese`, `pt-BR -> portuguese`.
- Add `-snapshotDemo` demo data with devices, due tasks, and a clean settings state.
- Add stable accessibility identifiers for dashboard, settings, add device, and settings rows.
- Start from `examples/taskyhome.marketing_config.example.json` if useful.

After those app-specific pieces are in place, TaskyHome can use the same renderer and Fastlane lanes as RingtoneMaker.
