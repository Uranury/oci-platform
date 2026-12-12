# Overlift

A workout log for the gym, built to be used one-handed between sets. It shows
today's plan and how far through it you are, remembers what you lifted last
time, and gets out of the way.

<p>
  <img src=".github/screenshots/home.png" alt="Home: the workout in progress, the templates due next, bodyweight and history" width="300">
  <img src=".github/screenshots/workout.png" alt="A workout: the route through its exercises, a set prefilled from last time, the Log set button" width="300">
</p>

- **Fast logging.** Each set is prefilled from last time on that exercise, shown next to the template's target, and a likely typo ("1000 kg? Last time was 100") asks before it's saved.
- **Templates.** Reusable plans with set counts and rep, time or distance targets. Start one and the workout follows it; the one done longest ago comes first.
- **An exercise library** of shared defaults plus your own exercises, each tracked as weight × reps, bodyweight reps, time or distance.
- **Bodyweight**, one weigh-in a day, and **your history as CSV** for any date range.
- **Works offline.** An installable web app: the screens load without a connection, and an offline strip says when the server can't be reached.
- **No clutter.** No feed, ads, streaks or upsells. Your data is private to you, and the account can be deleted with everything in it.

It's made for its owner and a few friends and runs at [overlift.xyz](https://overlift.xyz); it isn't marketed as a public product. [`PRODUCT.md`](PRODUCT.md) says who it's for and what it's meant to be.

## Run it yourself

With Docker, from a checkout (Postgres and the app, built from source):

```bash
docker compose -f local/compose.yaml up --build
```

Open <http://localhost:8080/> and sign up. `down` stops it, `down -v` also wipes the database.

Or use the published image, `ghcr.io/uranury/oci-platform` (amd64 and arm64; `latest` is the newest release, `stable` what overlift.xyz runs), against a Postgres of your own:

```bash
docker run -p 8080:8080 \
  -e DATABASE_URL='postgres://user:password@host:5432/overlift?sslmode=disable' \
  -e JWT_SECRET="$(openssl rand -hex 32)" \
  ghcr.io/uranury/oci-platform:stable
```

Migrations run on startup; there's nothing to apply by hand. Without Docker, build it like this:

```bash
npm --prefix web ci && npm --prefix web run build   # the frontend, embedded by go build
go run ./cmd/app
```

