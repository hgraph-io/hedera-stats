# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Hedera Stats is a PostgreSQL-based analytics platform for the Hedera network. It runs as a Postgres container that is a **logical replication subscriber** to a Hedera mirror node (the publisher): mirror-node tables are replicated in as local tables, and the container computes its own `ecosystem` schema of metrics on top of them. Deployable via Docker Compose.

**Important**: Claude does not have direct database access. When SQL queries need to be executed or tested, ask the user to run them and provide the results.

## Architecture

Everything runs inside the stats database. There is no application layer - the container is just Postgres with a set of extensions and metric functions.

- **Stats DB** (Postgres, managed by Docker): a logical replication subscriber. Owns the `ecosystem` schema (metric tables, functions) and receives mirror-node tables (`public.transaction`, `public.token_transfer`, `erc.*`, ...) via a subscription.
- **Mirror Node DB** (external): the publisher. The subscription and the local schema it replicates into are **provisioned outside this repo**; this container assumes those tables are present when metric migrations run.

These Postgres extensions must exist in the target database as an **external
prerequisite** (installed by a superuser; the migrations do not create them):
- `timestamp9` - nanosecond timestamp support (Hedera)
- `http` (pg_http) - outbound HTTP calls for API-based metrics (exchange prices, DeFiLlama)

`pg_cron` (scheduling) belongs on the publisher, not this subscriber.

### Core Data Model

- **ecosystem.metric** - Central table storing all calculated metrics (columns: name, period, timestamp_range, total)
- **ecosystem.metric_total** - Return type for metric functions: `(int8range, total bigint)`
- **ecosystem.metric_description** - Metadata with name, description, and methodology

### Metric Function Signature

All metric functions use this standard signature (note: function names do NOT include category prefix):

```sql
CREATE OR REPLACE FUNCTION ecosystem.<metric_name>(
    period TEXT,                    -- 'minute', 'hour', 'day', 'week', 'month', 'quarter', 'year'
    start_timestamp BIGINT DEFAULT 0,
    end_timestamp BIGINT DEFAULT CURRENT_TIMESTAMP::timestamp9::BIGINT
) RETURNS SETOF ecosystem.metric_total
```

### Key Directories

```
Dockerfile                      # slim one-shot migration runner (psql + bash), CMD = migrate.sh
docker-compose.yml              # per-network one-shot services (mainnet, testnet)

src/
├── migrations/                 # SOLE apply path: NNN-name.sql, applied once each in order
│   ├── migrate.sh              # Runner: applies unapplied migrations, tracks in schema_migrations
│   ├── 001-init.sql            # ecosystem schema + metric/metric_description tables + metric_total type + helpers
│   └── 0NN-*.sql               # One migration per function / description / seed / load procedure
├── public-migrations/          # Separate NNN-name.sql set for objects in the PUBLIC schema
├── metric_descriptions.sql     # PUBLISHER reference (copy-paste on the publisher); NOT a migration
├── metrics/                    # NOT the apply path — only the two files below remain
│   ├── hbar-defi/
│   │   └── hbar_total_supply.sql  # PUBLISHER reference (the hbar_total_supply constant)
│   └── legacy/                 # Promotion queue: metrics that live on the publisher but
│                               # have no migration yet. Promote into src/migrations/, don't apply from here
├── jobs/
│   └── pg_cron_metrics.sql     # PUBLISHER-only cron job definitions; NOT a migration
├── grafana/                    # Dashboard configs
└── time-to-consensus/          # ETL for avg_time_to_consensus (uses Prometheus)
```

## Development Workflow

### Running

Migrations run as a one-shot container that applies them to a network's database
over the host Postgres socket, then exits:

```bash
cp .env.example .env             # set POSTGRES_UID=$(id -u postgres) (26 RHEL, 999 Debian)
docker compose build mainnet     # rebuild after every git pull: migrations are baked in
docker compose run --rm mainnet  # → 5433 / hedera_mainnet
docker compose run --rm testnet  # → 5432 / hedera_testnet
```

### Migrations

`src/migrations/` is the **sole apply path**. Every schema object and metric —
the schema skeleton (`001-init.sql`), each metric function, the descriptions,
the seed, and each load procedure — is its own `NNN-name.sql` migration. The
runner (`src/migrations/migrate.sh`) applies unapplied migrations in filename
order and records each in `ecosystem.schema_migrations`, so each runs exactly
once, on fresh boot and on live subscribers alike.

