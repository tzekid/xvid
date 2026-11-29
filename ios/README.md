# Xvid for iPhone

Native SwiftUI app and Share extension, backed by the same Zig X/Instagram provider implementations as the server. Resolution and file transfers run on the phone; the app does not call an Xvid server. iOS 17 or later, ARM64 device and Apple Silicon simulator.

## Use

Open Xvid, paste a public X or Instagram post link, and allow **Add Photos Only** when asked. The highest supported direct original is downloaded without conversion. The link remains editable for another run. Alternatively choose **Xvid** in the system Share Sheet. A single item starts immediately; an Instagram collection asks which item to save. The extension closes once iOS has accepted the background download. Progress and failures are available in the main app.

If Photos access is denied, the validated original remains available under Downloads → Export original. Downloads can be cancelled or retried. An expired media link is refreshed once using the same item identity. A stopped/ambiguous Photos import is not automatically repeated. Force-quitting the containing app can stop iOS background work; reopen Xvid to inspect and retry an interrupted transfer.

## Build on this Mac

1. Install full Xcode and the iOS platform, accept its license, and sign in under Settings → Accounts. The current setup uses Xcode 27.0 and an iOS 26.4 simulator.
2. Use the exact Zig revision from `.zigversion`. `scripts/ios_build_core.sh` looks for `.tools/zig-<revision>/zig`, then `zig` on PATH; `ZIG=/path/to/zig` overrides it. Download the matching Apple Silicon build from ziglang.org and verify its Minisign signature with the official Zig release key before installing it. The toolchain installed on this Mac was signature-verified.
3. From the repository root:

   ```sh
   scripts/ios_build_core.sh
   python3 scripts/ios_generate_project.py
   ```

4. Put personal signing settings in the ignored `ios/Local.xcconfig`:

   ```xcconfig
   DEVELOPMENT_TEAM = YOUR_TEAM_ID
   ```

   The existing settings use bundle IDs `ru.plosca.xvid` and `ru.plosca.xvid.share`, with App Group `group.ru.plosca.xvid`. For a different identity, override `XVID_BUNDLE_PREFIX` and `XVID_APP_GROUP` in the local file and register the matching capabilities. App Group access is required by both targets.
5. Open `ios/Xvid.xcodeproj`, select the Xvid scheme and your iPhone, and Run. Automatic signing creates the development profiles. The phone must be paired, unlocked, and have Developer Mode enabled if iOS requests it.

The project file is checked in; regenerate it when changing source/resource membership. There are no third-party Swift packages, web runtime or system Zig upgrades. Rebuild the core after changing Zig sources. Generated libraries, build output and personal signing settings are ignored.

To produce a signed device build:

```sh
xcodebuild -project ios/Xvid.xcodeproj -scheme Xvid \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath ios/build/Device -allowProvisioningUpdates build
```

The app includes its Share extension at `ios/build/Device/Build/Products/Release-iphoneos/Xvid.app`. This is a development build, not a TestFlight/App Store release.

## Validate

Use a disposable simulator: the integration tests save synthetic videos to its Photos library. The fixtures contain synthetic public-shaped URLs and are never bundled in the Release app. A Debug-only share fixture opens the genuine iOS Share Sheet; it is absent from Release.

```sh
xcrun simctl list devices available
# Substitute the simulator UUID below, after installing/running Xvid there once.
xcrun simctl privacy SIMULATOR_UUID grant photos-add ru.plosca.xvid
xcodebuild -project ios/Xvid.xcodeproj -scheme Xvid \
  -destination 'platform=iOS Simulator,id=SIMULATOR_UUID' \
  -derivedDataPath ios/build/DerivedData CODE_SIGN_IDENTITY=- \
  -parallel-testing-enabled NO -collect-test-diagnostics never \
  -skip-testing:XvidTests/ResolverTests/testPhotosDeniedKeepsValidatedOriginalForExport test

xcrun simctl privacy SIMULATOR_UUID revoke photos-add ru.plosca.xvid
xcodebuild -project ios/Xvid.xcodeproj -scheme Xvid \
  -destination 'platform=iOS Simulator,id=SIMULATOR_UUID' \
  -derivedDataPath ios/build/DerivedData CODE_SIGN_IDENTITY=- \
  -parallel-testing-enabled NO -collect-test-diagnostics never \
  -only-testing:XvidTests/ResolverTests/testPhotosDeniedKeepsValidatedOriginalForExport test
xcrun simctl privacy SIMULATOR_UUID grant photos-add ru.plosca.xvid
```

Keep ad-hoc simulator signing enabled: disabling signing removes the App Group behavior required by the real app. `-collect-test-diagnostics never` avoids an observed Xcode 27 diagnostic collection hang after a failing UI test; XCTest assertions and result attachments remain available.

Run the existing `zig build test -Doptimize=ReleaseSafe` and Linux `zig build e2e` with the pinned Zig compiler for server regressions. The server E2E harness requires Linux tools such as `setsid`; its passing Linux result is separate from the native iOS result.

## Boundaries

- Public direct media supported by the existing providers only. No login, Stories, HLS-only extraction, compression or silent alternate service.
- Native background URLSession validates the initial and final media destination. iOS automatically follows redirects for background transfers, so this does not enforce the server's pre-contact validation of every media redirect. Media requests carry no provider credentials. Metadata redirects stay under Zig validation.
- PhotoKit add-only access avoids reading the user's library. Media and transfer records use App Group file protection and are excluded from backups. Provider URLs/tokens/bodies are not logged. Completed/cancelled records age out after seven days; originals retained for export remain until explicitly handled.
- Automated tests prove the C/Swift/Zig path, native file validation/Photos import, error handling and native share presentation. They use a deterministic URLSession transport for media, so they do not prove real-device background scheduling or current provider availability.

See `../docs/ios/SPEC.md`, `PLAN.md`, and `VALIDATION.md` for architecture and qualification status.
