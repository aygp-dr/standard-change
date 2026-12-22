#!/bin/sh
# hand-to-land.sh skip|start <pr> <head> -- start land.yml on main, wait, report.
#
# release.yml runs on the pull request's label event and holds no token of the
# second identity. It hands the word to land.yml, which runs on main and does.
# Starting a workflow is all this needs (actions: write), and it is one of the
# two events the workflow's own token is allowed to cause.
#
# It then WAITS for that run and exits as it did, so the release run on the
# pull request is red when the landing was refused and the `failed` job can
# end the release. The run is found by its name, which land.yml builds from
# its inputs; the API does not return the inputs of a run. This run's own id
# and attempt are among them, so the name is this handing-over's and no
# earlier one's. For release:start they also name the run that vouches.
#
# Exit: 0 landed; 1 the landing run failed or was refused; 4 it did not
#       finish in time, or never appeared; 2 usage.
set -eu
VERB="${1:?usage: hand-to-land.sh skip|start <pr> <head>}"
PR="${2:?pr}"
HEAD="${3:?head}"
RUN="${GITHUB_RUN_ID:?hand-to-land.sh runs in a workflow run}"
ATTEMPT="${GITHUB_RUN_ATTEMPT:-1}"
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
TRIES="${HAND_WAIT_TRIES:-180}"
NAP="${HAND_WAIT_SLEEP:-15}"
title="land $VERB #$PR $HEAD $RUN.$ATTEMPT"

# A workflow renamed or added by the merge just before cannot be started for
# some seconds (404, "not found on the default branch"); ask three times.
n=0
until gh workflow run land.yml --repo "$R" --ref main \
  -f verb="$VERB" -f pr="$PR" -f head="$HEAD" -f run="$RUN" -f attempt="$ATTEMPT"; do
  n=$((n + 1))
  [ "$n" -lt 3 ] || {
    echo "::error::could not start land.yml on main"
    exit 4
  }
  sleep 15
done
echo "started on main: $title"

i=0
while :; do
  sleep "$NAP"
  found=$(gh api "repos/$R/actions/workflows/land.yml/runs?event=workflow_dispatch&branch=main&per_page=50" \
    --jq '.workflow_runs[]' | jq -s -c --arg t "$title" \
    '[.[] | select(.display_title == $t)] | max_by(.created_at) // {}') || found='{}'
  status=$(printf '%s' "$found" | jq -r '.status // "absent"')
  url=$(printf '%s' "$found" | jq -r '.html_url // empty')
  if [ "$status" = completed ]; then
    conclusion=$(printf '%s' "$found" | jq -r .conclusion)
    echo "land.yml: $conclusion  $url"
    [ "$conclusion" = success ] && exit 0
    echo "::error::the landing was refused or failed: $url"
    exit 1
  fi
  i=$((i + 1))
  [ "$i" -lt "$TRIES" ] || {
    echo "::error::land.yml is '$status' after $((TRIES * NAP / 60)) minutes ${url:+($url)}"
    exit 4
  }
done