The migrations are **pure schema SQL**. External prerequisites, provisioned by a
superuser before migrations run, are NOT managed here: the `timestamp9` and
`http` extensions, and the logical replication subscription that populates the
mirror-node tables.

Deploy with `git pull`, `docker compose build mainnet` (both networks share the
image), then `docker compose run --rm <mainnet|testnet>` — a one-shot container
that connects over the Unix socket (peer auth as the host postgres UID, no
password) and owns objects as the `hedera_<net>_ecosystem_owner` group role via
`PGOPTIONS`. mainnet → 5433/`hedera_mainnet`; testnet → 5432/`hedera_testnet`.

**Publishers are migration-managed too**, but track applied versions in
`ecosystem_admin.schema_migrations`, outside the published schema: `ecosystem_pub`
publishes all of `ecosystem`, so a tracking table there would replicate into each
subscriber's own `ecosystem.schema_migrations` and stop replication on the first
duplicate key. On a publisher host set
`SCHEMA_MIGRATIONS_TABLE=ecosystem_admin.schema_migrations` in `.env`; `migrate.sh`
refuses to run if the tracking table would be published, or if the database
already tracks in `ecosystem_admin`. The publishers were adopted once (2026-11) by
a single-transaction run of all migrations after a rehearsal ending in ROLLBACK;
`085` stayed pending on testnet until its cron no longer calls
`load_daily_metrics`.

Before changing a loader, diff its metric array against what the publishers load:
a metric missing from a migration's array silently stops loading when that
migration reaches a publisher (that is what `106` fixed for `avg_usd_conversion`).

Ordering matters: migrations run with `check_function_bodies` ON, so a
`LANGUAGE sql` function is name-resolved against everything it references at
CREATE time. A migration must come after the migrations that define the
`ecosystem.*` functions it calls. The baseline migrations (`002`+) were generated
in dependency order; keep new ones after their dependencies.

**`check_function_bodies` does not protect `LANGUAGE plpgsql`** — a plpgsql body
only gets a syntax parse at CREATE time, so a procedure referencing a function
no migration defines applies cleanly and fails at *call* time. That is how
`014-load_metrics_beta.sql` shipped calling three `current_*` functions that
existed only on the hand-applied publisher (closed by `083`). When adding a
plpgsql loader, check its callees by hand — the migration succeeding proves
nothing.

`src/migrations/` is the only copy of every live object. The `src/metrics/` and
`src/jobs/` trees that the baseline migrations were generated from have been
removed — they duplicated the migrations with nothing keeping them in sync. What
remains under those paths is not source to apply:

- `src/metrics/legacy/` — the **promotion queue**: metrics present on a publisher
  with no migration yet. Promote one by adding a migration (see `081`, `083`,
  `088`–`103`), then delete the legacy file.
- `src/metrics/hbar-defi/hbar_total_supply.sql` and `src/jobs/pg_cron_metrics.sql`
  — publisher references, described below.

`ecosystem.metric` and `ecosystem.metric_description` are **publisher-controlled**:
the migrations create the table shells (`001`) but never seed their rows. The
publisher owns the data and it is replicated to subscribers — do not add data
`INSERT`s into these tables in migrations (a seed would also clash with
`copy_data` on a replicating subscriber). The seed SQL lives as **publisher
references** to run on the publisher: `src/metric_descriptions.sql` (descriptions)
and `src/metrics/hbar-defi/hbar_total_supply.sql` (the hbar_total_supply constant).
The `load_metrics_*` procedures that compute-and-insert metric rows are fine —
they are the publisher's loading mechanism, not a static migration seed.

`src/jobs/pg_cron_metrics.sql` is **not** a migration and is not applied to a
subscriber. Cron drives metric loading and belongs on the **publisher**.

### Adding a New Metric

1. Create `src/migrations/NNN-<metric_name>.sql` (next number, after any migration
   defining a function it calls) containing everything the metric needs:
   - `CREATE OR REPLACE FUNCTION ecosystem.<metric_name>(...)`
   - a `CREATE OR REPLACE PROCEDURE` migration for any `load_metrics_<period>` change
   - do NOT insert into `ecosystem.metric_description` — that table is publisher-controlled
2. Update CHANGELOG.md under "Unreleased"

