# Android focus gate: design

Goal: a habit-gated focus session that makes distracting apps harder to open,
while staying visible, consented, reversible and honest about its limits.

## What Android can actually do

| Approach | Permission | Reality |
|---|---|---|
| Foreground app detection | `PACKAGE_USAGE_STATS` special access | Poll `UsageStatsManager` while a session runs. No callback; events are kept a few days. |
| Block screen | `SYSTEM_ALERT_WINDOW` special access | Draw a `TYPE_APPLICATION_OVERLAY` window above the distracting app. Some OEMs still win; always best effort. |
| Faster detection | Accessibility service | The user must enable it in Settings; Android 13+ restricts it for sideloaded apps; store policy limits its use. Optional, never required. |
| Suspend a package | Device/profile owner | Only through managed provisioning or `adb dpm set-device-owner`. Not assumed for a normal install. |
| Pin the focus screen | Lock task mode | Needs device owner or allowlist provisioning. Out of scope. |

Therefore the first version uses **usage access + overlay**, with accessibility
as a later, clearly labelled option. No device owner, no hidden admin, no
attempt to defeat the system Settings app.

## Flow

1. The person picks a habit and starts a focus session (the existing timer).
2. If Android supports the gate and both special permissions are granted, the
   session offers "Block distractions".
3. The person picks apps to block and essential apps to allow. The device's
   dialer, messages, emergency, launcher, notification shade and Settings are
   always allowed: the block must never trap someone.
4. `FocusGateService` starts as a `specialUse` foreground service with a
   visible notification: "Focusing on <habit> · 18:42 left · End".
5. Every ~1 second the service reads the foreground package. A blocked package
   gets the overlay: habit name, time left, "Back to focus", "Emergency
   unlock" (PIN), and a link to the app's own settings so the block can always
   be turned off outside the app.
6. The overlay counts a distraction attempt in a local log. Attempts are shown
   in the focus summary afterwards, never uploaded.
7. When the timer ends, the service stops, the overlay disappears and the
   notification is removed.

## Safety rules

- Off by default; the person explicitly enables it for a session.
- Always visible: ongoing notification, overlay reason and remaining time.
- Always reversible: stop from the notification, the app or the overlay's
  emergency unlock.
- Emergency unlock uses a PIN set by the person, with a short cooldown and a
  recorded reason (optional). It is friction, never a punishment.
- Essential allowlist cannot be empty: Settings and the dialer are forced.
- No blocking during a scheduled exception window the person set.
- No self-harm, money, data or account consequences.
- No "uninstall protection", no blocking of Settings, no fake system dialogs.

## Channel

`MethodChannel('streak/focus_gate')` in
`lib/features/focus/services/focus_gate_service.dart`.

| Method | Returns | Purpose |
|---|---|---|
| `status` | map | supported, usage access, overlay, accessibility, gate running |
| `openUsageAccess` | null | Opens the system usage-access screen |
| `openOverlay` | null | Opens the "display over other apps" screen |
| `start` | bool | Blocked packages, allowlist, end time, session label |
| `stop` | bool | Ends the gate and removes the overlay |
| `emergencyUnlock` | bool | PIN-checked, stops the gate and logs it |
| `setPin` / `hasPin` | bool | Local PIN storage, salted hash |
| `drainDistractions` | list | Blocked package, timestamp, unlocked? |

Native storage: `SharedPreferences` for the gate state and PIN hash; the
distraction queue is capped (for example 200 entries) and drained by Dart.

## Native pieces

- `FocusGateBridge.kt`: channel, permission checks, intents to Settings.
- `FocusGateService.kt`: foreground service, 1 s poll, allowlist matching,
  overlay lifecycle, end-time alarm, notification actions.
- `BlockOverlay.kt`: overlay view, time left, back action, emergency unlock.
- Optional later: `FocusAccessibilityService.kt` for window-change events.

All code is original. The AppBlock public help describes the permission model;
no AppBlock code is used.

## Limits to show in the app

- Android and the device maker can always kill or restrict a background
  service; the gate is best effort.
- A determined person can always use system Settings to revoke access. The
  app is transparent about that instead of fighting it.
- Website blocking inside a browser needs accessibility and is out of scope.
- Notifications are not blocked in the first version.

## Implementation status

| Piece | Status |
|---|---|
| Usage access + overlay blocking | Implemented (best effort) |
| Foreground service + ongoing notification | Implemented |
| Essential allowlist (Settings, system UI, dialer, emergency, launcher, keyboard) | Implemented |
| User blocklist and allowlist | Implemented |
| Emergency PIN (salted SHA-256, native, never synced) | Implemented |
| Block-screen overlay with back/emergency actions | Implemented |
| Distraction counter | Implemented (count only, no per-app log yet) |
| Habit selection and "already done today" guard | Implemented |
| Automatic stop when the habit is completed | Implemented (best effort: stops when Streak is running and the linked habit is completed) |
| Accessibility-based faster detection | Not implemented (optional) |
| Scheduled exception windows | Not implemented |
| Per-app distraction log | Not implemented |
| Real-device verification | Pending |

The gate is deliberately dismissible. It must never trap the person, and
Android Settings always stays reachable.

## Test plan

- Dart unit tests: allowlist matching, session expiry, day cutoff, PIN hash
  verification, distraction log parsing.
- Android JVM tests: allowlist package resolution, state serialization,
  emergency unlock.
- Widget test: permission explanations, gate toggle disabled without access.
- Manual: Pixel and one OEM device on Android 9, 12, 13, 14+; verify overlay,
  notification stop, PIN exit, and that Settings stays reachable.
