# Schema migrations: how they run, what can go wrong, and the gaps

How Overlift's database migrations behave in production now that releases deploy themselves (Podman auto-update, `ansible/README.md` "Automatic deploys"), which failures are covered, and which are known gaps. Each gap says what happens, how likely it is, what keeps it in check today, and what would close it.

## How migrations run

- Migrations are the numbered `.up.sql`/`.down.sql` pairs in this folder, embedded in the binary (`embed.go` takes `*.sql` only, so this file isn't). Every release migrates the database to its own newest migration at startup (`internal/db.Migrate`, golang-migrate), before the database ping, the seed and the listener. Only then does it send `READY=1`.
- golang-migrate records the state in `schema_migrations` (one row: `version`, `dirty`). It sets `dirty = true` before running a file and `false` after it succeeds.
- Each file is sent to Postgres in one `Exec`, which Postgres runs as one implicit transaction. So a file applies completely or not at all, as long as it contains no `BEGIN`/`COMMIT` of its own and nothing that can't run in a transaction (`CREATE INDEX CONCURRENTLY`, `ALTER TYPE … ADD VALUE` before Postgres 12, `VACUUM`). All 11 migrations so far are atomic.
- Down migrations are never run automatically: not by the app, not by auto-update, not by `deploy_release`.
- A release that fails before `READY=1` (a failed migration included) fails its start. Auto-update, or `deploy_release`, then puts the previous release back. That one starts on whatever schema the failed one left behind.
- The rule that makes that work: migrations are **expand, then contract** ([`CONTRIBUTING.md`](../CONTRIBUTING.md)). A migration only adds what older code ignores; removing or changing something waits until no release you might roll back to still uses it.

## Scenarios

What should happen in each case, and whether it does today. "No" rows are the open gaps below (gap 1 is closed, gap 5 is by design). "Previous release" is the one that ran before; v1.41.1 is #71's release.

| # | Scenario | Intended behaviour | Today | Met |
|---|---|---|---|---|
| 1 | A release starts on a new, empty database | Applies every migration, starts | As intended | Yes |
| 2 | A release with new migrations starts | Applies them, then sends `READY=1` | As intended | Yes |
| 3 | A release starts on a database already at its version | Nothing to apply, starts | As intended | Yes |
| 4 | A migration fails (atomic file) | The new release fails its start, the previous release comes back and serves on the unchanged schema | The database is left dirty; the previous release refuses it; the API is down until a manual reset | **No** (gap 2) |
| 5 | A migration fails halfway (a non-atomic file) | Every release refuses to start until a person repairs the schema | As intended | Yes |
| 6 | A release migrates fine (expand-only), then fails later in its startup | The previous release comes back and runs on the newer schema | As intended (from v1.41.1) | Yes |
| 7 | Same, but the migration broke the rule (a one-step rename or drop) | The previous release refuses to start (it can't work on that schema) | The previous release starts and fails with 500s on requests that touch the changed column | **No** (gap 3) |
| 8 | Promote or pin an older release back past expand-only migrations | The older release runs on the newer schema | As intended (to v1.41.1 or newer) | Yes |
| 9 | Promote or pin an older release back past a proper contract step (R3 in gap 3's table) | The older release refuses to start; auto-update keeps the newer one | The older release starts, 500s on the removed column | **No** (gap 3) |
| 10 | Promote or pin a release older than v1.41.1 back past any migration | Not supported: it refuses to start, auto-update keeps the newer release | As intended | Yes |
| 11 | A promoted migration destroys data that turns out to be needed | Restore from a dump taken just before it ran | The newest dump is the nightly one: up to a day of data lost, unless a dump was taken by hand before promoting | **No** (gap 4) |
| 12 | A migration applied cleanly but is wrong | An operator undoes it with its down file, after a dump, or ships a fix forward | As intended (manual; runbook) | Yes |
| 13 | A migration that fails on production's data | Fails on staging first, before anyone promotes it | Only if staging was rebuilt recently and the release ran there before the promote; neither is enforced | **No** (gap 6) |
| 14 | Any down migration | Never runs on its own | As intended | Yes |

## Gaps

### 1. An older release refused any newer schema (closed by #71)

**What happened:** golang-migrate's `Up()` first looks the database's version up among the binary's own migrations, and fails with `no migration found for version N` if it isn't there. Once a release had applied a migration, every older release refused to start: auto-update's rollback, a promote back and a pin all looped back to the newer release.

**Status:** fixed in #71 (v1.41.1). A newer schema that isn't dirty is logged and left alone. Rollbacks across a migration work from v1.41.1 on, not to older releases.

### 2. A failed migration takes the API down until someone fixes `schema_migrations`

**What happens:**
1. Release N+1's migration `000012` fails, for example on data production has and the test data didn't. Postgres rolls the file back, so the schema is still at 11, but `schema_migrations` says `12, dirty`.
2. Release N+1 never sends `READY=1`. Auto-update rolls back to release N.
3. Release N sees `12, dirty`: newer than its own migrations, and dirty. It refuses to start, on purpose, because from the outside a dirty version could be a half-applied migration.
4. Auto-update has nothing left to roll back to. **The API is down** until someone resets `schema_migrations` by hand (runbook below). No data is lost.

The same happens with a manual `--tags deploy` (its `/healthz` rollback ends on the same refusal) and on staging.

**Likelihood:** low, as long as staging sees the migration first on recent production data: a migration that fails on production's data then fails there before anyone promotes it. That isn't enforced (gap 6). It's the one migration failure that needs a person on production.

**What would close it:** make "newer and dirty" mean exactly "that migration didn't apply", then let the previous release reset it:
- a CI check over `migrations/*.up.sql` that refuses `BEGIN`, `COMMIT`, `CONCURRENTLY` and other statements that can't run in a transaction, so every file stays atomic;
- in `db.Migrate`: if the database is dirty at a version newer than the binary's newest migration, set it to that newest version, not dirty, log it at ERROR, and start. Because every file is atomic, the failed migration changed nothing, and the previous release is back on the schema it knows.

A file that really can't be atomic (a concurrent index on a big table) would then need its own migration and a manual step, which the CI check makes explicit.

**Status:** open. Runbook below until then.

### 3. A rollback past a migration that broke the rule fails quietly, on requests

**What happens:** #71 trusts expand-then-contract. If a migration renames or drops something in one step (say `RENAME COLUMN weight TO weight_kg`) and a rollback then goes back past it, the older release starts, sends `READY=1` and passes `/healthz`, then fails with 500s on every request that touches `weight`. Auto-update doesn't notice: `READY=1` means started, not working.

Two ways to get there:
- you promote an older release back (or pin one) after the rule-breaking migration ran;
- the rule-breaking release migrates fine but fails later in its startup (seed, listener), and auto-update rolls back to the previous release on its own. Nobody chose this one.

Before #71 the older release would have refused to start, but it refused every newer schema, so every rollback past any migration failed (gap 1).

**Likelihood:** needs both a rule-breaking migration and a rollback past it. One person writes the migrations, the rule is in `CONTRIBUTING.md`, all 11 so far are expand-only, and staging runs every release first.

**What would close it:** make the rule something the code checks:
- a one-row table holding the oldest migration the schema still works with (`schema_compat.min_version`; its own migration is expand-only);
- a contract migration raises it: `UPDATE schema_compat SET min_version = <n>`;
- at startup, a binary whose newest migration is below `min_version` refuses (`schema needs migration <n> or newer`), so auto-update keeps the newer release, as it should;
- the release that stops using something carries a marker migration of its own (an empty `0000nn_stop_reading_weight.up.sql`), because a code-only release has the same newest migration as the one before and couldn't be told apart. The contract migration then sets `min_version` to that marker.

The contract sequence then looks like this (renaming `weight` to `weight_kg`):

| Release | Migration | Code | Rolling back to the release before |
|---|---|---|---|
| R1, expand | add `weight_kg`, copy the data | writes both, reads `weight` | fine |
| R2, switch | marker `0000nn_stop_reading_weight` | writes both, reads `weight_kg` | fine |
| R3, contract | drop `weight`, `min_version` = R2's marker | `weight_kg` only | to R2 fine; to R1 refused at startup |

R3 waits until R2 has run on production long enough that you won't roll back past it (a week, as with the native cleanup).

**Status:** open, planned together with the first migration that needs a contract step (it's designed best against a real one).

### 4. No dump right before a migration

**What happens:** auto-update has no hook before an update, and the app doesn't dump before migrating. The newest copy of the data is the nightly off-site dump (01:00 UTC, kept 14 days) and main-db's own nightly local dump. A migration that destroys data (a contract step, or a mistaken `UPDATE`) can only be undone to the last nightly dump: up to a day of users' workouts.

**Likelihood:** expand migrations don't destroy anything; only a contract step or a bug in a data migration can.

**What would close it:**
- a procedure (cheap, now): before promoting a release with a contract or data-changing migration, take an off-site dump by hand and wait for it to finish:
  `ssh mainapp sudo systemctl --user --machine=tsis1linux-backup@ start tsis1linux-offsite-backup.service`;
- or in code: the app dumps before applying pending migrations. That needs `pg_dump` in the distroless image and somewhere to put the dump; much more work than the procedure.

**Status:** open; the procedure is the intended answer.

### 5. Down migrations are manual only

By design, not a bug: down migrations can lose data (dropping a column throws away what was written to it), and the release that has the down file is the one that just failed. To undo a migration that applied cleanly but is wrong, run its down file by hand (runbook below), after a dump. Usually the better fix is forward: a new migration in a new release.

### 6. Staging only catches what it has seen

**What happens:** staging is the main defence against gaps 2 and 4: it follows `latest`, so every release migrates staging's database before anyone promotes it. Two things weaken that:
- **Staging's data is as old as its last rebuild.** It only gets production's data when `infra/staging/rebuild.sh` restores production's newest dump. A migration that trips over rows written since then (a new `NOT NULL` with a few old nulls on production, a unique index over duplicates) passes on staging and fails on production.
- **Nothing ties a promote to staging.** The Promote workflow checks that the tag is a release from v1.40.0 on and that GHCR has it for both platforms. It doesn't know whether staging ran it, or whether staging is up at all: nothing reaches staging from GitHub, by design.

**Likelihood:** depends on habit: low right after a rebuild, growing with staging's age and with how much production data the migration touches.

**What would close it:**
- a procedure (now): before promoting a release that adds a migration, rebuild staging (or at least restore production's newest dump into it) and check that the release ran there: `ansible-playbook -i inventory-staging/hosts.yml site.yml --tags verify` says it follows `latest` and is up to date;
- a cheaper refresh (planned): reload only staging's database from production's newest dump instead of rebuilding both VMs, the planned `restore_replace` pointed at staging;
- real gating (later, only if the procedure proves easy to forget): the Promote workflow checks a record staging publishes ("vX.Y.Z ran here, verify passed"), without opening anything inbound to staging.

**Status:** open; the procedure is in the checklist below.

## Runbook

**The API won't start; its journal says the schema is dirty** (gap 2). On main-db, via mainapp:

1. Look at the state: `sudo -u postgres psql appdb -c 'SELECT version, dirty FROM schema_migrations'`. Expect the failed migration's number, `dirty = t`.
2. Make sure the schema is at the version before it: the failed file's changes should be absent (e.g. `\d <table>` for the column it adds). If they're partly there, the file wasn't atomic: stop and repair by hand.
3. Reset: `sudo -u postgres psql appdb -c 'UPDATE schema_migrations SET version = <previous>, dirty = false'` (golang-migrate's `force <previous>`).
4. Restart the API: `ssh mainapp sudo systemctl --user --machine=tsis1linux@ restart tsis1linux.service`. The previous release starts on the schema it knows.
5. Stop production from retrying the broken release: if it came through `stable`, promote the previous release again (or pin it). Fix the migration and ship a new release.

**Undo a migration that applied but is wrong** (gap 5):

1. Take an off-site dump (gap 4's command) and check it arrived.
2. Pin the previous release (`--tags deploy -e deploy_release_tag=vX.Y.Z`), which starts on the newer schema (#71).
3. Apply the migration's down file from that release's tag: `git show vX.Y.Z:migrations/0000nn_….down.sql`, run with `sudo -u postgres psql appdb` on main-db, then `UPDATE schema_migrations SET version = <nn - 1>, dirty = false`.
4. Restart the API, check `--tags verify`, and follow again once a fixed release is out.

**Before promoting a release that adds migrations** (`git diff <stable's tag>..<new tag> --stat -- migrations/` lists them):

1. Check the new files for anything that isn't expand-only (gap 3).
2. Refresh staging with production's newest dump (`infra/staging/rebuild.sh`) and make sure the release ran there: staging's `--tags verify` passes, following `latest` at that release or newer (gap 6).
3. For a contract or data-changing migration, take an off-site dump by hand and check that it arrived (gap 4).
4. Promote.
