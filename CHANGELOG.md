# Changelog

All notable changes to the Hedera Stats project since August 1, 2024.

## [Unreleased] - 2026-04-22

### Added

- CI: pull requests that change the migrations or the check itself now apply all migrations to an empty Postgres (`ci/test-migrations.sh`, `.github/workflows/migrations.yml`). It fails on SQL that does not apply, references to objects defined later, and files that are misnamed or reuse a number.
- Grafana: "Top ERC-20 Tokens (30-day activity)" table in the ERC Tokens row, backed by `ecosystem.top_fungible_tokens_erc` over GraphQL (`ecosystem_top_fungible_tokens_erc`). Ranks ERC-20s by 60% distinct transactions / 40% unique receiving addresses over 30 days; no USD axis, since ERC-20s on Hedera have no price source
- Migrations `088`–`103`: promote the live metric code that existed only on the hand-built publishers, so every metric currently loaded has a migration. `088-load_fees_by_transaction_type` (the 52 `transaction_type_<N>_fees` metrics and ATMA variants) and `089-load_network_deposits` (`node_<N>_deposits`, `treasury_account_deposits`, `staking_account_deposits`, `node_reward_account_deposits`) are the hourly loaders the publishers schedule as their own cron jobs; `090`–`103` are the NFT activity and account-growth metric functions (`account_growth`, `accounts_associating_nfts`, `accounts_creating_nft_collections`, `accounts_minting_nfts`, `accounts_receiving_nfts`, `accounts_sending_nfts`, `active_nft_accounts`, `active_nft_builder_accounts`, `nft_holders`, `nft_market_cap`, `nft_sales_volume`, `nfts_minted`, `nfts_transferred`, `total_nfts`). Each body is copied verbatim from the mainnet publisher (identical on testnet except `accounts_associating_nfts`, where testnet's extra zero-fill CTE is dropped in favour of mainnet's), so applying them to a publisher is a no-op. The 14 promoted files are removed from `src/metrics/legacy/`
- Grafana dashboard: new collapsible "☰ ERC Tokens" row under EVM and Contracts — ERC contract counts by standard (ERC-20/721/1155/1400/3643), cumulative holders per standard from the `total_erc*_accounts` metrics (log scale), and the top 10 ERC-721 collections by live NFT count. Also repointed the "Total ERC-20/ERC-721 Tokens" stat from the removed `erc_beta_token_aggregate` GraphQL field to `erc_token_aggregate`; it was returning an error

- `src/jobs/pg_cron_metrics.sql` now carries the two DeFiLlama fetch jobs, which existed only as hand-created jobs on the publisher and were invisible to anyone reading the repo: `call ecosystem.load_network_tvl()` at `2-59/10 * * * *` and `call ecosystem.load_stablecoin_marketcap()` at `3-59/10 * * * *`, offset between instances so the two networks do not collide on the same CDN cache miss (mainnet `2-59/10` / `3-59/10`, testnet `7-59/10` / `8-59/10` — they were identical before, which is why both databases failed on the same run every time). Both were created with the two-argument `cron.schedule()`, so their jobname *is* the command string; pg_cron upserts by jobname, so giving them conventional `ecosystem_*` jobnames here would create a second job and double the fetch rate rather than update the existing one
- Hourly check for metrics that have stopped updating (`monitoring/`, `.github/workflows/stale-metrics.yml`). It opens, updates and closes a GitHub issue. Needs an `HGRAPH_API_KEY` repository secret.

- Migration `086-erc_metrics_quarter_year.sql`: adds the five `total_erc*_accounts` metrics to `load_metrics_quarter` and `load_metrics_year`. `053`–`057` define the functions and `015`/`019`/`021` already load them at day, week and month, but quarter and year were missed, so two of the five periods the metric spec calls for could never populate. Only the metrics array changes in either procedure
- Migration `083-current_nft_metrics.sql`: the three point-in-time NFT functions `current_total_nfts`, `current_nft_holders`, `current_nft_market_cap`, promoted from `src/metrics/legacy`. `014-load_metrics_beta.sql` calls all three and no migration defined them — a `LANGUAGE plpgsql` body is only syntax-parsed at CREATE time, not name-resolved, so `check_function_bodies` let `014` apply and `load_metrics_beta` would have failed at call time on any database lacking the pre-migration hand-apply. `083` landing after `014` is fine for the same reason (plpgsql resolves callees when the procedure runs)

