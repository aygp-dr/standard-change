#!/bin/sh
# merge-approved.sh <pr> <head> -- merge THAT commit of a pull request, if the
# second identity's approval of it stands.
#
# THE MERGES THAT ARE NOT MADE BY THE SECOND IDENTITY GO THROUGH HERE (ADR
# 0008, "Every way main can change"). change/land.sh and change/unaffected.sh
# make the approval and then merge. change/settle.sh and change/release.sh
# merge where the second identity's token is not: on the host with the
# operator's own credentials, and in a workflow with the workflow's token.
# Each had its own `gh pr merge`, and neither asked whether anyone had
# approved. A requirement that is on two of four paths is on none.
#
# So this is the one merge for those callers, and it asks first:
#
#   the approval stands   change/approve.sh standing: the second identity's
#                         last deciding review is an approval of <head>.
#                         Read from the forge, with the caller's credential.
#                         Nothing is posted here: an approval is the second
#                         identity's act, made where its token is.
#   that commit           --match-head-commit: the commit that was approved
#                         is merged, or nothing is.
#
# Exit: 0 merged; 5 no approval of that commit stands; 1 the reviews could
#       not be read; 8 the forge refused the merge; 2 usage.
set -eu
usage() {
  echo "usage: merge-approved.sh <pr> <head>, the commit all 40 characters" >&2
  exit 2
}
[ "$#" = 2 ] || usage
PR="$1"
HEAD="$2"
case "$PR" in '' | *[!0-9]* | 0*) usage ;; esac
case "$HEAD" in '' | *[!0-9a-f]*) usage ;; esac
[ "${#HEAD}" = 40 ] || usage
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
cd "$(dirname "$0")/.."
short=$(printf '%s' "$HEAD" | cut -c1-7)

rc=0
stands=$(./change/approve.sh standing "$PR" "$HEAD" 2>&1) || rc=$?
if [ "$rc" != 0 ]; then
  printf 'not merged: %s\n' "$(printf '%s\n' "$stands" | tail -1)" >&2
  exit "$rc"
fi
stands=$(printf '%s\n' "$stands" | tail -1)
echo "control approval: operated: ${stands%% *}, review ${stands#* } on $short, read from the forge"
said=$(mktemp)
trap 'rm -f "$said" 2>/dev/null' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
gh pr merge "$PR" --repo "$R" --squash --delete-branch --match-head-commit "$HEAD" >/dev/null 2>"$said" || {
  printf 'not merged: the forge refused the merge of #%s at %s: %s\n' "$PR" "$short" \
    "$(grep -v -e '^hint:' -e '^  ' "$said" | head -1)" >&2
  exit 8
}
echo "merged #$PR ($short): approved by ${stands%% *}, review ${stands#* }"
