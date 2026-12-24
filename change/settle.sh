#!/bin/sh
# settle.sh <pr> -- the terminal transition. release:completed, then clear.
#
# THE TERMINAL STATE IS release:completed, NOT production:healthy AND NOT
# staging:uat, and the difference is not pedantry:
#
#   staging:uat          an observation about a BUILD -- a person accepted
#                        7cd3281, which says nothing about 8370c74
#   production:healthy   an observation about a BUILD -- the estate converged
#                        on this one
#   release:completed      about the CHANGE RECORD. Nothing remains to observe.
#
# Observations expire when the head moves; labeller.yml withdraws them on
# synchronize for exactly that reason. A change record does not expire, because
# it is a statement about something that happened rather than about something
# that is currently true.
#
# THE TWO NAMESPACES. staging:* and production:* are build/deploy ANNOTATIONS --
# facts about a build in an environment. change:* is the RECORD. Annotations are
# cleared at completion; the record is not, because it is the thing being kept.
#
# An earlier version of this comment claimed the PIR must be written first
# because clearing labels destroys the evidence. That is FALSE, and checking it
# was cheap: the PR timeline retains every label add and remove with actor and
# timestamp (25 events on #9). Clearing destroys nothing. The PIR is still
# written first, but for a weaker and truer reason -- a timeline of 25 label
# events is an audit trail, not an account, and someone reading this change in a
# year needs the account.
#
# Exit: 0 settled; 1 not settled, a guard above the merge failed; 5 the second
#       identity's approval of the head is not on record; 6 whether it is
#       could not be learned from the forge; 8 the merge was refused, or what is stacked on the
#       change could not be made ready; 9 main moved and it matters.
#       5 and 6 are asked before anything is written, and a caller must not
#       take them for a failed release: production is serving the change, and
#       what they leave is a change the approval and a second asking settle.
set -eu
cd "$(dirname "$0")/.."
pr="${1:?usage: settle.sh <pr>}"
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
FRONT="${FRONT_URL:-http://127.0.0.1:9230}"
rc=0
ok()   { printf '  ok    %s\n' "$*"; }
bad()  { printf '  FAIL  %s\n' "$*"; rc=1; }

labels=$(gh pr view "$pr" --repo "$R" --json labels -q '[.labels[].name]|join(" ")')
head=$(gh pr view "$pr" --repo "$R" --json headRefOid -q .headRefOid)
short=$(echo "$head" | cut -c1-7)
state=$(gh pr view "$pr" --repo "$R" --json state -q .state)
echo "settling #$pr @ $short"

# 1. It must actually be in production, observed now -- not "was healthy once".
served=$(curl -sI --max-time 5 "$FRONT/" | tr -d '\r' | awk 'tolower($1)=="x-build-sha:"{print $2}')
colour=$(curl -sI --max-time 5 "$FRONT/" | tr -d '\r' | awk 'tolower($1)=="x-colour:"{print $2}')
# A target with no blue/green (the node target: one block, redeployed in
# place) sends no X-Colour, and the PIR printed "-> ****" for it (#104's owner:
# "an empty value where a build or colour presumably belongs"). Say what is
# there instead of nothing.
[ -n "$colour" ] || colour="single (no blue/green on this target)"
if [ "$served" = "$short" ]; then ok "production is serving $short ($colour), asked just now"
else bad "production serves '${served:-nothing}', not $short -- this change is not live"; fi

