#!/bin/sh
# release.sh <pr> -- merge (if auto-merge enabled) and free the queue.
#
# Exit: 8 merge refused (main moved under the change, or the forge refused
#       the merge); 5 the second identity's approval of the head is not on
#       record; 1 what is stacked on the change could not be made ready, or
#       the reviews could not be read; 2 the head could not be read.
#       5, 1 for the reviews, and 2 are answered before anything is moved.
set -eu
pr="$1"; repo="${GH_REPO:-$GITHUB_REPOSITORY}"
# The commit this is about, read once: guard 4b is asked of it and the merge
# is of it (change/merge-approved.sh), or of nothing.
head=$(gh pr view "$pr" --repo "$repo" --json headRefOid -q .headRefOid)

# Guard 4b, at the MERGE. Not redundant with the activation check: with more
# than one deployment in flight, two changes can both pass guard 4b (trunk has
# not moved yet) and then merge in sequence -- the first moves trunk, the
# second lands a tree predating it. Found in sim/ at berths=2. Activation is
# not the last point of reliance; the merge is.
emergency=$(gh pr view "$pr" --repo "$repo" --json labels \
  -q '[.labels[].name] | index("itil:emergency") // empty')
if [ -z "$emergency" ]; then
  state=$(gh pr view "$pr" --repo "$repo" --json mergeStateStatus -q .mergeStateStatus)
  if [ "$state" = "BEHIND" ] || [ "$state" = "DIRTY" ]; then
    base=$(gh pr view "$pr" --repo "$repo" --json baseRefOid -q .baseRefOid)
    class=$(./change/divergence.sh "$base" origin/main || true)
    case "$class" in
      artifact|hotfix)
        gh pr edit "$pr" --repo "$repo" --remove-label staging:passed \
                                        --remove-label deploy:production
        gh pr comment "$pr" --repo "$repo" --body \
          "Merge refused: \`main\` moved during your window and it was a \`$class\` change. Production is deployed but this tree predates what is now on main, so merging it would revert that. Rebase and re-run staging; the berth is held."
        exit 8 ;;
    esac
  fi
fi

# The approval is asked for before anything is moved, and again by
# change/merge-approved.sh just before the merge. Each answer is said on the
# change in its own words: "not on record" asks the second identity to act,
# "could not be read" asks only that the label be said again.
not_merged() { # not_merged <exit code of approve.sh standing or merge-approved.sh>
  short=$(printf '%s' "$head" | cut -c1-7)
  case "$1" in
    5) said="the second identity's approval of \`$short\` is not on record, so nothing was merged. Production is deployed and this change is not on \`main\`. The berth is held. The second identity approves this commit, then the label that started this is said again." ;;
    8) return 0 ;;
    2) said="which commit this change is at could not be read from the forge (\`${head:-nothing}\`), so nothing was merged. Production is deployed and this change is not on \`main\`. The berth is held. Say the label that started this again." ;;
    *) said="the reviews of this change could not be read from the forge, so whether the second identity's approval of \`$short\` stands is not known, and nothing was merged. Production is deployed and this change is not on \`main\`. The berth is held. Say the label that started this again." ;;
  esac
  gh pr comment "$pr" --repo "$repo" --body "Merge refused: $said" >/dev/null 2>&1 || true
}

if [ "${AUTO_MERGE:-1}" = "1" ]; then
  arc=0
  ./change/approve.sh standing "$pr" "$head" >/dev/null || arc=$?
  if [ "$arc" != 0 ]; then
    not_merged "$arc"
    exit "$arc"
  fi
  # What is stacked on the change is pointed at its base before the merge
  # deletes the branch: a pull request whose base branch is deleted is closed
  # (change/retarget.sh; #161, 2026-12-23). A head in another repository has
  # no branch here to be stacked on. What was moved or left is said on the
  # change at once. If the forge will not make a move that is ours to make,
  # nothing is merged and the berth is held.
  stack=$(gh pr view "$pr" --repo "$repo" --json headRefName,baseRefName,isCrossRepository \
    -q 'if .isCrossRepository then "" else "\(.headRefName) \(.baseRefName)" end')
  if [ -n "$stack" ]; then
    src=0
    # shellcheck disable=SC2086  # two words: the branch, and the base it lands on
    stacked=$(./change/retarget.sh $stack 2>&1) || src=$?
    if [ "$src" != 0 ]; then
      gh pr comment "$pr" --repo "$repo" --body \
        "Merge refused: what is stacked on this change could not be made ready for the merge, which deletes this branch and closes whatever is still based on it. The berth is held.

$(printf '%s\n' "$stacked" | sed 's/^/- /')"
      exit 1
    fi
    if [ -n "$stacked" ]; then
      printf '%s\n' "$stacked"
      # The moves are made. Failing to say so must not stop the merge.
      gh pr comment "$pr" --repo "$repo" --body "What is stacked on this change, ahead of the merge:

$(printf '%s\n' "$stacked" | sed 's/^/- /')" >/dev/null 2>&1 ||
        echo "could not comment on #$pr; what was moved is in the lines above" >&2
    fi
  fi
  # THE MERGE IS change/merge-approved.sh's: that commit, and only if the
  # second identity's approval of it stands (ADR 0008). This script had its
  # own merge and asked nobody. Nothing here makes the approval: this runs
  # with a workflow's own token, which is not a reviewer.
  mrc=0
  ./change/merge-approved.sh "$pr" "$head" || mrc=$?
  if [ "$mrc" != 0 ]; then
    not_merged "$mrc"
    exit "$mrc"
  fi
else
  gh pr comment "$pr" --repo "$repo" --body "Production healthy. Ready to merge; the staging queue frees on merge."
fi
gh pr edit "$pr" --repo "$repo" \
  --remove-label deploy:staging --remove-label deploy:production \
  --remove-label staging:passed --remove-label production:healthy
./change/lock.sh release

# Announce ONCE, on the queue issue -- never fan out to every waiter.
#
# The previous version commented on each blocked:queue PR. At the several-
# hundred-PR scale that is one API call per waiter per release, and worse than
# the cost: the queue has no ordering, so telling everyone at once produces a
# thundering herd that all rebase and race for a berth exactly one of them can
# take. Announcing once turns the queue into something waiters read rather than
# something that pages them.
gh issue comment "${QUEUE_ISSUE:-1}" --repo "$repo" --body \
  "Staging freed by #$pr at $(date -u +%FT%TZ). Next claimant: rebase onto \`main\` first -- guard 0 will refuse a branch that is behind."
