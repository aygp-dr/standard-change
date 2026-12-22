#!/bin/sh
# gates.sh <sha>         the four gates on this commit, as GitHub Actions reported them
# gates.sh local <sha>   the local/ reports on this commit, as a person's account posted them
#
# ONE READ OF GUARD 2'S EVIDENCE, AND IT NAMES WHO REPORTED. Six places read
# the gates (promote.yml, release.yml, guard4.sh, activate.sh, unaffected.sh,
# preflight.sh) and each carried its own copy of the query. The copies agreed
# on the gate names and on "latest run per gate", and none of them asked who
# had written the result. A check run is a name and a conclusion; any app
# installed with checks: write can post one called `e2e`. A commit status is
# weaker still: any account that can push can post `local/e2e`, and so can a
# workflow that grants itself statuses: write.
#
# So the reporter is pinned here, once:
#
#   check runs   only those written by the app that runs this repository's
#                workflows (GitHub Actions, id 15368 on github.com). Set
#                GATE_APP_ID where that app has another id.
#   local/       only those posted by a person's account. gates/report.sh
#                posts them from a host with a person's token; one posted by
#                a bot did not come from there, and reads as not green.
#
# WHAT THIS DOES NOT ESTABLISH. Every workflow in a repository reports as the
# same app, so a workflow on any branch that grants itself checks: write can
# still post a green `e2e` on any commit, and it will carry the pinned id.
# Pinning the app excludes other apps; it does not tell main's gate.yml from a
# branch's. change/land.sh closes part of that for the releases it lands (the
# change may not alter the process that vouches for it).
#
# Three of the six copies also read only the first page of results, thirty
# check runs, on commits that collect more than that once a few label events
# have re-run things. This reads every page.
#
# Output: a JSON array, the latest result per gate (or per local/ context).
#   gates:  [{name, status, conclusion, started_at}]
#   local:  [{context, state, by}]   state is "not-a-person" where a bot posted last
# Exit: 0 read; 1 the forge could not be read (nothing is printed); 2 usage.
set -eu
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
APP="${GATE_APP_ID:-15368}"
NAMES='^(gate-selftest|lint|test|e2e)$'

mode=gates
if [ "${1:-}" = local ]; then
  mode=local
  shift
fi
sha="${1:?usage: gates.sh [local] <sha>}"
case "$APP" in '' | *[!0-9]*)
  echo "gates.sh: GATE_APP_ID must be a number, got '$APP'" >&2
  exit 2
  ;;
esac

if [ "$mode" = gates ]; then
  # A run with no started_at sorts first, so a run that has started wins.
  raw=$(gh api "repos/$R/commits/$sha/check-runs?per_page=100" --paginate --jq '.check_runs[]') || exit 1
  printf '%s\n' "$raw" | jq -s --argjson app "$APP" --arg names "$NAMES" '
    [.[] | select(.app.id == $app) | select(.name | test($names))]
    | group_by(.name) | map(max_by(.started_at // ""))
    | map({name, status, conclusion, started_at})'
else
  raw=$(gh api "repos/$R/commits/$sha/statuses?per_page=100" --paginate --jq '.[]') || exit 1
  # Latest per context FIRST, then who posted it. A bot's later report does
  # not uncover a person's earlier one, and it does not make the context
  # vanish either: dropping it would let any bot erase a person's red, and
  # the callers count "none failing". It stays, as a state that is not green.
  printf '%s\n' "$raw" | jq -s '
    [.[] | select(.context | startswith("local/"))]
    | group_by(.context) | map(max_by(.created_at // ""))
    | map({context, by: .creator.login,
           state: (if .creator.type == "User" then .state else "not-a-person" end)})'
fi