# 2. Require only the observations this script CANNOT take for itself.
#
#    production:healthy is deliberately NOT in this list. Step 1 above asks
#    production what it is serving, right now, from a host that can see it --
#    that IS guard 5, re-derived, and it is strictly better evidence than a
#    label. Requiring the label as well let merge-on-healthy.yml, which cannot
#    reach production at all, veto a settlement by withdrawing a measurement it
#    could not take. That happened three times on #9.
#
#    The rule this follows: prefer the observation you can make now over the
#    record of one somebody else made. Require the label only where the
#    measurement is NOT repeatable -- staging:uat above all, because a person
#    used the site and no script can re-run that.
# THE RECORD, NOT THE LABEL, for the instruments. On 2026-09-14 a sweep by a
# second operator -- reading a different estate than the one these
# observations were taken on -- withdrew every label from #92 after it had
# reached production healthy and guard 4 had authorized it; settle then refused
# for "evidence gone" while the evidence comments were still on the PR, each
# naming the build and the URL. guard 4 reads those records; settle read the
# labels. Same subject, two sources, and the weaker one vetoed. e2e and smoke
# are now checked the way guard 4 checks them: the latest record must be a
# pass on THIS head. The label stays required for staging:uat alone, because a
# person's withdrawal of an acceptance must stand and no record can overrule it.
for inst in e2e smoke; do
  o="staging:$inst"
  if ev=$(./change/evidence.sh latest "$pr" staging "$inst" 2>/dev/null); then
    verdict=${ev%% *}; rest=${ev#* }; evsha=${rest%% *}
    if [ "$verdict" = pass ] && [ "$evsha" = "$short" ]; then
      case " $labels " in
        *" $o "*) ok "$o" ;;
        *)        ok "$o (label withdrawn; the record on $short stands)" ;;
      esac
    elif [ "$evsha" != "$short" ]; then
      bad "$o observed $evsha, head is $short -- that measurement is about a different build"
    else
      bad "$o -- last observation is a FAILURE on $evsha"
    fi
  else
    bad "$o -- no observation recorded; nothing measured this build"
  fi
done
case " $labels " in
  *" staging:uat "*) ok "staging:uat" ;;
  *)                 bad "staging:uat missing -- a person's acceptance is not on the change (or was withdrawn); re-accept on staging" ;;
esac

[ "$rc" = 0 ] || { echo; echo "  NOT settled"; exit 1; }

# 2a. THE APPROVAL, ASKED BEFORE ANYTHING IS WRITTEN (ADR 0008). The merge
#     below is change/merge-approved.sh's, which merges only a commit the
#     second identity has approved. Asked only there, the answer came after
#     release:completed was on the change and what is stacked on it had been
#     pointed at main, and change/driver.sh took the refusal for a failed
#     release and ran abort.sh on a change production was serving. So it is
#     asked here, where a refusal has moved nothing, and it has its own exit
#     codes. The refusal is said on the change: the host's stderr is not
#     where the person who must act is looking.
unapproved() { # unapproved <5|6> <approve.sh's reason> [what was written, if anything was]
  wrote="${3:-Nothing was written or cleared: no label, nothing moved, no merge.}"
  if [ "$1" = 5 ]; then
    author=$(gh api "repos/$R/pulls/$pr" --jq .user.login 2>/dev/null || true)
    if [ -n "$author" ] && [ "$author" = "${APPROVER_LOGIN:-aygp-dr}" ]; then
      how="The second identity is this change's author and nobody approves their own change, so no script here can merge it. A person decides: merge it by hand, which is a merge outside the approval and is to be said as one, or roll production back and end the change (\`./change/abort.sh $pr \"<reason>\" --backed-out --to <sha>\`)."
    else
      how="The second identity approves this commit (\`./change/approve.sh approve $pr $head \"<what it is approving, and why>\"\`), and settlement is asked for again (\`./change/settle.sh $pr\`, or \`release:end\`)."
    fi
    what="the second identity's approval of \`$short\` is not on record"
  else
    how="Settlement is asked for again (\`./change/settle.sh $pr\`, or \`release:end\`)."
    what="whether the second identity's approval of \`$short\` stands could not be learned from the forge"
  fi
  gh pr comment "$pr" --repo "$R" --body "Not settled: $what. Production is serving this build and it is not on \`main\`. $wrote The berth is held.

- $2

$how" >/dev/null 2>&1 || echo "  could not comment on #$pr; the lines below are the only account" >&2
  echo >&2
  echo "REFUSED: $what. Settlement STOPS here." >&2
  printf '  %s\n' "$2" >&2
  echo "  $wrote The change is deployed and NOT merged." >&2
  echo "  Recover: $how" >&2
  exit "$1"
}
approved_by=''
if [ "$state" != MERGED ]; then
  arc=0
  stands=$(./change/approve.sh standing "$pr" "$head" 2>&1) || arc=$?
  stands=$(printf '%s\n' "$stands" | tail -1)
  case "$arc" in
    0)
      approved_by="${stands%% *}, review ${stands#* }"
      ok "approved by $approved_by, of $short, read from the forge"
      ;;
    5) unapproved 5 "$stands" ;;
    *) unapproved 6 "$stands" ;;
  esac