To change an existing object, add a NEW migration that `CREATE OR REPLACE`s it —
never edit an applied migration.

Apply it: `docker compose build mainnet`, then `docker compose run --rm <mainnet|testnet>`
(already-applied migrations are skipped). Look for `apply NNN-<name>.sql` in the output.
To update every network on a server at once, use `docker compose up --build --force-recreate`
after `git pull` (add a service name to limit it). Never suggest `up` without `--build`, or
`run --build`: the servers use podman-compose, where plain `up` reuses the old image and
skips new migrations, and older versions reject `run --build`.
Metrics are computed on the publisher, so a metric change has to be applied there.

### Migration CI

Pull requests that change `src/migrations/`, `src/public-migrations/`, `ci/` or the workflow
itself run `ci/test-migrations.sh` (`.github/workflows/migrations.yml`): it
applies both migration sets to an empty Postgres with `migrate.sh`, then runs them again to
check nothing is applied twice. Run it locally with Docker before pushing. If a migration
reads a mirror-node or indexer table or column the check does not have, add it to
`ci/setup.sql` with its production type. The tables are empty, so the check does not
prove that a metric's numbers are right, and it does not call plpgsql loaders.

### Testing Metric Functions

```sql
-- Standard test pattern (run against stats DB)
SELECT * FROM ecosystem.<metric_name>(
    'day',
    (current_timestamp - interval '7 days')::timestamp9::bigint,
    current_timestamp::timestamp9::bigint
);

-- Verify stored data
SELECT * FROM ecosystem.metric
WHERE name = '<metric_name>' AND period = 'day'
ORDER BY timestamp_range DESC LIMIT 10;
```

### Running Load Procedures

```sql
-- Run a specific period's loader
CALL ecosystem.load_metrics_hour();
CALL ecosystem.load_metrics_day();

-- Backfill/initialize metrics (runs all periods)
CALL ecosystem.load_metrics_init();
```

### Stale metric check

`.github/workflows/stale-metrics.yml` runs every hour and keeps one GitHub issue listing the
metrics that have stopped updating on mainnet or testnet. It reads the public API, so it covers
the loaders and replication, but not the Postgres logs. New metrics are included automatically.
A metric that writes no row when nothing happened needs a longer limit in
`monitoring/stale-metrics.jq`.

### Debugging

```sql
-- View cron job status
SELECT * FROM cron.job_run_details ORDER BY start_time DESC LIMIT 10;

-- Check loaded functions on stats DB
SELECT proname FROM pg_proc WHERE pronamespace = 'ecosystem'::regnamespace;

-- Check replicated mirror-node tables are present (from the logical subscription)
SELECT schemaname, tablename FROM pg_tables WHERE schemaname IN ('public','erc') ORDER BY 1,2;
-- Subscription status (if the subscription is on this DB)
SELECT subname, subenabled FROM pg_subscription;

-- View function definition
SELECT pg_get_functiondef(p.oid) FROM pg_proc p
JOIN pg_namespace n ON p.pronamespace = n.oid
WHERE n.nspname = 'ecosystem' AND p.proname = '<function_name>';
```

## SQL Patterns

### Timestamp Handling

Hedera uses nanosecond timestamps. Convert using timestamp9 extension:
```sql
-- Current time as bigint
current_timestamp::timestamp9::bigint

-- Bigint to readable timestamp
(timestamp_value)::timestamp9::timestamp

-- Period truncation
date_trunc('day', to_timestamp(created_timestamp / 1e9))
```

### Int8range for Time Intervals

```sql
INT8RANGE(
    period_start::timestamp9::bigint,
    (period_start + INTERVAL '1 day')::timestamp9::bigint
)
```

### Cumulative vs Period Metrics

- **new_*** metrics: Count within each period (use `BETWEEN start_timestamp AND end_timestamp`)
- **total_*** metrics: Cumulative count up to period end (sum of all previous new_* values or direct count to end)
- **active_*** metrics: Distinct entities active during the period

## Important Notes

- Pure SQL/PostgreSQL project - everything runs inside the database
- Stats DB extensions: timestamp9, http
- Mirror-node tables arrive via a logical replication subscription (provisioned outside this repo); the stats DB does not connect to the mirror node via FDW
- Function names use `lowercase_snake_case` without category prefix
- Always test on testnet before mainnet
- CHANGELOG.md must be updated for all significant changes
