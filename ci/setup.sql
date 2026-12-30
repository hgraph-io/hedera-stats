-- Everything the migrations expect to exist already: extensions, roles, and the
-- mirror-node and indexer tables that replication provides in production. The tables are empty
-- stand-ins with production's column names, types and primary keys, for the test database only.
--
-- If a migration reads a table or column that is missing here, add it with the type it
-- has in production.

create extension timestamp9;
create extension http;

create role hedera_mainnet_owner;
create role hedera_mainnet_ecosystem_owner;
create role hedera_mainnet_readonly;
grant create on database hedera_mainnet to hedera_mainnet_ecosystem_owner;
alter database hedera_mainnet owner to hedera_mainnet_owner;

-- Mirror node (public) ---------------------------------------------------------------

create domain public.entity_id as bigint;
create domain public.hbar_tinybars as bigint;
create domain public.nanos_timestamp as bigint;
create type public.entity_type as enum (
    'UNKNOWN', 'ACCOUNT', 'CONTRACT', 'FILE', 'TOPIC', 'TOKEN', 'SCHEDULE'
);
create type public.errata_type as enum ('INSERT', 'DELETE');
create type public.token_pause_status as enum ('NOT_APPLICABLE', 'PAUSED', 'UNPAUSED');
create type public.token_supply_type as enum ('INFINITE', 'FINITE');
create type public.token_type as enum ('FUNGIBLE_COMMON', 'NON_FUNGIBLE_UNIQUE');

create table public.account_balance (
    consensus_timestamp nanos_timestamp, balance hbar_tinybars, account_id entity_id,
    primary key (account_id, consensus_timestamp)
);

create table public.contract_log (
    bloom bytea, consensus_timestamp bigint, contract_id bigint, data bytea, index integer,
    topic0 bytea, topic1 bytea, topic2 bytea, topic3 bytea, payer_account_id bigint,
    root_contract_id bigint, transaction_hash bytea, transaction_index integer, synthetic boolean,
    primary key (consensus_timestamp, index)
);

create table public.contract_result (
    function_parameters bytea, gas_limit bigint, function_result bytea, gas_used bigint,
    consensus_timestamp nanos_timestamp, amount bigint, bloom bytea, call_result bytea,
    contract_id bigint, created_contract_ids bigint[], error_message text,
    payer_account_id bigint, sender_id bigint, failed_initcode bytea, transaction_hash bytea,
    transaction_index integer, transaction_result smallint, transaction_nonce integer,
    gas_consumed bigint, child boolean, error_details text,
    primary key (consensus_timestamp)
);

create table public.crypto_transfer (
    entity_id entity_id, consensus_timestamp nanos_timestamp, amount hbar_tinybars,
    payer_account_id bigint, is_approval boolean, errata errata_type
);

create table public.entity (
    auto_renew_account_id bigint, auto_renew_period bigint, created_timestamp bigint,
    deleted boolean, expiration_timestamp bigint, id bigint, key bytea, memo text, num bigint,
    public_key character varying, proxy_account_id bigint, realm bigint, shard bigint,
    receiver_sig_required boolean, max_automatic_token_associations integer,
    timestamp_range int8range, type entity_type, alias bytea, ethereum_nonce bigint,
    evm_address bytea, decline_reward boolean, staked_account_id bigint, staked_node_id bigint,
    stake_period_start bigint, obtainer_id bigint, permanent_removal boolean, balance bigint,
    balance_timestamp bigint, delegation_address bytea,
    primary key (id)
);

create table public.nft (
    account_id bigint, created_timestamp bigint, deleted boolean, metadata bytea,
    serial_number bigint, token_id bigint, delegating_spender bigint, spender bigint,
    timestamp_range int8range,
    primary key (token_id, serial_number)
);

create table public.nft_history (
    account_id bigint, created_timestamp bigint, deleted boolean, metadata bytea,
    serial_number bigint, token_id bigint, delegating_spender bigint, spender bigint,
    timestamp_range int8range, start_timestamp bigint, end_timestamp bigint
);

