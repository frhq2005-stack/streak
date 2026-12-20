# Integrations: requirements matrix and roadmap

This is the Phase 0/1 record for the fork's integration work. It treats the
named products as requirements only. No proprietary code was read or copied.

## Public references

| Source | What was used | Link |
|---|---|---|
| Habits First | Official product page: habits, blocking, unlock bank, strict locks, integrations, pricing | https://habitsfirst.com |
| AppBlock | Official Android help: permissions, blocking modes, schedules, Strict Mode, limits | https://appblock.app/help/android/ |
| Android | `UsageStatsManager`, `DevicePolicyManager`, accessibility and overlay documentation | https://developer.android.com/reference/android/app/usage/UsageStatsManager |
| Chess.com | Official Published-Data API documentation | https://www.chess.com/news/view/published-data-api |
| GitHub | Official REST events documentation | https://docs.github.com/en/rest/activity/events |
| GymMane | Public README, CSV export columns and ZIP backup format in `InlitX/GymMane` (GPL-3.0) | https://github.com/InlitX/GymMane |
| Streak | `InlitX/streak` at `77ce29413bf8b9d0d65eb83ffd08acb8d642fa01` (GPL-3.0 + Section 7 attribution) | https://github.com/InlitX/streak |

## Habits First feature matrix

| Area | Publicly described behavior | Requirement for this fork | Source |
|---|---|---|---|
| Habit scheduling and streaks | Daily and weekly goals (Pro), heatmaps (Pro), shared habits | Flexible schedules, visible streaks, no punitive resets | habitsfirst.com |
| Focus sessions | Built-in manual timer; focus time can unlock apps | Habit-linked focus sessions that reuse Streak's existing timer | habitsfirst.com |
| Distraction blocking | Blocks chosen apps; they unlock when habits are done | User-consented, visible, reversible Android blocking | habitsfirst.com |
| Reminders and widgets | Home screen and lock screen widgets; sync across devices | Snoozeable reminders, widgets kept local | habitsfirst.com |
| Progress statistics | Habit goals, heatmaps, screen-time insights on desktop | Progress from imported events, no vanity counts | habitsfirst.com |
| Lock and unlock flow | Finishing banks an unlock; spend now or spread it; strict locks by password, friend or timer | Habit-gated unlock with a PIN-protected emergency exit | habitsfirst.com |
| Accessibility and customization | Not described on the public page | Follow platform accessibility, reduced motion, high contrast, large text | habitsfirst.com |
| Integrations | Anki, KOReader, Duolingo, Chess.com, GitHub, Audiobookshelf, Shortcuts, NFC, Places, webhooks | Start with offline GymMane, then manual Chess.com/GitHub | habitsfirst.com |
| Platforms | iPhone, Android, macOS; Windows/Linux in 2027 | Android first; desktop keeps compiling | habitsfirst.com |
| Pricing | Core free; one-time upgrade for widgets/API; desktop one-time | No subscription or ads added by this fork | habitsfirst.com |

Not claimed: any medical or therapeutic benefit, any hidden or unbypassable
monitoring, and any exact parity with Habits First.

## AppBlock capability matrix

| Area | Publicly described behavior | What Streak can use | Constraint |
|---|---|---|---|
| Usage access | Detect the foreground app | `UsageStatsManager` + `PACKAGE_USAGE_STATS` special access | User must grant it in system Settings; poll, no callback |
| Overlay | Show the block screen over other apps | `SYSTEM_ALERT_WINDOW`, `TYPE_APPLICATION_OVERLAY` (API 26+) | Background activity starts are restricted; overlay is best effort |
| Accessibility | Website/content blocking and Strict Mode | An accessibility service that observes window changes | User must enable it; sideload restrictions on Android 13+; store policy limits |
| Blocking modes | Blocklist, allowlist, app/website/keyword, notifications | App blocking first; allowlist essentials | Websites and per-app internals need accessibility, out of the first slice |
| Schedules | Time, usage limit, location, launch count, Wi-Fi, combinations | Time windows and exceptions for the focus gate | Location and Wi-Fi are out of scope for this fork |
| Strict mode | PIN, charger, timer, cooldown, schedules, approval; blocks uninstall/settings/recents | PIN-protected emergency unlock; visible timer; no uninstall tricks | Device-owner powers are not assumed |
| Limits | Usage limits, launch counts, per-app stats | Usage stats stay local | No analytics or upload |
| Permissions | Usage access, overlay, accessibility, location, battery, autostart | Usage access, overlay, optional accessibility | Explain each one before asking; never silently enable |
| Privacy | Insights stored locally | All integration data stays in app storage | No network by default |

