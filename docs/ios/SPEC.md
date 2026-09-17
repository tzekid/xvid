# Native Xvid

## Product

A small iPhone app and Share extension resolve public X/Instagram posts on the device, download original media directly from reviewed provider CDNs, and save to Photos. No Xvid server, account system, clipboard watcher, conversion or browser runtime is involved.

The Share extension accepts one supported URL or text containing that URL. It starts resolution immediately. Single-item media downloads automatically at the best supported direct quality. Instagram collections show stable item choices; unavailable children keep their positions. X multi-item posts preserve their existing ordered media semantics. Photos success means confirmed PhotoKit completion.

The app provides Paste, a visible link, Download, current transfers, explicit retry/cancel and export of originals that cannot be added to Photos. It requests add-only Photos permission during setup/first save. The extension can show progress and finish after registering a background download. Failures remain visible in the shared transfer ledger. No provider URLs, response bodies or credentials are logged.

## Architecture

- Reuse the actual Zig provider implementations through a narrow transport-independent protocol interface. Server and mobile consume the same parsing, request parameters, selection and host rules. Do not fork parser code.
- A Zig state machine supplies bounded HTTP requests and consumes bounded responses. A C ABI exposes owned handles and a borrowed UTF-8 JSON view; the Swift wrapper copies each view before advancing the handle. No Zig slices or errors cross the ABI.
- URLSession executes metadata requests with strict redirects and bounded decoded bodies. Media uses native disk-backed background download tasks, an App Group, durable per-transfer records and interprocess file coordination.
- AVFoundation/ImageIO inspect downloaded originals. PhotoKit imports from file URLs. Expected failure is reported as data; native operations never depend on the server's process runner, SQLite usage store, web assets or FFprobe executable.
- Build separate ARM64 device/simulator libraries with the repository Zig pin. Link via a local XCFramework into both app and extension.

## Deliberate decisions

Background media downloading is the default. Apple's background sessions follow redirects without the normal decision callback. The native trust model validates the initial provider media URL and final URL, carries no provider authentication/cookies on media requests, and rejects an unapproved final destination. This is not equivalent to pre-contact validation of every redirect. Metadata requests retain strict per-hop validation, and reject cross-provider redirection of credentials.

Keep provider-signed media URLs only in protected local transfer records while needed. Never download a different carousel child after refreshing metadata. Retry expired media once by the same stable item identity; other recovery is explicit. Do not blindly repeat an ambiguous Photos import after a crash.

Original-only means the provider's available direct rendition, without another encode. HLS/DASH-only extraction, private-account login, Stories and bulk archiving are outside the existing provider contract. No compatibility fallback silently changes the file.

## Acceptance

1. Build and run the same Zig core via the Swift C boundary using deterministic X/Instagram fixtures; verify highest quality, identity, rejection, bounds and retry behavior.
2. Preserve the existing Zig server tests and real-process E2E journey.
3. Build both app and embedded extension for simulator and device; verify the bundle/entitlements and simulator Photos/transfer journey.
4. Exercise a real provider journey where available without storing/logging URLs. A provider challenge is an explicit provider outcome, not a successful test.
5. Physical-device qualification: actual Share Sheet from X/Safari/Instagram, lock/dismissal, background completion, denied Photos access, cancellation, stale URLs, interrupted networks and no duplicate saves. Record any unavailable checks honestly.

## Visual direction

Use Xvid's white/black/red identity, native system typography and large direct controls. White #FFFFFF, ink #18181B, muted #62626B, line #DEDEE3, action red #D42616; honor dark mode through semantic native colors. The prominent wordmark and primary red action provide hierarchy. A compact list carries transfer state; no introductory marketing copy, explanatory card wall or conversion settings.
