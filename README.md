# IPA Icon Extractor

A small SwiftUI iOS app that opens an `.ipa`, pulls every full-quality app icon out of it, exports the icons as PNGs, and saves them where Files can reach them:

```text
Files → On My iPhone → IPA Icon Extractor → <App Name> → icon-1.png, icon-2.png, …
```

## What it does

- Finds the main `.app` bundle in `Payload/` and reads its `Info.plist`.
- Collects icon names and file references from `CFBundleIcons`, `CFBundleIcons~ipad`, `CFBundlePrimaryIcon`, `CFBundleAlternateIcons`, `CFBundleIconName`, `CFBundleIconFiles`, and legacy `CFBundleIconFile` keys.
- Extracts loose bundle icons (`PNG`, `JPEG`, `HEIC`) and top-level `iTunesArtwork` entries at the archive root.
- Reads the compiled `Assets.car` catalog through CoreUI's `CUICatalog` to get icon renditions that never exist as loose files, including alternate and appearance icons (dark/tinted when present in the catalog).
- Keeps the highest-resolution rendition for each icon name + appearance, merges loose and catalog copies of the same icon, and drops exact pixel duplicates.
- Re-encodes non-PNG inputs as PNG and writes `icon-1.png`, `icon-2.png`, … into the app-named folder. Old `icon-N.png` files in that folder are replaced; other files are left alone.

All processing happens on-device. Nothing is uploaded.

## Output location

The app enables `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace`, so its `Documents` directory appears in the Files app as **IPA Icon Extractor**. Icons are saved in a subfolder named after the extracted app's display name (sanitized for filesystem safety).

## Build

Requirements: macOS with Xcode 16 or newer, and an iOS 16+ simulator/runtime for tests.

```bash
# 1. Build a compiled Assets.car test fixture (uses actool)
./scripts/make-test-fixture.sh

# 2. Run unit tests on an iOS Simulator
xcodebuild test \
  -project IPAIconExtractor.xcodeproj \
  -scheme IPAIconExtractor \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro'

# 3. Build for a generic iOS device and package an unsigned IPA into dist/
./scripts/build-ipa.sh 1.0.0
```

The `dependencies` are just [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) (0.9.21) and Apple's system frameworks.

## CI and releases

`.github/workflows/ios.yml` runs on GitHub's `macos-15` runners:

1. Compiles a test asset catalog with `actool`, packages a fixture `.ipa`, and runs the extraction tests on an iOS Simulator.
2. Launches the app in the simulator and captures a home-screen screenshot artifact.
3. Builds the app for `generic/platform=iOS` with signing disabled, packages `Payload/IPAIconExtractor.app` into an `.ipa`, and uploads it as a workflow artifact.
4. On `v*` tags, publishes the IPA and notes to a GitHub Release.

Tagged releases are **unsigned**. iOS will not install them as-is; sign the IPA with AltStore, Sideloadly, or your own development certificate first.

## Notes and limits

- "Full quality" means the largest rendition available inside that IPA. The 1024×1024 App Store marketing icon is not always embedded in an IPA; if it is not, the largest available device icon is exported.
- `Assets.car` is read by dynamically loading Apple's private `CoreUI.framework` (`CUICatalog`). That is fine for sideloaded/personal builds, but it is not App Store-safe and Apple could change the private API in a future iOS release. If CoreUI fails, the app still exports loose bundle icons and shows a warning in the result.
- `icon-1.png` is the primary icon; alternates and other appearances follow in deterministic order.
- Builds are unsigned because CI has no signing certificate.

## License

MIT
