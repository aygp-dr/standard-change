#!/bin/sh
# land.sh skip <pr> <head> <run> <attempt>    release:skip: nothing to release, so merge
# land.sh start <pr> <head> <run> <attempt>   release:start: approve, merge, post the PIR
#
# THE SECOND IDENTITY ACTS HERE, AND THIS RUNS FROM MAIN (ADR 0007). The
# approval and the merge used to be steps of release.yml, which runs on the
# pull request's label event. A workflow started by a pull request event is
# read from the pull request, so the file that received the second identity's
# token was whatever the branch said it was. land.yml is started on main
# instead, which lets the token live in an environment only main may use.
#
# That moves the question rather than answering it. Anyone who can start a
# workflow can start land.yml and name any pull request, and so can a workflow
# on a branch. So nothing the caller says is believed: the pull request, the
# head and the run are names of things to look up, and every fact is read
# from the forge's own record.
#
#   the change               open, not a draft, from this repository, to
#                            main, and at the head named.
#   the run that heard it    release.yml, started by a pull request event on
#                            that head and branch, STILL RUNNING, with the
#                            job that hands over in progress in the attempt
#                            named, and run by the account that started it.
#                            A label can sit on a change for days and says
#                            nothing about which build it was said of; the
#                            run does. A finished run lands nothing, and
#                            one run again lands only if its starter ran it
#                            again. This is read twice: first, and again
#                            just before acting.
#   a person said the word   the last label the run's starter added before
#                            the run was created is the verb, added no more
#                            than a minute before it, by a person's account
#                            that may write here. The change's base has not
#                            been changed since. A workflow's token is a
#                            bot, and its label events start no run.
#   the gates passed on it   change/gates.sh: all four, green, reported by
#                            the app that runs this repository's workflows.
#
# and for release:start, where the run also vouches for the estates:
#
#   the estates were green   claim, staging and production each succeeded,
#                            once, in the attempt named.
#   it ran main's process    the change alters nothing under .github/,
#                            change/ or gates/, nothing in router/ but the
#                            generated routes.json, and not the Makefile. A
#                            run started by a pull request executes the pull
#                            request's copy of all of these, so a change to
#                            them vouches for itself. Such a change lands by
#                            release:skip.
#
# and for release:skip, where a person says the estate is untouched:
#
#   the diff agrees          nothing in an app's directory, shared/ or
#                            external/mock/ (what the labeller derives app:*
#                            from), unless a person said labeler:skip. The
#                            app:* labels say the same, but a label can be
#                            removed by anything that can write to the change.
#
# WHAT THIS DOES NOT ESTABLISH.
# - This script is main's, and so is everything it calls. Whatever can change
#   main can change what runs with the token. A workflow on a branch that
#   grants itself contents: write can push to main unless a rule on main
#   stops it; that rule is a setting, not something this file can check.
# - Every workflow in a repository acts as the same app. A workflow on a
#   branch that grants itself checks: write can post four green gates on any
#   commit, and they carry the pinned app.
# - A release run executes the code it releases in the same job as the smoke
#   that judges it. The process rule keeps a change from rewriting its judge
#   in the open; it is not a sandbox.
# - release:skip on a change to the process is a person's word and the gates
#   that change itself defines. Its run is also that change's own copy of
#   release.yml: one that listens to more than label events gets runs from
#   the person's other activity, and only the one-minute window stands
#   between such a run and a push made after the word.
# - That the one who approves is not the one who asked. The second identity
#   may not be the change's author; it may be the account that said the word.
#
# THE APPROVAL IS REQUIRED, NOT REPORTED (ADR 0008). With no token for the
# second identity the merge used to be made anyway, by the workflow's own
# token, and the PIR said no approval was recorded. Now change/approve.sh is
# asked whether the approval can be made as soon as a person's word is
# established, and makes it and reads it back from the forge before the
# merge. If that control did not operate, the change is told why, nothing
# is merged, and the exit code is 5. What did operate is printed, one line
# a control, and is in the PIR.
#
# WHAT IS STACKED ON THE CHANGE IS POINTED AT MAIN FIRST, for both verbs, here,
# with the workflow's own token, once every check has passed and before
# anything is approved or merged (change/retarget.sh). The merge deletes the
# change's branch and the forge closes whatever is still based on it. What
# was moved or left is said on the change at once, so it is on record whether
# or not the landing then succeeds. The run is then read again: the approval
# still follows a look at the run that is one step old, not two.
#
# WHAT REACHES MAIN IS AUDITED, AND THE AUDIT IS LOOKED FOR (ADR 0009).
# Before anything is moved, main's head must be audited: it must lie
# within what the audits on main's record have covered, with main not gone
# back or rewritten since the latest of them. An audit that is missing is
# started here once, and if that does not produce it nothing lands (exit
# 5). It is asked again of main's head, as it is by then, once the gates
# are in and still before anything is moved; that time none is started.
# After the merge the same
# is asked for the merge commit, for trunk-audit and for main-moved, and
# what was found is printed and said on the change (change/audited.sh).
#
# Exit: 0 landed; 3 refused; 4 gates not green, or not reported in time;
#       5 a control did not operate, or cannot: the second identity's
#       approval, or the audit of main's head;
#       1 the forge could not be read, a pull request of this repository
#       stacked on the change could not be pointed at main, or the merge
#       failed; 2 usage. For skip, change/unaffected.sh's own codes pass
#       through (1, 2, 3, 4, 5).
set -eu
usage() {
  echo "usage: land.sh skip|start <pr> <head> <run> <attempt>" >&2
  exit 2
}
VERB="${1:-}"
PR="${2:-}"
HEAD="${3:-}"
RUN="${4:-}"
ATTEMPT="${5:-}"
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
export GH_REPO="$R"
cd "$(dirname "$0")/.."

