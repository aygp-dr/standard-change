#!/bin/sh
# driver.sh <pr> -- one change, from release:start to release:ended, on the node
# target. The process that "takes over" once a person has said start.
#
# WHAT IT IS. activate.sh ported to targets/node for the mini's estate: the
# shared staging block (worktrees/staging, :9010) and production block
# (worktrees/production, :9020), redeployed to the change's head. Every step
# is the pipeline's own script; this file only orders them and stops on the
# first refusal. It was written on 2026-09-14 after five agents ran the same
# sequence by hand (experiments/022) and the owner asked for the experiment
# again with the human doing one thing: say release:start.
#
# WHAT IT DOES NOT DO. Rebase. A machine rewriting a person's branch is a push
# on their behalf; a change behind main is refused with a comment and loses
# its markers (the lock-refusal rule), and the person rebases and says start
# again. Book a window: the bare-knuckle mode, recorded as a deviation in the
# PIR by settle.sh. Approve as a person: the approval is the second identity's
# standing delegation and the review says so.
#
# Exit: 0 landed and settled (or a dry run); 4 calendar unreachable for a
# scheduled change; 5 lock held; 6 behind main and conflicting; 7 deferred to
# its window; 1 aborted (a step failed and abort.sh ended the release); 2 usage;
# 3 refused before anything was moved: the second identity cannot approve
# this change, so it could be deployed and never merged; 8 deployed, serving,
# and NOT settled for want of the approval: nothing is aborted or cleared,
# the berth stays held, and a person acts on what settle.sh said on the change.
set -eu
PR="${1:?usage: driver.sh <pr>}"
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
export GH_REPO="$R"
cd "$(dirname "$0")/.."
STG=http://127.0.0.1:9010; PROD=http://127.0.0.1:9020
log() { printf '%s  driver #%s  %s\n' "$(date -u +%H:%M:%SZ)" "$PR" "$*"; }
say() { gh pr comment "$PR" --repo "$R" --body "$1" >/dev/null 2>&1 || true; }
fail() { # fail <step> <detail> -- end the release, every marker gone
  log "ABORT at $1: $2"
  ./change/abort.sh "$PR" "driver: $1 -- $2" >/dev/null 2>&1 || true
  exit 1
}
deploy() { # deploy <env> <sha>
  git -C "worktrees/$1" checkout -q --detach "$2"
  ( cd "worktrees/$1" && gmake -s stop >/dev/null 2>&1; nohup gmake dev >"/tmp/claude-501/driver-$1.log" 2>&1 & )
  port=$([ "$1" = staging ] && echo 9010 || echo 9020)
  i=0
  while [ $i -lt 60 ]; do
    got=$(curl -sI --max-time 2 "http://127.0.0.1:$port/" | tr -d '\r' | awk 'tolower($1)=="x-build-sha:"{print $2}')
    [ "$got" = "$2" ] && return 0
    sleep 1; i=$((i+1))
  done
  return 1
}

# --- 0. the change, and the intent -----------------------------------------
state=$(gh pr view "$PR" --repo "$R" --json state -q .state)
[ "$state" = OPEN ] || { log "#$PR is $state; nothing to drive"; exit 2; }
labels=$(gh pr view "$PR" --repo "$R" --json labels -q '[.labels[].name]|join(" ")')
case " $labels " in *" release:start "*) ;; *) log "no release:start on #$PR; a person has not said start"; exit 2 ;; esac
sha=$(gh pr view "$PR" --repo "$R" --json headRefOid -q '.headRefOid' | cut -c1-7)
git fetch -q origin

