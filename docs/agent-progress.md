# Agent progress

Updated by the implementation agent. Read this first to resume.

## Handoff

- Current branch: `vibe/integrations-gymmane` in
  `/workspace/github__frhq2005-stack__streak`.
- Last pushed commit: `55db2b6`; the push succeeded and PR #1 was updated on
  2026-12-21/22.
- Owner of this section: the main agent. No sub-agents are running.
- Collaboration boundaries: the main agent owns synchronization and external
  connectors; Qoder owns app blocking, habits and related product features;
  the GPT agent is read-only research/review. Nothing in this sandbox is
  shared with them, so no file is edited on their behalf.
- Next agent: read this note, then `docs/integrations/sync.md`. Do not commit
  the local build dirt (`analysis_options.yaml`, `android/gradle.properties`,
  `android/build/`); the sync source, tests, `pubspec.yaml`/`pubspec.lock` and
  docs are the intended changes.
- Next step: commit this checkpoint and push it. Then the next slice is
  pairing/status UI plus Android Keystore-backed key storage, followed by
  WorkManager background sync and the native focus gate.

## Current state

- Base: `InlitX/streak` main at `77ce29413bf8b9d0d65eb83ffd08acb8d642fa01`
  (version 2.13.0+24), GPL-3.0 with the Section 7 attribution term.