# What a release run executes from the pull request before it gives a
# verdict: the labeller's control-plane paths (change/label-owners.tsv), the
# scripts in router/ (ephemeral.sh and the gates run router/generate.sh
# first, and ports.sh starts router/server.js), and the Makefile.
# router/routes.json is generated from the apps and changes with them.
PROCESS='^(\.github|change|gates|router)/|^Makefile$'
GENERATED='^router/routes\.json$'
# What the labeller derives app:* from (.github/labeler.yml).
ESTATE='^apps/[^/]+/|^shared/|^external/mock/'
# How many seconds after a label event its run may be created and still be
# its answer. Observed: three to four.
WINDOW="${LAND_WORD_WINDOW:-60}"
TRIES="${LAND_WAIT_TRIES:-90}"
NAP="${LAND_WAIT_SLEEP:-20}"

number() { case "$1" in '' | *[!0-9]*) return 1 ;; esac }
case "$VERB" in skip | start) ;; *) usage ;; esac
number "$PR" || usage
# Forty hexadecimal characters and nothing else, not a line of them among others.
is_commit() {
  case "$1" in '' | *[!0-9a-f]*) return 1 ;; esac
  [ "${#1}" = 40 ]
}
is_commit "$HEAD" || usage
number "$RUN" || usage
number "$ATTEMPT" || usage
short=$(printf '%s' "$HEAD" | cut -c1-7)

