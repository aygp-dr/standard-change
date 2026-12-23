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
# and attempt are among them, so an earlier handing-over has another name.
# Someone else can start land.yml with the same inputs and so the same name;
# their run passes or fails change/land.sh on the same record, so reading it
# as this one's result is reading the same verdict.
#
# The run and attempt are also what change/land.sh checks: it lands only
# while this run is still in progress with this job running.
#
# Exit: 0 landed; 1 the landing run failed or was refused; 4 it did not
#       finish in time, never appeared, or could not be started; 2 usage.
set -eu
VERB="${1:?usage: hand-to-land.sh skip|start <pr> <head>}"
PR="${2:?pr}"
HEAD="${3:?head}"
RUN="${GITHUB_RUN_ID:?hand-to-land.sh runs in a workflow run}"
ATTEMPT="${GITHUB_RUN_ATTEMPT:-1}"
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
TRIES="${HAND_WAIT_TRIES:-180}"
NAP="${HAND_WAIT_SLEEP:-15}"
# How many looks IN A ROW may find no run of that name before it is given up on.
ABSENT="${HAND_ABSENT_TRIES:-12}"
# How many looks in a row may fail before the wait is given up as unreadable.
UNREAD="${HAND_UNREAD_TRIES:-20}"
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
  sleep "${HAND_START_SLEEP:-15}"
done
echo "started on main: $title"

# Every run with this title counts, not only the newest: asking twice (the
# retry above, when the first ask did register) queues a second run behind
# the first, and that one is refused once the first has merged the change.
i=0
unseen=0
unread=0
while :; do
  sleep "$NAP"
  i=$((i + 1))
  [ "$i" -le "$TRIES" ] || {
    echo "::error::land.yml has not finished after $((TRIES * NAP / 60)) minutes"
    exit 4
  }
  # A look that fails is not a look that found nothing: one refused request
  # after the run has been seen must not end the wait as "never appeared".
  listed=$(gh api "repos/$R/actions/workflows/land.yml/runs?event=workflow_dispatch&branch=main&per_page=100" \
    --jq '.workflow_runs[]') || {
    unread=$((unread + 1))
    [ "$unread" -lt "$UNREAD" ] || {
      echo "::error::could not list land.yml's runs $unread times in a row; its result is not known"
      exit 4
    }
    echo "could not list land.yml's runs; looking again"
    continue
  }
  unread=0
  found=$(printf '%s\n' "$listed" | jq -s -c --arg t "$title" '[.[] | select(.display_title == $t)]')
  count=$(printf '%s' "$found" | jq 'length')
  landed=$(printf '%s' "$found" | jq -r '[.[] | select(.conclusion == "success")] | first | .html_url // empty')
  running=$(printf '%s' "$found" | jq '[.[] | select(.status != "completed")] | length')
  if [ -n "$landed" ]; then
    echo "land.yml: success  $landed"
    exit 0
  fi
  if [ "$count" = 0 ]; then
    unseen=$((unseen + 1))
    [ "$unseen" -lt "$ABSENT" ] || {
      echo "::error::land.yml never appeared on main as '$title'"
      exit 4
    }
    continue
  fi
  unseen=0
  if [ "$running" = 0 ]; then
    echo "::error::the landing was refused or failed: $(printf '%s' "$found" | jq -r '[.[].html_url] | join(" ")')"
    exit 1
  fi
done