- Separate PUBLIC migration set (`src/public-migrations/`) for the `public`-schema last-24h matviews `transactions_last_24hrs` and `contract_transactions_last_24hrs` (+ SELECT grants to the readonly role). Applied as the `<db>_owner` role (owns `public`, which `ecosystem_owner` cannot write) and tracked separately in `public.schema_migrations`. Run via the `mainnet-public`/`testnet-public` compose services after the ecosystem set. These are materialized views: not replicated to subscribers and needing a scheduled REFRESH on each node (cron). `migrate.sh` gained a `SCHEMA_MIGRATIONS_TABLE` override to support the second tracking table
- Grants migration: grant `USAGE`/`SELECT`/`EXECUTE` on the `ecosystem` schema to the per-network readonly role (`<db>_readonly`), plus `ALTER DEFAULT PRIVILEGES` so later migrations' objects are auto-granted. Consumer/API roles inherit from readonly; without these grants the api role can't see the schema and Hasura (introspecting as api) reports ecosystem functions/tables as untrackable. `migrate.sh` derives the readonly role from `PGDATABASE` (override with `READONLY_ROLE`) and passes it as the `readonly_role` psql var
- Promoted `active_nft_account_cohorts` (materialized view + its functions and helpers) from `src/metrics/legacy` into a migration. It was tracked in Hasura but deployed nowhere after an earlier move; it is a publisher-side matview (reads mirror-node tables, needs a scheduled REFRESH on the publisher, not replicated to subscribers)
- Migrated the tracked legacy `ecosystem` objects into this repo as migrations: the `transaction_count_by_type` table + `transactions_by_type`, and the per-period query functions (`transactions_per_period`, `associated_transactions_per_period`, `transaction_fees_per_period`, `associated_transaction_fees_per_period`, `fungible_token_transfers_per_period`, `non_fungible_token_transfers_per_period`, `smart_contract_calls_per_period`, `hcs_messages_per_period`, `active_accounts_per_period`, `nft_holders_per_period`). These are exposed via Hasura, so the subscriber needs them; the `transaction_count_by_type` table also lets the schema-wide `ecosystem_pub` publication replicate without erroring. Fixed the eight `*_per_period` functions that emitted a stray `description` column (`ecosystem.metric` has only name/period/timestamp_range/total) — they were return-type-mismatched against the current 4-column metric
- `total_erc20_accounts` metric: rolling total of unique EVM addresses that have received ERC-20 tokens, sourced from the erc indexer's `token_transfer` table; added to day, week, and month load procedures
- `total_erc721_accounts` metric: rolling total of unique accounts holding an ERC-721 token with a positive balance, sourced from the erc indexer's `token_account` table (contract_type `ERC_721`); added to day, week, and month load procedures
- `total_erc1400_accounts` metric: rolling total of unique accounts holding an ERC-1400 token with a positive balance, sourced from the erc indexer's `token_account` table (contract_type `ERC_1400`); added to day, week, and month load procedures
- `total_erc3643_accounts` metric: rolling total of unique accounts holding an ERC-3643 (T-REX) token with a positive balance, sourced from the erc indexer's `token_account` table (contract_type `ERC_3643`); added to day, week, and month load procedures. Returns an empty set until ERC-3643 tokens are deployed on Hedera
- One-shot Docker migration runner: a slim `psql`+`bash` image (`Dockerfile`) whose `CMD` runs `migrate.sh`, with per-network services in `docker-compose.yml` (`docker compose run --rm mainnet|testnet`). It applies pending migrations and exits — no long-running container or Postgres server in this repo
- Migrations create objects only in the `ecosystem` schema, never in `public`. The mirror-node enum/domain types and replicated tables in `public`, and the `timestamp9`/`http` extensions, are external prerequisites (the mirror node / a superuser provides them); the `ecosystem_owner` role has no rights on `public`
- `top_fungible_tokens_hts` metric (HBAR & DeFi): on-demand ranking of top HTS fungible tokens by a composite score (40% market cap + 40% DEX volume + 20% transactions), each component log-normalized then min-max scaled over a rolling window (default 24h). Phase 1 is on-demand only (no persistence or scheduled jobs)
- `top_fungible_tokens_erc` metric (HBAR & DeFi): on-demand ranking of top ERC-20 fungible tokens by a composite score (60% transactions + 40% unique holders), each min-max scaled over a rolling window (default 720h / 30d). Activity-based rather than value-based: ERC-20 tokens on Hedera have no USD price source (per HG-2955) and their transfers do not settle in HBAR, so no market-cap or volume axis is possible. Sourced from the erc indexer's `token_transfer` table (contract_type `ERC_20`). Phase 1 is on-demand only (no persistence or scheduled jobs)