refuse() {
  echo "refused: $1" >&2
  exit 3
}
unreadable() {
  echo "could not read $1 from the forge" >&2
  exit 1
}
# Said on the pull request only once a person's word is established: before
# that, nobody is waiting for an answer there.
tell() { gh pr comment "$PR" --repo "$R" --body "$1" >/dev/null 2>&1 || true; }
# The second identity's acts. There is no other token to fall back to: by
# the time anything is done in its name, change/approve.sh has shown that
# the token is there and whose it is.
as_second() { GH_TOKEN="$APPROVER_TOKEN" "$@"; }
# What operated, one line a control, in the run's log and its summary.
control() {
  echo "control $1: operated: $2"
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || echo "- **$1**: $2" >>"$GITHUB_STEP_SUMMARY"
}
# A control did not operate, or cannot: the change is told, nothing is
# merged, and the code is the asked script's (5, or 1 if the forge could not
# be read).
idle() { # idle <approval|audit> <exit code> <the script's words> <what was done so far>
  why=$(printf '%s\n' "$3" | tail -1)
  case "$1" in
    approval) what="the second identity's approval" ;;
    *) what="the audit of what reaches \`main\`" ;;
  esac
  # 1 is "could not ask": whether it operated was not learned. That is a
  # refusal all the same, and it is not called a control that did not run.
  did="it did not operate"
  [ "$2" != 1 ] || did="whether it operated could not be learned from the forge"
  tell "Not landed: $what is a control on this path, and $did. $4

- $why

