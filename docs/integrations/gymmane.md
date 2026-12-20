# GymMane import

Streak can read a GymMane workout export and count it towards a habit. It is
offline: the file is read on the device and nothing is sent anywhere.

## Where to get the file

In GymMane: **Settings > Data > Export workouts (CSV)**. A ZIP is also accepted
when it contains that workout CSV (for example a GymMane backup ZIP).

## Supported columns

GymMane writes:

```
date,exercise,muscle,set,reps,weight_kg,volume_kg,est_1rm_kg,distance_km,duration_s,set_type,rpe,rir,note
```

Only `date` is required, plus `exercise` or `reps`. The importer also reads
`weight_kg`, `volume_kg`, `duration_s` and `set_type` when present.

## What one workout becomes

- Rows are grouped by the date in the file. One day is one event.
- Warmup sets (`set_type=warmup`) are left out.
- Volume uses `volume_kg` when it is there, otherwise reps x weight.
- Cardio seconds become minutes.
- The event id is the day, so importing the same export twice adds nothing.

## How it counts towards a habit

Open **Settings > Data > Integrations**, link GymMane to a habit, and choose:

- **Complete the day**: the habit is completed on a workout day.
- **Add an amount**: sets, weight lifted or minutes are added to the habit's
  count for that day.
- **Keep history only**: the workout is listed but no habit changes.

## Safety rules

- A day you already logged before the first import is never overwritten.
- If you later edit or clear a day Streak filled from GymMane, later events for
  that day back off instead of overwriting your correction.
- Re-importing an old export never creates a duplicate completion.
- A malformed row is reported and skipped; the rest of the file still imports.
- A day with a paused habit (vacation or rest day) is skipped.

## Limits

- The CSV has no session id, so several workouts on the same day become one
  event.
- If you change an export after importing it (add sets, correct a weight),
  import it under a new day or clear the integration history first; the same
  day is treated as already known.
- Only CSV (or a ZIP containing a CSV) is supported. The GymMane JSON backup is
  not read.
- No network, account, location or health permission is involved.