### Changed

- Migration runner on publishers: `docker-compose.yml` passes `SCHEMA_MIGRATIONS_TABLE` through from `.env`, and publisher hosts set it to `ecosystem_admin.schema_migrations` (documented in `.env.example`). `migrate.sh` now refuses to run when the tracking table would be published (a publication covers its schema, or a FOR ALL TABLES publication exists) or when the database already tracks in `ecosystem_admin` but a different table is configured. Without this, `docker compose run --rm <net>` on a publisher would create `ecosystem.schema_migrations` inside the published schema, whose rows would replicate into the subscribers' own tracking tables and stop replication, and would re-run every migration from `001`
- Renumbered the migrations to be gapless (`001`–`082`). Earlier iterations left gaps where seed migrations were removed; since this set has never been released, the files were compacted into a contiguous sequence in dependency order
- `top_non_fungible_tokens_erc` metric (Non-Fungible Tokens): validated and productionized the previously dead ERC-721 ranking. Fixed sales-volume attribution (the prior filter keyed on `sender_account_id`, which is NULL for pure-EVM transfers, silently zeroing all volume); volume is now the sum of positive `crypto_transfer` legs credited to non-system accounts (`entity_id > 1000`), computed once per transaction to avoid `nft_transfer`×`crypto_transfer` fan-out. Default window widened from 72h to 720h (30d) since ERC-721 sales are sparse. Return type changed from a composite TYPE to a real tracking TABLE so Hasura can track the function for GraphQL exposure (mirrors `top_fungible_tokens_hts`). On-demand only (no persistence or scheduled jobs)
- Stats computation now runs in its own Postgres container instead of on the mirror node
- The stats DB is a Postgres **logical replication subscriber** to the mirror node (publisher): mirror-node tables are replicated in as local tables. The subscription and the local schema it replicates into are provisioned outside this repo; the container assumes those tables are present when metric migrations run
- No longer requires superuser or extension-installation access on the mirror node database
- Migration-based bring-up: `src/migrations/` is now the sole apply path. `001-init.sql` holds the schema skeleton (folding in the `metric_description` table and `metric_start_date`/`metric_end_date` helpers the init script used to create inline), and every metric function, the descriptions, the seed, and each load procedure is its own dependency-ordered `NNN-name.sql`. Replaces the duplicated `src/up.sql` and orphaned `src/metrics/setup/up.sql` and the bulk-loading of `src/metrics`/`src/jobs` by the init script
- Migrations apply with `check_function_bodies` on, so baseline migrations are ordered by inter-function dependency (a function's migration follows the migrations defining the `ecosystem.*` functions it calls)
- Tracked migration runner (`src/migrations/migrate.sh`) with an `ecosystem.schema_migrations` table: applies unapplied `NNN-*.sql` once each, in filename order; safe to re-run (applied versions skipped). Connects over the Unix socket via libpq `PG*` env vars (`PGHOST` defaults to `/var/run/postgresql`); credential-free via peer auth. `PGOPTIONS` sets the owning role per network
- `src/metric_descriptions.sql` and `src/metrics/hbar-defi/hbar_total_supply.sql` are retained as publisher references, and `src/jobs/pg_cron_metrics.sql` as the publisher-only cron schedule; none are loaded at runtime on a subscriber. The rest of the `src/metrics/`/`src/jobs/` source tree was removed (see Removed) — `src/migrations/` is the only copy of each live object
- Per-network one-shot services (`mainnet`, `testnet`) in `docker-compose.yml` that deploy the migrations into a co-located network mirror-node database. Bind-mount the host Postgres socket and run as the host postgres UID (peer auth, no password), owning objects as the per-network `hedera_<net>_ecosystem_owner` group role via `PGOPTIONS`. mainnet → 5433 / `hedera_mainnet`; testnet → 5432 / `hedera_testnet`. Requires (external, superuser) the `timestamp9` and `http` extensions and `CREATE` on the database for the ecosystem_owner role. Set `POSTGRES_UID` if the host postgres user isn't UID 999

### Fixed

- Deploy instructions: after `git pull`, build the runner image and run it (`docker compose build mainnet`, `docker compose run --rm <net>`), or update every network at once with `docker compose up --build --force-recreate`. Older podman-compose versions reject the documented `run --rm --build`, and plain `docker compose up` reuses the old image there, so new migrations are silently not applied
- Migration `109`: `active_developer_accounts` no longer counts transactions a contract makes on an account's behalf ([#109](https://github.com/hgraph-io/hedera-stats/issues/109)). A SaucerSwap swap mints WHBAR in a child record paid by the swapper, so swappers counted as developers and dropped out of `active_retail_accounts`. Only transactions the account submitted itself now count, plus contracts deployed through an Ethereum transaction (Hardhat, Foundry, MetaMask), whose create is always a child record. Mainnet, 2026-09-25 to 2026-10-24: 2,880 developer accounts before, 190 after. Accounts only move from developer to retail, so `active_accounts` is unchanged. `active_retail_accounts` also now excludes developers per period; before, one call covering several periods excluded an account from all of them. Hours with no developers have no row, as before, but are now common. Stored history is not rewritten; the migration header has the statement to correct it
- Migration `108`: the scheduled loaders (`load_metrics_minute` … `load_metrics_year`) no longer run one period behind. 49 metric functions end each row at `lead(period_start)`, so the newest row's upper bound was NULL and the loaders dropped it; every such series trailed by a full period (mainnet weekly `total_accounts`, `active_*`, `avg_gas_*`, `network_tps` ended 2026-10-19 on 2026-11-05). The loaders now close a NULL upper bound at the boundary they already compute (`date_trunc(period, now())`), still skipping the incomplete current period. Self-healing: the next run of each loader stores the period it had been dropping. Procedures are their latest migrations verbatim apart from that one statement
- `src/jobs/pg_cron_metrics.sql`: `ecosystem_load_metrics_week` runs Monday 00:02 UTC instead of Sunday. Weeks start on Monday, so the Sunday run could not store the week ending that night until the following Sunday. Live jobs need `cron.alter_job` on each publisher
- Migration `107`: `total_transactions`, `total_crypto_transactions` and `total_hcs_transactions` (the light `049`/`059`/`066` bodies) now work at `period = 'quarter'`. They stepped `generate_series` by `('1 ' || period)::interval`, and `'1 quarter'` is not valid interval input, so every quarter call raised and the loaders' per-metric exception handler hid it; mainnet's quarter series for these three stopped at 2025-07-01 while the other `total_*_transactions` stayed current. Quarter now steps by `3 months`, one line per function; other periods unchanged. The gap fills on the next `load_metrics_quarter` run
- Migration `106`: add `avg_usd_conversion` back to `load_metrics_week` and `load_metrics_month`. The publishers' hand-built loaders load it (current on mainnet through 2026-10-26 / 2026-11-01) but `021`/`019` omit it, so adopting the migrations on a publisher would have silently stopped the weekly and monthly HBAR price series, which the dashboard's long-range price bar gauge and `hbar_market_cap` at those periods depend on. Each procedure is `021`/`019` verbatim plus that one entry. Found by diffing the mainnet publisher's loader arrays against the migrations; with the arrays set aside the loader logic is identical
- Migration `105`: `hbar_total_released` now reads the mirror node's `account_balance` snapshots (total supply − treasury balances, topped up with the transfers since each account's last snapshot) instead of re-summing every treasury transfer since genesis. The old body was a full-history scan on every call (~8 min per call on testnet, repeated every hourly run) and was wrong wherever `crypto_transfer` doesn't reach genesis — testnet's starts 2024-02-01. Verified identical to mainnet's stored values (31/31 days of Oct 2026, 24/24 hours of 2026-11-02) and to the mirror node REST `/api/v1/network/supply` on both networks. It also emits every complete period, so the newest one is no longer held back by a `lead()` upper bound. Covers periods after the first balance snapshot (mainnet 2023-10-24); earlier history stays as stored
- Migration `104`: restore the publishers' `new_accounts` and `nft_collections_created`, replacing `027` and `041`, which no loader could store. They returned a `timestamp_range` column where every `load_metrics_*` selects `int8range` (the `ecosystem.metric_total` name), so each call failed inside the loaders' per-metric exception handler; they also closed the in-progress period at `end_timestamp + 1`, which would have stored a new partial-period row on every run, and converted nanoseconds through float. `027`'s undocumented key filter is dropped with it. Bodies are copied from the mainnet publisher (identical on testnet), so this is a no-op on the publishers. Found by a single-transaction rehearsal of `001`–`103` against the testnet publisher
- `src/grafana/Hgraph_Hedera-Stats-Grafana_V2.json` is now the live dashboard (version 304) plus the "☰ ERC Tokens" row and the `erc_token_aggregate` fix. The previous file came from an older export, so it was missing edits made in the Grafana UI: the header logo, the "New Smart Contracts" sum transformation, two text panels, the "Stable Coin MC" label, and the TestData datasource input. Its ERC row also reused panel IDs 279/280, which the live dashboard already uses; that row's panels are now 284/285.

