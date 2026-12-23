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
# author merges <base> into it. That changes nothing of its own work (it
# also brings in whatever else <base> has gained), and the list is then its
# own.
#
# NOTHING STACKED, NOTHING ASKED. The list is read first. If it is empty,
# which is nearly every landing, that one read is all this does: no other
# question can stop a landing that has nothing stacked on it.
#
# WHAT IS LEFT ALONE, AND WHY IT DOES NOT STOP THE LANDING.
# - <branch> may outlive the merge: it is the default branch, or the forge
#   calls it protected, or a rule of type deletion applies to it. Then
#   nothing based on it is moved. Without this a pull request FROM main into
#   a release branch would repoint every open pull request in the repository
#   at that branch. The three reads are ones any token that can read the
#   repository can make (the default branch; branches/<branch>;
#   rules/branches/<branch>). They err toward NOT moving, and widely: the
#   forge calls a branch protected when ANY rule covers it, so in a
#   repository with a ruleset over every branch (seen elsewhere: one whose
#   only rule asks for a review) this moves nothing, ever. Such a branch is
#   treated as kept, its children are not moved, and the branch delete
#   closes them, which is what happened to every stacked pull request before
#   this script existed. This repository has no rulesets today; if one is
#   added that covers feature branches, this needs a narrower question.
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
# LIMITS.
# - The three reads about the branch were tried against the forge with an
#   admin's token (2026-12-23), not with a workflow's. If one of them is
#   refused to the workflow's token, a landing WITH something stacked on it
#   stops (exit 1) and a landing with nothing stacked is not affected. If
#   one answers wrongly "not protected", children of a branch that survives
#   are pointed at <base>; if wrongly "protected", they are left and closed.
# - The list is read again after each round of moves. A pull request that
#   was left stays in it; if such ones fill a whole list, whatever is behind
#   them cannot be seen and this stops (exit 1). And someone who opens a new
#   pull request on <branch> in time with each of RETARGET_ROUNDS lists can
#   stop a landing that way: it then fails closed, with nothing merged.
#
# Exit: 0 nothing was stacked, or everything stacked was moved or
#       deliberately left; 1 the forge could not be read, a pull request of
#       this repository could not be moved (it says which, and what the
#       forge said), a list was full of ones already dealt with, or more
#       were stacked than RETARGET_ROUNDS lists of RETARGET_LIMIT could
#       move; 2 usage.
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

# --- what is stacked on it ------------------------------------------------------
# One line for each: number, whether it comes from another repository, and
# the name of its head (last, so that nothing after it can shift).
stacked_now() {
  list=$(gh pr list --repo "$R" --base "$BRANCH" --state open --limit "$LIMIT" \
    --json number,headRefName,isCrossRepository \
    --jq '.[] | [.number, .isCrossRepository, .headRefName] | @tsv') || {
    echo "could not list the pull requests stacked on $BRANCH" >&2
    exit 1
  }
}
stacked_now
[ -n "$list" ] || exit 0

# --- may <branch> outlive the merge? --------------------------------------------
# Asked only now that something is stacked on it. Each answer is one value,
# read by jq from one request.
enc=$(jq -rn --arg b "$BRANCH" '$b | @uri')
default=$(gh api "repos/$R" --jq .default_branch) || {
  echo "could not read which branch of $R is the default" >&2
  exit 1
}
protected=$(gh api "repos/$R/branches/$enc" --jq .protected) || {
  echo "could not read whether $BRANCH is protected" >&2
  exit 1
}
ruled=$(gh api "repos/$R/rules/branches/$enc?per_page=100" \
  --jq '[.[] | select(.type == "deletion")] | length') || {
  echo "could not read the rules that apply to $BRANCH" >&2
  exit 1
}
kept=''
if [ "$default" = "$BRANCH" ]; then
  kept="is the default branch"
elif [ "$protected" != false ]; then
  kept="is protected"
elif [ "$ruled" != 0 ]; then
  kept="is under a rule against deletion"
fi
if [ -n "$kept" ]; then
  echo "nothing moved: $BRANCH $kept, so the merge may leave it and what is based on it"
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
  todo=''
  listed=0
  while IFS="$tab" read -r n cross head; do
    [ -n "$n" ] || continue
    listed=$((listed + 1))
    case "$seen" in *" $n "*) continue ;; esac
    todo="$todo$n$tab$cross$tab$head
"
  done <<EOF
$list
EOF
  if [ -z "$todo" ]; then
    # A list that is full of what was already dealt with hides what is
    # behind it.
    if [ "$listed" -ge "$LIMIT" ]; then
      echo "could not see past the $listed pull requests already dealt with on $BRANCH: the list is full, and more may be stacked behind them" >&2
      exit 1
    fi
    break
  fi
  round=$((round + 1))
  if [ "$round" -gt "$ROUNDS" ]; then
    echo "pull requests are still stacked on $BRANCH after $ROUNDS lists of $LIMIT were dealt with" >&2
    exit 1
  fi
  while IFS="$tab" read -r n cross head; do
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
  stacked_now
done
if [ -n "$stuck" ]; then
  printf '%s' "$stuck" >&2
  exit 1
fi
