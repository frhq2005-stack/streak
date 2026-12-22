# External connectors

Connectors turn an outside activity into `ExternalEvent`s. The integration
ledger then maps them to habits, and two-device sync can carry the same events
without counting them twice.

## Principles

- Only official APIs or user-authorized exports. No scraping, no decompiling,
  no permission bypass.
- Per-source opt-in, with manual refresh always available, and pause/revoke.
- Credentials stay on the device that owns them. They are never part of a
  synchronized operation, a backup or a log.
- Cache and respect rate limits. A failed refresh is a status, not a crash.
- Stable external ids make repeated imports idempotent.

## Connector interface

`ExternalConnector` (`lib/features/integrations/services/external_connector.dart`)
exposes:

- `source` and `displayName`;
- `supportsAutomaticRefresh`;
- `parse(bytes)` for a file the person picked;
- `refresh(request)` for an official API.

`ConnectorRequest` carries a username, in-memory credentials, optional params
(such as a Chess.com year/month), and ETags. It has no serialization method on
purpose.

## GymMane

- Official interface: the workout CSV export, or a ZIP containing it. GymMane
  is offline-first and documents no direct sync API, so none is claimed.
- `GymManeConnector.parse` delegates to the existing importer: warmups are
  excluded, volume falls back to reps x weight, cardio seconds become minutes,
  rows group by day, and malformed rows are reported.
- Automatic refresh is unsupported and returns a clear `UnsupportedError`.
- No credentials are needed.

## Chess.com

- Official interface: the Published-Data API,
  `https://api.chess.com/pub/player/{username}/games/{yyyy}/{mm}`.
- Public data only. The username is not a secret, but it is not synced either.
- `ChessComConnector` parses the monthly archive JSON, dedupes games by URL,
  and keeps a stable game id from the game URL (fallback: uuid, then end time
  and players).
- ETag caching: a `304` or the same ETag returns the cached result.
- Rate limits: requests are serial. A `429` is reported as `rate_limited`, and
  a `5xx` as `http_error` with the code. The connector never retries in a tight
  loop.
- From some networks the API answers with a Cloudflare challenge instead of
  JSON; that is reported as `not_json` and the manual JSON import still works.
- No Chess.com password or cookie is used or stored.

## Refresh policy

`ConnectorRefreshService` applies:

- disabled -> `skippedDisabled`;
- no connectivity -> `skippedOffline`;
- enabled but within the minimum interval -> `skippedThrottled`;
- manual refresh -> bypasses the interval, still requires connectivity;
- success -> `refreshed` or `cached`, updates the ETag map and last error;
- failure -> `failed` with a code, never an exception in the UI.

State contains only `enabled`, `lastRefreshAt`, ETags, `lastErrorCode` and a
count. It contains no credentials.

## Background refresh

Android background execution is best effort. The plan is WorkManager periodic
work (minimum 15 minutes) with a network constraint for HTTP connectors and no
constraint for the folder transport, plus opportunistic refresh on app start
and resume. WorkManager is not wired in this slice; the policy service is ready
for it.

## From event to habit

1. The connector produces an `ExternalEvent` with an idempotency key.
2. `ExternalEventSync` publishes it as a sync operation if this device owns it.
3. Each device stores it once in the integration ledger.
4. The existing reconcile step applies the person's link rule: complete the
   day, add an amount, or keep history only.
5. If the person edited the day, the applied-day snapshot makes reconcile back
   off instead of overwriting the correction.

## Adding another source

Implement `ExternalConnector`, register it in the refresh service, add a fixture
test for stable ids and malformed input, and document its official interface
here. A connector must never be added for an app without an official API or a
user-authorized export.
