#!/usr/bin/env bash
# Applies every migration to an empty database with the real runner, using the same roles
# as production, then runs it again to check that nothing is applied twice.
# Runs on pull requests that change the migrations or this check. To run it locally (needs Docker): ci/test-migrations.sh
set -euo pipefail
cd "$(dirname "$0")/.."

docker build -t hedera-stats-ci-db ci
db=$(docker run -d --network none -e POSTGRES_HOST_AUTH_METHOD=trust \
    -e POSTGRES_DB=hedera_mainnet -v "$PWD/src:/src:ro" hedera-stats-ci-db)
trap 'docker rm -f "$db" >/dev/null' EXIT

# Postgres only listens on TCP once setup.sql has finished.
until docker exec "$db" pg_isready -q -h 127.0.0.1; do
    if [ "$(docker inspect -f '{{.State.Running}}' "$db")" != true ]; then
        docker logs "$db"
        echo "The test database did not start. Check ci/setup.sql." >&2
        exit 1
    fi
    sleep 1
done

# check <folder> <owner role> <tracking table>
check() {
    local files run expected output
    files=$(find "src/$1" -name '*.sql' | wc -l | tr -d ' ')
    for run in first second; do
        echo "== $1, $run run"
        output=$(docker exec -u postgres -e PGDATABASE=hedera_mainnet \
            -e PGOPTIONS="-c role=$2" -e SCHEMA_MIGRATIONS_TABLE="$3" \
            "$db" bash /src/migrations/migrate.sh "/src/$1" 2>&1 | tee /dev/stderr)
        expected="Applied $files, skipped 0."
        [ "$run" = second ] && expected="Applied 0, skipped $files."
        if [[ "$output" != *"$expected" ]]; then
            echo "Expected: $expected" >&2
            echo "Every file must be named NNN-name.sql, with a number no other file uses." >&2
            exit 1
        fi
    done
}

check migrations hedera_mainnet_ecosystem_owner ecosystem.schema_migrations
check public-migrations hedera_mainnet_owner public.schema_migrations
echo "All migrations applied."