It is required for \`release:$VERB\`; it is not waived by the gates or by the release run."
  echo "not landed: $why" >&2
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || echo "- **$1**: NOT OPERATING: $why" >>"$GITHUB_STEP_SUMMARY"
  exit "$2"
}
idle_approval() { idle approval "$@"; }
# AFTER THE MERGE: main has moved, and two workflows listen for that
# (trunk-audit, main-moved). A merge made with a token that starts no
# workflow would leave both silent, so each is looked for on main's record
# for the merge commit and, if it is not there, started once and waited for
# (change/audited.sh). The change is merged by now and stays merged: what
# was found is printed, and said on the change unless both were started by
# the push as they should be. If the audit is not on record, the next
# landing finds main's head unaudited and deals with it before it does
# anything else.
after_merge() {
  # Only a merged change has a merge commit: before the merge that field
  # holds a commit the forge made to try the merge, which is on no branch.
  merged=$(gh api "repos/$R/pulls/$PR" --jq 'if .merged == true then .merge_commit_sha // empty else empty end' 2>/dev/null) || merged=''
  rows=''
  usual=1
  for w in trunk-audit main-moved; do
    rc=0
    if ! is_commit "$merged"; then
      rc=1
      got="could not read the merge commit of #$PR from the forge"
    elif [ "$w" = trunk-audit ]; then
      got=$(AUDIT_WAIT_TRIES="${AUDIT_AFTER_TRIES:-12}" ./change/audited.sh ensure trunk-audit "$merged" 2>&1) || rc=$?
    else
      got=$(AUDIT_WAIT_TRIES="${AUDIT_AFTER_TRIES:-12}" ./change/audited.sh ensure main-moved "$merged" 2>&1) || rc=$?
    fi
    got=$(printf '%s\n' "$got" | tail -1)
    if [ "$rc" = 0 ]; then
      control "$w" "$(printf '%s' "$merged" | cut -c1-7): ${got%% *}, ${got#* }"
      case "$got" in
        push\ *) rows="$rows
| \`$w\` | on record, started by the push: ${got#* } |" ;;
        covered\ *) rows="$rows
| \`$w\` | on record, inside a later audit of \`main\`: ${got#* } |" ;;
        *)
          usual=0
          rows="$rows
| \`$w\` | on record, but the push did not start it (${got%% *}): ${got#* } |"
          ;;
      esac
    else
      usual=0
      echo "::error::after the merge: $got"
      [ -z "${GITHUB_STEP_SUMMARY:-}" ] || echo "- **$w**: NOT ON RECORD: $got" >>"$GITHUB_STEP_SUMMARY"
      rows="$rows
| \`$w\` | NOT ON RECORD: $got |"
    fi
  done
  [ "$usual" = 1 ] || tell "## After the merge

\`main\` moved to \`$(printf '%s' "${merged:-unknown}" | cut -c1-7)\`. Two workflows answer that, and a push should start both.

| | |
|---|---|$rows

A landing does not go ahead while \`main\`'s head has no audit on record."
}
# What is stacked on the change, pointed at main: the workflow's own act, not
# the second identity's. Said on the change whatever happens next. If the
# forge will not let it be done, that is not a person's refusal and not a
# verdict on the change: exit 1, nothing approved, nothing merged.
move_stacked() {
  rc=0
  stacked=$(./change/retarget.sh "$(field .headRefName)" main 2>&1) || rc=$?
  if [ "$rc" != 0 ]; then
    tell "Not landed: what is stacked on this change could not be made ready for the merge, which deletes this branch and closes whatever is still based on it.

$(printf '%s\n' "$stacked" | sed 's/^/- /')"
    printf 'not merged: what is stacked on #%s could not be made ready\n%s\n' "$PR" "$stacked" >&2
    exit 1
  fi
  [ -z "$stacked" ] || tell "What is stacked on this change, ahead of the merge:

$(printf '%s\n' "$stacked" | sed 's/^/- /')"
}

# --- from main --------------------------------------------------------------
[ "${GITHUB_REF:-}" = refs/heads/main ] ||
  refuse "land runs from main only, and this is '${GITHUB_REF:-no ref}'"

# --- the change, as the forge has it ------------------------------------------
field() { printf '%s' "$j" | jq -r "$1"; }
# A label is on the change if a label has exactly that name. Joining the
# names with spaces and looking for " name " also finds a label CALLED
# "x release:skip y".
has_label() { printf '%s' "$j" | jq -e --arg l "$1" '.labels | any(.name == $l)' >/dev/null; }
# Read at once, and for release:skip read AGAIN after the wait for the gates:
# a change can be pointed at another branch while this waits.
read_change() {
  j=$(gh pr view "$PR" --repo "$R" \
    --json state,isDraft,headRefOid,headRefName,baseRefName,isCrossRepository,labels,changedFiles) ||
    unreadable "#$PR"
  [ "$(field .state)" = OPEN ] || refuse "#$PR is not open"
  [ "$(field .baseRefName)" = main ] || refuse "#$PR is not a change to main"
  [ "$(field .isCrossRepository)" = false ] || refuse "#$PR comes from another repository"
  [ "$(field .isDraft)" = false ] || refuse "#$PR is a draft"
  [ "$(field .headRefOid)" = "$HEAD" ] ||
    refuse "#$PR is at $(field .headRefOid | cut -c1-7), not at $short: the head moved"
}
read_change
if [ "$VERB" = skip ]; then
  has_label release:skip || refuse "release:skip is not on #$PR"
  handing=skip
else
  has_label release:started || refuse "no release:started on #$PR: no release is in flight"
  handing=land
fi

# --- the run that heard the word ----------------------------------------------
runf() { printf '%s' "$run" | jq -r "$1"; }
# One word per job of that name: its conclusion, or its status while it has none.
job() {
  printf '%s\n' "$jobs" | jq -s -r --arg n "$1" \
    '[.[] | select(.name == $n) | .conclusion // .status] | join(",")'
}
# live: the run is not over, and the job that hands over is running in the
# attempt named. Read at once, and read AGAIN just before anything is
# approved or merged: release:skip can wait half an hour for the gates, and
# a person who cancels the run in that time has taken the word back.
live() {
  run=$(gh api "repos/$R/actions/runs/$RUN") || unreadable "run $RUN"
  [ "$(runf .run_attempt)" = "$ATTEMPT" ] ||
    refuse "run $RUN is at attempt $(runf .run_attempt), not $ATTEMPT"
  [ "$(runf .status)" != completed ] ||
    refuse "run $RUN is over: a finished run lands nothing"
  jobs=$(gh api "repos/$R/actions/runs/$RUN/attempts/$ATTEMPT/jobs?per_page=100" \
    --paginate --jq '.jobs[]') || unreadable "the jobs of run $RUN"
  got=$(job "$handing")
  [ "$got" = in_progress ] ||
    refuse "run $RUN attempt $ATTEMPT: the $handing job is '${got:-absent}', not in progress, so this is not that run handing over"
}
live
[ "$(runf .path)" = .github/workflows/release.yml ] ||
  refuse "run $RUN is $(runf .path), not the release"
[ "$(runf .event)" = pull_request ] ||
  refuse "run $RUN was started by $(runf .event), not by this change's label"
[ "$(runf .head_sha)" = "$HEAD" ] ||
  refuse "run $RUN released $(runf .head_sha | cut -c1-7), not $short"
[ "$(runf .head_branch)" = "$(field .headRefName)" ] ||
  refuse "run $RUN is for the branch $(runf .head_branch), not this change's"
# A run can be run again, and keeps its starter and its creation time when
# it is. Only the starter running it again is the starter asking again.
[ "$(runf .triggering_actor.login)" = "$(runf .actor.login)" ] ||
  refuse "run $RUN was run again by $(runf .triggering_actor.login), not by $(runf .actor.login) who started it"

# --- a person said the word, and this run is its answer -----------------------
read_events() {
  events=$(gh api "repos/$R/issues/$PR/events?per_page=100" --paginate --jq '.[]') ||
    unreadable "the events of #$PR"
  events=$(printf '%s\n' "$events" | jq -s -c .)
}
read_events
ev() { printf '%s' "$events" | jq -r "$@"; }
may_write() {
  role=$(gh api "repos/$R/collaborators/$1/permission" --jq .permission 2>/dev/null) || role=none
  case "$role" in admin | write) return 0 ;; *) return 1 ;; esac
}
# The last label the run's starter added, at or before the run was created.
# Every label event starts a release.yml run, so a run only answers the verb
# if the verb is that label.
word=$(ev -c --arg who "$(runf .actor.login)" --arg at "$(runf .created_at)" --arg l "release:$VERB" '
  [.[] | select(.event == "labeled" and .actor.login == $who and .created_at <= $at)] as $mine
  | ($mine | map(.created_at) | max) as $last
  | [$mine[] | select(.created_at == $last and .label.name == $l)] | first // {}')
who=$(printf '%s' "$word" | jq -r '.actor.login // empty')
said=$(printf '%s' "$word" | jq -r '.created_at // empty')
[ -n "$who" ] || refuse "nobody said release:$VERB on #$PR for run $RUN"
[ "$(printf '%s' "$word" | jq -r '.actor.type // empty')" = User ] ||
  refuse "release:$VERB on #$PR was added by $who, which is not a person's account"
may_write "$who" || refuse "release:$VERB on #$PR was added by $who, who may not write here"
gap=$(jq -n --arg a "$said" --arg b "$(runf .created_at)" '($b | fromdateiso8601) - ($a | fromdateiso8601)') ||
  refuse "the times of the word and of run $RUN could not be read"
[ "$gap" -le "$WINDOW" ] ||
  refuse "run $RUN was created ${gap}s after release:$VERB was said; it is not that word's run"
# release:skip stays on the change. If the label was added again after the
# word, by anyone, the label that is on the change is not the person's.
# Asked now, and again after the wait for the gates.
not_said_again() {
  later=$(ev --arg at "$said" \
    '[.[] | select(.event == "labeled" and .label.name == "release:skip" and .created_at > $at)] | length')
  [ "$later" = 0 ] || refuse "release:skip was added to #$PR again after $who said it; say it again"
}
[ "$VERB" != skip ] || not_said_again
# A run started while the change pointed at another base merged that base's
# copy of the workflow, not main's.
moved=$(ev --arg at "$said" '[.[] | select(.event == "base_ref_changed" or .event == "automatic_base_change_succeeded")
  | select(.created_at >= $at)] | length')
[ "$moved" = 0 ] || refuse "the base of #$PR was changed after release:$VERB was said; say it again"
control word "release:$VERB said by $who at $said, ${gap}s before run $RUN"

# --- can the second identity approve it? ----------------------------------------
# Asked now: a person is waiting for an answer, release:skip may wait half an
# hour for the gates, and nothing stacked on the change has been moved yet.
# The token comes from the workflow and from nowhere else. change/approve.sh
# will look in a host's keychain when it is not in Actions; the merge below
# would not, and would be made with whatever token is lying about.
[ -n "${APPROVER_TOKEN:-}" ] ||
  idle_approval 5 "approval control not operating: no credential for the second identity here: change/land.sh takes it from APPROVER_TOKEN and nowhere else" "Nothing was moved, approved or merged."
rc=0
able=$(./change/approve.sh check "$PR" 2>&1) || rc=$?
[ "$rc" = 0 ] || idle_approval "$rc" "$able" "Nothing was moved, approved or merged."

# --- has what is on main been audited? ----------------------------------------
# main's head, as it is now, must be audited (change/audited.sh says what
# that means). If it is not, an audit is started here, once, and waited
# for; if that does not produce it, nothing lands (ADR 0009). Where that
# audit starts is not this script's to say. The
# landing does not vouch for itself by this: the audit is another workflow,
# and what it finds goes to the estate issue.
# Asked up to three times: one bad moment at the forge, the second time
# after half an hour of gates, is not a reason to refuse a landing.
head_of_main() { # prints main's head; fails when it could not be read
  k=0
  while :; do
    k=$((k + 1))
    if gh api "repos/$R/commits/main" --jq .sha 2>/dev/null; then return 0; fi
    [ "$k" -lt "${AUDIT_UNREAD_TRIES:-3}" ] || return 1
    sleep "${AUDIT_APPEAR_SLEEP:-6}"
  done
}
main_head=$(head_of_main) ||
  idle audit 1 "could not read main's head from the forge" "Nothing was moved, approved or merged."
# An answer that is not a commit is not an answer.
is_commit "$main_head" ||
  idle audit 1 "could not read main's head from the forge (it answered '$(printf '%s' "$main_head" | head -1 | cut -c1-60)')" "Nothing was moved, approved or merged."
rc=0
audit=$(AUDIT_APPEAR_TRIES=1 ./change/audited.sh ensure trunk-audit "$main_head" 2>&1) || rc=$?
[ "$rc" = 0 ] || idle audit "$rc" "$audit" "Nothing was moved, approved or merged."
audit=$(printf '%s\n' "$audit" | tail -1)
main_short=$(printf '%s' "$main_head" | cut -c1-7)
case "$audit" in
  started-here\ *)
    control audit "main's head $main_short had no audit on record; one was started by this landing and succeeded: ${audit#* }"
    tell "\`main\`'s head \`$main_short\` had no audit on record. This landing started one and it succeeded: ${audit#* }. None was listed for it when this landing looked; if the push that made it started one too, that run is on record beside this one."
    ;;
  *) control audit "main's head $main_short has one on record (${audit%% *}): ${audit#* }" ;;
esac
# MAIN'S HEAD AGAIN, AFTER THE GATES. The audit above was asked for before
# the gates were waited for, which for release:skip can be half an hour,
# and another landing may have merged since, or main may have been moved
# some other way. So it is asked again once the gates are in, of main's
# head as it is then, before anything is moved and before the last look
# at the release run: what follows it is a move, that look, and the
# approval. If main has moved, the push that moved it should have started
# the audit: this waits a little for that one and starts none.
audited_still() { # audited_still <what was done so far>
  now=$(head_of_main) ||
    idle audit 1 "could not read main's head from the forge, after the gates" "$1"
  is_commit "$now" ||
    idle audit 1 "could not read main's head from the forge, after the gates (it answered '$(printf '%s' "$now" | head -1 | cut -c1-60)')" "$1"
  rc=0
  again=$(AUDIT_HEAL=never ./change/audited.sh ensure trunk-audit "$now" 2>&1) || rc=$?
  [ "$rc" = 0 ] || idle audit "$rc" "$again" "$1"
  [ "$now" = "$main_head" ] ||
    control audit "main moved to $(printf '%s' "$now" | cut -c1-7) while this landing waited, and that is on record too: $(printf '%s\n' "$again" | tail -1 | cut -d' ' -f2-)"
  main_head="$now"
}

# --- what the change touches ----------------------------------------------------
# The files endpoint stops at 3000. A list that is not the whole change
# proves nothing about what the change leaves alone.
files=$(gh api "repos/$R/pulls/$PR/files?per_page=100" --paginate --jq '.[]') ||
  unreadable "the files of #$PR"
listed=$(printf '%s\n' "$files" | jq -s 'length')
changed=$(field .changedFiles)
if [ "$changed" -ge 3000 ] || [ "$listed" != "$changed" ]; then
  refuse "#$PR changes $changed files and $listed could be listed: too many to check"
fi
paths=$(printf '%s\n' "$files" | jq -s -r '.[] | .filename, (.previous_filename // empty)')
touching() { printf '%s\n' "$paths" | grep -E "$1" | grep -Ev "$GENERATED" | head -5 | tr '\n' ' ' | sed 's/ $//' || true; }

# --- release:start: the estates, and whose process judged them -----------------
if [ "$VERB" = start ]; then
  for name in claim staging production; do
    got=$(job "$name")
    [ "$got" = success ] ||
      refuse "run $RUN attempt $ATTEMPT: the $name job is '${got:-absent}', not success"
  done

  process=$(touching "$PROCESS")
  if [ -n "$process" ]; then
    tell "Not landed: this change alters the release process itself (\`$process\`), and a release run executes the pull request's own copy of that process, so the run cannot vouch for it. Split the change: the part under \`.github/\`, \`change/\`, \`gates/\` or \`router/\` (other than the generated \`routes.json\`), or the \`Makefile\`, lands by \`release:skip\`."
    refuse "#$PR alters the process that vouches for it: $process"
  fi

  gates=$(./change/gates.sh "$HEAD") || unreadable "the gates on $short"
  green=$(printf '%s' "$gates" | jq '[.[] | select(.status == "completed" and .conclusion == "success")] | length')
  if [ "$green" != 4 ]; then
    tell "Not landed: $green of the 4 gates are green on \`$short\`, as GitHub Actions reported them."
    echo "gates not green on $short: $green of 4" >&2
    exit 4
  fi

  # The run is read, what is stacked on the change is moved, and the run is
  # read again: a person who cancels while the move is made has taken the
  # word back.
  # Main's head is asked about again here: after the gates, before
  # anything is moved, and before the last look at the run. A refusal has
  # moved nothing, and a wait for an audit that is still running is over
  # before that last look.
  audited_still "Nothing was moved, approved or merged."
  live
  move_stacked
  live
  control gates "$green of 4 green on $short, as GitHub Actions reported them"
  control estates "claim, staging and production succeeded in run $RUN attempt $ATTEMPT"
  # Only the second identity approves, and it approves THIS commit. Its
  # approval is read back from the forge before anything is merged.
  rc=0
  approved=$(./change/approve.sh approve "$PR" "$HEAD" \
    "Approved by the second identity under its standing delegation: \`release:start\` said by $who, gates green, staging and production (ephemeral, in Actions) healthy on \`$short\` in run $RUN." 2>&1) || rc=$?
  [ "$rc" = 0 ] || idle_approval "$rc" "$approved" "Nothing was merged."
  approved=$(printf '%s\n' "$approved" | tail -1)
  approver=${approved%% *}
  review=${approved#* }
  control approval "$approver, review $review on $short, read back from the forge"
  # --match-head-commit: merge THE head that was released, or nothing.
  as_second gh pr merge "$PR" --repo "$R" --squash --delete-branch --match-head-commit "$HEAD" >/dev/null
  control merge "$short, with the second identity's token ($approver)"
  gh pr edit "$PR" --repo "$R" --remove-label release:started >/dev/null 2>&1 || true
  server="${GITHUB_SERVER_URL:-https://github.com}"
  as_second gh pr comment "$PR" --repo "$R" --body "## Post-implementation review: released in Actions

| | |
|---|---|
| build | \`$short\` |
| asked by | $who (\`release:start\`, $said) |
| gates | $green of 4 green on \`$short\`, as GitHub Actions reported them |
| staging | ephemeral, in the runner: smoke and health green |
| production | ephemeral, in the runner: smoke and health green |
| approval | $approver, under its standing delegation: review $review on \`$short\`, read back from the forge's record |
| merged with | the second identity's token ($approver) |
| run | $server/$R/actions/runs/$RUN (attempt $ATTEMPT) |
| landed by | $server/$R/actions/runs/${GITHUB_RUN_ID:-0}, from \`main\` |

The estates existed for one job each. They show this build starts, serves and crawls clean; they are not observations of the host estate. The merge is the record." >/dev/null
  echo "merged #$PR ($short), released in run $RUN"
  after_merge
  exit 0
fi

# --- release:skip ---------------------------------------------------------
# "The estate is untouched" is checked against the diff here, and against the
# labeller's app:* by unaffected.sh. The labels alone are not enough: one
# removed by a workflow is as absent as one the labeller never added. A
# person who said labeler:skip has taken the labeller's finding on themselves.
estate=$(touching "$ESTATE")
estate_waived() {
  [ -n "$estate" ] || return 0
  waiver=$(ev -c '[.[] | select(.event == "labeled" and .label.name == "labeler:skip")] | max_by(.created_at) // {}')
  waived_by=$(printf '%s' "$waiver" | jq -r '.actor.login // empty')
  if ! has_label labeler:skip ||
    [ "$(printf '%s' "$waiver" | jq -r '.actor.type // empty')" != User ] ||
    ! may_write "$waived_by"; then
    tell "Not merged: \`release:skip\` says the estate is untouched, and this change alters \`$estate\`. Withdraw \`release:skip\` and say \`release:start\`, or say \`labeler:skip\` if the labeller's finding is wrong for this change."
    refuse "#$PR touches the deployable estate: $estate"
  fi
}
estate_waived
if [ -n "$estate" ]; then
  control diff "touches $estate, and $waived_by said labeler:skip"
else
  control diff "touches nothing the labeller derives app:* from"
fi

# The gates may still be running: the label can land seconds after the push,
# and a gate that waits on the self-test may have no check run until the
# self-test has finished. Wait for all four to report, then let unaffected.sh
# judge them once. It checks the labeller's finding, approves and merges.
i=0
while :; do
  gates=$(./change/gates.sh "$HEAD") || unreadable "the gates on $short"
  done_=$(printf '%s' "$gates" | jq '[.[] | select(.status == "completed")] | length')
  [ "$done_" = 4 ] && break
  i=$((i + 1))
  if [ "$i" -ge "$TRIES" ]; then
    tell "Not merged: only $done_ of the 4 gates reported on \`$short\` in time. \`release:skip\` waives the estate, never the gates. Push again or re-run them, then say \`release:skip\` again."
    echo "gates did not report on $short: $done_ of 4" >&2
    exit 4
  fi
  sleep "$NAP"
done
# The wait may have been long. Is the run still handing over, is the change
# still the change that was checked, and are the labels on it still the ones
# the person added?
still_asked() {
  live
  read_change
  read_events
  not_said_again
  estate_waived
}
still_asked
# unaffected.sh judges the labeller's finding and the gates. It is asked
# first without acting (--check), so that nothing stacked on the change is
# moved for a change it would refuse; its exit code and its words pass
# through. Then the move, then every question again, and then it is run as
# the second identity, where it asks its own questions once more, approves
# and merges. (--check reads the gates with the workflow's token and that
# call reads them as the second identity. A read that fails only for the
# second identity is then "gates not green", after the move.)
./change/unaffected.sh "$PR" "$HEAD" --check
# Main's head is asked about again here, for the reasons given where
# release:start does it: before the move, and before the last questions.
audited_still "Nothing was moved, approved or merged."
move_stacked
still_asked
# The move is made. unaffected.sh is told so, and the second identity neither
# lists nor moves anything.
export LAND_MOVED_STACKED=1
as_second ./change/unaffected.sh "$PR" "$HEAD"
after_merge
