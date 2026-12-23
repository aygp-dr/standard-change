#!/bin/sh
# retarget.sh <branch> <base> -- point what is stacked on <branch> at <base>.
#
# A LANDING MUST NOT CLOSE THE CHANGES STACKED ON IT. Every merge here is
# `gh pr merge --delete-branch`, and a pull request whose base branch is
# deleted through the API is closed, not moved. Seen 2026-12-23 02:13Z: #160
# landed, its branch was deleted two seconds later, and #161, which was based
# on that branch, was closed (its events: base_ref_deleted, then closed). The
# repository deletes head branches on merge as a setting too, so "merge and
# leave the branch" is not something a script here can promise either.
#
# So before a merge, each open pull request whose base is the branch about to
# land is pointed at the base that branch is landing on. Until the merge it
# then shows the landing change's commits as well as its own; after it, only
# its own. If the merge then fails, the stacked pull requests stay pointed at
# <base>: nothing is lost, and their authors see a larger diff until the
# change beneath them lands or they point them back.
#
# This lists and moves, and does nothing else. It does not ask whether
# <branch> is about to land, or whose it is: the caller knows that, and the
# caller must not call this for a head that lives in another repository (a
# fork's branch name says nothing about a branch of that name here).
#
# Prints one line for each pull request moved: "#N moved to <base>".
#
# Exit: 0 nothing was stacked, or all of it was moved; 1 the list could not
#       be read, or a pull request could not be moved (it says which);
#       2 usage.
set -eu
BRANCH="${1:-}"
BASE="${2:-}"
if [ -z "$BRANCH" ] || [ -z "$BASE" ]; then
  echo "usage: retarget.sh <branch> <base>" >&2
  exit 2
fi
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
export GH_REPO="$R"
# A branch is not stacked on itself.
[ "$BRANCH" != "$BASE" ] || exit 0

stacked=$(gh pr list --repo "$R" --base "$BRANCH" --state open --limit 100 \
  --json number --jq '.[].number') || {
  echo "could not list the pull requests stacked on $BRANCH" >&2
  exit 1
}
left=''
for n in $stacked; do
  if gh pr edit "$n" --repo "$R" --base "$BASE" >/dev/null 2>&1; then
    echo "#$n moved to $BASE"
  else
    left="$left #$n"
  fi
done
if [ -n "$left" ]; then
  echo "could not move$left to $BASE" >&2
  exit 1
fi