-- A view in production.
create table public.nft_transfer (
    consensus_timestamp bigint, is_approval boolean, payer_account_id entity_id,
    receiver_account_id bigint, sender_account_id bigint, serial_number bigint, token_id bigint
);

create table public.token (
    token_id entity_id, created_timestamp bigint, decimals bigint, freeze_default boolean,
    freeze_key bytea, initial_supply bigint, kyc_key bytea, name character varying(100),
    supply_key bytea, symbol character varying(100), total_supply bigint,
    treasury_account_id entity_id, wipe_key bytea, max_supply bigint,
    supply_type token_supply_type, type token_type, fee_schedule_key bytea, pause_key bytea,
    pause_status token_pause_status, timestamp_range int8range, freeze_status smallint,
    kyc_status smallint, metadata bytea, metadata_key bytea,
    primary key (token_id)
);

create table public.token_account (
    account_id bigint, associated boolean, automatic_association boolean,
    created_timestamp bigint, freeze_status smallint, kyc_status smallint,
    timestamp_range int8range, token_id bigint, balance bigint, balance_timestamp bigint,
    primary key (account_id, token_id)
);

create table public.token_transfer (
    token_id entity_id, account_id entity_id, consensus_timestamp bigint, amount hbar_tinybars,
    payer_account_id bigint, is_approval boolean
);

create table public.topic_message (
    consensus_timestamp nanos_timestamp, message bytea, running_hash bytea,
    sequence_number bigint, running_hash_version smallint, chunk_num integer,
    chunk_total integer, payer_account_id entity_id, valid_start_timestamp nanos_timestamp,
    topic_id bigint, initial_transaction_id bytea
);

create table public.transaction (
    consensus_timestamp bigint, type smallint, result smallint, payer_account_id entity_id,
    valid_start_ns bigint, valid_duration_seconds bigint, node_account_id entity_id,
    entity_id entity_id, initial_balance bigint, max_fee hbar_tinybars, charged_tx_fee bigint,
    memo bytea, transaction_hash bytea, transaction_bytes bytea, scheduled boolean,
    nonce integer, parent_consensus_timestamp bigint, errata errata_type, index integer,
    nft_transfer jsonb, itemized_transfer jsonb, transaction_record_bytes bytea,
    max_custom_fees bytea[], batch_key bytea, inner_transactions bigint[], high_volume boolean,
    congestion_pricing_multiplier bigint, high_volume_pricing_multiplier bigint,
    primary key (consensus_timestamp)
);

-- erc and dex indexers: only the columns the migrations read -------------------------

create schema erc;

create table erc.token (
    token_id bigint, token_evm_address text, contract_type character varying(20),
    name character varying(100), symbol character varying(100),
    primary key (token_id)
);

create table erc.token_account (
    account_id bigint, token_id bigint, holder_key text, balance numeric,
    created_timestamp bigint,
    primary key (token_id, holder_key)
);

create table erc.token_transfer (
    token_id bigint, consensus_timestamp bigint, log_index integer,
    contract_type character varying(10), transfer_type character varying(20),
    receiver_evm_address text,
    primary key (token_id, consensus_timestamp, log_index)
);

create table erc.nft_transfer (
    token_id bigint, serial_number numeric(78,0), log_index integer,
    consensus_timestamp bigint, payer_account_id bigint, transfer_type character varying(20),
    primary key (token_id, serial_number, consensus_timestamp, log_index)
);

create schema dex;

create table dex.spot_price (
    token_id bigint, source text, price_hbar numeric, price_usd numeric, liquidity_hbar numeric,
    consensus_timestamp bigint,
    primary key (token_id, source)
);

create table dex.candle (
    token_id bigint, period text, timestamp_range int8range, source text, open_usd numeric,
    close_usd numeric, volume_usd numeric
);

grant usage on schema public, erc, dex to hedera_mainnet_ecosystem_owner;
grant select on all tables in schema public, erc, dex
    to hedera_mainnet_ecosystem_owner, hedera_mainnet_owner;
