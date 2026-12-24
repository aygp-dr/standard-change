#!/bin/sh
# trunk-audit.sh <before> <after> [forced] -- what reached main between two of
# its commits, audited.
#
# Run by trunk-audit.yml: on a push to main, with the push's own before and
# after; and when started by hand or by a landing, with the two commits the
# caller names (ADR 0009). What the caller names is not believed:
#
#   after is on main       it is main's head or an ancestor of it. An audit of
#                          a commit that is not on main says nothing of main.
#   history was rewritten  the push says it was forced, or before is not an
#                          ancestor of after. That is a force push, however
#                          it is learned of.
#   a deployable change    a commit in the range that touches apps/ and has
#   with no pull request   no pull request behind it reached the artifact
#                          without a window, a berth or an observation. A
#                          control-plane commit landing directly is the
#                          expected case here, not an incident.
#
# Each finding is a comment on the estate issue. THE RUN'S CONCLUSION SAYS
# THAT THE AUDIT OPERATED, NOT THAT IT FOUND NOTHING: it succeeds with
# findings, and fails only when it could not do its work. A read that fails
# used to be counted as "no pull request" or "no files" and passed; now it
# fails the run, and a landing that finds no successful audit of main's head
# on record refuses (change/audited.sh).
#
# Exit: 0 audited; 3 what was named is not auditable (not commits, or after
#       is not on main); 1 the forge could not be read or told; 2 usage.
set -eu
BEFORE="${1:-}"
AFTER="${2:-}"
FORCED="${3:-false}"
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
ISSUE="${ESTATE_ISSUE:-1}"
ZERO=0000000000000000000000000000000000000000
commit() { printf '%s' "$1" | grep -Eq '^[0-9a-f]{40}$'; }
if ! commit "$BEFORE" || ! commit "$AFTER"; then
  echo "usage: trunk-audit.sh <before> <after> [forced], each commit all 40 characters" >&2
  exit 2
fi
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

on_main=$(gh api "repos/$R/compare/$AFTER...main" --jq .status) || unreadable "whether $(short "$AFTER") is on main"
case "$on_main" in
  identical | ahead) ;;
  *)
    echo "::error::$(short "$AFTER") is not on main ($on_main): an audit of it says nothing of main"
    exit 3
    ;;
esac

findings=0
rewritten=0
if [ "$BEFORE" = "$ZERO" ]; then
  # The branch was created by this push: there is no earlier history to have
  # been rewritten, and the one commit named is what is audited.
  commits="$AFTER"
  total=1
else
  range=$(gh api "repos/$R/compare/$BEFORE...$AFTER?per_page=100" --paginate \
    --jq '{status, total_commits, shas: [.commits[].sha]}') || unreadable "the commits from $(short "$BEFORE") to $(short "$AFTER")"
  status=$(printf '%s\n' "$range" | jq -s -r '.[0].status')
  total=$(printf '%s\n' "$range" | jq -s -r '.[0].total_commits')
  commits=$(printf '%s\n' "$range" | jq -s -r '[.[].shas[]] | unique | .[]')
  case "$status" in identical | ahead) ;; *) rewritten=1 ;; esac
fi
[ "$FORCED" != true ] || rewritten=1
if [ "$rewritten" = 1 ]; then
  findings=$((findings + 1))
  finding "FORCE PUSH to main, found at $(date -u +%FT%TZ)${GITHUB_ACTOR:+ in a run started by $GITHUB_ACTOR}: before=$BEFORE after=$AFTER. \`$(short "$BEFORE")\` is not an ancestor of \`$(short "$AFTER")\`, or the push said it was forced. A ruleset would have blocked this; on this plan it can only be recorded, and the overwritten objects may already be unreachable."
  echo "::error::force push to main detected: $(short "$BEFORE") is not an ancestor of $(short "$AFTER")"
fi
# A list that is not the whole range proves nothing about the range.
listed=$(printf '%s\n' "$commits" | grep -c . || true)
[ "$listed" = "$total" ] ||
  unreadable "all $total commits from $(short "$BEFORE") to $(short "$AFTER") ($listed were listed)"

for sha in $commits; do
  behind=$(gh api "repos/$R/commits/$sha/pulls" --jq 'length') || unreadable "the pull requests behind $(short "$sha")"
  [ "$behind" = 0 ] || continue
  touched=$(gh api "repos/$R/commits/$sha" --jq '[.files[].filename | select(startswith("apps/"))] | length') ||
    unreadable "the files of $(short "$sha")"
  [ "$touched" -gt 0 ] || continue
  findings=$((findings + 1))
  finding "DIRECT PUSH of a DEPLOYABLE change: \`$sha\` touches $touched file(s) under \`apps/\` with no pull request behind it. That is an artifact change reaching \`main\` without a window, a berth, or an observation."
  echo "::warning::$sha changed apps/ and reached main without a pull request"
done
echo "audited $total commit(s), $(short "$BEFORE")..$(short "$AFTER"): $findings finding(s)"
[ -z "${GITHUB_STEP_SUMMARY:-}" ] ||
  echo "trunk-audit: $total commit(s), \`$(short "$BEFORE")..$(short "$AFTER")\`, $findings finding(s)" >>"$GITHUB_STEP_SUMMARY"
