#!/usr/bin/env bash
# Keeps one GitHub issue in step with the list from check-stale-metrics.sh (on stdin):
# opens it, comments when the list changes, and closes it when the list is empty.
set -euo pipefail
title="Metrics have stopped updating"
now_stale=$(sort)

issue=$(gh issue list --state open --app github-actions --limit 100 \
    --json number,title,body | jq --arg title "$title" 'map(select(.title == $title))[0] // empty')
number=$(jq -r '.number // empty' <<<"$issue")
was_stale=$(jq -r '.body // empty' <<<"$issue" | tr -d '\r' | grep '^- ' | sort || true)

if [ "$now_stale" = "$was_stale" ]; then
    echo "No change."
    exit
fi

if [ -z "$now_stale" ]; then
    gh issue close "$number" --comment "All metrics are updating again."
    exit
fi

body="These metrics are missing data for periods that have already finished:

$now_stale

The loaders log a failed metric as a warning and carry on, so \`cron.job_run_details\` can still say \`succeeded\`. Look for \`Failed to process metric\` in the publisher's Postgres log. If there is none, check that the metric is still in a loader. If most metrics are listed, check replication on the subscriber.

This list updates every hour, and the issue closes itself when it is empty. If a metric is meant to be quiet, add it to \`monitoring/stale-metrics.jq\`."

if [ -z "$number" ]; then
    gh issue create --title "$title" --body "$body"
    exit
fi

stopped=$(comm -13 <(echo "$was_stale") <(echo "$now_stale"))
resolved=$(comm -23 <(echo "$was_stale") <(echo "$now_stale"))
gh issue edit "$number" --body "$body"
gh issue comment "$number" --body "${stopped:+**Newly listed**
$stopped

}${resolved:+**No longer listed**
$resolved}"
