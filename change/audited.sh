#!/bin/sh
# audited.sh check  <workflow> <sha>            is a successful run of it for <sha> on main's record?
# audited.sh ensure <workflow> <sha> [before]   the same; if none, start one, once, and wait for it.
#
# <workflow> is trunk-audit or main-moved: the two that listen for a push to
# main. A CONTROL THAT IS CONFIGURED IS NOT THEREBY OPERATING (ADR 0009). A
# merge made with a workflow's own token starts no other workflow, so for
# nine landings between 2026-12-15 and 2026-12-23 neither ran, and nothing
# said so. This asks the forge whether the run exists.
#
# THE RECORD is a run of .github/workflows/<workflow>.yml on main, started
# by a push or by workflow_dispatch, whose name is "<workflow> <sha>", and
# which succeeded. A run started by a push must also be of that commit. A
# run started by hand names its commit itself, which is why trunk-audit.yml
# refuses a commit that is not on main. Its conclusion says the audit
# operated, not that it found nothing: findings are on the estate issue.
#
# ensure, when there is no such run:
#   - waits a little for one started by the push to appear (AUDIT_APPEAR_*:
#     a landing asks about a merge made a second ago);
#   - then, unless AUDIT_HEAL=never, starts one with the caller's own token
#     and waits for it to succeed (AUDIT_WAIT_*). workflow_dispatch is one
#     of the two events a workflow's own token may start a run with. For
#     trunk-audit the range starts at [before], or at the commit the latest
#     successful audit names; with neither, a person names the range.
#   - A RUN THAT HAS TO BE STARTED EVERY TIME IS NOT STARTING ITSELF. If the
#     latest AUDIT_HEALS_MAX finished runs on main were all started this way
#     (workflow_dispatch, by the workflows' own account), no further one is
#     started: the control is not operating and a person should see why.
#
# Out, one line: "<push|dispatch|started-here> <run url>".
#
# Exit: 0 on record; 5 not on record, with one line on stderr beginning
#       "<workflow> not on record:" and, where one would help, the command a
#       person can run; 1 the forge could not be read; 2 usage.
set -eu
usage() {
  echo "usage: audited.sh check|ensure trunk-audit|main-moved <sha> [before]" >&2
  exit 2
}
MODE="${1:-}"
W="${2:-}"
SHA="${3:-}"
BEFORE="${4:-}"
case "$MODE" in check | ensure) ;; *) usage ;; esac
case "$W" in trunk-audit | main-moved) ;; *) usage ;; esac
commit() { printf '%s' "$1" | grep -Eq '^[0-9a-f]{40}$'; }
commit "$SHA" || usage
[ -z "$BEFORE" ] || commit "$BEFORE" || usage
[ "$MODE" = ensure ] || [ -z "$BEFORE" ] || usage
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
HEAL="${AUDIT_HEAL:-once}"
HEALS_MAX="${AUDIT_HEALS_MAX:-3}"
APPEAR="${AUDIT_APPEAR_TRIES:-5}"
APPEAR_NAP="${AUDIT_APPEAR_SLEEP:-6}"
WAIT="${AUDIT_WAIT_TRIES:-30}"
WAIT_NAP="${AUDIT_WAIT_SLEEP:-10}"
UNREAD="${AUDIT_UNREAD_TRIES:-3}"
BOT="${AUDIT_BOT:-github-actions[bot]}"
short=$(printf '%s' "$SHA" | cut -c1-7)

absent() {
  printf '%s\n' "$W not on record: $1" >&2
  exit 5
}
by_hand() {
  if [ "$W" = trunk-audit ]; then
    echo "gh workflow run trunk-audit.yml --repo $R --ref main -f before=${1:-<the last commit of main that was audited>} -f after=$SHA"
  else
    echo "gh workflow run main-moved.yml --repo $R --ref main -f after=$SHA"
  fi
}

