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
# land is pointed at the base that branch is landing on.
#
# WHAT ITS AUTHOR SEES AFTERWARDS. Until the merge the moved pull request
# shows the landing change's commits as well as its own. After a SQUASH merge,
# which is every merge here, it still does: the squash is a new commit, so
# the forge goes on listing the landed change's files as this one's (#161,
# pointed at main after #160 was squashed, listed 57 files where its own work
# touched 49). change/land.sh reads that list, so such a pull request is
# refused where the change beneath it would have been: release:start if that
# change touched the process, release:skip if it touched the estate. Its
# author merges <base> into it. The tree does not change, and the list is
# then its own.
#
# WHAT IS LEFT ALONE, AND WHY IT DOES NOT STOP THE LANDING.
# - <branch> is the default branch, or may not be deleted (a branch
#   protection that does not allow deletions, or a ruleset's deletion rule):
#   the merge does not delete it, so nothing based on it is closed and nothing
#   is moved. Without this a pull request FROM main into a release branch
#   would repoint every open pull request in the repository at that branch.
# - A pull request whose head is <base>, in this repository: it can never be
#   pointed at <base>. It is left, and the branch delete closes it.
# - A pull request from another repository that the forge will not move: it
#   is left, and the branch delete closes it, which is what happened to every
#   stacked pull request before this script existed. Anyone can open one on a
#   public repository, and must not be able to stop a release at its last
#   step by doing so.
# A pull request from THIS repository that the forge will not move does stop
# it: that one is ours to fix.
#
# This lists and moves, and does nothing else. It does not ask whether
# <branch> is about to land, or whose it is: the caller knows that, and the
# caller must not call this for a head that lives in another repository (a
# fork's branch name says nothing about a branch of that name here).
#
# Prints one line for each thing it decided: "#N moved to <base>",
# "#N left: <why>", or "nothing moved: <why>". What stops it goes to stderr.
#
# Exit: 0 everything stacked was moved or deliberately left; 1 the forge
#       could not be read, a pull request of this repository could not be
#       moved (it says which, and what the forge said), or more were stacked
#       than RETARGET_ROUNDS lists of RETARGET_LIMIT could move; 2 usage.
set -eu
BRANCH="${1:-}"
BASE="${2:-}"
if [ -z "$BRANCH" ] || [ -z "$BASE" ]; then
  echo "usage: retarget.sh <branch> <base>" >&2
  exit 2
fi
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
export GH_REPO="$R"
LIMIT="${RETARGET_LIMIT:-100}"
ROUNDS="${RETARGET_ROUNDS:-10}"
tab=$(printf '\t')
# A branch is not stacked on itself.
[ "$BRANCH" != "$BASE" ] || exit 0

# --- will the merge delete <branch> at all? -----------------------------------
# One read: the default branch's name, and what protects this one. Read
# against the forge 2026-12-23 for a branch under a ruleset, one under a
# branch protection, one under neither, and one that does not exist.
# shellcheck disable=SC2016  # $owner, $name and $ref are GraphQL's variables
facts=$(gh api graphql -f owner="${R%%/*}" -f name="${R#*/}" -f ref="refs/heads/$BRANCH" -f query='
  query($owner: String!, $name: String!, $ref: String!) {
    repository(owner: $owner, name: $name) {
      defaultBranchRef { name }
      ref(qualifiedName: $ref) {
        branchProtectionRule { allowsDeletions }
        rules(first: 100) { nodes { type } }
      }
    }
  }' --jq '.data.repository
    | [.defaultBranchRef.name,
       (.ref.branchProtectionRule.allowsDeletions | tostring),
       ([.ref.rules.nodes[]?.type] | index("DELETION") != null | tostring)]
    | @tsv') || {
  echo "could not read whether a merge deletes $BRANCH" >&2
  exit 1
}
IFS="$tab" read -r default deletions ruled <<EOF
$facts
EOF
kept=''
if [ "$default" = "$BRANCH" ]; then
  kept="is the default branch"
elif [ "$deletions" = false ] || [ "$ruled" = true ]; then
  kept="may not be deleted"
fi
if [ -n "$kept" ]; then
  echo "nothing moved: $BRANCH $kept, so the merge leaves it and what is based on it"
  exit 0
fi

# --- move what is stacked on it -------------------------------------------------
# The list is read again after each round of moves, until it holds nothing
# that has not been dealt with: a list has a limit, and a pull request can be
# opened while this runs. Each one is dealt with once.
seen=' '
stuck=''
round=0
while :; do
  list=$(gh pr list --repo "$R" --base "$BRANCH" --state open --limit "$LIMIT" \
    --json number,headRefName,isCrossRepository \
    --jq '.[] | [.number, .headRefName, .isCrossRepository] | @tsv') || {
    echo "could not list the pull requests stacked on $BRANCH" >&2
    exit 1
  }
  todo=''
  while IFS="$tab" read -r n head cross; do
    [ -n "$n" ] || continue
    case "$seen" in *" $n "*) continue ;; esac
    todo="$todo$n$tab$head$tab$cross
"
  done <<EOF
$list
EOF
  [ -n "$todo" ] || break
  round=$((round + 1))
  if [ "$round" -gt "$ROUNDS" ]; then
    echo "pull requests are still stacked on $BRANCH after $ROUNDS lists of $LIMIT were dealt with" >&2
    exit 1
  fi
  while IFS="$tab" read -r n head cross; do
    [ -n "$n" ] || continue
    seen="$seen$n "
    if [ "$cross" = false ] && [ "$head" = "$BASE" ]; then
      echo "#$n left: its head is $BASE; the branch delete will close it"
    elif said=$(gh pr edit "$n" --repo "$R" --base "$BASE" 2>&1 >/dev/null); then
      echo "#$n moved to $BASE"
    else
      said=$(printf '%s\n' "$said" | head -1)
      if [ "$cross" = true ]; then
        echo "#$n left: it comes from another repository and the forge would not move it (${said:-no reason given}); the branch delete will close it"
      else
        stuck="${stuck}could not move #$n to $BASE: ${said:-no reason given}; point it at $BASE by hand, or close it
"
      fi
    fi
  done <<EOF
$todo
EOF
  [ -z "$stuck" ] || break
done
if [ -n "$stuck" ]; then
  printf '%s' "$stuck" >&2
  exit 1
fi
