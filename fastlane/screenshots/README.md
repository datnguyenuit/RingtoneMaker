Fastlane will write generated App Store screenshots into this folder.

Use:

```sh
bundle exec fastlane ios screenshots
```

The screenshot lane runs `RingtoneMakerSnapshotUITests` with `-snapshotDemo`, so the app opens with a deterministic demo project instead of depending on local user imports.

Current release lanes still skip screenshot upload by default so metadata and binaries can be prepared first.
