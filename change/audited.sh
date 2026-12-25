#!/bin/sh
# audited.sh check  <workflow> <sha>   is main, at <sha>, on record as audited (or as answered)?
# audited.sh ensure <workflow> <sha>   the same; if not, start one run, once, and wait for it.
# audited.sh last   trunk-audit        the commit the latest successful audit names: where the
#                                      next audit starts from.
# audited.sh starts trunk-audit        that commit, then the commits earlier successful audits
#                                      name, newest first, then the anchor: where an audit may
#                                      start when it cannot start from the first.
#
# <workflow> is trunk-audit or main-moved: the two that listen for a push to
# main. A CONTROL THAT IS CONFIGURED IS NOT THEREBY OPERATING (ADR 0009). A
# merge made with a workflow's own token starts no other workflow, so for
# nine landings between 2026-12-15 and 2026-12-23 neither ran, and nothing
# said so. This asks the forge whether the run exists.
#
# A RECORD is a run of .github/workflows/<workflow>.yml on main, started by
# a push or by workflow_dispatch, whose name is "<workflow> <sha>", and which
# succeeded. A run started by a push must also be of that commit. Its
# conclusion says the workflow operated, not that it found nothing: findings
# are on the estate issue.
#
# THE AUDITS JOIN UP, AND THAT IS WHAT "AUDITED" MEANS. An audit does not
# take its start from whoever started it: change/trunk-audit.sh begins at
# the commit the latest successful audit names (`last`, here), so each
# audit covers everything since the one before it, whatever happened in
# between and whether or not anything ran for it. So a commit is audited
# when it lies within what the audits on record have covered, and main has
# not gone back or been rewritten since the latest of them. Asked of the
# forge, with L the commit the latest successful audit names:
#
#   L is the commit                  audited.
#   L is not on main any more        not audited, whatever else is on record:
#                                    main went back, or was rewritten. The
#                                    audit then started begins at L and
#                                    reports it.
#   the commit is behind L           audited: it is inside L's audit. (A merge
#                                    commit, once a later push has been
#                                    audited.)
#   the commit is ahead of L         audited only if it has a successful audit
#                                    of its own. An audit of an earlier
#                                    commit that ran later (an old run tried
#                                    again, two that finished out of order)
#                                    takes nothing away from it.
#
# Before any audit in this form there is none to start from. AUDIT_ANCHOR
# is where the first one starts: 189ef0a, the last commit the audit ran for
# in its earlier form (2026-12-15).
#
# For main-moved there is nothing to join: the record is a successful run
# for <sha>.
#
# ensure, when main at <sha> is not on record:
#   - waits a little for a run started by the push to appear (AUDIT_APPEAR_*:
#     a landing asks about a merge made a second ago);
#   - then, with AUDIT_HEAL=once, starts one with the caller's own token and
#     waits for it to succeed (AUDIT_WAIT_*). workflow_dispatch is one of the
#     two events a workflow's own token may start a run with. With
#     AUDIT_HEAL=never it starts none and prints the command a person can run.
#   - A RUN THAT HAS TO BE STARTED EVERY TIME IS NOT STARTING ITSELF. If the
#     latest AUDIT_HEALS_MAX finished runs on main were all started this way
#     (workflow_dispatch, by the workflows' own account), no further one is
#     started: the control is not operating and a person should see why.
#
# Out, one line. check and ensure: "<push|dispatch|started-here|covered>
# <run url>"; covered is the latest audit's run, for a commit inside it.
# last: "<sha> <record|anchor>". starts: such lines, the anchor's last.
#
# Exit: 0 on record; 5 not on record, with one line on stderr beginning
#       "<workflow> not on record:" and the command a person can run;
#       1 the forge could not be read, or answered in a shape this does not
#       know (a run with no time or no name, a comparison with no status):
#       an answer that cannot be made sense of is not an answer; 2 usage.
set -eu
usage() {
  echo "usage: audited.sh check|ensure trunk-audit|main-moved <sha>, all 40 characters | last|starts trunk-audit" >&2
  echo "       AUDIT_HEAL is once or never" >&2
  exit 2
}
is_commit() {
  case "$1" in '' | *[!0-9a-f]*) return 1 ;; esac
  [ "${#1}" = 40 ]
}
MODE="${1:-}"
W="${2:-}"
SHA="${3:-}"
case "$W" in trunk-audit | main-moved) ;; *) usage ;; esac
case "$MODE" in
  check | ensure)
    [ "$#" = 3 ] || usage
    is_commit "$SHA" || usage
    ;;
  last | starts) [ "$#" = 2 ] && [ "$W" = trunk-audit ] || usage ;;
  *) usage ;;
