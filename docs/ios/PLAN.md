# Implementation plan

- [x] Fetch latest master into an isolated local worktree; preserve the old dirty checkout.
- [x] Expose one shared, transport-independent provider interface and a bounded Zig resolver state machine.
- [x] Add the C bridge and reproducible pinned-toolchain device/simulator library build.
- [x] Implement Swift metadata transport, durable background downloads, media inspection and Photos saving.
- [x] Add native app and Share extension with concise progress, meaningful item selection, retry/cancel and original export.
- [x] Add deterministic end-to-end integration tests across Swift/C/Zig and the native transfer/save path.
- [x] Run server regression checks, build both Apple targets, verify simulator UX and attempt available signing/device qualification.
- [x] Record results, remaining physical-device requirements and build/install instructions.

Physical qualification is tracked separately in VALIDATION.md; build/test completion does not imply those device scenarios have passed.
