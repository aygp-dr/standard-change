#!/bin/sh
# trunk-audit.sh <after> [forced] -- what reached main since the last audit,
# up to <after>, audited.
#
# Run by trunk-audit.yml: on a push to main, with the commit pushed; and
# when started by hand or by a landing, with the commit the caller names
# (ADR 0009). WHERE IT STARTS IS NOT THE CALLER'S TO SAY. It starts at the
# commit the latest successful audit names (change/audited.sh last), so the
# audits join up: a commit that reached main while nothing ran for it is in
# the next audit's range, and no audit can be of nothing in particular.
# Before the first audit in this form, it starts at the anchor that script
# keeps. And of what the caller does name:
#
#   after is on main       it is main's head or an ancestor of it. An audit of
#                          a commit that is not on main says nothing of main.
#   history was rewritten  the push says it was forced, or the commit the
#                          last audit names is not an ancestor of after:
#                          main was rewritten, or went back. That is a force
#                          push, however it is learned of.
#   a deployable change    a commit in the range that touches apps/ (a file
#   with no pull request   in it now, or one moved out of it) and has no
#                          pull request behind it reached the artifact
#                          without a window, a berth or an observation. A
#                          control-plane commit landing directly is the
#                          expected case here, not an incident.
#
# Each finding is a comment on the estate issue. THE RUN'S CONCLUSION SAYS
# THAT THE AUDIT OPERATED, NOT THAT IT FOUND NOTHING: it succeeds with
# findings, and fails only when it could not do its work. A read that fails,
# or answers with something that is not what was asked for, fails the run;
# and a landing that does not find main's head audited refuses
# (change/audited.sh).
#
# TRUNK_AUDIT_DRY=1 prints findings and writes nothing. Only then may
# TRUNK_AUDIT_FROM name the start: for reading, by hand, what an audit of a
# range would say. A dry run is not a workflow's run and is no record.
#
# Exit: 0 audited; 3 what was named is not auditable (after is not on main,
#       or main was deleted); 1 the forge could not be read or told; 2 usage.
set -eu
AFTER="${1:-}"
FORCED="${2:-false}"
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
ISSUE="${ESTATE_ISSUE:-1}"
ZERO=0000000000000000000000000000000000000000
is_commit() {
  case "$1" in '' | *[!0-9a-f]*) return 1 ;; esac
  [ "${#1}" = 40 ]
}
usage() {
  echo "usage: trunk-audit.sh <after> [forced], the commit all 40 characters" >&2
  echo "       TRUNK_AUDIT_FROM=<commit> names the start, and only with TRUNK_AUDIT_DRY=1" >&2
  exit 2
}
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || usage
is_commit "$AFTER" || usage
case "$FORCED" in true | false) ;; *) usage ;; esac
cd "$(dirname "$0")/.."
short() { printf '%s' "$1" | cut -c1-7; }
unreadable() {
  echo "::error::could not read $1 from the forge; nothing is audited"
  exit 1
}
# TRUNK_AUDIT_DRY=1 prints a finding and writes nothing: for reading what an
# audit of a range would say, by hand, without saying it on the issue.
finding() {
  if [ "${TRUNK_AUDIT_DRY:-}" = 1 ]; then
    echo "finding (not written): $1"
    return
  fi
  gh issue comment "$ISSUE" --repo "$R" --body "$1" >/dev/null || {
    echo "::error::a finding could not be written to issue #$ISSUE"
    exit 1
  }
}
[ "$AFTER" != "$ZERO" ] || {
  echo "::error::main was deleted: there is no commit to audit"
  exit 3
}

# Findings are kept until the whole range has been read, and written then: a
# run that cannot finish has said nothing, and its retry says nothing twice.
notes=$(mktemp) && said=$(mktemp) || {
  echo "::error::no file could be made to keep findings in; nothing is audited"
  exit 1
}
trap 'rm -f "$notes" "$said" 2>/dev/null' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
findings=0
note() {
  printf '%s\n' "$1" >>"$notes"
  findings=$((findings + 1))
}

