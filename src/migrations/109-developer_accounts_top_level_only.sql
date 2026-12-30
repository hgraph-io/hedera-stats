-- 109-developer_accounts_top_level_only.sql — stop counting contract child records as
-- developer activity (GitHub issue #109).
--
-- Transactions a contract makes while it runs are stored as child records (nonce > 0)
-- under the account that called the contract. Swapping HBAR on SaucerSwap mints WHBAR
-- in a child TOKENMINT, so 002 counted every such swapper as a developer, and 005
-- (same type list) dropped them from retail.
--
-- A transaction now counts as developer activity when its type is on the list AND
--   * it was submitted directly (nonce = 0), or
--   * it is the contract created by an Ethereum transaction. A deployment through the
--     JSON-RPC relay (Hardhat, Foundry, MetaMask) is a type 50 parent whose only
--     CONTRACTCREATEINSTANCE is a child, so nonce = 0 alone would lose it. The parent's
--     entity_id is the deployed contract, which tells a deployment apart from a call to
--     a factory contract.
--
-- Mainnet, 2026-09-25 to 2026-10-24 (UTC), distinct accounts: 2,880 before, 185 with
-- nonce = 0 alone, 190 with this rule.
--
-- active_retail_accounts also excluded an account from EVERY period in the call if it was
-- a developer in ANY of them, so retail came out too low whenever a loader caught up on
-- several periods at once. The exclusion is now per period; one-period calls are unaffected.
--
-- active_accounts (067) adds up developers, retail and smart contracts. Accounts only move
-- from developer to retail here, so its one-period results do not change.
--
-- As before, a period with no developers returns no row. That was rare when swappers
-- counted, but is now normal for some hours (59 of 720 in the window above).
--
-- Stored rows are NOT rewritten: the loaders only move forward from max(upper). To correct
-- history, run these steps by hand on the publisher.
--
-- 1. Check that the table can publish updates. If this returns 'd' and the table has no
--    primary key (001 does not give it one), Postgres refuses steps 2 and 3. Setting
--    "alter table ecosystem.metric replica identity full" allows them.
--
--   select relreplident from pg_class where oid = 'ecosystem.metric'::regclass;
--
-- 2. Recompute the totals, once per name, in bounded chunks (each row rescans its own
--    period). Rows are updated in place, so ranges and keys do not change.
--
--   update ecosystem.metric m
--   set total = coalesce((
--       select f.total
--       from ecosystem.active_developer_accounts(   -- then active_retail_accounts
--           m.period, lower(m.timestamp_range), upper(m.timestamp_range) - 1) f
--       order by lower(f.int8range) limit 1), 0)
--   where m.name = 'active_developer_accounts'      -- then 'active_retail_accounts'
--   and m.period = 'day'
--   and lower(m.timestamp_range) >= '2026-10-01'::timestamp::timestamp9::bigint
--   and lower(m.timestamp_range) <  '2026-11-01'::timestamp::timestamp9::bigint;
--
-- 3. Step 2 stores 0 where a period no longer has any accounts. The loaders write no row
--    for such a period, so remove those rows to match.
--
--   delete from ecosystem.metric
--   where name in ('active_developer_accounts', 'active_retail_accounts')
--   and total = 0;

BEGIN;

create or replace function ecosystem.active_developer_accounts(
    period text,
    start_timestamp bigint default 0,
    end_timestamp bigint default CURRENT_TIMESTAMP::timestamp9::bigint
)
returns setof ecosystem.metric_total
as $$
with developer_transactions as (
    select
        t.consensus_timestamp,
        t.payer_account_id
    from transaction t
    join entity e on t.payer_account_id = e.id
    where t.result = 22 -- success result
    and e.type != 'CONTRACT' -- not smart contracts
    and t.type in (8, 9, 29, 36, 37, 58, 24, 25) -- Smart Contract Create / Update Transaction, Token Create / Update / Mint (FT & NFT) Transaction / TokenAirdrop, Create / Update Topic Transaction
    -- keep this rule identical in active_retail_accounts
    and (
        t.nonce = 0 -- submitted directly, not made by a contract
        or (
            t.type = 8 -- contract deployed by an Ethereum transaction
            and exists (
                select 1
                from transaction parent
                where parent.consensus_timestamp = t.parent_consensus_timestamp
                and parent.type = 50
                and parent.entity_id = t.entity_id
            )
        )
    )
    and t.consensus_timestamp between start_timestamp and end_timestamp
),
developer_accounts_per_period as (
    select
        date_trunc(period, consensus_timestamp::timestamp9::timestamp) as period_start_timestamp,
        count(distinct payer_account_id) as total
    from developer_transactions
    group by 1
    order by 1 desc
)
select
    int8range(
        period_start_timestamp::timestamp9::bigint,
        (lead(period_start_timestamp) over (order by period_start_timestamp rows between current row and 1 following))::timestamp9::bigint
    ),
    total
from developer_accounts_per_period
$$ language sql stable;

create or replace function ecosystem.active_retail_accounts(
    period text,
    start_timestamp bigint default 0,
    end_timestamp bigint default CURRENT_TIMESTAMP::timestamp9::bigint
)
returns setof ecosystem.metric_total
as $$
with accounts_per_period as (
    select
        date_trunc(period, t.consensus_timestamp::timestamp9::timestamp) as period_start_timestamp,
        t.payer_account_id,
        -- keep this rule identical in active_developer_accounts
        bool_or(
            t.type in (8, 9, 29, 36, 37, 58, 24, 25)
            and (
                t.nonce = 0 -- submitted directly, not made by a contract
                or (
                    t.type = 8 -- contract deployed by an Ethereum transaction
                    and exists (
                        select 1
                        from transaction parent
                        where parent.consensus_timestamp = t.parent_consensus_timestamp
                        and parent.type = 50
                        and parent.entity_id = t.entity_id
                    )
                )
            )
        ) as is_developer
    from transaction t
    join entity e on t.payer_account_id = e.id
    where e.type != 'CONTRACT' -- not smart contracts
    and t.result = 22 -- Success result
    and t.consensus_timestamp between start_timestamp and end_timestamp
    group by 1, 2
),
retail_accounts_per_period as (
    select
        period_start_timestamp,
        count(*) as total
    from accounts_per_period
    where not is_developer
    group by 1
)
select
    int8range(
        period_start_timestamp::timestamp9::bigint,
        (lead(period_start_timestamp) over (order by period_start_timestamp rows between current row and 1 following))::timestamp9::bigint
    ),
    total
from retail_accounts_per_period
$$ language sql stable;

COMMIT;
