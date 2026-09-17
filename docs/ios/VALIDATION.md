# Native iOS qualification — 2026-09-17

## Source and setup

- Clean local worktree `ios/on-device`, based on current upstream master `b662287`.
- The older local main checkout contains unrelated uncommitted work and was preserved.
- Apple Silicon Mac; repository-pinned Zig `0.17.0-dev.2085+5e36170b5`, signature verified against the official Zig release key.
- Xcode 27.0; iOS 26.4 ARM64 simulator; deployment minimum iOS 17.
- Native library built for ARM64 iPhone and simulator, packaged as an XCFramework. App and extension link the same provider source.

## Confirmed

- Pinned Zig server tests pass locally.
- Existing server tests and real-process E2E pass in an isolated Linux snapshot on the VPS. Production service/checkouts were not modified by this native implementation.
- App and embedded Share extension build for simulator and physical iPhone.
- Apple account refresh restored automatic signing. Signed app/extension have matching App Group entitlements; strict signature verification passes.
- Fourteen deterministic integration checks pass (thirteen in the main run and the separate Photos-denied run). Coverage includes Swift → C → Zig parsing, original quality, collection identity/unavailable items, input/host rejection, malformed/oversized responses, cancellation, media-resolution mismatch, expired-media refresh, and native file → AVFoundation → PhotoKit import.
- Separate denied-Photos qualification passes: the validated original remains available for export.
- Two UI automation checks pass: invalid-link entry and launching the native Share extension through the actual system Share Sheet. Result screenshots were visually inspected; a duplicate Cancel control was removed and the app's primary button shapes were aligned.

## Physical-device and provider limits

After the phone was unlocked, installation of the signed Release app and embedded Share extension succeeded. The app launched successfully on the physical iPhone, and a subsequent device process query confirmed it remained running. Live provider downloads and background scheduling on hardware are not yet qualified.

These checks remain manual on the real phone:

- Share an actual public X video from X/Safari; confirm the selected original appears in Photos with audio/playback intact.
- Share an Instagram reel and a mixed carousel; confirm stable child selection and no poster substitution.
- Dismiss the Share Sheet and lock the phone during a sufficiently large transfer; confirm exactly one saved original after completion.
- Interrupt connectivity, deny Photos permission, cancel, reopen the app and retry; confirm understandable states and no automatic duplicate Photos import.
- Exercise both Wi-Fi and cellular provider access. Anonymous X/Instagram endpoints can reject requests independently of app correctness.

The automated media path uses a synthetic URLSession response and a real one-second H.264/AAC file. It exercises native download callbacks, file validation and Photos import, but does not prove production provider availability or background scheduling on hardware. The UI share test uses a deliberately synthetic public-shaped URL and verifies receipt/resolution startup, not a live post download.

No production post URLs, media URLs, credentials, cookies or response bodies were retained in the evidence. No TestFlight/App Store publication was attempted.