# A commit the forge does not know (404) is not on main. Any other failure
# is "could not ask".
rc=0
on_main=$(gh api "repos/$R/compare/$AFTER...main" --jq .status 2>"$said") || rc=$?
if [ "$rc" != 0 ]; then
  grep -q 'HTTP 404' "$said" || unreadable "whether $(short "$AFTER") is on main"
  on_main="unknown to the forge"
fi
case "$on_main" in
  identical | ahead) ;;
  *)
    echo "::error::$(short "$AFTER") is not on main ($on_main): an audit of it says nothing of main"
    exit 3
    ;;
esac

# Where this audit starts: where the last one ended.
if [ -n "${TRUNK_AUDIT_FROM:-}" ]; then
  [ "${TRUNK_AUDIT_DRY:-}" = 1 ] || usage
  is_commit "$TRUNK_AUDIT_FROM" || usage
  BEFORE="$TRUNK_AUDIT_FROM"
  from="named by hand, for a dry run"
else
  last=$(./change/audited.sh last trunk-audit) || unreadable "which commit the last audit names"
  BEFORE="${last%% *}"
  is_commit "$BEFORE" || unreadable "which commit the last audit names (it answered '$last')"
  case "${last#* }" in
    record) from="the commit the latest successful audit names" ;;
    *) from="the anchor: no successful audit in this form is on record yet" ;;
  esac
fi
echo "auditing from $(short "$BEFORE") ($from) to $(short "$AFTER")"

rewritten=0
how=''
rc=0
range=$(gh api "repos/$R/compare/$BEFORE...$AFTER?per_page=100" --paginate \
  --jq '{status, total_commits, shas: [.commits[].sha]}' 2>"$said") || rc=$?
if [ "$rc" != 0 ]; then
  # The forge knows AFTER: it has just compared it with main. A 404 here is
  # the commit the last audit names, gone from the forge or sharing nothing
  # with main. That is rewritten history, and it must not stop every audit
  # from now on: it is said, and the next audit starts at AFTER.
  grep -q 'HTTP 404' "$said" || unreadable "the commits from $(short "$BEFORE") to $(short "$AFTER")"
  status=gone
  total=0
  commits=''
  rewritten=1
  how="the forge can no longer compare \`$(short "$BEFORE")\` with main, so what reached main since that audit cannot be listed and IS NOT AUDITED; the next audit starts at \`$(short "$AFTER")\`"
else
  status=$(printf '%s\n' "$range" | jq -s -r '.[0].status')
  total=$(printf '%s\n' "$range" | jq -s -r '.[0].total_commits')
  commits=$(printf '%s\n' "$range" | jq -s -r '[.[].shas[]] | unique | .[]')
  case "$total" in '' | *[!0-9]*) unreadable "how many commits there are from $(short "$BEFORE") to $(short "$AFTER") (it answered '$total')" ;; esac
  case "$status" in
    identical | ahead) ;;
    behind)
      # AFTER is behind the commit the last audit names. If that commit is
      # still on main, main has not gone back: someone asked for an audit of
      # a commit that is already inside one (an old run tried again, two
      # runs that finished out of order, a merge commit once a later push
      # was audited). There is nothing new to read and nothing to report.
      rc=0
      kept=$(gh api "repos/$R/compare/$BEFORE...main" --jq .status 2>"$said") || rc=$?
      if [ "$rc" != 0 ]; then
        grep -q 'HTTP 404' "$said" || unreadable "whether $(short "$BEFORE") is still on main"
        kept=gone
      fi
      case "$kept" in
        identical | ahead)
          echo "$(short "$AFTER") is behind $(short "$BEFORE"), which the latest audit names and which is still on main: it is already inside an audit"
          ;;
        *)
          rewritten=1
          how="\`$(short "$BEFORE")\` is no longer on main ($kept): main went back"
          ;;
      esac
      ;;
    *)
      rewritten=1
      how="\`$(short "$BEFORE")\` is not an ancestor of \`$(short "$AFTER")\` ($status): main was rewritten"
      ;;
  esac
