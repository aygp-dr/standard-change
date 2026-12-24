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

on_main=$(gh api "repos/$R/compare/$AFTER...main" --jq .status) || unreadable "whether $(short "$AFTER") is on main"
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

findings=0
rewritten=0
range=$(gh api "repos/$R/compare/$BEFORE...$AFTER?per_page=100" --paginate \
  --jq '{status, total_commits, shas: [.commits[].sha]}') || unreadable "the commits from $(short "$BEFORE") to $(short "$AFTER")"
status=$(printf '%s\n' "$range" | jq -s -r '.[0].status')
total=$(printf '%s\n' "$range" | jq -s -r '.[0].total_commits')
commits=$(printf '%s\n' "$range" | jq -s -r '[.[].shas[]] | unique | .[]')
case "$total" in '' | *[!0-9]*) unreadable "how many commits there are from $(short "$BEFORE") to $(short "$AFTER") (it answered '$total')" ;; esac
case "$status" in identical | ahead) ;; *) rewritten=1 ;; esac
[ "$FORCED" != true ] || rewritten=1
# A list that is not the whole range proves nothing about the range. Asked
# before anything is written: a run that cannot finish says nothing twice.
listed=$(printf '%s\n' "$commits" | grep -c . || true)
[ "$listed" = "$total" ] ||
  unreadable "all $total commits from $(short "$BEFORE") to $(short "$AFTER") ($listed were listed)"
if [ "$rewritten" = 1 ]; then
  findings=$((findings + 1))
  finding "FORCE PUSH to main, found at $(date -u +%FT%TZ)${GITHUB_ACTOR:+ in a run started by $GITHUB_ACTOR}: the last audit was of \`$BEFORE\` and main is now at \`$AFTER\`. \`$(short "$BEFORE")\` is not an ancestor of \`$(short "$AFTER")\` ($status), or the push said it was forced: main was rewritten, or went back. A ruleset would have blocked this; on this plan it can only be recorded, and the overwritten objects may already be unreachable."
  echo "::error::force push to main detected: $(short "$BEFORE") is not an ancestor of $(short "$AFTER")"
fi

for sha in $commits; do
  behind=$(gh api "repos/$R/commits/$sha/pulls" --jq 'if type == "array" then length else error("not a list") end' 2>/dev/null) || unreadable "the pull requests behind $(short "$sha")"
  case "$behind" in '' | *[!0-9]*) unreadable "the pull requests behind $(short "$sha") (it answered '$behind')" ;; esac
  [ "$behind" = 0 ] || continue
  # Every page of the commit's files, and both names of a file that moved:
  # one taken out of apps/ changed the artifact as much as one put in.
  seen=$(gh api "repos/$R/commits/$sha" --paginate \
    --jq '{by: (.author.login // .commit.author.name // "unknown"), names: [.files[]? | .filename, (.previous_filename // empty)]}') ||
    unreadable "the files of $(short "$sha")"
  by=$(printf '%s\n' "$seen" | jq -s -r '.[0].by // empty') || unreadable "the files of $(short "$sha")"
  files=$(printf '%s\n' "$seen" | jq -s -r '[.[].names[]] | length') || unreadable "the files of $(short "$sha")"
  touched=$(printf '%s\n' "$seen" | jq -s -r '[.[].names[] | select(startswith("apps/"))] | unique | length') ||
    unreadable "the files of $(short "$sha")"
  case "$touched" in '' | *[!0-9]*) unreadable "the files of $(short "$sha") (it answered '$touched')" ;; esac
  # The forge lists at most 3000 files of a commit. One that large is not
  # known to be clear of apps/ by the part of it that was listed.
  [ "$files" -lt 3000 ] || [ "$touched" -gt 0 ] ||
    unreadable "all the files of $(short "$sha"): $files were listed, which is as many as the forge will list"
  [ "$touched" -gt 0 ] || continue
  findings=$((findings + 1))
  finding "DIRECT PUSH of a DEPLOYABLE change: \`$sha\`, by ${by:-unknown}, touches $touched file(s) under \`apps/\` with no pull request behind it. That is an artifact change reaching \`main\` without a window, a berth, or an observation."
  echo "::warning::$sha changed apps/ and reached main without a pull request"
done
echo "audited $total commit(s), $(short "$BEFORE")..$(short "$AFTER"): $findings finding(s)"
[ -z "${GITHUB_STEP_SUMMARY:-}" ] ||
  echo "trunk-audit: $total commit(s), \`$(short "$BEFORE")..$(short "$AFTER")\`, $findings finding(s)" >>"$GITHUB_STEP_SUMMARY"