- Target: `frhq2005-stack/streak` (the person's fork, created on request).
- Branch: `vibe/integrations-gymmane`, pushed to the fork.
- Draft PR: https://github.com/frhq2005-stack/streak/pull/1
- Local clone: `/workspace/github__frhq2005-stack__streak` for delivery;
  the implementation clone is `/tmp/opencode/research/streak`.
- Sandbox toolchain: the project's CI-pinned Flutter 3.41.9 / Dart 3.11.5 is
  now installed locally, alongside Flutter 3.50.3 / Dart 3.14.3 used earlier.
  The host is arm64, so both SDKs run with arm64 Dart and arm64 engine
  artifacts. JDK 21 and Android SDK 36/37 are present.

## Completed milestones

### M1: Integration foundation (models + ledger + reconciliation)

- `lib/features/integrations/data/external_event.dart`: source, stable
  external id, idempotency key, UTC timestamp plus source offset, metrics.
- `integration_link.dart`: one link per source with `completeDay`,
  `addAmount` or `historyOnly`.
- `integration_ledger.dart`: stored event status and `AppliedDay`, the exact
  completion snapshot Streak last wrote.
- `integration_store.dart`: separate Hive box `integrations`; no change to the
  habit box. Ledger entries can be exported and restored with a backup.
- `integrations_controller.dart`: import, link, reconcile. It backs off when
  the current completion no longer matches the snapshot (the person edited or
  cleared it), and never overwrites a day that was already logged before the
  first import.

### M2: GymMane offline import

- `gymmane_import.dart` reads GymMane's CSV columns
  (`date,exercise,...,volume_kg,duration_s,set_type,...`) and ZIP files that
  contain a workout CSV.
- Warmup sets are excluded. Volume falls back to reps x weight. Cardio
  duration becomes minutes. Rows group by source day, so one day is one
  idempotent event.
- Malformed dates, non-UTF-8 files, unreadable ZIPs, ZIPs without a workout
  CSV and non-workout CSVs are reported as codes, never thrown at the UI.

### M3: UI and wiring

- `IntegrationsPage` with a GymMane import button, habit/rule link sheet and
  recent-import list; reachable from Settings > Data in classic, minimal and
  express styles.
- Provider added in `main.dart` and the test harness.
- `app_en.arb` strings added; no existing key renamed.
- Backup payload carries the integration ledger; restore, clear-progress and
  wipe-data handle it too.

### M4: Two-device sync foundation

- `lib/features/sync/`: entities, operations, per-record revisions, tombstones,
  conflict inbox, Hive store, deterministic three-way merge.
- X25519 pairing with HKDF-SHA256 directional AES-256-GCM keys, a 6-digit
  confirmation code, encrypted envelopes, replay-safe operation ids.
- `SyncEngine` capture/accept/pump, loopback and folder-mailbox transports.
- `SyncPairingService` creates and joins invites; both sides derive the same
  confirmation code. The initiator's pairing id is authoritative and the
  joiner echoes it. Pairing metadata has no keys; the key-vault abstraction
  keeps private keys out of operations and backups. `SyncPairingVault` keeps
  the derived directional keys in the (encrypted in production) vault.

### M5: Completion and focus-gate synchronization

- `HabitDayApplier`/`HabitDaySync` capture ticks, untick tombstones, amounts and
  corrections, with a debounced `HabitDaySyncRecorder`.
- `record_sync_appliers.dart` covers the rest of the approved records: habit
  metadata (with note/focus cascade), category, habit note, todo, todo tag and
  focus session.
- `FocusGateRuleSet` models each blocked package as its own record, so an
  addition and a removal merge independently. Removal is a tombstone, not a
  union that can never shrink.

### M6: External connector pipeline

- `ExternalConnector` contract with connector requests/responses.
- `GymManeConnector` (official CSV/ZIP export; no fake direct API).
- `ChessComConnector` (official Published-Data API archive JSON, ETag cache,
  429/HTTP error reporting, stable game ids).
- `ExternalEventSyncApplier` reuses the integration ledger so an event arriving
  through a file and through device sync is stored once; no echo operations.
- `ConnectorRefreshService` applies per-source opt-in, offline, throttling,
  manual refresh, ETag reuse, error status and revoke policy.
- `docs/integrations/connectors.md` records the official interfaces and
  limits.

### M7: Sync design record

- `docs/integrations/sync.md`: complete scope matrix, pairing/key flow,
  transport and permissions, offline behavior, merge/tombstone rules, security
  boundaries, connector pipeline, test plan and rollout phases.

### M8: Status controller

- `SyncController` (headless) exposes configured/active state, pending
  operations, open conflicts, last error, manual sync, pause, resume and
  revoke for one pairing. The UI can be built on it in the next slice.

### M9: Android focus gate (implemented)

- Native `FocusGateService` (foreground, `specialUse`) polls usage events and
  draws a full-screen overlay over a blocked app.
- `FocusGatePolicy`: essential apps (Settings, system UI, dialer, emergency,
  launcher, active keyboard) are always allowed; the person's allowlist and
  blocklist are honoured. A blocked app is never the Streak app itself.
- `FocusGateState`: device-local rules, session end, habit label and a salted
  SHA-256 emergency PIN. None of it is backed up or synchronized.
- `FocusGateBridge` (`streak/focus_gate`): status, permission screens,
  installed apps, block/allow sets, PIN, start, stop, emergency unlock.
- `FocusGatePage` (from Focus setup): permission rows, habit and duration,
  app/allowlist picker, PIN field, start/stop and distraction count.
- Best effort by design: the overlay is dismissible, the notification can end
  the session and system Settings stay reachable. No accessibility service, no
  device-owner tricks and no uninstall protection.

## Verification

| Command | Result |
|---|---|
| Pure Dart logic tests (scratch package using the same source files) | 10/10 passed |
| `flutter test --no-pub test/integration_event_test.dart test/integration_gymmane_import_test.dart test/integration_reconcile_test.dart` | 18/18 passed |
| `flutter test --no-pub test/integrations_page_test.dart` | 1/1 passed |
| `flutter test --no-pub` (whole suite, Flutter 3.50.3) | 700 passed, 2 skipped, 0 failed |
| Focused rerun after the last changes (integrations + settings page) | 24/24 passed |
| Sync, transport, connector and external-pipeline tests (Flutter 3.50.3) | 34/34 passed |
| Expanded sync, transport, crypto, store, pairing, applier and connector tests (CI-pinned Flutter 3.41.9) | **66/66 passed** |
| Focus-gate channel wrapper + page widget tests | **4/4 passed** |
| `dart analyze` on the changed files | no errors or warnings; only the project-wide Flutter 3.50 material deprecation infos |
| `flutter analyze --no-pub --no-fatal-infos` (CI-pinned Flutter 3.41.9) | **No issues found** (119s) |
| `flutter test --no-pub` (CI-pinned Flutter 3.41.9) | **769 passed, 2 skipped, 1 failed**: `focus_stats_page_test.dart` "a past session can be logged by hand" (passes 4/4 in isolation; the suite has a recurring load-sensitive widget-test flake, different file each run) |
| Android debug build (CI-pinned Flutter 3.41.9, JDK 21) | **built**: 721,616,468 bytes with the habit-gated focus gate, see the checkpoint table |

### Android build attempts

All attempts ran in the delivery clone with `ANDROID_HOME=/root/android-sdk`.
Sandbox-only workarounds (arm64 Dart, aapt2/zipalign qemu wrappers, Kotlin
resolution pins) are not committed.

1. Flutter 3.50.3, `flutter build apk --debug` failed after 29m57s:
   `Your project's Gradle version (8.12.0) is lower than Flutter's minimum
   supported version of 9.3.1.`
2. Flutter 3.50.3 with `--android-skip-build-dependency-validation` failed
   after 6m26s at `android/build.gradle.kts:33` with an AGP DSL mismatch
   (`ApplicationExtension.getDefaultConfig()`).
3. Flutter 3.41.9 failed after 1h1m56s because the Gradle plugin invokes the
   SDK's `flutter` shell script, which ran the x64 tool snapshot on the arm64
   Dart VM (`Snapshot not compatible with the current VM configuration`).
   Locally the script was pointed at the tool source run by the arm64 Dart SDK.
4. Flutter 3.41.9 then failed after 14m29s in `:home_widget:compileDebugKotlin`:
   Kotlin metadata 2.3.0 from `kotlin-stdlib 2.3.21` and
   `kotlinx-coroutines 1.12.0-rc01` against the project's Kotlin 2.1.0.
   A local Gradle `resolutionStrategy` pinned stdlib 2.1.0 and coroutines
   1.9.0.
5. Retries then exposed the sandbox's x86_64-only Android tooling: the SDK
   `cmake`/`ninja` (SIGILL), the NDK `clang` (SIGILL), a missing
   `__emutls_get_address` at the `jni` link, and `jni` still configuring
   armeabi-v7a. Native cmake/ninja were installed, the NDK compiler entry
   points were wrapped around the host clang, the NDK builtins library was
   added to the link, and `jni` was filtered to arm64-v8a. All of these are
   local and uncommitted.
6. Final: `flutter build apk --debug --no-pub --target-platform android-arm64`
   **succeeded in 353s** (688,142,004 bytes,
   SHA-256 `5b6689a58e61481f537281a436ac21629c99d8f2e38079c644a78acdf6d926fb`).
7. After the focus gate, the same debug command **succeeded in 1013s**
   (721,625,204 bytes,
   SHA-256 `4a039f3c5ce036241c5da121bd9b5ee621b8015f0acd46f50dd1458943bc07bf`).
8. Release APK: **blocked** on this arm64 host. The AOT step looks for
   `android-arm64-release/linux-arm64/gen_snapshot`, but the Android ARM64
   release artifacts ship only the `linux-x64` host tool. Running it under
   qemu is not practical. The debug APK is therefore the checkpoint; its size
   is the debug engine (`libflutter.so` 367 MB plus the Vulkan validation
   layer 233 MB), not the app code.

The full CI-pinned suite finished at 765 passed, 2 skipped and 1 failed:
`duplicate_habit_test.dart` "saving the copy keeps its settings but not its
history". The same test passes 6/6 when run alone; the failure is a
load-sensitive widget-test flake, not reproduced in isolation.

## Debug APK checkpoints

| Change set | Command | Result | APK size | SHA-256 |
|---|---|---|---|---|
| Sync foundation + connectors | `flutter build apk --debug --no-pub --target-platform android-arm64` (Flutter 3.41.9, JDK 21, sandbox-only toolchain workarounds) | **built in 353s** | 688,142,004 bytes (657 MiB) | `5b6689a58e61481f537281a436ac21629c99d8f2e38079c644a78acdf6d926fb` |
| Android focus gate | same command after the gate | **built in 1013s** | 721,625,204 bytes (689 MiB) | `4a039f3c5ce036241c5da121bd9b5ee621b8015f0acd46f50dd1458943bc07bf` |
| Final focus gate (UI fix) | same command again | **built in 424s** | 721,616,160 bytes (689 MiB) | `65af71cab7ae81fa2c1fe26279bce1a7bcfd811d831f45c9d0aeb6ff581a5f6f` |
| Habit-gated stop | same command again | **built in 797.7s** | 721,616,468 bytes (689 MiB) | `060d0d941c91bcbc8b3dd89f2ddd7a04932800db1e4204834a00b2693ffed4a6` |

The latest APK is also at
`/sdcard/Download/OpenCode/streak-debug-arm64.apk` (shared Download folder).
No APK has been delivered through a remote artifact channel.

Sandbox-only workarounds used for this APK (all uncommitted): arm64 Dart and
Flutter tool wrappers, qemu-wrapped `aapt2`/`zipalign`, Gradle Kotlin
stdlib/coroutines pins, system cmake/ninja, NDK clang wrappers around the
native clang, and an arm64-only ABI filter for the `jni` plugin. The committed
tree does not contain them, so the APK is a checkpoint, not proof that the
unmodified build config resolves the same way on another machine. `build/`
stays untracked.

## Performance profile (APK size)

Measured on the final debug APK (`721,616,160` bytes):

| Part | Bytes | Share |
|---|---|---|
| `lib/arm64-v8a/libflutter.so` (debug engine) | 367,060,880 | 51% |
| `lib/arm64-v8a/libVkLayer_khronos_validation.so` | 233,563,224 | 32% |
| `kernel_blob.bin` + isolate snapshot | 123,273,040 | 17% |
| `classes*.dex` | ~27,000,000 | 4% |
| App assets, sounds, fonts, resources | the small remainder | <1% |

The debug engine and its Vulkan validation layer are 83% of the APK. App code
and assets cannot materially reduce it. A release/R8 AOT build would drop the
debug engine, but this arm64 host cannot run Flutter's Android AOT compiler
(`gen_snapshot` is x86-64; under qemu it dies with `QEMU internal SIGSEGV`).
Startup, memory and rendering profiling are also blocked: there is no running
device or emulator in this sandbox. No speculative micro-optimization was made
without a measurement.

## Next milestone

1. Pairing/status UI and Android Keystore-backed key storage (the gate for
   wiring the sync library into the app shell).
2. WorkManager periodic sync and foreground opportunistic sync.
3. Conflict-inbox UI and real two-device testing.
4. Device-test the focus gate (overlay, allowlist, PIN, notification stop).
5. On an x86-64 host, build release/R8 APKs per ABI and compare size/startup;
   this arm64 sandbox cannot run Flutter's Android AOT compiler.

## Blockers and assumptions

- Remote write access: confirmed (`push: true` on the fork) and the branch was
  pushed successfully. The earlier reported 403 is not reproducible now.
- The sync module and connector services are tested libraries, not yet wired
  into the app's providers or Settings UI. A reference audit shows the only
  app-side import is `external_event_sync.dart`; the pairing/status screens and
  secure key storage are the gate for wiring them.
- Secure key storage is an interface plus an in-memory test vault; the Android
  Keystore implementation is not written.
- Background sync (WorkManager) and the pairing screens are not implemented.
- Sandbox CI difference: the project's CI uses Flutter 3.41.9 / Dart 3.11.5,
  now installed locally. Earlier checks also ran on Flutter 3.50.3.
- JDK 17 is not installed here; the APK checkpoint used JDK 21, which Gradle
  8.12 and AGP 8.9 accept. CI should keep its JDK 17.
- Android release signing and device-level blocking behavior cannot be
  verified here.
- Network sources stay opt-in and off by default; the fork keeps Streak's
  no-internet permission.
- The integration ledger travels in Streak backups, but sync state and pairing
  material do not, and a data-folder move (`DataLocation`) was not extended to
  the new Hive boxes.
