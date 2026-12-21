# Agent progress

Updated by the implementation agent. Read this first to resume.

## Handoff

- Current branch: `vibe/integrations-gymmane` in
  `/workspace/github__frhq2005-stack__streak`.
- Last pushed commit: `4e85548` (the sync work below is local until a push is
  accepted).
- Owner of this section: the main agent. No sub-agents are running.
- Collaboration boundaries: the main agent owns synchronization and external
  connectors; Qoder owns app blocking, habits and related product features;
  the GPT agent is read-only research/review. Nothing in this sandbox is
  shared with them, so no file is edited on their behalf.
- Next agent: read this note, then `docs/integrations/sync.md`. Do not commit
  the local build dirt (`analysis_options.yaml`, `android/gradle.properties`,
  `android/build/`); the sync source, tests, `pubspec.yaml`/`pubspec.lock` and
  docs are the intended changes.
- Next step: finish the debug APK checkpoint, commit, then make one push
  attempt and report the exact result.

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
| `dart analyze` on the changed files | no errors or warnings; only the project-wide Flutter 3.50 material deprecation infos |
| `flutter analyze --no-pub --no-fatal-infos` (CI-pinned Flutter 3.41.9) | **No issues found** (119s) |
| `flutter test --no-pub` (CI-pinned Flutter 3.41.9) | running; previous run: 735 passed, 2 skipped, 1 flaky widget test that passes in isolation |
| Android debug build (CI-pinned Flutter 3.41.9, JDK 21) | running; see the checkpoint table |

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
5. Retry with those pins: running / result below.

## Debug APK checkpoints

| Change set | Command | Result | APK size | SHA-256 |
|---|---|---|---|---|
| Sync foundation + connectors | `flutter build apk --debug --no-pub` (Flutter 3.41.9, JDK 21, sandbox-only Kotlin pins) | running | - | - |

The Kotlin pins and arm64 toolchain tweaks are sandbox-only and are not
committed, so a successful APK is a checkpoint, not proof that the unmodified
build config resolves the same way elsewhere. No APK has been delivered.
`build/` stays untracked, and the sandbox APK is not downloadable unless a
private artifact mechanism is approved.

## Next milestone

1. Finish the CI-pinned full suite and the Android debug build.
2. Push these commits to the fork once (report a 403 instead of retrying).
3. Pairing/status UI, Android Keystore-backed key vault, WorkManager periodic
   sync, conflict inbox.
4. Appliers for the rest of the scope matrix: todos, categories, notes and
   focus sessions.
5. Android focus gate implementation behind the documented channel.

## Blockers and assumptions

- Remote write access: the prompt reports a previous 403 on push. The branch on
  GitHub is at `4e85548` from the earlier successful push; new commits are
  local until one push attempt is made.
- The sync module is a tested foundation, not yet wired into the app's
  providers or Settings UI.
- Secure key storage is an interface plus an in-memory test vault; the Android
  Keystore implementation is not written.
- Background sync (WorkManager) and the pairing screens are not implemented.
- Sandbox CI difference: the project's CI uses Flutter 3.41.9 / Dart 3.11.5,
  now installed locally. Earlier checks also ran on Flutter 3.50.3.
- Android release signing and device-level blocking behavior cannot be
  verified here.
- Network sources stay opt-in and off by default; the fork keeps Streak's
  no-internet permission.
- The integration ledger travels in Streak backups, but sync state and pairing
  material do not, and a data-folder move (`DataLocation`) was not extended to
  the new Hive boxes.