- Migration `087-defillama_fetch_resilience.sql`: the two DeFiLlama fetch jobs kept failing after `084`, roughly once a day, in both `hedera_mainnet` and `hedera_testnet` on proxy-1 — always on the same run, within 5ms of each other, since both databases schedule the job on the same minute. The cause is upstream, not the host: `api.llama.fi` serves a warm CDN cache in ~130ms but takes 30s+ to first byte on a cache miss (measured 30.9s ttfb, then 0.13s for a byte-identical response 88s later), so the 10s timeout `084` introduced fails whichever run lands on an expired cache entry. Hence `Operation timed out after 10001 milliseconds with 0 bytes received` — connected and TLS-negotiated fine, then waited on the origin. Both procedures were bare `LANGUAGE sql` with no retry, no HTTP status check, and a trailing `http_reset_curlopt()` that was unreachable whenever `http_get()` raised, so any single transient error aborted the procedure and pg_cron recorded a `failed` run, which `PostgresCronJobFailed` pages on immediately (`for: 1m`). `087` rewrites both as `LANGUAGE plpgsql`: 3 attempts with backoff, a 45s read timeout (above the observed 31s worst case) with a separate 5s connect timeout so a DNS or connect stall fails fast instead of eating the read budget, an explicit `status = 200` check so a CDN error page surfaces as an HTTP error rather than a JSON parse failure, `http_reset_curlopt()` on the failure path as well, and a single `jsonb_array_elements` expansion via lateral instead of two in the target list. A run still fails loudly once all attempts are exhausted, so a sustained outage alerts and a blip does not

