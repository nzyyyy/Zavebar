# Contributing to Zavebar

English and Chinese reports are welcome. Search existing issues first. For privacy or security vulnerabilities, use [private reporting](SECURITY.md).

## Build and test

Use full Xcode 26 or later on a Mac that meets its macOS requirement. The app and tests target macOS 15.4 and later. Open [Package.swift](Package.swift) in Xcode or run these commands from the repository root.

```sh
xcodebuild -version
swift --version
CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache" \
SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache" \
swift test --disable-sandbox --no-parallel --cache-path .build/cache
ZAVEBAR_SIGNING_IDENTITY=- bash scripts/build.sh
```

The last command creates an ad hoc signed `dist/Zavebar.app` and matching `dist/Zavebar.app.dSYM`. It replaces previous outputs with the same names. To use an Apple Development certificate, omit the variable or set it to the full identity or fingerprint. Do not commit signing material or build outputs.

## Optional desktop checks

Run these from the repository root after the regular tests, with the same build configuration. The desktop checks use test libraries, named pasteboards and native windows. Keep the macOS version, screen scale and appearance consistent across captures.

```sh
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"

ZAVEBAR_M1_COMPARE=1 ZAVEBAR_M2_COMPARE=1 ZAVEBAR_M3_COMPARE=1 \
ZAVEBAR_M4_COMPARE=1 ZAVEBAR_M4_ALL_THEMES=1 ZAVEBAR_M5_COMPARE=1 \
swift test --skip-build --disable-sandbox --no-parallel --cache-path .build/cache \
  --filter 'compare(QuickHosts|Library|Settings|Translation|CaptureControls)'
```

Save the generated `.build/m6` directory outside the project before changing code. Generate the next set in a clean build directory with the same options. Compare the two sets by running the following with the absolute path of the saved directory.

```sh
ZAVEBAR_REFERENCE="/path/to/saved/m6" \
swift test --skip-build --disable-sandbox --no-parallel --cache-path .build/cache \
  --filter compareNativeSnapshots
```

The comparison checks for missing images, changes in filenames and incompatible dimensions. Review the reported pixel differences and `*.diff.png` files manually. Timestamps, sample paths and focus highlights can vary. A passing comparison alone does not establish visual equivalence.

To collect performance samples separately, run the following. Use the same Mac and build configuration for comparisons.

```sh
ZAVEBAR_M1_BENCH=native ZAVEBAR_M2_BENCH=native ZAVEBAR_M3_BENCH=native \
ZAVEBAR_M4_BENCH=native ZAVEBAR_M5_BENCH=native \
swift test --skip-build --disable-sandbox --no-parallel --cache-path .build/cache \
  --filter 'measure(QuickList|Library|Settings|Translation|CaptureDrop)'
```

## Make a focused change

- [Zavebar](Sources/Zavebar/main.swift) starts the app. [ZavebarKit](Sources/ZavebarKit/) contains the UI, persistence, capture, pins and translation services. Keep vendored [libwebp](THIRD_PARTY_NOTICES.md) changes separate.
- Add a regression case in [Swift Testing](Tests/ZavebarKitTests/). Use temporary stores, named pasteboards and mock services. Never run tests against your everyday clipboard or library. Some snapshot and benchmark suites are opt-in.
- For UI changes, check the affected states in light and dark appearances, keyboard navigation and narrow windows. Check permissions, focus restoration, file previews and login items in a real desktop session when relevant. Use sample data and redact screenshots.
- For data changes, exercise duplicates, favorites, trash and cleanup. Deleting a file reference must leave the original intact. For network changes, explain which data leaves the device and update [Privacy](PRIVACY.md).
- Keep both READMEs and the [Chinese guide](docs/guide.md) in sync when commands, defaults or visible behavior change.

## Submit a pull request

Describe the user-visible problem, how to reproduce it and what changed. List tests run, skipped checks and any migration risks. CI runs the test suite and builds an ad hoc signed app without developer credentials. It does not publish releases or validate system permission prompts.
