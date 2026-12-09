# API

The web app is a client of this API, served from the same binary. All request
and response bodies are JSON, except the CSV export. Routes are registered in
`internal/handler/router.go`.

"Bearer" routes require `Authorization: Bearer <access_token>`. Access tokens
are short-lived (`ACCESS_TOKEN_TTL`, default 15m); use `/auth/refresh` with
the refresh token to get a new pair. Every refresh rotates the token: the one
presented stops working.

Errors are `{"error": "<message>"}`. A workout, template, set or custom
exercise that isn't yours answers 404, the same as one that doesn't exist.

## Accounts

| Method | Path | Auth | Description |
|---|---|---|---|
| POST | `/auth/register` | – | Create an account |
| POST | `/auth/login` | – | Get an access + refresh token pair |
| POST | `/auth/refresh` | – | Rotate a refresh token for a new pair |
| POST | `/auth/logout` | – | Revoke one refresh token |
| POST | `/auth/logout-all` | Bearer | Revoke every refresh token for the user ("log out everywhere") |
| POST | `/auth/delete-account` | Bearer | Delete the account and everything it owns: `{"password"}`, 403 if wrong |

## Exercises

| Method | Path | Auth | Description |
|---|---|---|---|
| GET | `/exercise-options` | – | The fixed category lists (patterns, muscles, mechanics, equipment, tracking types) |
| GET | `/exercises` | Bearer | Library defaults + your own custom exercises (archived hidden) |
| POST | `/exercises` | Bearer | Create a custom exercise (all category fields required; 409 if you already have that name) |
| GET | `/exercises/similar?name=` | Bearer | Defaults whose names closely match, for a "did you mean…" warning |
| GET | `/exercises/last` | Bearer | "Last time" for every exercise you've logged: the sets from the most recent workout with it |
| GET | `/exercises/{id}/history` | Bearer | Your last 10 workouts with this exercise, newest first, each with its sets of it |
| PUT | `/exercises/{id}` | Bearer | Edit your custom exercise (403 for defaults) |
| DELETE | `/exercises/{id}` | Bearer | Delete your custom exercise; archived instead if it has logged sets (`{"result":"deleted"\|"archived"}`) |
| POST | `/exercises/{id}/duplicate` | Bearer | Copy a default (or your own) into a new custom exercise; optional `{"name"}` |

## Workouts

| Method | Path | Auth | Description |
|---|---|---|---|
| GET | `/workouts` | Bearer | List your workouts, newest first, each with `set_count` and `exercises` (names, in order) |
| POST | `/workouts` | Bearer | Start a workout (`{"name"?, "notes"?, "performed_at"?}`; date defaults to now) |
| GET | `/workouts/export?from=&to=&tz=` | Bearer | Your history as CSV, one row per set; `from`/`to` are inclusive days (`YYYY-MM-DD`) in the IANA zone `tz` |
| GET | `/workouts/{id}` | Bearer | A workout with its exercise list (`exercises`, in order, with any plan targets) and its sets |
| PUT | `/workouts/{id}` | Bearer | Update name, notes, date |
| DELETE | `/workouts/{id}` | Bearer | Delete a workout and its sets |
| POST | `/workouts/{id}/finish` | Bearer | Record when the workout ended (once) and return it |
| GET | `/workouts/{id}/previous` | Bearer | "Last time" for this workout: per exercise, the sets from the most recent earlier workout with it |
| POST | `/workouts/{id}/save-as-template` | Bearer | Save the workout as a new template; optional `{"name"}` (defaults to the workout's) |
| POST | `/workouts/{id}/exercises` | Bearer | Add an exercise to the workout's list before logging it (`{"exercise_id"}`, optional plan targets) |
| PUT | `/workouts/{id}/exercises` | Bearer | Reorder: `{"exercise_ids": [...]}` listing each of the workout's exercises once |
| DELETE | `/workouts/{id}/exercises/{exerciseID}` | Bearer | Remove an exercise from the workout together with its sets (`{"sets_deleted": n}`) |
| POST | `/workouts/{id}/sets` | Bearer | Log a set: `{"exercise_id"}` plus the measurements its `tracking_type` takes: `reps`, `weight_kg`, `duration_seconds`, `distance_m` |
| PUT | `/workouts/{id}/sets/{setID}` | Bearer | Overwrite a set; same body and rules as logging one |
| DELETE | `/workouts/{id}/sets/{setID}` | Bearer | Delete a set |

## Templates

| Method | Path | Auth | Description |
|---|---|---|---|
| GET | `/templates` | Bearer | Your templates, the one done longest ago first |
| POST | `/templates` | Bearer | Create one: `{"name", "notes"?, "exercises": [...]}`, each exercise `{"exercise_id", "target_sets"}` plus optional `target_reps_min`/`target_reps_max`, `target_duration_seconds`, `target_distance_m`, `notes` |
| GET | `/templates/{id}` | Bearer | A template with its ordered exercise list |
| PUT | `/templates/{id}` | Bearer | Replace it as a whole (same body as creating one) |
| DELETE | `/templates/{id}` | Bearer | Delete it; workouts started from it keep their exercises |
| POST | `/templates/{id}/start` | Bearer | Start a workout from it (the plan is copied in) and return the workout |

## Bodyweight

| Method | Path | Auth | Description |
|---|---|---|---|
| GET | `/bodyweight?limit=` | Bearer | Your latest weigh-ins, newest day first (default 30) |
| PUT | `/bodyweight/{day}` | Bearer | Log or replace a day's weight: `{"weight_kg"}`; `day` is `YYYY-MM-DD` in your own time zone |
| DELETE | `/bodyweight/{day}` | Bearer | Delete a day's weigh-in |

## Other

| Method | Path | Auth | Description |
|---|---|---|---|
| GET | `/` (and static files) | – | The web app (built from `web/`) |
| GET | `/healthz` | – | Liveness check |
