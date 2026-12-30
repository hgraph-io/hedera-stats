# Lists the metrics that have stopped updating, one line each with the periods affected (UTC).
# Input: the API response from check-stale-metrics.sh. Arguments: $network, $now (epoch seconds).

# How far behind a series may fall, in days. It must otherwise hold every finished period.
def allowed_days($name; $period):
  [ {minute: (1 / 24), hour: (1 / 24)}[$period] // 0,
    # Metrics with no row for a period in which nothing happened. Each limit is above the
    # longest gap seen on either network from September to December 2026.
    (if $name | test("^(accounts_(associating|minting|receiving|sending)_nfts|active_nft_accounts|active_nft_builder_accounts|nfts_minted|nfts_transferred|nft_sales_volume|new_accounts|new_ecdsa_accounts|new_ecdsa_accounts_real_evm|new_ed25519_accounts|new_(hfs|hts|other)_transactions|avg_gas_used_contract_call|active_developer_accounts|avg_time_to_consensus)$") then 2
     elif $name | test("^(accounts_creating_nft_collections|nft_collections_created|new_smart_contracts|total_smart_contracts|avg_gas_used_contract_create)$") then 6
     elif $name | test("^total_erc(20|721)_accounts$") then 21
     elif $name | test("^total_erc(1155|1400|3643)_accounts$") then 60
     # Loaded before the price it needs, so it is always one week or month behind.
     elif $name == "hbar_market_cap" and ($period == "week" or $period == "month") then 31
     else 0 end)
  ] | max;

# Series that only move when a particular account is paid, or that ended in 2024.
def ignored:
  test("^(treasury|staking|large_staking|node_reward)_account_deposits$")
  or test("^atma_(node|transaction_type|staking|treasury)_");

# One node or transaction type can go quiet for months, but never all of them at once.
def family:
  sub("^node_[0-9]+_deposits$"; "node_*_deposits")
  | sub("^transaction_type_[0-9]+_fees$"; "transaction_type_*_fees");

# Start of the period that contains $t, moved forward by $n periods.
def period_start($t; $period; $n):
  ($t | gmtime) as [$year, $month]
  | if $period == "minute" then ($t / 60 | floor) * 60 + $n * 60
    elif $period == "hour" then ($t / 3600 | floor) * 3600 + $n * 3600
    elif $period == "day" then ($t / 86400 | floor) * 86400 + $n * 86400
    # 1970-01-05 was a Monday.
    elif $period == "week" then (($t - 345600) / 604800 | floor) * 604800 + 345600 + $n * 604800
    else
      (if $period == "month" then $month + $n
       elif $period == "quarter" then ($month / 3 | floor) * 3 + $n * 3
       else $n * 12 end) as $months
      | [$year + ($months / 12 | floor), $months % 12, 1, 0, 0, 0, 0, 0] | mktime
    end;

# An open-ended range counts as ending with its own period.
def range_end($period):
  capture("^\\[(?<from>[0-9]+),(?<to>[0-9]*)\\)$")
  | if .to == "" then period_start(.from | tonumber / 1e9; $period; 1) else .to | tonumber / 1e9 end;

# Read with "input" (jq -n) so that an empty response is an error, not an empty list.
(try input catch null)
| if (.data.ecosystem_metric | length) < 100 then
  error("\($network): expected the latest row of every metric, got: \(tostring[:300])")
else . end
| [ .data.ecosystem_metric[]
    | select(.period != "century" and (.name | ignored | not))
    | {name: (.name | family), period, end: (.period as $p | .timestamp_range | range_end($p))} ]
| group_by([.period, .name])
| [ map(max_by(.end))[]
# Time for the loaders to finish: hourly ones start at minute 1, longer ones after midnight UTC.
| ({minute: 0, hour: 1800}[.period] // 21600) as $grace
| select(period_start($now - $grace; .period; 0) - .end > allowed_days(.name; .period) * 86400)
]
| group_by(.name)[]
| "- \($network) `\(.[0].name)`: "
  + (sort_by(-.end) | map("\(.period) data ends \(.end | strftime("%Y-%m-%d %H:%M"))") | join(", "))
