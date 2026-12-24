#!/bin/sh
# unaffected.sh <pr> [head] [--check] -- release:skip: nothing to release, so merge.
#
# A person's claim that the deployable estate is not touched by this change.
# The claim is checked against the labeller's finding: a change carrying any
# app:* while claiming unaffected is the two-classes defect in another
# namespace and is refused until a person removes the label that is wrong.
# No berth, no window, no observation. The non-deployment gates must be green
# on the head and the second identity approves under its standing delegation;
# the merge is then the forge's act and the PIR says: no deployment, by
# declaration, and the labeller agreed. Rule UnaffectedMerges (2026-09-15).
#
# With [head], the change must still be AT that commit (change/land.sh names
# the head it checked). Either way the merge names the head whose gates were
# read here, so a push between the read and the merge merges nothing.
#
# Before the merge, whatever is stacked on the change is pointed at the base
# it is landing on (change/retarget.sh): the merge deletes the branch, and a
# pull request whose base branch is deleted is closed. change/land.sh has
# already done that with the workflow's own token by the time it calls this,
# so here it finds nothing to move; called alone, as the host's scheduler
# calls it, this is where it happens.
#
# LAND_MOVED_STACKED=1 says that has been done and is not to be done again.
# Only change/land.sh sets it, for the one call it makes as the second
# identity: the second identity then lists nothing, moves nothing and says
# nothing about what is stacked. Set by hand, it only brings back what
# happened before change/retarget.sh existed.
#
# With --check (a head must be named) every question is asked and nothing is
# done: nothing moved, approved or merged, and no gate is run here, on a
# host either. Exit 0 then means "this would be merged". change/land.sh asks
# that before it moves anything. It asks with the workflow's token, and the
# call that merges reads the gates again as the second identity: a read that
# fails only for that identity is "gates not green" (4) after the move.
#
# THE SECOND IDENTITY'S APPROVAL IS REQUIRED, NOT REPORTED (ADR 0008).
# change/approve.sh is asked whether it can be made before anything is moved,
# makes it, and reads it back from the forge. No credential, a credential
# that is someone else's, a change the second identity wrote, a refusal, or
# an approval that is not on the forge's record: exit 5, and nothing merged.
#
# Exit: 0 merged (or, with --check, would be); 3 refused (app:* present,
#       draft, or the head moved); 4 gates not green; 5 the approval did not
#       operate, or cannot; 1 a pull request of this repository stacked on
#       the change could not be moved, the approval's record could not be
#       read, or the merge failed; 2 usage.
set -eu
usage() {
  echo "usage: unaffected.sh <pr> [head] [--check]"
  exit 2
}
[ "$#" -ge 1 ] && [ "$#" -le 3 ] || usage
PR="$1"
# A number and nothing else. To gh an empty word means "the pull request of
# the branch checked out here", so an unset variable in the caller would land
# whatever that happens to be.
case "$PR" in '' | *[!0-9]*) usage ;; esac
WANT="${2:-}"
CHECK="${3:-}"
# The second word is a head. "unaffected.sh 42 --check" names none.
case "$WANT" in -*) usage ;; esac
case "$CHECK" in
  '') ;;
  --check) [ -n "$WANT" ] || usage ;;
  *) usage ;;
esac
[ "$#" -lt 3 ] || [ -n "$CHECK" ] || usage
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"; export GH_REPO="$R"
cd "$(dirname "$0")/.."
say() { gh pr comment "$PR" --repo "$R" --body "$1" >/dev/null 2>&1 || true; }
# say_once <reason> <words>: the words, unless the last comment on the change
# already carries that reason. The host's scheduler asks again every twenty
# seconds for as long as release:skip is on, and a change the second identity
# cannot approve would be told so three times a minute.
say_once() {
  last=$(gh api "repos/$R/issues/$PR/comments?per_page=100" --paginate --jq '.[] | .body | @json' 2>/dev/null | tail -1) || last=''
  if printf '%s' "$last" | grep -qF -- "$1"; then return 0; fi
  say "$2"
}
j=$(gh pr view "$PR" --repo "$R" --json state,isDraft,headRefOid,headRefName,baseRefName,isCrossRepository,labels)
[ "$(printf '%s' "$j" | jq -r .state)" = OPEN ] || { echo "#$PR is not open"; exit 2; }
full_sha=$(printf '%s' "$j" | jq -r '.headRefOid')
sha=$(printf '%s' "$full_sha" | cut -c1-7)
# Exact names: a label CALLED "x release:skip y" is not release:skip.
printf '%s' "$j" | jq -e '.labels | any(.name == "release:skip")' >/dev/null || { echo "no release:skip on #$PR"; exit 2; }
if [ -n "$WANT" ] && [ "$WANT" != "$full_sha" ]; then echo "#$PR is at $sha, not at $(printf '%s' "$WANT" | cut -c1-7): the head moved"; exit 3; fi
if [ "$(printf '%s' "$j" | jq -r .isDraft)" = true ]; then echo "#$PR is a draft"; exit 3; fi
units=$(printf '%s' "$j" | jq -r '[.labels[].name | select(startswith("app:"))] | join(" ")')
if [ -n "$units" ]; then
  say "Refused: \`release:skip\` says the estate is untouched, and the labeller attached \`${units% }\` from the diff. Both cannot be true. A person removes the label that is wrong: withdraw \`release:skip\` and say \`release:start\`, or explain in the PR why the labeller is wrong and fix the labeller."
  echo "refused: unaffected with $units"; exit 3