esac
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
ANCHOR="${AUDIT_ANCHOR:-189ef0a49da8e50bb34a6cdbd12961347c8dec6b}"
HEAL="${AUDIT_HEAL:-once}"
HEALS_MAX="${AUDIT_HEALS_MAX:-3}"
APPEAR="${AUDIT_APPEAR_TRIES:-5}"
APPEAR_NAP="${AUDIT_APPEAR_SLEEP:-6}"
WAIT="${AUDIT_WAIT_TRIES:-18}"
WAIT_NAP="${AUDIT_WAIT_SLEEP:-10}"
UNREAD="${AUDIT_UNREAD_TRIES:-3}"
BOT="${AUDIT_BOT:-github-actions[bot]}"
case "$HEAL" in once | never) ;; *) usage ;; esac
is_commit "$ANCHOR" || usage
short=$(printf '%s' "$SHA" | cut -c1-7)

absent() {
  printf '%s\n' "$W not on record: $1" >&2
  exit 5
}
by_hand() { echo "gh workflow run $W.yml --repo $R --ref main -f after=$SHA"; }

# jq ends with 5 when its program fails on what it was given, and 5 is this
# script's word for "not on record". What the forge sent could not be made
# sense of: that is "could not ask".
sense() {
  jq "$@" || {
    echo "could not make sense of what the forge answered about $W" >&2
    exit 1
  }
}
# Every run of the workflow on main that could be a record, newest first.
# A read that fails is tried again; "could not ask" is never "none".
read_runs() {
  k=0
  while :; do
    k=$((k + 1))
    wrong="the forge refused"
    if listed=$(gh api "repos/$R/actions/workflows/$W.yml/runs?branch=main&per_page=100" \
      --jq '.workflow_runs[]' 2>"$said"); then
      wrong="the answer was not in the shape expected"
      if runs=$(printf '%s\n' "$listed" | jq -s -c --arg p ".github/workflows/$W.yml" '
        if all(.[]; (.id | type) == "number" and (.created_at | type) == "string"
                    and (.display_title | type) == "string" and (.status | type) == "string"
                    and (.event | type) == "string" and (.head_sha | type) == "string"
                    and ((.conclusion | type) == "string" or .conclusion == null))
        then [.[] | select(.head_branch == "main" and .path == $p
                           and (.event == "push" or .event == "workflow_dispatch"))]
             | sort_by(.created_at, .id) | reverse
        else error("a run is not in the shape expected") end' 2>/dev/null); then
        return 0
      fi
    fi
    [ "$k" -lt "$UNREAD" ] || {
      heard=$(grep -v -e '^hint:' -e '^  ' "$said" 2>/dev/null | tail -1 | cut -c1-200)
      echo "could not read the runs of $W on main, $k times: $wrong${heard:+ ($heard)}" >&2
      exit 1
    }
    sleep "$APPEAR_NAP"
  done
}
# The commits successful records name, the latest first, each once. A run's
# name is trusted for its commit only as far as the forge can vouch for it:
# a run started by a push must be of the commit it names.
records() {
  printf '%s' "$runs" | sense -r --arg w "$W" '
    reduce (.[] | select(.conclusion == "success")
                | select(.display_title | test("^" + $w + " [0-9a-f]{40}$"))
                | (.display_title | sub("^" + $w + " "; "")) as $c
                | select(.event != "push" or .head_sha == $c) | $c) as $c
      ([]; if index($c) then . else . + [$c] end) | .[]'
}
# The commit the latest successful record names, or nothing.
latest() {
  named=$(records) || exit 1
  printf '%s\n' "$named" | head -1
}
# Of the runs, the ones for this commit.
mine() {
  printf '%s' "$runs" | sense -c --arg t "$W $SHA" --arg s "$SHA" \
    '[.[] | select(.display_title == $t and (.event != "push" or .head_sha == $s))]'
}
# How the second of two commits stands to the first, as the forge compares
# them: identical, ahead, behind or diverged; or gone, when the forge does
# not know one of them (404). A read that fails, that way or any other, is
# tried again: a 404 that stays is "gone", anything else "could not ask".
relation() { # relation <base> <head>
  k=0
  while :; do
    k=$((k + 1))
    if rel=$(gh api "repos/$R/compare/$1...$2" --jq .status 2>"$said"); then
      # Only the four words the forge has for it are an answer.
      case "$rel" in
        identical | ahead | behind | diverged)
          echo "$rel"
          return 0
          ;;
      esac
      : >"$said"
    fi
    [ "$k" -lt "$UNREAD" ] || break
    sleep "$APPEAR_NAP"
  done
  # Asked as often as anything else is, and still not known to the forge.
  if grep -q 'HTTP 404' "$said"; then
    echo gone
    return 0
  fi
  heard=$(grep -v -e '^hint:' -e '^  ' "$said" 2>/dev/null | tail -1 | cut -c1-200)
  echo "could not read how $(printf '%s' "$2" | cut -c1-7) stands to $(printf '%s' "$1" | cut -c1-7), $k times${heard:+ ($heard)}" >&2
  return 1
}
# success, covered, running, failed, none; and elsewhere: the latest
# successful audit is of a commit main no longer includes, or one this
# commit does not share a line with. See the table at the top.
state() {
  newest=$(latest)
  if [ "$W" != trunk-audit ] || [ "$newest" = "$SHA" ]; then
    printf '%s' "$1" | sense -r '
      if any(.[]; .conclusion == "success") then "success"
      elif any(.[]; .status != "completed") then "running"
      elif length > 0 then "failed" else "none" end'
    return
  fi
  # A commit with a successful record of its own is not waiting for a
  # second run of it that happens to be queued.
  own=$(printf '%s' "$1" | sense -r '
    if any(.[]; .conclusion == "success") then "success"
    elif any(.[]; .status != "completed") then "running"
    elif length > 0 then "failed" else "none" end')
  if [ "$own" = running ] || [ -z "$newest" ]; then
    echo "$own"
    return
  fi
  # Main has left the line of the latest audit, and a run for this commit
  # is under way: that run is the one that will say so, and it is waited
  # for, whatever older record the commit has.
  away=elsewhere
  [ "$(printf '%s' "$1" | sense -r 'any(.[]; .status != "completed")')" != true ] || away=running
  kept=$(relation "$newest" main) || return 1
  case "$kept" in
    identical | ahead) ;;
    *)
      echo "$away"
      return
      ;;
  esac
  stands=$(relation "$SHA" "$newest") || return 1
  case "$stands" in
    identical | ahead) echo covered ;;
    behind) echo "$own" ;;
    *) echo "$away" ;;
  esac
}
newest_ok() { # the address of the newest successful run for this commit: the one started here, when one was
  printf '%s' "$1" | sense -r '[.[] | select(.conclusion == "success")] | first | .html_url'
}
found() { # "<push|dispatch> <url>": the push's successful run if it has one, else the newest
  printf '%s' "$1" | sense -r '[.[] | select(.conclusion == "success")]
    | ((map(select(.event == "push")) | first) // first)
    | (if .event == "push" then "push" else "dispatch" end) + " " + .html_url'
}
covering() { # "covered <url>": the latest successful audit's run
  printf '%s' "$runs" | sense -r --arg t "$W $(latest)" \
    '[.[] | select(.conclusion == "success" and .display_title == $t)] | first | "covered " + .html_url'
}
why() { # what the record lacks, in words, for the state given
  case "$1" in
    elsewhere) echo "the latest successful audit on main is of $(latest | cut -c1-7), which main no longer includes or which $short does not follow: main went back, or was rewritten, since that audit" ;;
    *) echo "no successful run of $W for $short on main ($1)" ;;
  esac
}