# Every run of the workflow on main that could be the record, newest first.
# A read that fails is tried again; "could not ask" is never "none".
read_runs() {
  k=0
  while :; do
    k=$((k + 1))
    if listed=$(gh api "repos/$R/actions/workflows/$W.yml/runs?branch=main&per_page=100" \
      --jq '.workflow_runs[]' 2>/dev/null); then
      runs=$(printf '%s\n' "$listed" | jq -s -c --arg p ".github/workflows/$W.yml" '
        [.[] | select(.head_branch == "main" and .path == $p
                      and (.event == "push" or .event == "workflow_dispatch"))]
        | sort_by(.created_at) | reverse')
      return 0
    fi
    [ "$k" -lt "$UNREAD" ] || {
      echo "could not read the runs of $W on main, $k times" >&2
      exit 1
    }
    sleep "$APPEAR_NAP"
  done
}
# Of those, the ones for this commit.
mine() {
  printf '%s' "$runs" | jq -c --arg t "$W $SHA" --arg s "$SHA" \
    '[.[] | select(.display_title == $t and (.event != "push" or .head_sha == $s))]'
}
state() { # success, running, failed or none
  printf '%s' "$1" | jq -r '
    if any(.[]; .conclusion == "success") then "success"
    elif any(.[]; .status != "completed") then "running"
    elif length > 0 then "failed" else "none" end'
}
found() { # "<push|dispatch> <url>" of the successful one
  printf '%s' "$1" | jq -r '[.[] | select(.conclusion == "success")] | first
    | (if .event == "push" then "push" else "dispatch" end) + " " + .html_url'
}

read_runs
have=$(mine)
st=$(state "$have")
if [ "$st" = success ]; then
  found "$have"
  exit 0
fi
[ "$MODE" = ensure ] ||
  absent "no successful run of $W for $short on main ($st). A person can start one: $(by_hand "$BEFORE")"

# A run started by the push may not be listed yet.
i=1
while [ "$st" = none ] && [ "$i" -lt "$APPEAR" ]; do
  i=$((i + 1))
  sleep "$APPEAR_NAP"
  read_runs
  have=$(mine)
  st=$(state "$have")
done
if [ "$st" = success ]; then
  found "$have"
  exit 0
fi

started=0
# How many runs for this commit there were before one is started here: one
# that had already failed is not the answer of the one started now.
earlier=$(printf '%s' "$have" | jq 'length')
if [ "$st" != running ]; then
  # Where an audit would start from: the commit the latest successful one
  # names. Worked out first, so that the command a person is given is whole.
  if [ "$W" = trunk-audit ] && [ -z "$BEFORE" ]; then
    BEFORE=$(printf '%s' "$runs" | jq -r '
      [.[] | select(.conclusion == "success") | .display_title
       | select(test("^trunk-audit [0-9a-f]{40}$")) | sub("^trunk-audit "; "")] | first // empty')
  fi
  [ "$HEAL" != never ] ||
    absent "no successful run of $W for $short on main ($st), and this landing starts none (AUDIT_HEAL=never). A person can start one: $(by_hand "$BEFORE")"
  streak=$(printf '%s' "$runs" | jq --arg bot "$BOT" --argjson n "$HEALS_MAX" '
    [.[] | select(.status == "completed")] | .[:$n]
    | length == $n and all(.[]; .event == "workflow_dispatch" and .triggering_actor.login == $bot)')
  [ "$streak" != true ] ||
    absent "the last $HEALS_MAX runs of $W on main were all started by a landing, not by a push: it does not start itself, and no further one is started here. A person can start one: $(by_hand "$BEFORE")"
  if [ "$W" = trunk-audit ]; then
    [ -n "$BEFORE" ] ||
      absent "no successful run of trunk-audit for $short on main, and no earlier one names a commit to audit from. A person names the range: $(by_hand)"
    [ "$BEFORE" != "$SHA" ] || absent "the audit to start from is of $short itself, and it is not on record"
    err=$(gh workflow run trunk-audit.yml --repo "$R" --ref main -f before="$BEFORE" -f after="$SHA" 2>&1 >/dev/null) ||
      absent "could not start trunk-audit on main for $short: $(printf '%s\n' "$err" | head -1). A person can start one: $(by_hand "$BEFORE")"
  else
    err=$(gh workflow run main-moved.yml --repo "$R" --ref main -f after="$SHA" 2>&1 >/dev/null) ||
      absent "could not start main-moved on main for $short: $(printf '%s\n' "$err" | head -1). A person can start one: $(by_hand)"
  fi
  started=1
fi

# Wait for it, whoever started it.
i=0
while :; do
  i=$((i + 1))
  read_runs
  have=$(mine)
  st=$(state "$have")
  case "$st" in
    success)
      if [ "$started" = 1 ]; then
        echo "started-here $(found "$have" | cut -d' ' -f2-)"
      else
        found "$have"
      fi
      exit 0
      ;;
    failed)
      if [ "$started" = 0 ] || [ "$(printf '%s' "$have" | jq 'length')" -gt "$earlier" ]; then
        absent "the run of $W for $short failed: $(printf '%s' "$have" | jq -r 'first | .html_url'). A person can start another: $(by_hand "$BEFORE")"
      fi
      ;;
  esac
  [ "$i" -lt "$WAIT" ] ||
    absent "the run of $W for $short $(if [ "$st" = running ]; then echo "has not finished"; else echo "never appeared"; fi) after $((WAIT * WAIT_NAP)) seconds. A person can start one: $(by_hand "$BEFORE")"
  sleep "$WAIT_NAP"
done