- `avg_usd_conversion` set `CURLOPT_TIMEOUT`/`CURLOPT_CONNECTTIMEOUT` (ambiguous seconds-vs-ms) via `http_set_curlopt()` and never called `http_reset_curlopt()`. Both are session-scoped in pgsql-http, so the setting leaked into every other `http_get()` on the same backend — including `network_tvl` and `stablecoin_marketcap`, which set no timeout of their own — and was one contributor to the recurring `PostgresCronJobFailed` alert noise from the two DeFiLlama fetch jobs (see `087` for the dominant cause). Migration `084-defillama_http_timeout_fix.sql`: switches `avg_usd_conversion` to the unambiguous `_MS` curlopt names and resets after its own calls; gives both DeFiLlama fetchers an explicit 10s timeout of their own

### Removed

- Three files from the `src/metrics/legacy/` promotion queue whose objects a migration already defines: `nft_collection_sales_volume.sql` (→ `039` + `040`, a rewrite under a different signature — `pg_proc` on `hedera_testnet` confirms only the `039` signature is present, so the legacy form is gone from the database too), `nft_collections_created.sql` (→ `041`, same identity `(text, bigint, bigint)`), and `contract_transactions_last_24_hrs.sql` (→ `public-migrations/002`, which deliberately relocated the function `ecosystem` → `public`). The rest of the queue stays: `total_nfts`, `nft_holders` and `nft_market_cap` are live per-period functions that no migration defines — `083` supplies only the separate zero-argument `current_*` variants that share their metric names
- Migration `085-drop_load_daily_metrics.sql`: drops `ecosystem.load_daily_metrics()`, the pre-rename loader superseded by `load_metrics_day`. It was still scheduled on the mainnet publisher as pg_cron job 9 (`call ecosystem.load_daily_metrics()`, no explicit jobname) even after its metrics array was emptied out, so it failed every run with "cannot determine type of empty array" — surfacing as a daily `PostgresCronJobFailed` alert that auto-resolved within the 5-minute window regardless of the job's actual health. The cron job has been unscheduled on proxy-1 mainnet; this migration removes the now-orphaned function itself
- The duplicated `src/metrics/**` and `src/jobs/*.sql` source tree (67 files). These were retained as the "readable source" the baseline migrations were generated from, but nothing kept them in sync with the migrations that actually apply, so they were drift waiting to happen and a standing trap (editing one has no effect on any database). Every object defined in the removed files was verified to also be defined in `src/migrations/` first. `src/migrations/` is now the only copy of each live `ecosystem` object. Kept: `src/metric_descriptions.sql` and `src/metrics/hbar-defi/hbar_total_supply.sql` (publisher references), `src/jobs/pg_cron_metrics.sql` (publisher-only cron), and `src/metrics/legacy/` (the promotion queue of publisher objects that still have no migration)
- Dead job scripts (14 files): `src/jobs/temp/` (`load_metrics_init_temp_1`–`6`, one-off backfill scratch), `src/jobs/legacy/` (`load_metrics`, `load_hourly_metrics`, `load_daily_metrics`, `load_init_metrics`, and a `pg_cron.sql` still carrying `<database_name>` placeholders — all superseded by `load_metrics_{hour,day,init}` and `pg_cron_metrics.sql`), and `src/jobs/init/` (`reload_transaction_metrics`, plus `avg_usd_conversion`/`avg_usd_conversion_minute` duplicates of the migrated function). Nothing in the migrations, runner, compose files, or docs referenced any of them
- `src/up.sql` and `src/metrics/setup/up.sql` — superseded by `src/migrations/001-init.sql`
- The long-running Postgres container and its init scripts (`docker/postgres/`, the `01-init.sh` wrapper, `00-mirror-node-types.sql`) and the host `deploy.sh` wrapper. Bring-up is now migrations-only via the one-shot runner: the schema skeleton lives in `001-init.sql`. Extension and mirror-node-type creation were removed entirely — the extensions and everything in `public` are external prerequisites (the migrations are pure `ecosystem`-schema SQL)
- pg_cron setup from the subscriber (no `pg_cron` extension or `pg_cron_metrics.sql` applied at bring-up). Cron drives metric loading and belongs on the publisher; `src/jobs/pg_cron_metrics.sql` is kept for that purpose
- `postgres_fdw` and all foreign-table setup (`CREATE SERVER`, user mapping, `IMPORT FOREIGN SCHEMA`). Mirror-node tables now arrive via logical replication instead of foreign tables
- The data-seed migrations for `metric_description` and `hbar_total_supply`. `ecosystem.metric` and `ecosystem.metric_description` are publisher-controlled — the publisher owns/updates their rows and they are replicated to subscribers — so the migrations must not seed them (and a seed would clash with `copy_data` on a replicating subscriber). `001-init.sql` still creates the table shells. The seed SQL is kept as publisher references to run on the publisher: `src/metric_descriptions.sql` and `src/metrics/hbar-defi/hbar_total_supply.sql`

