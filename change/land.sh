#!/bin/sh
# land.sh skip <pr> <head>                    release:skip: nothing to release, so merge
# land.sh start <pr> <head> <run> <attempt>   release:start: approve, merge, post the PIR
# (skip is also passed a run and an attempt by land.yml; it does not read them.)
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
#   a person said the word   the label event was made by a person's account
#                            that may write here. A workflow's token is a bot,
#                            and its label events start no workflow.
#   on this build            the head named is still the head, the change is
#                            open, not a draft, from this repository, to main.
#   the gates passed on it   change/gates.sh: all four, green, reported by
#                            the app that runs this repository's workflows.
#
# and for release:start, where a run in Actions vouches for the estates:
#
#   that run is the release  release.yml, started by this pull request's
#                            label event, by the person who said the word, on
#                            this head; claim, staging and production each
#                            succeeded in the attempt named.
#   it ran main's process    the change alters nothing under .github/,
#                            change/ or gates/. A run started by a pull
#                            request executes the pull request's copy of the
#                            workflow, so a change to the process vouches for
#                            itself. Such a change is `control-plane`; it
#                            lands by release:skip, on a person's word alone.
#
# WHAT THIS DOES NOT ESTABLISH. Every workflow in a repository acts as the
# same app. A workflow on another branch that grants itself checks: write can
# post four green gates on any commit, and they carry the pinned app. A person
# still has to say the word on the pull request, and for release:start a real
# release run still has to have succeeded on that head.
#
# Exit: 0 landed; 3 refused; 4 gates not green, or not reported in time;
#       1 the forge could not be read; 2 usage.
set -eu
usage() {
  echo "usage: land.sh skip <pr> <head> | land.sh start <pr> <head> <run> <attempt>" >&2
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

# The paths the labeller calls control-plane (change/label-owners.tsv).
PROCESS='^(\.github|change|gates)/'
TRIES="${LAND_WAIT_TRIES:-90}"
NAP="${LAND_WAIT_SLEEP:-20}"

number() { case "$1" in '' | *[!0-9]*) return 1 ;; esac }
case "$VERB" in skip | start) ;; *) usage ;; esac
number "$PR" || usage
printf '%s' "$HEAD" | grep -Eq '^[0-9a-f]{40}$' || usage
if [ "$VERB" = start ]; then
  number "$RUN" || usage
  number "$ATTEMPT" || usage
fi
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
# The second identity's acts. Without its token they are the workflow's own.
as_second() {
  if [ -n "${APPROVER_TOKEN:-}" ]; then GH_TOKEN="$APPROVER_TOKEN" "$@"; else "$@"; fi
}

# --- from main --------------------------------------------------------------
[ "${GITHUB_REF:-}" = refs/heads/main ] ||
  refuse "land runs from main only, and this is '${GITHUB_REF:-no ref}'"

# --- the change, as the forge has it ------------------------------------------
j=$(gh pr view "$PR" --repo "$R" \
  --json state,isDraft,headRefOid,headRefName,baseRefName,isCrossRepository,labels) ||
  unreadable "#$PR"
field() { printf '%s' "$j" | jq -r "$1"; }
labels=$(field '[.labels[].name]|join(" ")')
[ "$(field .state)" = OPEN ] || refuse "#$PR is not open"
[ "$(field .baseRefName)" = main ] || refuse "#$PR is not a change to main"
[ "$(field .isCrossRepository)" = false ] || refuse "#$PR comes from another repository"
[ "$(field .isDraft)" = false ] || refuse "#$PR is a draft"
[ "$(field .headRefOid)" = "$HEAD" ] ||
  refuse "#$PR is at $(field .headRefOid | cut -c1-7), not at $short: the head moved"

# --- a person said the word -----------------------------------------------
events=$(gh api "repos/$R/issues/$PR/events?per_page=100" --paginate \
  --jq '.[] | select(.event == "labeled")') || unreadable "the label events of #$PR"
may_write() {
  role=$(gh api "repos/$R/collaborators/$1/permission" --jq .permission 2>/dev/null) || role=none
  case "$role" in admin | write) return 0 ;; *) return 1 ;; esac
}

if [ "$VERB" = skip ]; then
  case " $labels " in *" release:skip "*) ;; *) refuse "no release:skip on #$PR" ;; esac
  word=$(printf '%s\n' "$events" | jq -s -c \
    '[.[] | select(.label.name == "release:skip")] | max_by(.created_at) // {}')