## Android capability matrix

Streak targets `minSdk 28`, `targetSdk 36`, and does not request `INTERNET`.

| Mechanism | API | Permission/consent | What it can do | What it cannot do |
|---|---|---|---|---|
| Usage stats | 21+ | `PACKAGE_USAGE_STATS` via `Settings.ACTION_USAGE_ACCESS_SETTINGS` | Read foreground events and per-app time | Get a real-time callback; read without user grant |
| Accessibility service | 16+ | `BIND_ACCESSIBILITY_SERVICE`, user enable | Observe window state; perform global actions | Be enabled silently; be used for deceptive monitoring |
| Overlay | 26+ for `TYPE_APPLICATION_OVERLAY` | `SYSTEM_ALERT_WINDOW` special access | Draw the block screen above apps | Guarantee it wins every OEM battle |
| Device policy | 24+ for `setPackagesSuspended` | Device owner or profile owner | Suspend packages | Be granted by a normal runtime dialog |
| Lock task | 21+ | Device owner / allowlist | Pin the focus screen | Replace the home launcher without ownership |
| Foreground service | 34+ typed | `FOREGROUND_SERVICE_SPECIAL_USE` | Keep the focus timer visible | Run invisibly |

Decision: implement the first Android gate with usage access + overlay, and
keep accessibility optional for later. Always show a persistent notification,
an allowlist for essentials, and a PIN-protected emergency unlock. On
unsupported platforms, keep the timer and log distractions without blocking.

## Data-source matrix

| Source | Data | Format | Network | Stable id | Privacy note |
|---|---|---|---|---|---|
| GymMane | Workouts, sets, volume, duration | CSV export (`date,exercise,...,volume_kg,duration_s,set_type`) or ZIP containing a CSV | None | Source day (`csv:<day>`) | Exercise names stay on device |
| Chess.com | Finished games | JSON from the PubAPI monthly archives | Optional HTTPS | Game URL / uuid from the archive | Username is public; cache responses |
| GitHub | Public events | JSON from the REST events API | Optional HTTPS | Event id | API only exposes 300 events / 30 days; never call that complete history |
| Manual | Anything the person enters | JSON/CSV | None | Content hash + day | Full control |

Observed while checking from this sandbox: Chess.com's PubAPI answered with a
Cloudflare challenge instead of JSON, so a fetch must detect non-JSON and fall
back to a manual file import rather than pretending it worked. GitHub's events
endpoint answered normally and returned the expected event objects.

## Storage and idempotency

- New, separate Hive box `integrations`; the habit box is untouched.
- `ExternalEvent.idempotencyKey = <source>:<stable external id>`.
- Each event is stored once and has a status: `pending`, `applied`, `skipped`.
- `AppliedDay` remembers the exact completion snapshot Streak wrote for a
  habit/day/source. Before writing again, the current completion must match it.
  If the person edited or cleared the day, the import backs off instead of
  overwriting.
- A day the person logged before the first import is never overwritten.
- Re-importing the same export adds nothing.

## Roadmap

| Phase | Work | Depends on | Acceptance | Risk |
|---|---|---|---|---|
| 1 | Integration models, store, reconciliation | None | Unit tests for dedupe, user corrections, amount accumulation | Hive schema drift |
| 2 | GymMane CSV/ZIP import | Phase 1 | Malformed rows reported; warmups excluded; stable ids | Export format changes |
| 3 | Habit-linked focus gate | Phase 1 | Usage access + overlay; allowlist; PIN exit; distraction log; best-effort copy | OEM background limits, store policy |
| 4 | Chess.com and GitHub manual imports | Phase 1 | Cached, rate-limited, opt-in; clear "partial history" copy | Privacy and API limits |
| 5 | Supportive consequences and accessibility | Phase 3 | Optional pauses, second chances, reduced motion, high contrast, screen-reader labels | Punitive design creep |
| 6 | Performance and release hardening | All | Profile-first optimizations, lazy lists, tests, docs | Scope |

First vertical slice: phases 1 and 2 (this branch). It is useful on its own,
has no new permissions, and gives the later focus gate a tested ledger.