## [2025-09-29]

### Added

- NFT collections created metric upgraded from legacy to active with proper methodology, added to all load procedures (hour, day, week, month, quarter, year)
- Average network fee metric (avg_network_fee) to calculate mean transaction fee cost per period
- Average gas used metrics: avg_gas_used (all types), avg_gas_used_contract_call, avg_gas_used_ethereum_tx, avg_gas_used_contract_create
- Daily period support for avg_time_to_consensus metric with automated ETL pipeline
- Minute period support for avg_usd_conversion metric with 72-hour retention
- Load metrics minute procedure for high-frequency price updates
- Init script for backfilling minute-level price data
- HBAR market cap metric that calculates market capitalization by multiplying price by circulating supply (#59)
- HBAR total supply metric (50 billion constant) in hbar-defi category
- ECDSA accounts with real EVM addresses metric (#51)
- New folder structure for better organization (#52)
- Transaction metrics with simplified categorization (#47)
- Total ECDSA accounts metric functions
- New initialization functions for metrics
- Hourly support for hbar_total_released and hbar_market_cap metrics

### Changed

- Removed Bybit from avg_usd_conversion exchange sources (now uses 4 exchanges: Binance, OKX, Bitget, MEXC)
- Updated metric descriptions
- Refactored transaction metrics to use simplified HCS and total categories
- Updated job procedures for better metric loading
- Reorganized folder structure for metrics

### Fixed

- SQL parameter references in NFT sales functions (#50)
- Initialize procedures for proper metric loading

## [2025-08-01 to 2025-08-14]

### Added

- **Transaction Metrics** - New comprehensive transaction categorization system
- **ECDSA Account Metrics** - Functions to track ECDSA accounts with real EVM addresses
- **NFT Collection Sales** - Enhanced NFT sales volume tracking functions (#48, #49)
- **Workflow Documentation** - Added WORKFLOW.md file for development guidance (#43)
- **Claude.md** - AI assistant instructions for better code generation

### Changed

- Simplified transaction metrics to HCS and total categories
- Renamed metric columns from various names to standardized "total"
- Moved deprecated files to new structure (#44)
- Updated README with pg_http requirements and pg_cron placeholders
- Optimized metric loader procedures (#45)

### Fixed

- NFT sales SQL parameter references and comment cleanup
- Fixed typo in SQL extension creation command
- Metric loader initialization issues

## [2025-07-01 to 2025-07-31]

### Added

- New metric calculation functions for various network statistics
- Metric loader procedures for automated data processing
- Initial v2 architecture implementation (#37)

### Changed

- Updated metric procedures and cron job configurations
- Reorganized file structure for better maintainability
- Enhanced SQL formatting across all metric functions

### Fixed

- Year job period comment in constants
- Various SQL function optimizations

## [2025-06-01 to 2025-06-30]

### Added

- Init metrics for bootstrapping historical data (#33)
- Total metrics aggregation functions (#31)
- New active ED/EC account metrics
- Enhanced account cohort tracking

### Changed

- Optimized ordering of procedure metrics text array (#35)
- Updated active accounts function for better performance (#34)
- Refactored stats system for improved reliability

### Fixed

- Prevented partial data loading in metrics (#36)
- Fixed new accounts SQL query issues
- Applied fixes to total accounts metrics

## [2025-05-01 to 2025-05-31]

### Added

- Metric descriptions moved to dedicated file (#26)
- New accounts metrics with enhanced tracking
- Daily metrics for key performance indicators (#23)

### Changed

- Increased DeFi Llama ingestion frequency (#27)
- Aligned DeFiLlama metrics with UTC day boundaries (#24)

### Fixed

- Stats redundancy improvements (#22)

## [2025-04-01 to 2025-04-30]

### Added

- Period parameter back to active_nft_account_cohorts (#21)
- Updated Grafana dashboard JSON configuration (#20)

### Changed

- Updated license information in README (#19)
- Fixed documentation links (#18)

## [2025-03-01 to 2025-03-31]

### Added

- 1-year change metrics to Grafana dashboard (#17)
- Additional scheduled jobs (#15)
- Comments and documentation improvements (#14)
- Previous year metrics for historical comparisons (#12)

### Changed

- Refresh materialized views concurrently for better performance
- Script to backload avg_usd_conversion data

### Fixed

- Removed null entries from ecosystem metrics (#11)
- Corrected days-in-year calculation (#13)
- Updated older metrics for consistency

## [2025-02-01 to 2025-02-29]

### Added

- Grafana dashboard JSON export functionality (#5)
- Dashboard-specific revenue metrics
- KPI dashboard updates
- Time to consensus ETL pipeline (#1, #2)
- Scheduled job for avg_time_to_consensus metrics

### Changed

- Refactored network_tvl to not calculate averages
- Optimized SELECT DISTINCT queries
- Simplified retail account calculations

### Fixed

- Long-running load_hourly_metrics() job performance (#8)
- Success requirement for charged transaction fees
- Materialized view refresh with proper indexing
- Timestamp range handling for single-row results (#9, #10)

## [2025-01-14 to 2025-01-31]

### Added

- ETL pipeline for average time to consensus metrics
- Initial repository setup and core infrastructure

### Infrastructure

- PostgreSQL-based metrics calculation system
- pg_cron integration for scheduled jobs
- Grafana dashboard configurations
- Mirror node data integration

## Project Foundation

The project established a comprehensive metrics platform for the Hedera network with:

- SQL-based metric calculation functions
- Automated job scheduling via pg_cron
- Grafana visualization dashboards
- Time-series data storage in ecosystem.metric table
- Support for multiple time ranges (hour, day, week, month, quarter, year)
- Network-specific metrics (mainnet, testnet)
