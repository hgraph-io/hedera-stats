#!/usr/bin/env bash
# Prints the metrics that have stopped updating on mainnet and testnet, one per line, and
# nothing when all are up to date. The rules are in stale-metrics.jq.
#
# It reads the public API, which serves the subscribers' data, so it also notices when
# replication stops. To run it locally: HGRAPH_API_KEY=... monitoring/check-stale-metrics.sh
set -euo pipefail
: "${HGRAPH_API_KEY:?Create a key at https://app.hgraph.com/keys/new}"

# Newest row of each series. Sorting everything in descending order lets Postgres read this
# straight from the unique index; mixed directions make it sort the whole table.
query='{ ecosystem_metric(
  distinct_on: [name, period]
  order_by: [{name: desc}, {period: desc}, {timestamp_range: desc}]
) { name period timestamp_range } }'

for network in mainnet testnet; do
    jq -n --arg query "$query" '{$query}' |
        curl -sS --fail-with-body --max-time 60 --retry 3 --json @- \
            -H @<(echo "X-API-KEY: $HGRAPH_API_KEY") \
            "https://$network.hedera.api.hgraph.io/v1/graphql" |
        jq -nr --arg network "$network" --argjson now "$(date +%s)" \
            -f "$(dirname "$0")/stale-metrics.jq"
done