said=$(mktemp) || {
  echo "no file could be made to keep the forge's words in" >&2
  exit 1
}
trap 'rm -f "$said" 2>/dev/null' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
read_runs
if [ "$MODE" = last ] || [ "$MODE" = starts ]; then
  from=$(records)
  {
    [ -z "$from" ] || printf '%s\n' "$from" | sed 's/$/ record/'
    echo "$ANCHOR anchor"
  } | if [ "$MODE" = last ]; then head -1; else cat; fi
  exit 0
fi
have=$(mine)
st=$(state "$have")
answer() { # the line for a commit that is on record
  if [ "$st" = covered ]; then covering; else found "$have"; fi
}
if [ "$st" = success ] || [ "$st" = covered ]; then
  answer
  exit 0
fi
[ "$MODE" = ensure ] || absent "$(why "$st"). A person can start one: $(by_hand)"

# A run started by the push may not be listed yet.
i=1
while [ "$st" = none ] && [ "$i" -lt "$APPEAR" ]; do
  i=$((i + 1))
  sleep "$APPEAR_NAP"
  read_runs
  have=$(mine)
  st=$(state "$have")
done
if [ "$st" = success ] || [ "$st" = covered ]; then
  answer
  exit 0
fi

started=0
# How many runs for this commit there were before one is started here: one
# that had already finished is not the answer of the one started now.
earlier=$(printf '%s' "$have" | sense 'length')
if [ "$st" != running ]; then
  [ "$HEAL" != never ] ||
    absent "$(why "$st"), and none is started at this look (AUDIT_HEAL=never). A person can start one: $(by_hand)"
  streak=$(printf '%s' "$runs" | sense --arg bot "$BOT" --argjson n "$HEALS_MAX" '
    [.[] | select(.status == "completed")] | .[:$n]
    | length == $n and all(.[]; .event == "workflow_dispatch" and (.triggering_actor.login // $bot) == $bot)')
  [ "$streak" != true ] ||
    absent "the last $HEALS_MAX runs of $W on main were all started by a landing, not by a push: it does not start itself, and no further one is started here. A person can start one: $(by_hand)"
  err=$(gh workflow run "$W.yml" --repo "$R" --ref main -f after="$SHA" 2>&1 >/dev/null) ||
    absent "could not start $W on main for $short: $(printf '%s\n' "$err" | grep -v -e '^hint:' -e '^  ' | head -1). A person can start one: $(by_hand)"
  started=1
fi

# Wait for it, whoever started it.
i=0
while :; do
  i=$((i + 1))
  read_runs
  have=$(mine)
  st=$(state "$have")
  count=$(printf '%s' "$have" | sense 'length')
  # How the newest run for this commit ended, if it has: the one started
  # here, when there are more of them than there were.
  ended=$(printf '%s' "$have" | sense -r 'first | if . == null or .status != "completed" then "" else .conclusion end')
  case "$st" in
    success | covered)
      if [ "$started" = 1 ] && [ "$st" = success ]; then
        echo "started-here $(newest_ok "$have")"
      else
        answer
      fi
      exit 0
      ;;
    failed | elsewhere)
      if [ "$started" = 0 ] || { [ "$count" -gt "$earlier" ] && [ -n "$ended" ]; }; then
        [ "$ended" != success ] ||
          absent "$(why elsewhere). A person can start one: $(by_hand)"
        absent "the run of $W for $short failed: $(printf '%s' "$have" | sense -r 'first | .html_url'). A person can start another: $(by_hand)"
      fi
      ;;
  esac
  case "$st" in
    running) late="has not finished" ;;
    elsewhere | failed) late="started here has not appeared" ;;
    *) late="never appeared" ;;
  esac
  [ "$i" -lt "$WAIT" ] ||
    absent "the run of $W for $short $late after $((WAIT * WAIT_NAP)) seconds. A person can start one: $(by_hand)"
  sleep "$WAIT_NAP"
done