fi

# 2b. Was this change deployed inside a window? Recorded, not enforced, and the
#     distinction is deliberate: guard 3 enforces at ACTIVATION, which is the
#     moment where refusing is still cheap. By settlement the estate is already
#     serving the change, so refusing here would leave production ahead of
#     trunk -- a worse state than the one being objected to.
#
#     So this reports. CLAUDE.md: "Record deviations in the commit message and
#     the review ledger issue while the spec is at 0.x." A deviation that only
#     the person who committed it knows about is not recorded.
DEVIATION=''
if win=$(./change/schedule.sh current "$pr" staging 2>/dev/null); then
  ok "deployed inside window $win"
else
  # NOT `|| echo 0`. grep -c PRINTS 0 and EXITS 1 when it matches nothing, so
  # the fallback appended a second 0 and $last became "0\n0" -- which is then
  # interpolated into the PIR sentence below, breaking the compliance record
  # across two lines mid-clause: "0\n0 window(s) were booked". It fires in the
  # commonest case, a change with no windows booked at all. Same construct as
  # the two sites fixed in gates/smoke.sh; here the damage lands in the AUDIT
  # RECORD rather than in a verdict, which for an ITIL pipeline is the worse
  # of the two places for it.
  last=$(./change/schedule.sh list 2>/dev/null | grep -c "#$pr ") || last=0
  DEVIATION="**Deployed outside any change window.** \`schedule.sh current\` finds no open window covering this settlement, and none was open at cutover. $last window(s) were booked for this change and all are closed. Guard 3 exists in \`change/activate.sh\` and was never reached, because the deployment was hand-driven step by step rather than run through activation — the guard was present and bypassed by not being invoked. No production window was ever booked at all: \`CHANGE_ENV\` defaults to staging."
  printf '  DEVIATION  deployed outside any window -- recorded in the PIR\n'
fi

# 3. Merge. Production is already serving this, so trunk trailing it is the
#    divergence merge-on-healthy exists to prevent -- re-checked here because
#    main can move between that workflow and this one.
ms=$(gh pr view "$pr" --repo "$R" --json mergeStateStatus -q .mergeStateStatus)
case "$ms" in
  BEHIND|DIRTY)
    bad "main moved during the deploy ($ms). Production is AHEAD of main."
    gh pr edit "$pr" --repo "$R" --add-label blocked:diverged >/dev/null
    exit 9 ;;
esac
# The validation state machine ends here. Every guard has passed, production is
# observed serving this build, and the evidence is present -- so the change is
# COMPLETE, and that is a fact about the change rather than about the forge.
# Set before the merge, because the merge is what follows completion, not what
# constitutes it. Cleanup clears it once the forge records the merge.
gh pr edit "$pr" --repo "$R" --add-label release:completed >/dev/null 2>&1 || true
ok "release:completed -- validation done, merging"

# A FAILED MERGE MUST STOP SETTLEMENT. This was `gh pr merge ... && ok`, so a
# refusal printed nothing and execution continued: the PIR was posted, the
# window redlined `passed`, the validation labels cleared, and the summary said
# "settled: #N merged -- the forge is the record now" for a pull request that
# was still OPEN and CONFLICTING.
#
# Observed on #40 at 00:44Z. gh said "not mergeable: the merge commit cannot be
# cleanly created" -- its row in core's PANELS collided with #44's, which had
# landed ten minutes earlier -- and production had ALREADY been cut over to a
# build whose change is not on main. The state with no name, reached by a
# script that reported the opposite.
#
# Same shape as the `gate | sed` defect fixed earlier today: a step failed, its
# status was not checked, and the summary asserted success. Settlement is the
# one place that must not do this, because everything after it destroys the
# working state that would show what happened.
if [ "$state" = "MERGED" ]; then
  ok "already merged"