else
  case " $labels " in *" release:started "*) ;; *) refuse "no release:started on #$PR: no release is in flight" ;; esac
  run=$(gh api "repos/$R/actions/runs/$RUN") || unreadable "run $RUN"
  runf() { printf '%s' "$run" | jq -r "$1"; }
  # The word this run answers: the latest release:start said by the account
  # that started the run, no later than the run was created.
  word=$(printf '%s\n' "$events" | jq -s -c \
    --arg who "$(runf .actor.login)" --arg at "$(runf .created_at)" '
      [.[] | select(.label.name == "release:start")
           | select(.actor.login == $who and .created_at <= $at)]
      | max_by(.created_at) // {}')
fi
who=$(printf '%s' "$word" | jq -r '.actor.login // empty')
[ -n "$who" ] || refuse "nobody said release:$VERB on #$PR for this"
[ "$(printf '%s' "$word" | jq -r '.actor.type // empty')" = User ] ||
  refuse "release:$VERB on #$PR was added by $who, which is not a person's account"
may_write "$who" || refuse "release:$VERB on #$PR was added by $who, who may not write here"

# --- release:start: the run that vouches ------------------------------------
if [ "$VERB" = start ]; then
  [ "$(runf .path)" = .github/workflows/release.yml ] ||
    refuse "run $RUN is $(runf .path), not the release"
  [ "$(runf .event)" = pull_request ] ||
    refuse "run $RUN was started by $(runf .event), not by this change's label"
  [ "$(runf .head_sha)" = "$HEAD" ] ||
    refuse "run $RUN released $(runf .head_sha | cut -c1-7), not $short"
  [ "$(runf .head_branch)" = "$(field .headRefName)" ] ||
    refuse "run $RUN is for the branch $(runf .head_branch), not this change's"
  [ "$(runf .run_attempt)" = "$ATTEMPT" ] ||
    refuse "run $RUN is at attempt $(runf .run_attempt), not $ATTEMPT"
  jobs=$(gh api "repos/$R/actions/runs/$RUN/attempts/$ATTEMPT/jobs?per_page=100" \
    --paginate --jq '.jobs[]') || unreadable "the jobs of run $RUN"
  for job in claim staging production; do
    got=$(printf '%s\n' "$jobs" | jq -s -r --arg n "$job" \
      '[.[] | select(.name == $n) | .conclusion // "running"] | join(",")')
    [ "$got" = success ] ||
      refuse "run $RUN attempt $ATTEMPT: the $job job is '${got:-absent}', not success"
  done

  files=$(gh api "repos/$R/pulls/$PR/files?per_page=100" --paginate \
    --jq '.[] | .filename, (.previous_filename // empty)') || unreadable "the files of #$PR"
  process=$(printf '%s\n' "$files" | grep -E "$PROCESS" | head -5 | tr '\n' ' ' || true)
  if [ -n "$process" ]; then
    tell "Not landed: this change alters the release process itself (\`${process% }\`), and a release run executes the pull request's own copy of that process, so the run cannot vouch for it. Split the change: the part under \`.github/\`, \`change/\` or \`gates/\` lands by \`release:skip\`."
    refuse "#$PR alters the process that vouches for it: ${process% }"
  fi

  gates=$(./change/gates.sh "$HEAD") || unreadable "the gates on $short"
  green=$(printf '%s' "$gates" | jq '[.[] | select(.status == "completed" and .conclusion == "success")] | length')
  if [ "$green" != 4 ]; then
    tell "Not landed: $green of the 4 gates are green on \`$short\`, as GitHub Actions reported them."
    echo "gates not green on $short: $green of 4" >&2
    exit 4
  fi

  # Only the second identity approves. With no token for it, nothing does:
  # the workflow's own token is not a reviewer.
  if [ -n "${APPROVER_TOKEN:-}" ] &&
    approve_err=$(GH_TOKEN="$APPROVER_TOKEN" gh pr review "$PR" --repo "$R" --approve \
      --body "Approved by the second identity under its standing delegation: \`release:start\` said by $who, gates green, staging and production (ephemeral, in Actions) healthy on \`$short\` in run $RUN." 2>&1 >/dev/null); then
    approval="the second identity, under its standing delegation"
  else
    approval="NONE: no token for the second identity here, or its approval was refused"
    echo "approval not recorded: ${approve_err:-no token}" >&2
  fi
  # --match-head-commit: merge THE head that was released, or nothing.
  as_second gh pr merge "$PR" --repo "$R" --squash --delete-branch --match-head-commit "$HEAD" >/dev/null
  gh pr edit "$PR" --repo "$R" --remove-label release:started >/dev/null 2>&1 || true
  server="${GITHUB_SERVER_URL:-https://github.com}"
  as_second gh pr comment "$PR" --repo "$R" --body "## Post-implementation review: released in Actions

| | |
|---|---|
| build | \`$short\` |
| asked by | $who (\`release:start\`) |
| staging | ephemeral, in the runner: smoke and health green |
| production | ephemeral, in the runner: smoke and health green |
| approval | $approval |
| run | $server/$R/actions/runs/$RUN (attempt $ATTEMPT) |
| landed by | $server/$R/actions/runs/${GITHUB_RUN_ID:-0}, from \`main\` |

The estates existed for one job each. They show this build starts, serves and crawls clean; they are not observations of the host estate. The merge is the record." >/dev/null
  echo "merged #$PR ($short), released in run $RUN"
  exit 0
fi

# --- release:skip ---------------------------------------------------------
# The gates may still be running: the label can land seconds after the push,
# and three of the four do not exist as check runs until the self-test has
# finished. Wait for all four to report, then let unaffected.sh judge them
# once. It refuses, checks the labeller's finding, approves and merges.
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
as_second ./change/unaffected.sh "$PR" "$HEAD"
