# Two-device sync: design and scope

Status: design complete; foundation implemented in `lib/features/sync/`.
Everything here is opt-in. With sync off, Streak keeps working exactly as it
does today and the Android build keeps its no-`INTERNET` permission.

## 1. Goals and non-goals

Goals:

- Two paired devices converge on habit data, completions, corrections, todos,
  notes, categories, focus sessions, focus-gate rules and imported external
  events.
- A tick on A appears on B exactly once. An untick or an amount correction also
  travels.
- Blocking an app or unblocking it on either device updates the shared rule.
- Changes made offline sync when the devices meet again.
- Replayed or duplicated messages change nothing.
- Independent edits merge without loss; same-record conflicts are
  deterministic and kept for review.

Non-goals:

- No account, cloud service or third-party backend.
- No secret sync: app-lock PINs, recovery codes, pairing private keys, API
  tokens, passwords and device-local security settings never leave a device.
- No "sync everything" switch. The scope matrix below is the allowlist.
- No claimed real-time delivery: background execution is best effort.

## 2. Data-sync scope matrix

Legend: **Yes** = synchronized; **Field** = only named fields; **No** = local.

| Entity | Scope | Fields / rules | Reason |
|---|---|---|---|
| Habit | Field | name, icon, category, description, color, order, targets, interval, schedule, reminders, kind, goals, units, focus settings, tracking, substeps, vacations, rest days, miss reasons, past goals, archived state, createdAt | Core habit data |
| Habit media | No | coverPath, bookCoverPath, soundUri, photos | Device-local file paths and files; blob sync is a later phase |
| Habit completion | Yes | one record per `habitId|day`: count, marks, steps, spent, hour/minute | Tick, untick, amount, correction |
| Habit note | Field | text, type, date, minutes, createdAt; photo paths are No | Notes are user data; files are local |
| Category | Yes | id, name, color, icon, order | Habit grouping |
| Todo | Field | text, done, date, minutes, estimate, priority, tags, project, steps, paper, pinned, repeat, doneAt, focusOnly, remindBefore; photo paths are No | Task data |
| Todo tag | Yes | id, name and its own fields | Todo grouping |
| Focus session | Yes | id, habitId, targetMinutes, seconds, completed, startedAt, counted, label, span, pauses | Progress history |
| Focus-gate rule | Yes | per-package blocked state, allowlist, schedules, revision, tombstone | Additions and removals must both travel |
| Integration link | Yes | source, habitId, rule, metric | Which external source feeds which habit |
| External event | Yes | source, external id, occurredAt, offset, kind, metrics | Immutable; idempotency key prevents duplicates |
| Applied-day ledger | No | per-device reconciliation snapshot | Derived locally; each device reconciles from events |
| Settings | No | theme, language, widgets, backup folder, sync folder | Device-local preferences |
| App lock | No | appLock, appLockMode, PIN hash, salt, recovery hash, strikes | Security secrets |
| Pairing data | No | private keys, pairing secret, peer tokens | Credentials |
| Connector credentials | No | API tokens, cookies, passwords | Credentials |
| Room / profile / store metadata | No | purchases, profile photo, deviceId | Not habit data; device local |
| Backup/sync bookkeeping | No | folderSeenAt, cursors, outbox ack, deviceId | Local machinery |

The allowlist lives in `SyncEntity` and the deny list is asserted by a test:
serializing a settings map through the sync scope must drop every secret key.

## 3. Operation model

```
SyncOperation
  id            UUID v4, never reused
  pairingId     which pairing may read it
  deviceId      origin device (random, not a hardware id)
  seq           monotonic per device, for ordering and replay checks
  entity        habit | habitDay | note | category | todo | todoTag |
                focusSession | focusGateItem | integrationLink | externalEvent
  entityId      stable record id (habit-day uses "habitId|day")
  kind          put | delete
  baseRevision  revision the author saw
  revision      revision the author produced (base + 1, Lamport)
  base          map or null (the record as the author saw it)
  payload       map or null (the new record; null for a tombstone)
  origin        local | remote | external:<source>
  createdAt     UTC wall clock, used only as a tie-breaker
```

Every operation is immutable and stored in the outbox until the transport
accepts it. The receiver keeps an `opId` seen set, so a replayed message is a
no-op even if its revision is old.

Per-record state:

```
SyncRecordState
  entity, entityId
  revision      current Lamport revision
  lastOpId      operation that produced it
  tombstone     bool
  snapshotHash  SHA-256 of the current payload
  updatedAt
```

