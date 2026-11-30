#!/usr/bin/env bash
set -euo pipefail

cd /opt/kokoklub
git fetch --quiet origin main
revision=$(git rev-parse refs/remotes/origin/main)
marker=/var/lib/kokoklub-deploy/deployed-sha
if [[ -f "$marker" && "$revision" == "$(<"$marker")" ]]; then
  exit 0
fi

# Запрос привязан к workflow, событию push в main и полному SHA.
api=https://api.github.com/repos/kmvit/kokoklub/actions/workflows/ci.yml/runs
conclusion=$(curl --fail --silent --show-error --max-time 20 \
  --header 'Accept: application/vnd.github+json' \
  --get --data-urlencode 'branch=main' --data-urlencode 'event=push' \
  --data-urlencode "head_sha=$revision" --data-urlencode 'per_page=1' "$api" |
  python3 -c '
import json
import sys

runs = json.load(sys.stdin)["workflow_runs"]
if runs:
    run = runs[0]
    if run["head_sha"] == sys.argv[1] and run["status"] == "completed":
        print(run["conclusion"])
' "$revision")

if [[ "$conclusion" != success ]]; then
  printf 'CI for %s: %s\n' "$revision" "${conclusion:-waiting for result}"
  exit 0
fi

exec bash deploy/update.sh "$revision"