# --- 0a. a booked window in the future is the person's calendar -----------------
# The scheduler orders by PR number and #61 carried release:start beside a
# window booked for four days later (2026-09-15 00:34Z): this driver reached
# guard 0 and merged main into its branch before being stopped. A change whose
# window lies ahead is the SCHEDULED case; the driver runs it when the window
# opens, and says so once. Exit 7: deferred.
# THREE VALUES, not two: "no window" and "no calendar" are different answers.
# The calendar is a git ref; on this host it was absent (refs/idp/schedule is
# not on the forge), so `windows` printed nothing and the driver read that as
# "no window" and ran #61 ahead of the one it had. If the change SAYS it is
# scheduled and the calendar cannot be read, that is unreachable, and
# unreachable blocks (CLAUDE.md: preflight exit 4 blocks). Exit 4.
if printf '%s\n' $labels | grep -qx 'release:scheduled'; then
  git rev-parse --verify --quiet refs/idp/schedule >/dev/null || { log "blocked: release:scheduled is on and the calendar (refs/idp/schedule) is not readable here"; exit 4; }
fi
future=$(./change/schedule.sh windows "$PR" 2>/dev/null | awk -v now="$(date -u +%FT%TZ)" '$3 > now {print $1"  from "$3; exit}')
if [ -n "$future" ]; then
  log "deferred: window $future"
  exit 7
fi
# --- 0a'. can the second identity approve this change at all? -------------------
# Settlement merges only a commit the second identity has approved (ADR 0008,
# change/merge-approved.sh). If it cannot approve this change -- it is the
# author, or its credential is not here or not its own -- then everything
# below would deploy the change to production and stop at a merge that can
# never be made. Asked now, where refusing costs nothing: no lock, no
# deployment, no marker but the intent, which comes off so that the scheduler
# does not ask every twenty seconds.
if ! cannot=$(./change/approve.sh check "$PR" 2>&1 >/dev/null); then
  cannot=$(printf '%s\n' "$cannot" | tail -1)
  if [ "${DRIVER_DRY_RUN:-0}" = 1 ]; then
    log "dry run: would refuse before the lock: $cannot"
    exit 3
  fi
  gh pr edit "$PR" --repo "$R" --remove-label release:start >/dev/null 2>&1 || true
  say "Refused before anything was deployed: this change could not be merged at the end, because the second identity's approval is required for the merge and it cannot be made.

- $cannot