A local change increments `revision`, sets `baseRevision` to the old value and
records `base` plus `payload`. The revision is also bumped after applying a
remote operation (`max(local, incoming) + 1`), so the local clock never goes
backwards.

## 4. Merge rules

Given an incoming operation and the local record state:

1. **Already seen?** `opId` in the seen set or equal to `lastOpId` → ignore.
2. **First sight, newer base?** `baseRevision == local.revision` → apply.
3. **Converged?** `payload` hash equals the local snapshot → mark seen, no
   write.
4. **Older base, different payload** → same-record conflict:
   - If both sides changed different fields (three-way merge using `base`,
     `payload` and local), take each side's changed fields.
   - If both changed the same field, the deterministic winner is the operation
     with the larger `(revision, createdAt, deviceId, id)` tuple.
   - The losing operation is written to the conflict inbox for the person to
     inspect. It is not silently dropped.
5. **Tombstone vs update:** a delete wins over a concurrent update unless the
   update's `baseRevision` is at least the delete's revision (the author had
   already seen the delete). A resurrecting update is therefore explicit.
6. **Delete vs delete:** converge on the tombstone.
7. **Independent records** never interact; each has its own revision.

For habit days the payload is the whole `Completion`. If A ticks and B adds an
amount from the same base, the three-way merge keeps the larger count and the
union of steps/marks; if both set `count` differently, the tuple above picks
one and the other goes to the conflict inbox. Sequential tick → untick is not a
conflict: each operation's base is the previous revision, so the untick wins as
the newer state.

Extra guard for habit days: if the local day has never been synchronized and
the first remote operation for it has a different payload, the local day is
kept and the remote operation goes to the conflict inbox. Manual corrections
are therefore never overwritten by an import that arrives later. The local
clock is bumped past the remote revision so later remote attempts also
conflict instead of silently replacing it.

Deterministic, test-covered cases:

- tick on A appears once on B;
- untick propagates;
- amount corrections propagate;
- two independent habits merge;
- concurrent same-day edits pick the documented winner and record a conflict;
- a delete tombstone beats a concurrent update;
- replaying every message twice changes nothing.

## 5. Pairing and key management

1. Device A chooses **Pair a device**. It creates a device identity key pair
   (X25519 for key agreement) and stores the
   private keys in the platform key store.
2. A shows a QR code / copyable code containing: protocol version, pairing id
   (128 random bits), A's device id, A's public keys and a short device name.
   No private key and no pairing secret is in the code.
3. B scans or pastes it, creates its own identity keys, computes the X25519
   shared secret, then derives with HKDF-SHA256:
   - `pairingKey = HKDF(shared, salt=pairingId, info="streak-sync-v1")`
   - directional AEAD keys for A→B and B→A
   - a 6-digit confirmation code shown on both screens (SAS).
   B echoes A's pairing id in its reply; a device never starts a second id for
   the same pairing.
4. The person compares the code on both devices and confirms. Only then is the
   pairing stored. This catches a swapped QR/relay.
5. Each envelope is encrypted and authenticated with AES-256-GCM using
   directional keys derived from the pairing secret; AAD binds the protocol
   version, pairing id, sender device id, sequence and operation id. Ed25519
   sender signatures are a later hardening step, not a replacement for the
   AEAD.
6. Revoke on either device: mark revoked, delete the pairing key material, and
   stop accepting that pairing id. A best-effort revocation notice tells the
   peer; even if it is lost, no new messages are accepted.
7. Lost device: revoke from the other device; the pairing id is dead. Pair
   again with new keys.

Private keys are wrapped by an Android Keystore AES-GCM key whose material
never leaves the TEE/StrongBox. The wrapped blobs live in app-private storage.
The Keystore key is not backed up. If the device is lost or the key is
invalidated, pairing must be redone, never recovered from a backup.

## 6. Transport and permissions

`SyncTransport` is an interface:

```
send(SyncEnvelope) -> Future<void>
receive() -> Future<List<SyncEnvelope>>
ack(SyncEnvelope)
```

Two implementations ship in this slice:

- `LoopbackTransport`: in-memory paired endpoints for tests. No I/O.
- `FolderMailboxTransport`: a user-chosen folder, the same kind of folder
  Streak already uses for automatic backups. It writes encrypted envelopes to
  `streak_sync/<pairingId>/<deviceId>/<seq>-<opId>.json` and reads the peer's
  directory. The folder can be carried by Syncthing, a USB cable or any file
  sync the person already controls. There is no hardcoded server.

