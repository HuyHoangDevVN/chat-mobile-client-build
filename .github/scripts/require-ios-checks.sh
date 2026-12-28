#!/usr/bin/env bash
set -Eeuo pipefail

# A previous attempt must never authorize publishing a new archive.
endpoint="repos/${GITHUB_REPOSITORY:?}/actions/runs/${GITHUB_RUN_ID:?}/attempts/${GITHUB_RUN_ATTEMPT:?}/jobs"
while true; do
  for retry in 1 2 3; do
    if jobs="$(gh api "$endpoint")"; then break; fi
    if [ "$retry" = 3 ]; then
      echo "::error::Cannot verify Linux source checks. IPA withheld."
      exit 1
    fi
    sleep 5
  done
  result="$(jq -er --arg sha "${GITHUB_SHA:?}" --argjson attempt "$GITHUB_RUN_ATTEMPT" '
    [.jobs[] | select(.name == "source-checks" and .head_sha == $sha and .run_attempt == $attempt)]
    | if length != 1 then "missing"
      elif .[0].status == "completed" then (.[0].conclusion // "unknown")
      elif (.[0].status == "queued" or .[0].status == "in_progress") then "pending"
      else "blocked" end
  ' <<< "$jobs")"
  case "$result" in
    success) echo "Linux source checks passed."; exit 0 ;;
    pending) sleep 15 ;;
    *)
      echo "::error::Linux checks: $result. IPA withheld. Re-run all jobs together."
      exit 1
      ;;
  esac
done