Configuration is environment variables only (the app doesn't read `.env` files): `DATABASE_URL` and `JWT_SECRET` are required, the rest have defaults, see [`.env.example`](.env.example). Without the npm step the binary still builds and the API works, but `/` shows a "frontend not built" page. Put it behind a reverse proxy with HTTPS before anyone logs in over the internet.

## How it's built

- Go 1.26 with Gin, PostgreSQL through `pgx`, queries compiled by sqlc, schema migrations by golang-migrate embedded in the binary ([`migrations/`](migrations/README.md))
- Svelte 5 + TypeScript, built with Vite and embedded in the same binary: one process serves the app and the API
- Short-lived JWT access tokens with rotating refresh tokens stored hashed; bcrypt for passwords
- The HTTP API is listed [below](#api)

## Development

```bash
go build ./...
go vet ./...
gofmt -l .              # should print nothing
golangci-lint run ./...
go test ./...
```

The repo, service and handler tests need a real Postgres; without one they're skipped. Point them at the local dev database (each test creates and drops its own database there, cloned from a migrated template, so your dev data isn't touched):

```bash
docker compose -f local/compose.yaml up -d db
TEST_DATABASE_URL='postgres://liftlog:liftlog@localhost:5433/postgres?sslmode=disable' go test ./...
```

Frontend work: run the backend (e.g. `docker compose -f local/compose.yaml up`), then the Vite dev server, which hot-reloads and forwards API calls to `:8080` (`API_URL` overrides):

```bash
cd web
npm ci         # once, and after package-lock.json changes
npm run dev    # http://localhost:5173
npm run check  # svelte-check: types and Svelte warnings
```

Queries live in `internal/repo/queries/*.sql`; after editing one (or adding a migration) regenerate the typed Go code and commit it:

```bash
go install github.com/sqlc-dev/sqlc/cmd/sqlc@v1.31.1   # once
sqlc generate
```

CI (`.github/workflows/ci.yml`) runs all of the above on every push and PR to `master`, plus `sqlc diff` (fails if generated code is stale), `npm run check` and a frontend build, ansible-lint, a linux/arm64 release build with the frontend embedded, and the container image for amd64 + arm64. Every green push to `master` is tagged with the next version (`feat:` → minor, `fix:`/other → patch, `type!:` / `BREAKING CHANGE` → major) and the image is published as `ghcr.io/uranury/oci-platform:<tag>`; see [Operating it](#operating-it) for what happens next.

## Project layout

| Path | What's there |
|---|---|
| `cmd/app` | The entry point: config, migrations, wiring, the HTTP server |
| `internal/` | `handler` (HTTP), `service` (business rules), `repo` (data access, sqlc queries in `repo/queries`), `models`, `auth`, `seed` (the default exercises), `db` (migrations at startup), `config`, `sdnotify` (readiness for systemd), `testdb` (Postgres-backed tests) |
| `web/` | The frontend |
| `migrations/` | Schema migrations, and the rules they follow |
| `local/` | The Docker Compose dev stack |
| `ansible/`, `infra/` | Production and staging: configuration and cloud resources |

[`CLAUDE.md`](CLAUDE.md) goes package by package, with the conventions the code follows (layers, transactions, auth, the design system).

## Operating it

overlift.xyz runs on two Oracle Cloud VMs: nginx and the API as a rootless Podman container on one, PostgreSQL on the other, with nightly off-site backups. Ansible builds both from plain Ubuntu, and a staging pair is built the same way. Releases deploy themselves: staging follows `latest`, and production moves only when a release is promoted to `stable` in GitHub Actions. [`ansible/README.md`](ansible/README.md) is the runbook, [`INFRASTRUCTURE.md`](INFRASTRUCTURE.md) describes the setup.

## API

The web app is a client of this API, served from the same binary. All request
and response bodies are JSON, except the CSV export. Routes are registered in
`internal/handler/router.go`.

"Bearer" routes require `Authorization: Bearer <access_token>`. Access tokens
are short-lived (`ACCESS_TOKEN_TTL`, default 15m); use `/auth/refresh` with
the refresh token to get a new pair. Every refresh rotates the token: the one
presented stops working.

Errors are `{"error": "<message>"}`. A workout, template, set or custom
exercise that isn't yours answers 404, the same as one that doesn't exist.

### Accounts

| Method | Path | Auth | Description |
|---|---|---|---|
| POST | `/auth/register` | – | Create an account |
| POST | `/auth/login` | – | Get an access + refresh token pair |
| POST | `/auth/refresh` | – | Rotate a refresh token for a new pair |
| POST | `/auth/logout` | – | Revoke one refresh token |
| POST | `/auth/logout-all` | Bearer | Revoke every refresh token for the user ("log out everywhere") |
| POST | `/auth/delete-account` | Bearer | Delete the account and everything it owns: `{"password"}`, 403 if wrong |

### Exercises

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

### Workouts

| Method | Path | Auth | Description |
|---|---|---|---|
| GET | `/workouts?limit=&before_at=&before_id=` | Bearer | A page of your workouts, newest first, each with `set_count` and `exercises` (names, in order). `limit` defaults to 30, at most 100; the next page passes the last row's `performed_at` and `id` as `before_at`/`before_id` |
| POST | `/workouts` | Bearer | Start a workout (`{"name"?, "notes"?, "performed_at"?}`; date defaults to now) |
| GET | `/workouts/export?from=&to=&tz=` | Bearer | Your history as CSV, one row per set; `from`/`to` are inclusive days (`YYYY-MM-DD`) in the IANA zone `tz` |
| GET | `/workouts/{id}` | Bearer | A workout with its exercise list (`exercises`, in order, with any plan targets) and its sets |
| PUT | `/workouts/{id}` | Bearer | Update name, notes, date |
| DELETE | `/workouts/{id}` | Bearer | Delete a workout and its sets |
| POST | `/workouts/{id}/finish` | Bearer | Record when the workout ended (once) and return it, with `records`: the all-time records it set (per exercise at most one: `set_id`, `kind` `weight`/`reps`/`duration`/`distance`, `gain`, and `at_kg` for a rep record), worked out only by the call that finishes it |
| GET | `/workouts/{id}/previous` | Bearer | "Last time" for this workout: per exercise, the sets from the most recent earlier workout with it |
| POST | `/workouts/{id}/save-as-template` | Bearer | Save the workout as a new template; optional `{"name"}` (defaults to the workout's) |
| POST | `/workouts/{id}/exercises` | Bearer | Add an exercise to the workout's list before logging it (`{"exercise_id"}`, optional plan targets) |
| PUT | `/workouts/{id}/exercises` | Bearer | Reorder: `{"exercise_ids": [...]}` listing each of the workout's exercises once |
| DELETE | `/workouts/{id}/exercises/{exerciseID}` | Bearer | Remove an exercise from the workout together with its sets (`{"sets_deleted": n}`) |
| POST | `/workouts/{id}/sets` | Bearer | Log a set: `{"exercise_id"}` plus the measurements its `tracking_type` takes: `reps`, `weight_kg`, `duration_seconds`, `distance_m` |
| PUT | `/workouts/{id}/sets/{setID}` | Bearer | Overwrite a set; same body and rules as logging one |
| DELETE | `/workouts/{id}/sets/{setID}` | Bearer | Delete a set |

### Templates

| Method | Path | Auth | Description |
|---|---|---|---|
| GET | `/templates` | Bearer | Your templates, the one done longest ago first |
| POST | `/templates` | Bearer | Create one: `{"name", "notes"?, "exercises": [...]}`, each exercise `{"exercise_id", "target_sets"}` plus optional `target_reps_min`/`target_reps_max`, `target_duration_seconds`, `target_distance_m`, `notes` |
| GET | `/templates/{id}` | Bearer | A template with its ordered exercise list |
| PUT | `/templates/{id}` | Bearer | Replace it as a whole (same body as creating one) |
| DELETE | `/templates/{id}` | Bearer | Delete it; workouts started from it keep their exercises |
| POST | `/templates/{id}/start` | Bearer | Start a workout from it (the plan is copied in) and return the workout |

### Bodyweight

| Method | Path | Auth | Description |
|---|---|---|---|
| GET | `/bodyweight?limit=&before=` | Bearer | A page of your weigh-ins, newest day first (`limit` default 30, at most 1000); the next page passes the last day shown as `before` |
| PUT | `/bodyweight/{day}` | Bearer | Log or replace a day's weight: `{"weight_kg"}`; `day` is `YYYY-MM-DD` in your own time zone |
| DELETE | `/bodyweight/{day}` | Bearer | Delete a day's weigh-in |

### Other

| Method | Path | Auth | Description |
|---|---|---|---|
| GET | `/` (and static files) | – | The web app (built from `web/`) |
| GET | `/healthz` | – | Liveness check |

## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md). Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## License

Copyright (C) 2026 Alibi Ulanuly. Licensed under the GNU Affero General Public License v3.0 or later (AGPL-3.0-or-later), see [`LICENSE`](LICENSE). If you run a modified version for other people over a network, you must offer them its source (section 13); the app links to its source in the side menu. Releases up to v1.36.4 were published under the MIT License. The self-hosted fonts in `web/src/assets/fonts/` (League Gothic, Spline Sans Mono) are under the SIL Open Font License 1.1, see [`OFL.txt`](web/src/assets/fonts/OFL.txt).