fi
# Guard 2, read from the forge: the same four gates promote.yml requires, the
# latest run of each, on THIS head. The skip path used to re-run the whole
# suite here through gates/report.sh even when CI had already passed it on
# the same SHA -- and the local suite includes the TLA+ model check, so a
# README merge took 15+ minutes of every core on a shared box (#135,
# 2026-12-15). release:start never paid that: promote.yml reads CI. Now
# neither does release:skip. Same gates, same head, one place they ran.
# The read is change/gates.sh, which counts only what GitHub Actions reported.
gates=$(./change/gates.sh "$full_sha" 2>/dev/null || echo '[]')
names=$(printf '%s' "$gates" | jq -r 'map(.name) | sort | join(" ")')
if [ "$names" = "e2e gate-selftest lint test" ]; then
  # Still running is "not yet", not "red", and says nothing: the label stays
  # on and the next tick asks again. A comment every 20s is noise.
  if [ "$(printf '%s' "$gates" | jq '[.[] | select(.status != "completed")] | length')" -gt 0 ]; then
    echo "gates still running on $sha; next tick"; exit 4
  fi
  if [ "$(printf '%s' "$gates" | jq '[.[] | select(.conclusion != "success")] | length')" -gt 0 ]; then
    say "Not merged yet: the gates are not green on \`$sha\` ($(printf '%s' "$gates" | jq -r '[.[] | select(.conclusion != "success") | .name] | join(", ")')). \`release:skip\` waives the estate, never the gates."
    echo "gates not green on $sha"; exit 4
  fi
  gate_source="CI, on the forge"
elif [ -n "${GITHUB_ACTIONS:-}" ]; then
  # IN ACTIONS THE GATES ARE NEVER RE-RUN HERE. The branch below checks out
  # the pull request's head and runs ITS gates/report.sh, and in Actions this
  # process holds the second identity's token: a change that removed gate.yml
  # would reach this line with nothing on the forge and have its own script
  # run beside that token. On a host the person running the scheduler already
  # holds every token there is; in a runner the token is the thing protected.
  say "Not merged: the gates did not report on \`$sha\` (found: ${names:-none}; reported by GitHub Actions). In Actions they are not re-run in their place. \`release:skip\` waives the estate, never the gates."
  echo "gates did not report on $sha, and are not re-run in Actions"; exit 4
elif [ "$CHECK" = --check ]; then
  # --check does nothing, and running the head's gates in a worktree and
  # posting their statuses is something.
  echo "gates did not report on $sha (found: ${names:-none}), and --check does not run them here"
  exit 4
else
  # NOTHING ON THE FORGE: CI did not run on this head (issue #34, GitHub
  # stopped scheduling jobs). Only then are the gates run here.
  #
  # gates/report.sh refuses unless the working tree it runs in is ALREADY at
  # the PR's head -- deliberately: "this script does not check anything out --
  # moving the caller's tree under them is worse." The caller here is the
  # scheduler's own long-running checkout, mid-edit more often than not, so
  # unaffected.sh keeps ITS OWN worktree, one per PR, and checks THAT out,
  # never the scheduler's. One shared worktree raced two PRs against each
  # other the first time this ran (2026-09-16); per-PR is the fix.
  WT="${SKIP_CHECK_WT:-worktrees/skip-check-$PR}"
  if [ ! -d "$WT" ]; then git worktree add -q "$WT" --detach >/dev/null 2>&1 || true; fi
  git fetch -q origin "$full_sha" 2>/dev/null || git fetch -q origin >/dev/null 2>&1
  if ! git -C "$WT" checkout -q --detach "$full_sha" 2>/dev/null; then
    say "Not merged yet: could not check out \`$sha\` to run the gates on it."
    echo "checkout of $full_sha failed"; exit 4
  fi
  if ! ( cd "$WT" && GH_REPO="$R" ./gates/report.sh "$PR" ) >/dev/null 2>&1; then
    say "Not merged yet: the gates are not green on \`$sha\`. \`release:skip\` waives the estate, never the gates."
    echo "gates not green on $sha"; exit 4
  fi
  gate_source="run here, CI reported nothing"
