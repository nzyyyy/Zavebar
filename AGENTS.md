# Repository Guidelines

## Project structure

Zavebar is a Swift 6 macOS app targeting macOS 15.4 or later. Use full Xcode 26 or later. `Sources/Zavebar/main.swift` launches the app. Keep feature code in `Sources/ZavebarKit/` under the relevant directory, such as `Capture/`, `Library/`, or `Pins/`. Keep vendored `CWebP` changes separate. Bundle metadata, localizations, and icon artwork live in `Resources/`. SwiftPM packages runtime images from `Sources/ZavebarKit/Resources/`.

## Build and run locally

Run these commands from the repository root.

```sh
swift build                 # Compile a debug build
bash scripts/build.sh       # Package the release app and matching dSYM
open dist/Zavebar.app       # Launch the packaged app
```

## Signing and macOS permissions

**Keep local builds signed with the same Apple Development identity** and bundle ID `com.nzyyyy.Zavebar`. If several certificates are available, set `ZAVEBAR_SIGNING_IDENTITY` to the intended certificate fingerprint. If signing fails, report the error. Never silently switch to ad hoc signing or reset privacy permissions.

The build script replaces `dist/Zavebar.app` and its dSYM. **Build ad hoc distribution packages in a separate checkout, worktree, or isolated CI workspace.** Run `ZAVEBAR_SIGNING_IDENTITY=- bash scripts/build.sh` only there. Switching signatures can invalidate existing Screen Recording and Accessibility grants.

## Swift style and tests

Use four spaces, UpperCamelCase for types, and lowerCamelCase for methods and properties. Follow surrounding Swift formatting. Keep AppKit UI work on `@MainActor`.

Add Swift Testing regression cases in `Tests/ZavebarKitTests/<Feature>Tests.swift`. Name each `@Test` after observable behavior. Use temporary stores, named pasteboards, and mock services. Never use personal clipboard or library data.

```sh
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
swift test --disable-sandbox --no-parallel --cache-path .build/cache
```

Append `--filter CaptureSelectionTests` for a focused run. Check UI changes in light and dark appearances, narrow windows, and keyboard navigation. Verify permission prompts in a desktop session.

## Commits and pull requests

Use focused, imperative English subjects such as `Fix screenshot toolbar dragging`. Follow the PR template. Include reproduction steps, related issues when available, macOS and Xcode versions, tests run or skipped, and privacy or migration risks. Redact logs and screenshots. Update both READMEs and `docs/guide.md` when commands, defaults, or visible behavior change.