Nothing was moved: no lock, no deployment. \`release:start\` has been removed. Say it again when the line above no longer holds."
  log "refused before the lock: $cannot"
  exit 3
fi
# DRY RUN. `DRIVER_DRY_RUN=1 ./change/driver.sh <pr>` stops here, after every
# check and before any write. The script had no such mode on 2026-09-16 and a
# "dry run" of it deployed #61.
[ "${DRIVER_DRY_RUN:-0}" = 1 ] && { log "dry run: would proceed to the sweep, guard 0 and the lock for $sha"; exit 0; }

# --- 0b. a release begins clean -----------------------------------------------
# "But now all of the tickets are dirty" (the owner, 2026-09-14 23:39Z): five
# tickets carried verdicts from a release that never ended, and a retired
# label. A person saying start on such a ticket must not have to sweep it
# first -- the markers are a previous release's, and the release that left them
# owed a release:ended it never wrote. So start pays that debt: every marker of a
# previous release goes, the person's own words (release:hold, backfill-owed)
# stay, and the comment says what went so the sweep has an author (D21).
swept=''
for l in $labels; do
  case "$l" in
    release:start|release:hold|release:backfill-owed|blocked:lock|app:*|itil:*|control-plane) ;;
    staging:*|deploy:*|production:*|blocked:*|berth:*|release|release:start|change:*)
      gh pr edit "$PR" --repo "$R" --remove-label "$l" >/dev/null 2>&1 && swept="$swept \`$l\`" ;;
  esac
done
[ -z "$swept" ] || { say "Starting clean: markers of a previous release that never ended were cleared by the driver on \`release:start\`:$swept. Nothing they said is evidence about \`$sha\`."; log "swept:$swept"; }

# --- 0c. is the berth free? Look before touching anything ---------------------
# Guard 0 ran on every retry while the berth was busy and the forge merged
# main into #106's branch three times before it ever deployed (its owner: "I
# did not know whether I was still expected to rebase"). Look first; update
# the branch only when this change is next.
holder=$(gh pr list --repo "$R" --state open --label deploy:staging --json number -q "[.[].number]|map(select(.!=$PR))|first // empty")
[ -n "$holder" ] || holder=$(./change/lock.sh status | awk '$1=="pr:" && $2!="'"$PR"'"{print $2}')
[ -z "$holder" ] || { log "lock held by #$holder"; exit 5; }

# --- 1. guard 0: on top of main, or brought up to it by the forge ---------------
# First written as a refusal: "rebase and say start again". It livelocked in
# four minutes (23:50-23:54Z): the other operator was landing a change every
# four minutes and an owner's rebase, push, labeller wait and second start took
# three, so every rebase was stale on arrival (#105 twice, #108 twice). The
# forge has its own act for this -- "Update branch", a merge of main INTO the
# branch, authored by the forge, rewriting nothing of the person's -- and the
# merge queue (#102) does the same thing for the same reason. So the driver
# asks the forge to do that, waits for the new head and the labeller, and
# refuses only when the merge conflicts: that is a decision, and decisions are
# a person's.
branch=$(gh pr view "$PR" --repo "$R" --json headRefName -q .headRefName)
if ! git merge-base --is-ancestor origin/main "origin/$branch" 2>/dev/null; then
  before=$sha
  if gh pr update-branch "$PR" --repo "$R" >/dev/null 2>&1; then
    i=0
    until [ "$(gh pr view "$PR" --repo "$R" --json headRefOid -q .headRefOid | cut -c1-7)" != "$before" ]; do
      sleep 5; i=$((i+1)); [ $i -le 24 ] || fail "update branch" "the forge accepted the update but the head did not move"
    done
    sleep 40   # labeller on synchronize
    git fetch -q origin
    sha=$(gh pr view "$PR" --repo "$R" --json headRefOid -q .headRefOid | cut -c1-7)
    say "Brought up to \`main\` by the driver: \`$before\` was behind, and \`main\` is moving faster than a person can rebase. The forge merged \`main\` into this branch (nothing of yours was rewritten); the head under release is now \`$sha\`."
    log "updated from main: $before -> $sha"
  else
    for l in release:start deploy:staging release:scheduled staging:e2e staging:smoke staging:uat staging:deployed staging:healthy; do
      gh pr edit "$PR" --repo "$R" --remove-label "$l" >/dev/null 2>&1 || true
    done
    # SAY WHAT CONFLICTED. "#108's owner: the ticket never said what conflicted,
    # which file, or with whom." The files are the PR's; the changes are what
    # landed on those files since the branch point.
    files=$(gh pr view "$PR" --repo "$R" --json files -q '[.files[].path]|join(" ")')
    base=$(git merge-base origin/main "origin/$branch" 2>/dev/null || true)
    since=$(git log --format='%s' "${base:-origin/main}..origin/main" -- $files 2>/dev/null | grep -o '(#[0-9]*)' | tr -d '()' | sort -u | tr '\n' ' ')
    say "Refused: \`$sha\` is behind \`main\` and the forge could not merge \`main\` into it (a conflict). Files of this change: \`$files\`. Landed on them since you branched: ${since:-nothing this driver can name}. Every marker has been cleared, the intent (\`release:start\`) included. Resolve it, push, and say \`release:start\` again."
    log "behind main and conflicting; refused and reset"; exit 6
  fi
fi

# --- 2. the lock: deploy:staging, one holder ---------------------------------
holder=$(gh pr list --repo "$R" --state open --label deploy:staging --json number -q "[.[].number]|map(select(.!=$PR))|first // empty")
[ -z "$holder" ] || { log "lock held by #$holder"; exit 5; }
./change/lock.sh acquire "$PR" staging >/dev/null || { log "lock record held"; exit 5; }
# CONSUME THE INTENT FIRST (watch.sh's rule): a trigger that stays on re-fires.
gh pr edit "$PR" --repo "$R" --remove-label release:start --add-label deploy:staging >/dev/null
log "claimed the lock for $sha"

# --- 3. staging: install, health, then the instruments ------------------------
deploy staging "$sha" || fail "deploy staging" "staging did not come up serving $sha"
gh pr edit "$PR" --repo "$R" --add-label staging:deployed >/dev/null
./gates/health.sh --pr "$PR" --env staging "$STG" "$sha" >/dev/null || fail "guard 5 on staging" "staging is not serving $sha"
ROUTER_URL="$STG" ./gates/e2e.sh --pr "$PR" --env staging >/dev/null || fail "e2e" "the authorizing run failed on staging"
./gates/smoke.sh --pr "$PR" --env staging "$STG" >/dev/null || fail "smoke" "the smoke walk failed on staging"
./gates/uat.sh "$STG" >/dev/null || fail "uat" "the as-is Playwright journey was refused on staging (a flow change without its acceptance diff?)"
./change/observe.sh "$PR" uat --on "$STG" >/dev/null || fail "observe" "the acceptance could not be recorded"
log "staging: healthy, e2e, smoke, uat on $sha"

# --- 4. promotion: promote.yml lands deploy:production on staging:smoke -------
i=0
until gh pr view "$PR" --repo "$R" --json labels -q '[.labels[].name]|join(" ")' | grep -q 'deploy:production'; do
  i=$((i+1)); [ $i -le 48 ] || fail "promotion" "deploy:production did not land within 8 minutes (promote.yml)"
  sleep 10
done
log "promoted"

# --- 5. production: install, then guard 5 -------------------------------------
deploy production "$sha" || fail "deploy production" "production did not come up serving $sha"
gh pr edit "$PR" --repo "$R" --add-label production:deployed >/dev/null
HEALTH_SAMPLES=5 ./gates/health.sh --pr "$PR" --env production "$PROD" "$sha" >/dev/null || fail "guard 5 on production" "production did not converge on $sha"
landed=$(date -u +%FT%TZ)
log "LANDED $sha at $landed"

# --- 6. the second identity approves, under its standing delegation ------------
# Through change/approve.sh, where every approval is made: of this commit and
# no later one, not posted twice, and read back from the forge's record. If
# it does not operate, guard 4 or settlement says so; this line does not
# decide.
full=$(gh pr view "$PR" --repo "$R" --json headRefOid -q .headRefOid)
./change/approve.sh approve "$PR" "$full" \
  "Approved by the second identity under its standing delegation, not by a person looking: gates green on \`$sha\`, staging and production healthy, driven by change/driver.sh." >/dev/null 2>&1 ||
  log "the second identity's approval was not made; guard 4 or settlement will say why"
./change/guard4.sh "$PR" >/dev/null 2>&1 || { sleep 60; ./change/guard4.sh "$PR" >/dev/null || fail "guard 4" "the authorization stack is not complete on $sha"; }

# --- 7. settle: complete, merge, PIR, cleanup, end -------------------------------
# settle.sh's 5 and 6 are not a failed release: production is serving the
# change and the merge waits on the second identity's approval. abort.sh
# here would clear staging:uat, which a second settlement needs, and free
# the berth with production ahead of main. So nothing is aborted: the
# change stays as it is, settle.sh has said on it what to do, and the berth
# stays held.
src=0
FRONT_URL="$PROD" STAGING_URL="$STG" ./change/settle.sh "$PR" >/dev/null || src=$?
case "$src" in
  0) ;;
  5 | 6)
    log "NOT SETTLED (settle.sh exit $src): production serves $sha and it is not on main; nothing aborted, nothing cleared, the berth is held; see the change"
    exit 8
    ;;
  *) fail "settle" "settlement refused; see the PR" ;;
esac
./change/lock.sh release >/dev/null 2>&1 || true
log "SETTLED #$PR ($sha): landed $landed, merged $(gh pr view "$PR" --repo "$R" --json mergedAt -q .mergedAt)"