A future HTTP transport would be a separate, explicit opt-in: user-supplied
endpoint, TLS required, `INTERNET` permission added only then, and the same
end-to-end encrypted envelopes. No sandbox service is exposed publicly.

Permissions:

- Folder transport: storage access the person already grants for backups. No
  network permission.
- Optional future HTTP: `INTERNET` only after an explicit switch and an
  explanation.
- No contacts, location, notification-listener, SMS or phone permissions.

## 7. Offline behavior

- Every local edit is written to the outbox in the same Hive transaction as
  the local data change (or immediately after, with a recovery marker).
- Sending is best effort. If the folder/peer is unavailable, operations stay
  queued in order.
- On reconnect or app resume, `SyncEngine.pump()` drains the outbox, then reads
  and merges incoming envelopes.
- Incoming operations are applied and acknowledged; the ack is persisted so a
  crash cannot apply an operation twice.
- Background sync is planned with WorkManager (minimum 15-minute periodic
  work, constraints, exponential backoff). The OS may defer it; manual sync and
  foreground sync always remain.
- Empty or unavailable transports are a normal state, not an error.

## 8. Deletion and tombstones

- Every deletable record gets a `delete` operation with `kind=delete` and a
  tombstone state.
- Tombstones are kept (not pruned) while they are newer than the pairing's
  oldest cursor. The compact design keeps a bounded set and a `deletedAt`.
- Deleting a habit cascades locally: its notes and focus sessions are
  tombstoned too. A peer applies the cascade when it sees the habit tombstone.
- A re-created record must use a new id; ids are never reused.
- External events are immutable and are not deleted by normal user action; a
  prune operation can drop events older than a documented retention.

## 9. Security and privacy boundaries

- End-to-end encryption with vetted primitives: X25519, HKDF-SHA256 and
  AES-256-GCM from `package:cryptography` (Apache-2.0).
- The transport sees only random pairing/device ids, sequence numbers, sizes
  and timing. Payloads, habit names, package names and notes are ciphertext.
- No secrets in operations, logs, crash reports or backups. `toString` of
  operations and envelopes is redacted.
- Credentials for external connectors stay in the originating device's secure
  store. A connector event is synced, its token is not.
- Pairing revocation deletes keys. Unpairing is available without a PIN, but
  it stops sync; a strict mode could require the app-lock PIN later.
- Threat model: protects against a curious storage provider or a stolen sync
  folder. It does not protect a compromised unlocked device or a malicious
  paired peer (the person chose to pair it).
- No analytics, no server, no telemetry.

## 10. External-event pipeline

The existing integration module is reused:

```
connector fetch/import
  -> ExternalEvent (stable id, idempotency key)
  -> externalEvent sync operation (immutable, set-union merge)
  -> per-device reconcile (existing IntegrationLedger + AppliedDay)
  -> habit completion (only when the person has not corrected the day)
```

Feedback-loop prevention:

- An external event op carries `origin=external:<source>`; applying it only
  updates the event ledger, never emits a new external event op.
- Habit completions produced by reconciliation are captured like any local
  change, but the applied-day snapshot means a second device applying the same
  event sees an already matching completion and produces no new operation.
- The sync capture compares against the last synchronized record state, so
  applying a remote operation never creates an echo operation.
- Connector refresh uses the idempotency key, so the same game/workout arriving
  through a manual file and the automatic refresh is one event.

Connectors:

- `GymManeConnector`: official CSV export (and a ZIP containing it). GymMane is
  offline-first; there is no official sync API, so file import is the honest
  integration.
- `ChessComConnector`: official Published-Data API monthly archive JSON
  (`https://api.chess.com/pub/player/{user}/games/{yyyy}/{mm}`). Public data
  only. Serial requests, ETag/Last-Modified caching, a user agent, and backoff
  on 429. The API can answer with a Cloudflare challenge from some networks;
  that is reported as unavailable and the manual JSON import still works.
- `ExternalConnector` is the extension point for other apps with official APIs
  or user-authorized exports. No scraping, decompiling or permission bypass.

## 11. Test plan

Unit and widget tests (deterministic, no network):

- tick on A appears exactly once on B;
- untick and amount correction propagate;
- blocked-app addition and removal in both directions;
- offline operations sync after the transport is available again;
- every message replayed twice produces no duplicate or revision change;
- two independent records merge with both kept;
- same-record conflict follows the documented tuple and lands in the inbox;
- delete tombstone wins, and an explicit resurrect after seeing it works;
- revoked pairing rejects further envelopes;
- secrets and device-local settings are absent from every operation
  (deny-list test over the settings keys);