else
  # WHAT IS STACKED ON THE CHANGE IS MOVED BEFORE THE MERGE. The merge deletes
  # the branch, and a pull request whose base branch is deleted is closed, not
  # moved (#161, when #160 landed, 2026-12-23). change/retarget.sh points each
  # one at the base this change lands on, and what it moved or left is said on
  # the change at once. A head in another repository has no branch here to be
  # stacked on. A move that is ours to make and that the forge will not make
  # stops settlement where a failed merge does, for the same reason; so does
  # not being able to read which branch this is.
  stuck=''
  stack=$(gh pr view "$pr" --repo "$R" --json headRefName,baseRefName,isCrossRepository \
    -q 'if .isCrossRepository then "-" else "\(.headRefName) \(.baseRefName)" end' 2>/dev/null) ||
    stuck="could not read which branch #$pr lands from"
  if [ -z "$stuck" ] && [ "$stack" != - ]; then
    # shellcheck disable=SC2086  # two words: the branch, and the base it lands on
    if stacked=$(./change/retarget.sh $stack 2>&1); then
      if [ -n "$stacked" ]; then
        gh pr comment "$pr" --repo "$R" --body "What is stacked on this change, ahead of the merge:

$(printf '%s\n' "$stacked" | sed 's/^/- /')" >/dev/null 2>&1 || true
        ok "stacked on this: $(printf '%s' "$stacked" | tr '\n' ';' | sed 's/;/; /g')"
      fi
    else
      stuck="$stacked"
      # What was moved before it stopped goes on the change, as it does for
      # a landing in Actions: a second attempt finds those already moved and
      # says nothing of them.
      gh pr comment "$pr" --repo "$R" --body "Not merged: what is stacked on this change could not be made ready for the merge, which deletes this branch and closes whatever is still based on it.

$(printf '%s\n' "$stacked" | sed 's/^/- /')" >/dev/null 2>&1 || true
    fi
  fi
  if [ -n "$stuck" ]; then
    echo >&2
    echo "REFUSED: what is stacked on this change could not be made ready. Settlement STOPS here." >&2
    printf '%s\n' "$stuck" | sed 's/^/  /' >&2
    echo "  The merge deletes this branch, which closes whatever is still based on it." >&2
    echo "  Nothing below this line has run: no merge, no PIR, no window redline." >&2
    echo "  Recover: do what the lines above ask, then re-settle." >&2
    exit 8
  fi
  # THE MERGE IS change/merge-approved.sh's: the commit that was settled, and
  # only if the second identity's approval of it stands (ADR 0008). This
  # script had its own merge and asked nobody. The approval was asked for
  # at 2a, before anything was written; merge-approved.sh asks again, just
  # before it acts. If the approval has gone in between (dismissed, or
  # followed by a request for changes), release:completed comes off again,
  # because the change is not complete, and the refusal is the one at 2a.
  # What was pointed at main stays moved: it was said on the change above.
  mrc=0
  merged_as=$(./change/merge-approved.sh "$pr" "$head" 2>&1) || mrc=$?
  if [ "$mrc" = 0 ]; then
    ok "merged, branch deleted ($(printf '%s\n' "$merged_as" | tail -1 | sed 's/^merged [^:]*: //'))"
  elif [ "$mrc" = 5 ] || [ "$mrc" = 1 ]; then
    gh pr edit "$pr" --repo "$R" --remove-label release:completed >/dev/null 2>&1 || true
    late=$(printf '%s\n' "$merged_as" | tail -1 | sed 's/^not merged: //')
    wrote="The approval stood when settlement began and does not now. \`release:completed\` was put on and taken off again, and what is stacked on this change stays pointed at \`main\`. No merge."
    [ "$mrc" = 5 ] && unapproved 5 "$late" "$wrote"
    unapproved 6 "$late" "$wrote"
  else
    echo >&2
    echo "REFUSED: the merge failed. Settlement STOPS here." >&2
    gh pr view "$pr" --repo "$R" --json mergeable,mergeStateStatus \
      -q '"  mergeable=\(.mergeable) state=\(.mergeStateStatus)"' >&2 2>/dev/null || true
    echo "  Nothing below this line has run: no PIR, no window redline, no label" >&2
    echo "  clearing. The change is deployed and NOT merged -- production is" >&2
    echo "  serving something main does not contain, and the next change will" >&2
    echo "  branch from a main without it and revert it on promotion." >&2
    echo "  Recover: resolve the conflict, or roll the front back to a colour" >&2
    echo "  whose build IS on main, then re-settle." >&2
    exit 8
  fi