fi
# Can the approval be made at all? Asked before anything stacked on the
# change is moved, and by --check: a change the second identity cannot
# approve would not be merged.
rc=0
able=$(./change/approve.sh check "$PR" 2>&1) || rc=$?
if [ "$rc" != 0 ]; then
  why=$(printf '%s\n' "$able" | tail -1)
  [ "$CHECK" = --check ] || say_once "$why" "Not merged: the second identity's approval is a control on this path, and it cannot operate. Nothing was moved or merged.

- $why

\`release:skip\` waives the estate, never the approval."
  echo "not merged: $why" >&2
  exit "$rc"
fi
if [ "$CHECK" = --check ]; then
  echo "#$PR ($sha) would be merged as unaffected"
  exit 0
fi
# WHAT IS STACKED ON THE CHANGE IS MOVED FIRST, after every question above and
# before anything is approved or merged. #160's merge deleted its branch and
# the forge closed #161, which was based on it (2026-12-23). A head in
# another repository has no branch here for anything to be stacked on. What
# was moved or left is said on the change at once. A move the forge will not
# make stops the landing: exit 1, which is neither a refusal of the claim nor
# the gates.
if [ "${LAND_MOVED_STACKED:-}" != 1 ] &&
  [ "$(printf '%s' "$j" | jq -r '.isCrossRepository // false')" = false ]; then
  branch=$(printf '%s' "$j" | jq -r .headRefName)
  base=$(printf '%s' "$j" | jq -r '.baseRefName // "main"')
  rc=0
  stacked=$(./change/retarget.sh "$branch" "$base" 2>&1) || rc=$?
  if [ "$rc" != 0 ]; then
    say "Not merged: what is stacked on this change could not be made ready for the merge, which deletes this branch and closes whatever is still based on it.

$(printf '%s\n' "$stacked" | sed 's/^/- /')"
    printf 'not merged: what is stacked on #%s could not be made ready\n%s\n' "$PR" "$stacked"
    exit 1
  fi
  [ -z "$stacked" ] || say "What is stacked on this change, ahead of the merge:

$(printf '%s\n' "$stacked" | sed 's/^/- /')"
fi
# THE APPROVAL, OR NO MERGE (ADR 0008). It used to be `|| true` with its
# output thrown away, so a refusal was invisible: #135 was opened BY aygp-dr,
# the forge refused aygp-dr approving its own change, and it merged with no
# review and nothing on the ticket saying so. Then the refusal was written
# into the PIR and the merge went on, which is how nine changes landed
# between 2026-12-15 and 2026-12-23 with no review on any of them and
# "approval: NONE" in each PIR. A line nobody has to read stops nothing.
# change/approve.sh now makes the approval, of this commit, unless it
# already stands, and reads it back from the forge's record; if the control
# did not operate, the change is told why, once, and nothing is merged.
rc=0
approved=$(./change/approve.sh approve "$PR" "$full_sha" \
  "Approved by the second identity under its standing delegation: \`release:skip\`, no \`app:*\` from the labeller, gates green on \`$sha\`. No deployment is owed." 2>&1) || rc=$?
if [ "$rc" != 0 ]; then
  why=$(printf '%s\n' "$approved" | tail -1)
  say_once "$why" "Not merged: the second identity's approval is a control on this path, and it did not operate. Nothing was merged.

- $why

\`release:skip\` waives the estate, never the approval."
  echo "not merged: $why" >&2
  exit "$rc"
fi
approved=$(printf '%s\n' "$approved" | tail -1)
approver=${approved%% *}
review=${approved#* }
echo "control approval: operated: $approver, review $review on $sha, read back from the forge"
gh pr merge "$PR" --repo "$R" --squash --delete-branch --match-head-commit "$full_sha" >/dev/null
say "## Post-implementation review -- unaffected

| | |
|---|---|
| build | \`$sha\` |
| deployment | none, by declaration (\`release:skip\`) |
| the labeller agreed | no \`app:*\` on the head |
| gates | green on \`$sha\` ($gate_source) |
| approval | $approver, under its standing delegation: review $review on \`$sha\`, read back from the forge's record |
| window, berth, observations | none: nothing to observe |

The merge is the record. \`release:skip\` stays: it is the reason no deployment exists for this change."
echo "merged #$PR ($sha) as unaffected"
