#!/bin/sh
# unaffected.sh <pr> -- release:skip: nothing to release, so merge.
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
# Exit: 0 merged; 3 refused (app:* present, or draft); 4 gates not green; 2 usage.
set -eu
PR="${1:?usage: unaffected.sh <pr>}"
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"; export GH_REPO="$R"
cd "$(dirname "$0")/.."
say() { gh pr comment "$PR" --repo "$R" --body "$1" >/dev/null 2>&1 || true; }
j=$(gh pr view "$PR" --repo "$R" --json state,isDraft,headRefOid,headRefName,labels)
[ "$(printf '%s' "$j" | jq -r .state)" = OPEN ] || { echo "#$PR is not open"; exit 2; }
labels=$(printf '%s' "$j" | jq -r '[.labels[].name]|join(" ")')
full_sha=$(printf '%s' "$j" | jq -r '.headRefOid')
sha=$(printf '%s' "$full_sha" | cut -c1-7)
case " $labels " in *" release:skip "*) ;; *) echo "no release:skip on #$PR"; exit 2 ;; esac
if [ "$(printf '%s' "$j" | jq -r .isDraft)" = true ]; then echo "#$PR is a draft"; exit 3; fi
units=$(printf '%s\n' $labels | grep '^app:' | tr '\n' ' ' || true)
if [ -n "$units" ]; then
  say "Refused: \`release:skip\` says the estate is untouched, and the labeller attached \`${units% }\` from the diff. Both cannot be true. A person removes the label that is wrong: withdraw \`release:skip\` and say \`release:start\`, or explain in the PR why the labeller is wrong and fix the labeller."
  echo "refused: unaffected with $units"; exit 3
fi
# The labels are the labeller's finding, and the labeller can be absent: from
# 2026-12-15 every run of it was a startup_failure (GitHub restricts
# pull_request_target on public repos by default), so no PR carried app:* and
# the check above passed every change. The diff is the evidence the labeller
# reads; read it here too, with the labeller's own deployable surface. A
# person who set app:* by hand under labeler:skip has said so on the PR, and
# that declaration stands. Fail closed: no diff, no merge.
case " $labels " in
*" labeler:skip "*) ;;
*)
  if ! files=$(gh pr diff "$PR" --repo "$R" --name-only); then
    echo "refused: could not read the diff of #$PR"; exit 3
  fi
  touched=$(printf '%s\n' "$files" | grep -E '^(apps|shared|external)/' | head -5 || true)
  if [ -n "$touched" ]; then
    # shellcheck disable=SC2016 # the backticks are Markdown, not a command
    say "Refused: \`release:skip\` says the estate is untouched, and the diff touches the deployable surface: $(printf '%s' "$touched" | sed 's/.*/`&`/' | tr '\n' ' ')with no \`app:*\` label to say so. The labeller did not run or did not see it. Say \`release:start\` instead."
    echo "refused: unaffected but the diff touches $(printf '%s' "$touched" | tr '\n' ' ')"; exit 3
  fi
  ;;
esac
# Guard 2, read from the forge: the same four gates promote.yml requires, the
# latest run of each, on THIS head. The skip path used to re-run the whole
# suite here through gates/report.sh even when CI had already passed it on
# the same SHA -- and the local suite includes the TLA+ model check, so a
# README merge took 15+ minutes of every core on a shared box (#135,
# 2026-12-15). release:start never paid that: promote.yml reads CI. Now
# neither does release:skip. Same gates, same head, one place they ran.
gates=$(gh api "repos/$R/commits/$full_sha/check-runs?per_page=100" \
  --jq '[.check_runs[] | select(.name|test("^(gate-selftest|lint|test|e2e)$"))]
        | group_by(.name) | map(max_by(.started_at)) | map({name, status, conclusion})' \
  2>/dev/null || echo '[]')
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
# The approval used to be `|| true` with its output thrown away, so a refusal
# was invisible: #135 was opened BY aygp-dr, the forge refused aygp-dr
# approving its own PR, and the change merged with no review and nothing on
# the ticket saying so. It still does not block -- release:skip is a person's
# intent and the gates are the check -- but the PIR now says what happened.
# In Actions there is no keychain: the second identity's token comes from the
# APPROVER_TOKEN secret (release.yml). Unset there, the approval is refused
# and the PIR says so; the merge still happens, as it does here on a refusal.
approver_token="${APPROVER_TOKEN:-$(gh auth token --user aygp-dr 2>/dev/null || true)}"
if approve_err=$(GH_TOKEN="$approver_token" gh pr review "$PR" --repo "$R" --approve \
     --body "Approved by the second identity under its standing delegation: \`release:skip\`, no \`app:*\` from the labeller, gates green on \`$sha\`. No deployment is owed." 2>&1 >/dev/null); then
  approval="aygp-dr, under its standing delegation"
else
  approval="NONE -- the second identity's approval was refused: $(printf '%s' "$approve_err" | grep -v -e '^hint:' -e '^  ' | head -1)"
  echo "approval refused: $approve_err" >&2
fi
gh pr merge "$PR" --repo "$R" --squash --delete-branch >/dev/null
say "## Post-implementation review -- unaffected

| | |
|---|---|
| build | \`$sha\` |
| deployment | none, by declaration (\`release:skip\`) |
| the labeller agreed | no \`app:*\` on the head |
| gates | green on \`$sha\` ($gate_source) |
| approval | $approval |
| window, berth, observations | none: nothing to observe |

The merge is the record. \`release:skip\` stays: it is the reason no deployment exists for this change."
echo "merged #$PR ($sha) as unaffected"
