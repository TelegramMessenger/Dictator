# Intel Mac Port + Universal Binary Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Dictator builds and runs on Intel Mac (x86_64) and as one universal binary (arm64 + x86_64); root-cause and fix the Telegram 283823 (x86_64) `LoomListMerge` crash that blocks use on this Intel Mac.

**Architecture:** Host app is Swift (SwiftPM), already arch-parameterized in places (`GuestArchitecture`, `MacRuntimes`, TinyAsr). Remaining Intel blockers are explicit arm64 gates/hardcodes and the single-arch `build.sh`. VM on Intel provisions Debian amd64 via `ImageStore` (golden image stays arm64-only, gated by `GuestArchitecture.usesGoldenImage`). Universal binary = two `swift build --arch` passes + `lipo`, two cargo targets + `lipo`, per-arch zstd builds + `lipo`.

**Tech Stack:** Swift 6 / SwiftPM, Virtualization.framework, Rust (agent-desktop submodule), zstd (golden-decoder), bash build.sh, Xcode 26.5.

**Spec:** User request 2026-12-16: "1+3" — full port, build on this Intel Mac, universal binary; plus investigate constant Telegram crashes.

## Global Constraints

- Target machine (verified): Intel Core i5-10400, `x86_64`, macOS 26.7.3, `/Applications/Xcode.app` 26.5 present but `xcode-select` points at CommandLineTools; `kern.hv_support=1`; 111 GiB free; Apple Development identity exists.
- Dictator builds inside a telegram-macos checkout (`../../packages`, `../../Telegram-Mac/LoomCompileService`). Clone at `/Volumes/Projects/telegram-macos`; build standalone via `DICTATOR_PACKAGES_DIR` + new `DICTATOR_COMPILER_DIR` override instead of symlinking (SwiftPM canonicalizes symlinks, relative `../../packages` would break).
- Golden images stay arm64 (`scripts/golden/*`, `GoldenImage.filename`). Intel uses Debian amd64 provisioning — do not port the golden builder in this plan.
- `DictatorGlass` `#if arch(arm64)` NSGlassEffectView guard stays (fallback NSVisualEffectView is correct on Intel); reviewed, no change.
- Signing: local Apple Development identity; pairing with release Telegram requires team `6N38VWS5BX` (out of scope, documented).

## Review Focus

- `runsOnThisMac` flipped on Intel must not enable golden-asset fetching on Intel (arm64 disk assets) — separate `supportsGoldenAssets` gate, pinned by test.
- Universal `lipo` must cover every shipped Mach-O: app, CLI, `dictator` helper, `LoomCompileService` XPC, `agent-desktop`, `agent-desktop-macos-helper`, `dictator-unzstd`.
- Cross-build from Intel host (`swift build --arch arm64`, cargo `aarch64-apple-darwin`) must not silently produce thin/missing slices — verify with `lipo -info` per binary.
- Telegram crash fix must be root-caused in Loom source before any change (systematic-debugging Phase 1–3); no speculative patching.
- VM boot on Intel: `VZGenericPlatformConfiguration` + `VZEFIBootLoader` + Debian amd64 genericcloud must reach gateway health, or report the exact `validate()`/boot failure.

---

### Task 1: telegram-macos checkout (build environment + Loom source) — DONE 2026-12-16

- Shallow clone `/Volumes/Projects/telegram-macos` (430M), submodule `packages/Loom` init (2bd5d6b). Other Dictator deps (`ColorPalette`, `NeuralActivityViews`, `LoomWidgets`, `LoomCompilerXPC`) are in-tree in telegram-macos `packages/`. `telegram-ios` submodule NOT needed/inited.
- `agent-desktop` submodule in Dictator init ✓.

### Task 2: Root-cause Telegram 283823 LoomListMerge crash — DONE 2026-12-16