fi
if [ "$FORCED" = true ]; then
  rewritten=1
  how="${how:+$how; and }the push said it was forced"
fi
# A list that is not the whole range proves nothing about the range.
listed=$(printf '%s\n' "$commits" | grep -c . || true)
[ "$listed" = "$total" ] ||
  unreadable "all $total commits from $(short "$BEFORE") to $(short "$AFTER") ($listed were listed)"
if [ "$rewritten" = 1 ]; then
  note "FORCE PUSH to main, found at $(date -u +%FT%TZ)${GITHUB_ACTOR:+ in a run started by $GITHUB_ACTOR}: the last audit was of \`$BEFORE\` and this one is of \`$AFTER\`. $how. A ruleset would have blocked this; on this plan it can only be recorded, and the overwritten objects may already be unreachable."
  echo "::error::force push to main detected: $how"
fi

for sha in $commits; do
  behind=$(gh api "repos/$R/commits/$sha/pulls" --jq 'if type == "array" then length else error("not a list") end' 2>/dev/null) || unreadable "the pull requests behind $(short "$sha")"
  case "$behind" in '' | *[!0-9]*) unreadable "the pull requests behind $(short "$sha") (it answered '$behind')" ;; esac
  [ "$behind" = 0 ] || continue
  # Every page of the commit's files, and both names of a file that moved:
  # one taken out of apps/ changed the artifact as much as one put in. An
  # answer with no list of files is not "touches nothing".
  seen=$(gh api "repos/$R/commits/$sha" --paginate --jq '
    if (.files | type) == "array"
    then {by: (.author.login // .commit.author.name // "unknown"), files: (.files | length),
          names: [.files[] | .filename, (.previous_filename // empty)]}
    else error("no list of files") end' 2>/dev/null) || unreadable "the files of $(short "$sha")"
  by=$(printf '%s\n' "$seen" | jq -s -r '.[0].by // empty') || unreadable "the files of $(short "$sha")"
  files=$(printf '%s\n' "$seen" | jq -s -r '[.[].files] | add') || unreadable "the files of $(short "$sha")"
  touched=$(printf '%s\n' "$seen" | jq -s -r '[.[].names[] | select(startswith("apps/"))] | unique | length') ||
    unreadable "the files of $(short "$sha")"
  case "$files" in '' | *[!0-9]*) unreadable "the files of $(short "$sha") (it answered '$files')" ;; esac
  case "$touched" in '' | *[!0-9]*) unreadable "the files of $(short "$sha") (it answered '$touched')" ;; esac
  if [ "$touched" -gt 0 ]; then
    note "DIRECT PUSH of a DEPLOYABLE change: \`$sha\`, authored by ${by:-unknown}, touches $touched file(s) under \`apps/\` with no pull request behind it. That is an artifact change reaching \`main\` without a window, a berth, or an observation."
    echo "::warning::$sha changed apps/ and reached main without a pull request"
  elif [ "$files" -ge 3000 ]; then
    # The forge lists at most 3000 files of a commit. One that large is not
    # known to be clear of apps/ by the part of it that was listed. It is
    # said, and the audit goes on: a commit nobody can read whole must not
    # be the end of every audit after it.
    note "TOO LARGE TO READ: \`$sha\`, authored by ${by:-unknown}, has no pull request behind it and changes $files files or more, which is as many as the forge will list. It is NOT KNOWN to be clear of \`apps/\`."
    echo "::warning::$sha is too large to read whole and reached main without a pull request"
  fi
done
# The whole range has been read. Now the findings are written.
if [ -s "$notes" ]; then
  while IFS= read -r line; do
    finding "$line"
  done <"$notes"
fi
echo "audited $total commit(s), $(short "$BEFORE")..$(short "$AFTER"): $findings finding(s)"
[ -z "${GITHUB_STEP_SUMMARY:-}" ] ||
  echo "trunk-audit: $total commit(s), \`$(short "$BEFORE")..$(short "$AFTER")\`, $findings finding(s)" >>"$GITHUB_STEP_SUMMARY"