- sync state is device-local: backup/restore does not move pairing keys or the
  sync ledger, and the app stays usable with sync off until it is paired again;
- external connector contract: stable ids, malformed input as issues, repeat
  imports deduped;
- Chess.com fixtures for archive JSON, cache headers, 429 and non-JSON;
- GymMane CSV/ZIP fixtures and malformed rows;
- the same event arriving through external import and device sync is counted
  once;
- no feedback loop: after one converged round, the outbox is empty.

Manual device tests: two Android devices on the same folder, pair, go offline,
edit on both, reconnect, inspect conflicts, revoke, confirm no further sync.
Pairing SAS and folder permissions need real devices.

## 12. Rollout phases

| Phase | Contents | Gate |
|---|---|---|
| 1 (this branch) | Scope matrix, operation/merge engine, queue, store, pairing/crypto abstractions, loopback and folder transports, completion and focus-gate appliers, connector interface and GymMane/Chess.com adapters | Unit tests green; no permission change |
| 2 | Wire capture into HabitsController and the settings UI (pair, status, pause, revoke) | Manual two-device test on one Android build |
| 3 | Todo/category/note/focus-session appliers and full data matrix | Round-trip tests for every entity |
| 4 | Android Keystore native key store, WorkManager periodic sync, conflict inbox UI | Two-device soak test; backup/restore test |
| 5 | Optional HTTP transport, additional official connectors | Security review; explicit network opt-in |

No phase adds `INTERNET` until phase 5, and phase 1 ships no network code at
all.

## 13. Implementation status on this branch

| Piece | Status |
|---|---|
| Scope matrix and design | Done (`docs/integrations/sync.md`) |
| Operation log, record revisions, tombstones, conflict inbox | Done |
| Deterministic merge engine | Done, tested |
| Sync store (Hive) | Done, tested |
| Pairing crypto (X25519/HKDF/AES-GCM, SAS) | Done, tested |
| Pairing service (invite creation/joining) | Done, tested |
| Secure key vault | Interface + encrypted wrapper; in-memory test store only. Android Keystore implementation pending |
| Loopback transport | Done, tested |
| Folder-mailbox transport | Done, tested |
| Sync engine pump/capture/accept | Done, tested |
| Habit completion applier and recorder | Done, tested |
| Focus-gate rule applier (per-package add/remove) | Done, tested |
| Record appliers (habit metadata, category, note, todo, tag, focus session) | Done, tested |
| External connector interface | Done |
| GymMane connector | Done, tested |
| Chess.com connector (parse, ETag cache, 429, HTTP errors) | Done, tested |
| External event ↔ device sync dedupe | Done, tested |
| Status controller (status, manual sync, pause, revoke) | Done, tested |
| Pairing/status UI | Not started |
| WorkManager background scheduling | Not started |
| Android focus-gate service | Not started (design only) |

The sync library is intentionally not reachable from the app shell yet: wiring
it before Android Keystore-backed key storage and the pairing screens would
ship either insecure key storage or a confusing dead switch. It is exercised by
66 focused tests instead, and the rollout table above is the wiring plan.

## 14. Wiring notes for the next slice

1. In `_startup`, after `LocalStore.init`, open `SyncStore.open()` and keep the
   instance for the provider tree.
2. Create one `SyncEngine` per device, register the appliers
   (`HabitDayApplier`, `HabitRecordApplier`, `CategoryApplier`,
   `HabitNoteApplier`, `TodoApplier`, `TodoTagApplier`, `FocusSessionApplier`,
   `FocusGateApplier`, `ExternalEventSyncApplier`).
3. Build `EncryptedSyncKeyVault` over the Android Keystore wrapper, then
   `SyncPairingService` and `SyncPairingVault`.
4. The pairing screen shows the initiator invite, reads the joiner's reply,
   displays the 6-digit code on both devices and only then saves the pairing.
5. `FolderMailboxTransport` uses the folder the person picks. No network
   permission is needed. A future HTTP transport keeps the same envelopes.
6. `SyncController` is the headless API for the status page: status, manual
   sync, pause, resume, revoke.
7. WorkManager periodic work calls `SyncController.syncNow`; the OS may defer
   it, so foreground sync on resume stays.
8. Never add `INTERNET` for folder sync. It is only for an explicit HTTP
   transport, with user consent and a user-supplied endpoint.