Evidence: 8 crashes (17:22–18:05), all SIGSEGV wild jump rip=`0x……a2f`, rax=jump-table base, rbx=r12=r9=200. Stack: PrepareQueue/main → Telegram ChatListLoomRowsCache phaseB → `LoomListMerge.diffUpdateOp` → `LazyEdit.same` → Array<Value> == → `Value.__derived_enum_equals` jump-table dispatch on tag byte. Shipped table has 8 entries; index 200 reads code bytes as offset → wild jump (verified by reading shipped LoomCore table at 0x103a30).
Local repro: corrupted-tag Value (byte16=200) crashes local x86_64 build identically (signal 11). Valid synthetic Values never crash → corrupting writer in Telegram not identified (likely heap/storage corruption in new build's chat-list path); shipped compiler is 26.2 vs local 26.5.

### Task 3: Fix LoomListMerge crash in cloned Loom — DONE 2026-12-16 (local)

- `packages/Loom/Sources/LoomCore/Value.swift`: hand-written `Value.==` + `hash(into:)` with raw-tag validation (`rawTag <= 7`, tag = last byte of 17-byte storage) before any switch. Corrupt Values compare unequal/hash safely.
- Regression test `testCorruptedValueTagComparesUnequalInsteadOfCrashing` in `packages/Loom/Tests/LoomTests/ListOpsCoreTests.swift`; local fuzz suite (loomrepro, 7 tests incl. corrupt-tag) passes on x86_64 release.
- Caveat: shipped Telegram.app 283823 remains broken until Telegram rebuilds with fixed LoomCore. Fix lives in clone, to be upstreamed. arm64 tag-offset assumption unverified by execution (no arm64 host here) — same 17-byte layout expected.

### Task 4: Dictator Intel gates (this repo)

**Files:**
- Modify: `Packages/LocalAgent/Sources/LocalAgent/DictatorInstaller.swift:71-77`
- Modify: `Packages/LocalAgent/Sources/LocalAgent/DictatorAssets.swift:377,588`
- Modify: `Packages/LocalAgent/Tests/LocalAgentTests/DictatorAssetFetcherTests.swift:154-158`
- Modify: `Sources/HarnessCore/GoldenPacks.swift:4-19`
- Modify: `Sources/AgentHarnessApp/Settings/SetupLab.swift:149`

- [ ] Step 1: Split installer gate (`runsOnThisMac` true on Intel macOS≥14; new `supportsGoldenAssets` arm64-only for asset fetching).
- [ ] Step 2: GoldenPacks.opencode per-arch script (x86_64: `opencode-linux-x64.tar.gz` sha256 `47734e08968b30cc22a0bffb6d9feeed76ad4aa743213a12122040392d09a057`; arm unchanged byte-identical).
- [ ] Step 3: Update/extend tests pinning the gates.
- [ ] Step 4: SetupLab fake kernel line uses `GuestArchitecture.debian`.
- [ ] Step 5: grep telegram-macos clone for other `runsOnThisMac` usages and fix if same gate misuse.

### Task 5: build.sh — env overrides + universal (arm64 + x86_64)

**Files:**
- Modify: `build.sh` (DEVELOPER_DIR auto-pick, `DICTATOR_COMPILER_DIR`, `DICTATOR_ARCHS`, multi-arch swift/cargo, lipo merge)
- Modify: `scripts/golden-decoder.sh` (per-arch zstd build + lipo when multi-arch)

Default `DICTATOR_ARCHS` unset = native only (upstream CI unchanged). Per arch: `swift build -c $CONFIG --arch <a> --scratch-path .build/<a>`; merge executables with `lipo -create`; resource bundles from first arch. Cargo: `rustup target add` + `--target` per arch + lipo (prebuilt fallback errors when multi-arch). zstd: per-arch `make` + lipo.

- [ ] Step 1: DEVELOPER_DIR + COMPILER_DIR override.
- [ ] Step 2: Multi-arch swift build + lipo merge.
- [ ] Step 3: Multi-arch cargo + lipo.
- [ ] Step 4: Multi-arch golden-decoder + lipo.
- [ ] Step 5: Native-only regression (plain build still works).

### Task 6: Build universal Dictator on this Intel Mac + verify

- [ ] Step 1: Build with `DICTATOR_PACKAGES_DIR=/Volumes/Projects/telegram-macos/packages DICTATOR_COMPILER_DIR=/Volumes/Projects/telegram-macos/Telegram-Mac/LoomCompileService DICTATOR_ARCHS='arm64 x86_64' ./build.sh`.
- [ ] Step 2: `lipo -info` every shipped Mach-O + `codesign --verify --deep --strict`.
- [ ] Step 3: Launch smoke + VM provisioning smoke (Debian amd64 download/boot), report exact result/blocker. Pairing with release Telegram needs team 6N38VWS5BX — document.

### Task 7: Report

Telegram crash root cause + fix location + workaround; Dictator diff summary; build/slice/VM verification; remaining upstream items.

### Task 8: Telegram Release build with fixes (final stage, user decision 2026-12-16)

Release configuration (not Debug) from the telegram-macos clone with:
- gitlink bumps (Dictator f71cc86+, Loom fix branch 0ff39ed+),
- local-only signature-requirement patches (both directions → user team `7JTP462553`) so the locally signed Dictator can pair with the locally signed Telegram — never upstreamed.

Known risks: Release entitlements/provisioning for app groups `6N38VWS5BX.ru.keepcoder.Telegram` may fail with a personal Apple Development identity; fallback to Debug if signing blocks Release. Success = user signs in, no crash (plus Dictator pairing sheet appears and pairing completes).

### Task 9: LLVM BOLT attempt + lag profile

- First profile the live Telegram with `sample` during chat-list scroll to find hot spots (BOLT without a profile is pointless).
- `llvm-bolt` is not shipped in Xcode's toolchain. BOLT Mach-O support is experimental; building BOLT from LLVM source is a fallback. BOLT rewrites the binary, so re-signing (identity + entitlements) is required afterwards and Sparkle trust will break — experiment on a copy, never on /Applications/Telegram.app.
- Success = BOLT-processed copy launches and `sample` shows reduced time in hot functions; otherwise report blockers honestly.
