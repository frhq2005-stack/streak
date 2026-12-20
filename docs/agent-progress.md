# Agent progress

Updated by the implementation agent. Read this first to resume.

## Current state

- Base: `InlitX/streak` main at `77ce29413bf8b9d0d65eb83ffd08acb8d642fa01`
  (version 2.13.0+24), GPL-3.0 with the Section 7 attribution term.
- Target: `frhq2005-stack/streak` (the person's fork, created on request).
- Branch: `vibe/integrations-gymmane`, pushed to the fork.
- Draft PR: https://github.com/frhq2005-stack/streak/pull/1
- Local clone: `/workspace/github__frhq2005-stack__streak` for delivery;
  the implementation clone is `/tmp/opencode/research/streak`.
- Sandbox toolchain: Flutter 3.50.3 (the project's CI pins 3.41.9), Dart
  3.14.3, JDK 21, Android SDK 36/37 present. The host is arm64, so the SDK was
  run with the arm64 Dart SDK and arm64 Flutter engine artifacts.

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

## Verification

| Command | Result |
|---|---|
| Pure Dart logic tests (scratch package using the same source files) | 10/10 passed |
| `flutter test --no-pub test/integration_event_test.dart test/integration_gymmane_import_test.dart test/integration_reconcile_test.dart` | 18/18 passed |
| `flutter test --no-pub test/integrations_page_test.dart` | 1/1 passed |
| `flutter test --no-pub` (whole suite) | 700 passed, 2 skipped, 0 failed |
| Focused rerun after the last changes (integrations + settings page) | 24/24 passed |
| `dart analyze` on the changed files | no errors or warnings; only the project-wide Flutter 3.50 material deprecation infos |
| Android debug build | attempted twice; blocked by the sandbox toolchain, see below |

### Android build attempts

Both attempts ran in the delivery clone with `ANDROID_HOME=/root/android-sdk`,
the SDK's `aapt2` routed through the qemu wrapper, and `zipalign` wrapped for
arm64.

1. `flutter build apk --debug` failed after 29m57s:
   `Your project's Gradle version (8.12.0) is lower than Flutter's minimum
   supported version of 9.3.1.`
   The project pins Gradle 8.12 for its CI's Flutter 3.41.9.
2. `flutter build apk --debug --android-skip-build-dependency-validation`
   failed after 6m26s at `android/build.gradle.kts:33` with
   `'com.android.build.api.dsl.ApplicationDefaultConfig
   com.android.build.api.dsl.ApplicationExtension.getDefaultConfig()'`,
   the AGP DSL mismatch that the bypass exposes.

No native Android code was changed by this branch, so this is an environment
limit, not a regression. A build with the project's pinned Flutter 3.41.9 is
still the open verification step.

## Next milestone

1. Confirm the Flutter test run.
2. Add a widget test for `IntegrationsPage` (import button + link sheet).
3. Android focus gate: usage access + overlay + allowlist + PIN exit +
   distraction log, behind a documented channel; keep it best-effort.
4. Chess.com and GitHub manual imports, then optional network fetches with
   cache and rate limits.
5. Accessibility and supportive consequences.

## Blockers and assumptions

- No delivery blocker: the fork exists and the draft PR is open. The only
  unverified area is a real Android debug build and device-level blocking.
- Sandbox CI difference: local Flutter 3.50.3 needed a one-line cupertino
  import in `app_navigator.dart`; the project's CI uses 3.41.9.
- The Android debug build could not be verified in this sandbox: its Flutter
  3.50.3 expects Gradle 9.3.1 and a newer AGP DSL, while the project pins
  Gradle 8.12 for Flutter 3.41.9. Release signing and device-level blocking
  behavior also cannot be verified here.
- Network sources stay opt-in and off by default; the fork keeps Streak's
  no-internet permission unless a later slice explicitly adds it.
- The integration ledger travels in Streak backups, but a data-folder move
  (`DataLocation`) was not extended to the new Hive box.