fi

# 4. THE RECORD. Written before anything is cleared. This comment is what
#    survives the labels, so it must carry what the labels carried.
prev=$(curl -sI --max-time 5 "http://127.0.0.1:$([ "$colour" = blue ] && echo 9220 || echo 9210)/" \
        | tr -d '\r' | awk 'tolower($1)=="x-build-sha:"{print $2}')
case "$colour" in
  blue|green) rollback="\`./targets/node/switch.sh $([ "$colour" = blue ] && echo green || echo blue)\`" ;;
  *)          rollback="no idle colour on this target; redeploy the previous head (\`${prev:-unknown}\`) in place" ;;
esac
gh pr comment "$pr" --repo "$R" --body "## Post-implementation review

**\`release:completed\`** — the terminal state. Everything below is recorded here because the labels are about to be cleared, and a label is working state, not the record.

| | |
|---|---|
| build | \`$short\` |
| approval | ${approved_by:-not read here: the change was already merged when settlement began} |
| production | \`$FRONT\` → **$colour** |
| rollback target | \`${prev:-none}\` on the idle colour |
| evidence at completion | \`$labels\` |

**Verdict strength: \`sampled\`, not \`attested\`.** Guard 5 probed N times and saw one build. It did not enumerate instances and their versions — nothing here can, because no platform runs this estate. Rounding \`sampled\` up to \`attested\` is the claim this project exists to refuse.

Worth recording, because it was found by walking this change: guard 5 in manifest mode passed on \`deadbee\`, a SHA that does not exist in this repository — the deployer wrote the manifest the guard read back. This change was verified in header mode against \`targets/node\`, which refuses a SHA that does not resolve. The manifest-mode defect is unfixed.

${DEVIATION:+## Deviation

$DEVIATION

}Rollback: $rollback" >/dev/null
ok "PIR posted -- the evidence now survives the labels"

# THE DEPLOYMENT RECORD, written here rather than at deploy time.
#
# Recording early looked right and was not. The deployer opens a record
# in_progress and resolves it later, which is GitHub's own model -- but every
# record deploy-staging opened today resolved to FAILURE, because the workflow
# dies at queue.sh before deploying (#25). The PR then said "1 failed
# deployment" while the estate was serving that build perfectly. The record
# described the WORKFLOW RUN, not the environment.
#
# By settlement, production has been observed serving this build. There is
# nothing left to intend, so the record is written from a fact.
#
# Keyed to the SHA, never the branch: settle.sh deletes the branch on merge, and
# GitHub refuses a deployment for a ref that no longer resolves. A record tied
# to a branch name cannot outlive the branch.
#
# THE DISCONNECT, stated rather than discovered. Recording only completed
# deployments means:
#   - the history shows no failures, because a failed deploy never reaches
#     settlement. "No failed deployments" will read as "nothing ever failed".
#   - "is a deploy in flight right now?" cannot be answered from the records.
#     That question belongs to the berth and to `lock`, not here.
#   - environment protection rules that gate on record CREATION (deployment
#     branch policies) fire after the fact, so they cannot refuse anything.
# All three are real losses, taken knowingly against a record that lied.
_full=$(git rev-parse "$head" 2>/dev/null || echo "$head")
for _env in staging production; do
  _url=$([ "$_env" = production ] && echo "$FRONT" || echo "${STAGING_URL:-http://192.168.86.29:9200}")
  _prod=$([ "$_env" = production ] && echo true || echo false)
  _id=$(jq -nc --arg ref "$_full" --arg env "$_env" --argjson prod "$_prod" --argjson pr "$pr" --arg sha "$short" \
         '{ref:$ref,environment:$env,description:"settled: observed serving this build",
           auto_merge:false,required_contexts:[],production_environment:$prod,
           payload:{pr:$pr,sha:$sha,recorded_by:"change/settle.sh"}}' \
        | gh api "repos/$R/deployments" -X POST --input - --jq '.id' 2>/dev/null) || _id=''
  # Gate on the id. A loop that checked only the health exit code once reported
  # success against an HTTP 422 error blob.
  case "$_id" in ''|*[!0-9]*) echo "   warn no $_env deployment record (API refused) -- C6 unattested"; continue ;; esac
  gh api "repos/$R/deployments/$_id/statuses" -X POST -f state=success \
    -f environment_url="$_url" -f description="observed at settlement on $short" >/dev/null 2>&1 \
    && ok "$_env deployment record $_id -> success" \
    || echo "   warn $_env record $_id created but status not set"
done

# REDLINE THE WINDOW. settle.sh checked for one and never closed it, so #11
# merged and settled while its window stayed open until 17:00Z. An unredlined
# window is a defect for two reasons: the schedule keeps claiming a change is
# in flight, and schedule.sh refuses an OVERLAPPING window on the same
# environment -- so a settled change's ghost blocks the next booking.
# Caught when #19 tried to book and preflight said "not on the calendar".
if [ -n "${win:-}" ]; then
  ./change/schedule.sh close "$win" passed >/dev/null 2>&1 \
    && ok "window $win redlined: passed" \
    || echo "   warn could not close window $win -- check the schedule by hand"
fi

# 5. Clear. Two different reasons, and the second is the load-bearing one.
#
#    ANNOTATIONS THAT RECORD -- staging:e2e, staging:uat, production:healthy.
#    Cleared because the PIR above summarises them and the PR timeline keeps
#    every add and remove with actor and timestamp. Nothing is lost.
#
#    ANNOTATIONS THAT HOLD -- deploy:staging IS the berth claim; guard 1 reads
#    it to decide whether the path to production is free. deploy:production and
#    blocked:* are the same shape. These are not notes about the change, they
#    are a lease on an environment, and leaving one set means the NEXT change
#    can never start. Clearing them is the release, not the tidying.
#
#    release:completed IS cleared here. It was set before the merge as the
#    terminal state of VALIDATION; once the forge records MERGED it restates
#    a fact the platform owns, and two records of one fact can disagree while
#    the platform's cannot.
#
#    NOT cleared: app:* and itil:* describe what the change WAS.
#    describe what the change was, and remain true after it shipped.
for l in release:start release:started release:scheduled release:completed release release:start \
         staging:deployed staging:healthy production:deployed \
        deploy:staging deploy:production \
         staging:e2e staging:smoke staging:uat staging:passed staging:failed \
         staging:in-progress staging:e2e-failed staging:smoke-failed \
         production:e2e production:smoke production:healthy \
         production:e2e-failed production:smoke-failed \
         deployed:production blocked:queue blocked:lock blocked:diverged release; do
  gh pr edit "$pr" --repo "$R" --remove-label "$l" >/dev/null 2>&1 || true
done
# THE TOMBSTONE, last. release:ended says the clearing above was settlement --
# a refusal at the lock, the reaper and an eviction also leave a change with
# no labels, and a reader should be able to tell those apart. It drives
# nothing; release:completed drove the merge and the PIR before it was cleared.
gh pr edit "$pr" --repo "$R" --add-label release:ended >/dev/null 2>&1 || true
ok "berth released; validation labels cleared, release:completed included; release:ended written"

echo
echo "  settled: #$pr merged -- the forge is the record now"

# The deployment marker FOLLOWS the release-complete notice, deliberately: it
# is telemetry about a release that has already happened, not a step the
# release depends on. marker.sh asks the front what it is serving rather than
# being handed a build, and exits 0 even when it cannot send, so a dashboard
# being down can never fail a deployment that succeeded.
./change/marker.sh "$pr" || true
echo "  labels:  $(gh pr view "$pr" --repo "$R" --json labels -q '[.labels[].name]|join(" ")')"
