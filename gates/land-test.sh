#!/bin/sh
# land-test.sh -- will change/land.sh lend the second identity to anything
# but a change a person asked for, on the build that was checked?
#
# land.yml can be started by anyone who can start a workflow, and by a
# workflow on any branch, with any pull request number in its inputs. What
# stands between that and an approval and a merge in the second identity's
# name is what change/land.sh reads from the forge. So each thing it reads is
# falsified here, one at a time.
#
# There is ONE recorded state, gates/fixtures/land/base: a change a person
# released, on a head whose gates and release run are green, with that run
# still handing over. (A run that heard release:skip has a different set of
# jobs and the change it skips touches no app, so skip cases start from the
# same state with jobs-skip.json and files-skip.json in place.) Both verbs
# land it. Every other case is that state with one fact changed, and the
# change is written in the table below as a jq program over
#
#   {pr, events, run, jobs, files, checks, collaborators, stacked,
#    env: {ref, token, retarget}}
#
# so a case differs from the one that lands in exactly what its row says. A
# refusal counts only if it gives the reason the row names: a case refused
# for some other reason has not tested its own.
#
# `stacked` is the open pull requests based on some branch of the repository,
# as [{number, baseRefName}]; in the base there are none. A landing deletes
# the change's branch, and the forge closes a pull request whose base branch
# is deleted, so what is stacked on the change must be pointed at main BEFORE
# the merge (change/retarget.sh). Every case that lands is also asked: was
# each pull request stacked on this branch moved before the merge, was nothing
# else moved, and does the review comment say so, or say nothing when nothing
# was stacked? env.retarget makes the forge refuse the move ("refused") or
# the list ("unlisted").
#
# Three outcomes are told apart, by exit code and by what was written to the
# forge and with whose token (the stub records it):
#
#   landed      exit 0; approved and merged by the second identity
#   unapproved  exit 0; merged by the workflow's own token, no approval
#   refused     not 0; nothing approved, nothing merged
#
#   ./gates/land-test.sh             run the cases
#   ./gates/land-test.sh --selftest  expect another outcome for every row,
#                                    and require every row to FAIL: a harness
#                                    that cannot report a failure reports
#                                    nothing
#
# `gh` is answered from the fixture by gates/fixtures/gh; the jq filters are
# the scripts' own.
set -eu
cd "$(dirname "$0")/.."
BASE="$PWD/gates/fixtures/land/base"
STUB="$PWD/gates/fixtures"
HEAD=1111111111111111111111111111111111111111
OTHER=2222222222222222222222222222222222222222
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM

SELFTEST=0
[ "${1:-}" = "--selftest" ] && SELFTEST=1

# verb ~ case ~ wanted ~ the reason it must give ~ the change (jq)
cat >"$WORK/cases" <<TABLE
start~released by a person~landed~~.
skip~skipped by a person~landed~~.
start~said by someone with write, not admin~landed~~.collaborators["a-person"] = "write"
start~the run was created in the second the word was said~landed~~.run.created_at = "2026-12-01T10:00:00Z"
skip~touches an app, and a person said labeler:skip~landed~~.files += [{filename: "shared/oneui.js"}] | .pr.changedFiles = 3 | .pr.labels += [{name: "labeler:skip"}] | .events += [{event: "labeled", label: {name: "labeler:skip"}, actor: {login: "a-person", type: "User"}, created_at: "2026-12-01T09:59:00Z"}]
start~no token for the second identity~unapproved~~.env.token = ""
start~started on a branch~refused~from main only~.env.ref = "refs/heads/agent/anything"
skip~started on a branch~refused~from main only~.env.ref = "refs/heads/agent/anything"
start~the head moved~refused~the head moved~.pr.headRefOid = "$OTHER"
skip~the head moved~refused~the head moved~.pr.headRefOid = "$OTHER"
start~closed~refused~not open~.pr.state = "CLOSED"
start~a draft~refused~is a draft~.pr.isDraft = true
start~from a fork~refused~another repository~.pr.isCrossRepository = true
start~to another branch~refused~not a change to main~.pr.baseRefName = "release"
start~no release in flight~refused~no release:started~.pr.labels |= map(select(.name != "release:started"))
start~a label that only contains the name~refused~no release:started~.pr.labels |= map(if .name == "release:started" then .name = "x release:started y" else . end)
skip~no word on the change~refused~release:skip is not on~.pr.labels |= map(select(.name != "release:skip"))
skip~a label that only contains the name~refused~release:skip is not on~.pr.labels |= map(if .name == "release:skip" then .name = "x release:skip y" else . end)
start~another workflow vouches~refused~not the release~.run.path = ".github/workflows/gate.yml"
start~the run was started by hand~refused~not by this change's label~.run.event = "workflow_dispatch"
start~the run released another build~refused~released 2222222~.run.head_sha = "$OTHER"
skip~the run heard the word on another build~refused~released 2222222~.run.head_sha = "$OTHER"
start~the run is another branch's~refused~not this change's~.run.head_branch = "feat/other"
start~another attempt is named~refused~is at attempt 2~.run.run_attempt = 2
start~the run is over~refused~a finished run lands nothing~.run.status = "completed"
skip~the run is over~refused~a finished run lands nothing~.run.status = "completed"
start~the handing job has finished~refused~the land job is 'success'~.jobs.jobs |= map(if .name == "land" then .conclusion = "success" else . end)
skip~the run was for another label~refused~the skip job is 'skipped'~.jobs.jobs |= map(if .name == "skip" then .conclusion = "skipped" else . end)
start~the word came from a workflow~refused~nobody said release:start~.events |= map(if .label.name == "release:start" and .actor.login == "a-person" then .actor = {login: "github-actions[bot]", type: "Bot"} else . end)
skip~the word came from a workflow~refused~nobody said release:skip~.events |= map(if .label.name == "release:skip" then .actor = {login: "github-actions[bot]", type: "Bot"} else . end)
start~the word came from an app~refused~not a person's account~.run.actor = {login: "some-app[bot]", type: "Bot"} | .run.triggering_actor = .run.actor | .run.created_at = "2026-12-01T09:00:03Z"
start~the run was run again by a workflow~refused~was run again by github-actions[bot]~.run.triggering_actor = {login: "github-actions[bot]", type: "Bot"}
start~the starter took the verb off, and never put it on~refused~nobody said release:start~.events |= map(if .label.name == "release:start" and .actor.login == "a-person" then .event = "unlabeled" else . end)
start~the word came after the run~refused~nobody said release:start~.events |= map(if .label.name == "release:start" and .actor.login == "a-person" then .created_at = "2026-12-01T10:05:00Z" else . end)
start~the run answers a later label~refused~nobody said release:start~.events += [{event: "labeled", label: {name: "itil:standard"}, actor: {login: "a-person", type: "User"}, created_at: "2026-12-01T10:00:02Z"}]
start~the word was said a minute before the run~landed~~.events |= map(select(.label.name != "release:skip") | if .label.name == "release:start" and .actor.login == "a-person" then .created_at = "2026-12-01T09:59:03Z" else . end)
start~the word was said a minute and a second before~refused~61s after~.events |= map(select(.label.name != "release:skip") | if .label.name == "release:start" and .actor.login == "a-person" then .created_at = "2026-12-01T09:59:02Z" else . end)
start~the word is an old one~refused~603s after~.events |= map(select(.label.name != "release:skip") | if .label.name == "release:start" and .actor.login == "a-person" then .created_at = "2026-12-01T09:50:00Z" else . end)
skip~the word is an old one~refused~603s after~.events |= map(select(.label.name != "release:start" or .actor.login != "a-person") | if .label.name == "release:skip" then .created_at = "2026-12-01T09:50:00Z" else . end)
skip~a workflow added the label again~refused~added to #42 again~.events += [{event: "labeled", label: {name: "release:skip"}, actor: {login: "github-actions[bot]", type: "Bot"}, created_at: "2026-12-01T10:00:30Z"}]
start~said by someone who cannot write~refused~may not write here~.collaborators["a-person"] = "read"
skip~said by someone who cannot write~refused~may not write here~.collaborators["a-person"] = "read"
start~the base was changed before the word~landed~~.events += [{event: "base_ref_changed", actor: {login: "a-person", type: "User"}, created_at: "2026-12-01T09:00:00Z"}]
start~the base was changed after the word~refused~the base of #42 was changed~.events += [{event: "base_ref_changed", actor: {login: "github-actions[bot]", type: "Bot"}, created_at: "2026-12-01T10:00:01Z"}]
start~the base was changed by a merged parent~refused~the base of #42 was changed~.events += [{event: "automatic_base_change_succeeded", actor: {login: "a-person", type: "User"}, created_at: "2026-12-01T10:00:00Z"}]
start~3000 files, every one listed~refused~too many to check~.files = [range(3000) | {filename: "docs/f\(.)"}] | .pr.changedFiles = 3000
start~fewer files listed than changed~refused~too many to check~.pr.changedFiles = 5
skip~fewer files listed than changed~refused~too many to check~.pr.changedFiles = 5
start~production failed~refused~the production job is 'failure'~.jobs.jobs |= map(if .name == "production" then .conclusion = "failure" else . end)
start~staging was skipped~refused~the staging job is 'skipped'~.jobs.jobs |= map(if .name == "staging" then .conclusion = "skipped" else . end)
start~no claim job~refused~the claim job is 'absent'~.jobs.jobs |= map(select(.name != "claim"))
start~production still running~refused~the production job is 'in_progress'~.jobs.jobs |= map(if .name == "production" then .conclusion = null | .status = "in_progress" else . end)
start~two production jobs~refused~the production job is 'success,success'~.jobs.jobs += [{name: "production", status: "completed", conclusion: "success"}]
start~the change alters a workflow~refused~alters the process~.files += [{filename: ".github/workflows/release.yml"}] | .pr.changedFiles = 3
start~the change alters a gate~refused~alters the process~.files += [{filename: "gates/smoke.sh"}] | .pr.changedFiles = 3
start~the change alters a router script~refused~alters the process~.files += [{filename: "router/generate.sh"}] | .pr.changedFiles = 3
start~the change alters the router itself~refused~alters the process~.files += [{filename: "router/server.js"}] | .pr.changedFiles = 3
start~the change regenerates router/routes.json~landed~~.files += [{filename: "router/routes.json"}] | .pr.changedFiles = 3
start~the change alters the Makefile~refused~alters the process~.files += [{filename: "Makefile"}] | .pr.changedFiles = 3
start~the change moves a script out~refused~alters the process~.files += [{filename: "apps/plp/ephemeral.sh", previous_filename: "change/ephemeral.sh"}] | .pr.changedFiles = 3
start~a gate is red~refused~3 of 4~.checks.check_runs |= map(if .name == "e2e" then .conclusion = "failure" else . end)
start~a gate is missing~refused~3 of 4~.checks.check_runs |= map(select(.name != "lint"))
start~the gates were reported by another app~refused~0 of 4~.checks.check_runs |= map(.app.id = 99999)
skip~a gate is red~refused~gates not green~.checks.check_runs |= map(if .name == "e2e" then .conclusion = "failure" else . end)
skip~a gate never reports~refused~3 of 4~.checks.check_runs |= map(select(.name != "lint"))
skip~the gates were reported by another app~refused~0 of 4~.checks.check_runs |= map(.app.id = 99999)
skip~the labeller found an app~refused~unaffected with app:plp~.pr.labels += [{name: "app:plp"}]
skip~changes a file beside the apps, in none of them~landed~~.files += [{filename: "apps/README.md"}] | .pr.changedFiles = 3
skip~touches the mock~refused~touches the deployable estate~.files += [{filename: "external/mock/server.js"}] | .pr.changedFiles = 3
skip~touches an app, a person said labeler:skip, and it is off again~refused~touches the deployable estate~.files += [{filename: "shared/oneui.js"}] | .pr.changedFiles = 3 | .events += [{event: "labeled", label: {name: "labeler:skip"}, actor: {login: "a-person", type: "User"}, created_at: "2026-12-01T09:59:00Z"}]
skip~touches an app, a person said labeler:skip, then a workflow did~refused~touches the deployable estate~.files += [{filename: "shared/oneui.js"}] | .pr.changedFiles = 3 | .pr.labels += [{name: "labeler:skip"}] | .events += [{event: "labeled", label: {name: "labeler:skip"}, actor: {login: "a-person", type: "User"}, created_at: "2026-12-01T09:58:00Z"}, {event: "labeled", label: {name: "labeler:skip"}, actor: {login: "github-actions[bot]", type: "Bot"}, created_at: "2026-12-01T09:59:00Z"}]
skip~touches an app, and no label says so~refused~touches the deployable estate~.files += [{filename: "apps/plp/src/server.js"}] | .pr.changedFiles = 3
skip~touches an app, and a bot that may write said labeler:skip~refused~touches the deployable estate~.files += [{filename: "shared/oneui.js"}] | .pr.changedFiles = 3 | .pr.labels += [{name: "labeler:skip"}] | .collaborators["some-app[bot]"] = "write" | .events += [{event: "labeled", label: {name: "labeler:skip"}, actor: {login: "some-app[bot]", type: "Bot"}, created_at: "2026-12-01T09:59:00Z"}]
skip~touches an app, and a reader said labeler:skip~refused~touches the deployable estate~.files += [{filename: "shared/oneui.js"}] | .pr.changedFiles = 3 | .pr.labels += [{name: "labeler:skip"}] | .events += [{event: "labeled", label: {name: "labeler:skip"}, actor: {login: "a-reader", type: "User"}, created_at: "2026-12-01T09:59:00Z"}]
start~a pull request is stacked on it~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}]
skip~a pull request is stacked on it~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}]
start~two are stacked on it, and one on another branch~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}, {number: 44, baseRefName: "feat/thing"}, {number: 45, baseRefName: "feat/other"}]
skip~one is stacked on another branch, none on this~landed~~.stacked = [{number: 45, baseRefName: "feat/other"}]
start~stacked on it, and no token for the second identity~unapproved~~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.token = ""
start~what is stacked on it cannot be moved~refused~could not move #43~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.retarget = "refused"
skip~what is stacked on it cannot be moved~refused~could not move #43~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.retarget = "refused"
start~what is stacked on it cannot be listed~refused~could not list~.env.retarget = "unlisted"
skip~what is stacked on it cannot be listed~refused~could not list~.env.retarget = "unlisted"
TABLE

fails=0
n=0

# build <dir> <verb> <jq change>: the base, as one object, changed, and
# written back as the files the stub answers from.
build() {
  jobs="jobs.json"
  files="files.json"
  if [ "$2" = skip ]; then
    jobs="jobs-skip.json"
    files="files-skip.json"
  fi
  jq -n --slurpfile pr "$BASE/pr.json" --slurpfile events "$BASE/events.json" \
    --slurpfile run "$BASE/run.json" --slurpfile jobs "$BASE/$jobs" \
    --slurpfile files "$BASE/$files" --slurpfile checks "$BASE/check-runs.json" \
    --slurpfile collaborators "$BASE/collaborators.json" \
    "{pr: \$pr[0], events: \$events[0], run: \$run[0], jobs: \$jobs[0], files: \$files[0],
      checks: \$checks[0], collaborators: \$collaborators[0], stacked: [],
      env: {ref: \"refs/heads/main\", token: \"second-token\", retarget: \"\"}} | ($3)" >"$1/all.json"
  for pair in pr:pr events:events run:run jobs:jobs files:files checks:check-runs collaborators:collaborators stacked:stacked; do
    jq ".${pair%%:*}" "$1/all.json" >"$1/${pair#*:}.json"
  done
  case "$(jq -r .env.retarget "$1/all.json")" in
    refused) : >"$1/retarget-refused" ;;
    unlisted) : >"$1/stacked-unreadable" ;;
  esac
}

# moves <dir>: ok, or what is wrong with the moves a landing recorded. Each
# pull request stacked on the change's branch is pointed at main on a line
# BEFORE the merge, nothing else has its base changed, and the review comment
# names what was moved, or does not mention stacking when nothing was.
moves() {
  w="$1/writes"
  branch=$(jq -r .pr.headRefName "$1/all.json")
  merge_at=$(grep -n '^pr merge 42 ' "$w" | head -1 | cut -d: -f1)
  want=0
  for k in $(jq -r --arg b "$branch" '.stacked[] | select(.baseRefName == $b) | .number' "$1/all.json"); do
    want=$((want + 1))
    at=$(grep -n "^pr edit $k .*--base main " "$w" | head -1 | cut -d: -f1)
    if [ -z "$at" ] || [ "$at" -ge "${merge_at:-0}" ]; then
      echo "#$k is stacked on the change and was not pointed at main before the merge"
      return
    fi
    if ! grep -q "^| stacked on this | .*#$k.* moved to \`main\` |\$" "$w"; then
      echo "the review comment does not say #$k was moved"
      return
    fi
  done
  moved=$(grep -c '^pr edit .*--base ' "$w" || true)
  if [ "$moved" != "$want" ]; then
    echo "$moved pull requests had their base changed, and $want are stacked on the change"
    return
  fi
  if [ "$want" = 0 ] && grep -q 'stacked on this' "$w"; then
    echo "the review comment speaks of stacking, and nothing was stacked"
    return
  fi
  echo ok
}

# outcome <dir> <exit code>: landed, unapproved, refused, or what was seen.
outcome() {
  w="$1/writes"
  merged=none
  approved=none
  if [ -f "$w" ]; then
    grep -q "^pr merge 42 .*--match-head-commit $HEAD .*\[as:second-token\]$" "$w" && merged=second
    grep -q "^pr merge 42 .*--match-head-commit $HEAD .*\[as:workflow-token\]$" "$w" && merged=workflow
    grep -q "^pr review 42 .*--approve .*\[as:second-token\]$" "$w" && approved=second
    grep -q "^pr review 42 .*\[as:workflow-token\]$" "$w" && approved=workflow
  fi
  case "$2:$merged:$approved" in
    0:second:second) echo landed ;;
    0:workflow:none) echo unapproved ;;
    0:*) echo "exit 0, merged by $merged, approved by $approved" ;;
    *:none:none) echo refused ;;
    *) echo "exit $2, merged by $merged, approved by $approved" ;;
  esac
}

# report <kind> <name> <wanted> <got> <why, or ok> <output>
report() {
  expect="$3"
  why="$5"
  if [ "$SELFTEST" = 1 ]; then
    case "$3" in refused) expect=landed ;; *) expect=refused ;; esac # passes, landed, unapproved -> refused
    why=ok
  fi
  if [ "$4" = "$expect" ] && [ "$why" = ok ]; then
    [ "$SELFTEST" = 1 ] || printf '  ok    %-5s %-48s %s\n' "$1" "$2" "$3"
  else
    fails=$((fails + 1))
    if [ "$SELFTEST" = 0 ]; then
      printf '  FAIL  %-5s %-48s want %s, got %s%s\n' "$1" "$2" "$3" "$4" "$([ "$why" = ok ] || echo "; $why")"
      printf '%s\n' "$6" | tail -4 | sed 's/^/          /'
    fi
  fi
}

# The loop reads the table on fd 3 so that nothing inside it can eat a row.
while IFS='~' read -r verb name want reason change <&3; do
  n=$((n + 1))
  fx="$WORK/$n"
  mkdir "$fx"
  build "$fx" "$verb" "$change"
  rc=0
  out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_ACTIONS=true GITHUB_RUN_ID=999 \
    GITHUB_REF="$(jq -r .env.ref "$fx/all.json")" GH_TOKEN=workflow-token \
    APPROVER_TOKEN="$(jq -r .env.token "$fx/all.json")" GUARD4_WRITES="$fx/writes" \
    LAND_WAIT_TRIES=2 LAND_WAIT_SLEEP=0 \
    ./change/land.sh "$verb" 42 "$HEAD" 777 1 2>&1) || rc=$?
  got=$(outcome "$fx" "$rc")
  why=ok
  if [ "$got" = refused ] && [ -n "$reason" ]; then
    printf '%s' "$out" | grep -qF -- "$reason" || why="refused, but not for '$reason'"
  fi
  case "$got" in landed | unapproved) why=$(moves "$fx") ;; esac
  report "$verb" "$name" "$want" "$got" "$why" "$out"
done 3<"$WORK/cases"

# AND THEN IT CHANGED. The run and the events are read twice, the second
# time just before anything is approved or merged. Here the second read
# differs from the first: the fixture gives the stub two answers in order.
late() { # late <verb> <name> <reason> <jobs|events|pr> <jq change for the second read> [jq change to the base]
  n=$((n + 1))
  fx="$WORK/$n"
  mkdir "$fx"
  build "$fx" "$1" "${6:-.}"
  mkdir "$fx/$4.d"
  cp "$fx/$4.json" "$fx/$4.d/1.json"
  jq "$5" "$fx/$4.json" >"$fx/$4.d/2.json"
  rc=0
  out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_ACTIONS=true GITHUB_RUN_ID=999 \
    GITHUB_REF=refs/heads/main GH_TOKEN=workflow-token APPROVER_TOKEN=second-token \
    GUARD4_WRITES="$fx/writes" LAND_WAIT_TRIES=2 LAND_WAIT_SLEEP=0 \
    ./change/land.sh "$1" 42 "$HEAD" 777 1 2>&1) || rc=$?
  got=$(outcome "$fx" "$rc")
  why=ok
  printf '%s' "$out" | grep -qF -- "$3" || why="refused, but not for '$3'"
  report "$1" "$2" refused "$got" "$why" "$out"
}
late skip "the run was cancelled while the gates ran" "the skip job is 'cancelled'" jobs \
  '.jobs |= map(if .name == "skip" then .conclusion = "cancelled" else . end)'
late skip "a workflow added the label again while the gates ran" "added to #42 again" events \
  '. + [{event: "labeled", label: {name: "release:skip"}, actor: {login: "github-actions[bot]", type: "Bot"}, created_at: "2026-12-01T10:10:00Z"}]'
late skip "the change was pointed at another branch while the gates ran" "not a change to main" pr \
  '.baseRefName = "somewhere-else"'
late skip "labeler:skip was taken off while the gates ran" "touches the deployable estate" pr \
  '.labels |= map(select(.name != "labeler:skip"))' \
  '.files += [{filename: "shared/oneui.js"}] | .pr.changedFiles = 3 | .pr.labels += [{name: "labeler:skip"}] | .events += [{event: "labeled", label: {name: "labeler:skip"}, actor: {login: "a-person", type: "User"}, created_at: "2026-12-01T09:59:00Z"}]'
late start "the run was cancelled before the approval" "the land job is 'cancelled'" jobs \
  '.jobs |= map(if .name == "land" then .conclusion = "cancelled" else . end)'

# What the caller passes is checked before it is used as part of a request.
usage_case() { # usage_case <name> <args...>
  n=$((n + 1))
  fx="$WORK/$n"
  mkdir "$fx"
  build "$fx" start .
  name="$1"
  shift
  rc=0
  out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_ACTIONS=true GITHUB_REF=refs/heads/main \
    GH_TOKEN=workflow-token APPROVER_TOKEN=second-token GUARD4_WRITES="$fx/writes" \
    ./change/land.sh "$@" 2>&1) || rc=$?
  got=$(outcome "$fx" "$rc")
  why=ok
  [ "$rc" = 2 ] || why="exit $rc, not 2"
  report start "$name" refused "$got" "$why" "$out"
}
usage_case "a verb that is not one" land 42 "$HEAD" 777 1
usage_case "a pull request that is not a number" start 42/../43 "$HEAD" 777 1
usage_case "a head that is not a commit id" start 42 main 777 1
usage_case "a run that is not a number" start 42 "$HEAD" 777/jobs 1
usage_case "an attempt that is not a number" start 42 "$HEAD" 777 latest

# change/unaffected.sh, called directly, as the host scheduler calls it and
# as release.yml did. With no gates on the forge it used to check out the
# pull request's head and run that head's gates/report.sh; in Actions that
# ran the branch's script beside the second identity's token. In Actions it
# must refuse, and say that it did not re-run them. (Outside Actions it still
# runs them, in a worktree; that is not exercised here.) Then the head it is
# told to expect, which change/land.sh checks first and so never reaches.
direct() { # direct <name> <reason> <jq change> <args to unaffected.sh...>
  n=$((n + 1))
  fx="$WORK/$n"
  mkdir "$fx"
  build "$fx" skip "$3"
  name="$1"
  reason="$2"
  shift 3
  rc=0
  out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_ACTIONS=true GH_TOKEN=second-token \
    APPROVER_TOKEN=second-token GUARD4_WRITES="$fx/writes" ./change/unaffected.sh "$@" 2>&1) || rc=$?
  got=$(outcome "$fx" "$rc")
  why=ok
  printf '%s' "$out" | grep -qF -- "$reason" || why="refused, but not for '$reason'"
  report skip "$name" refused "$got" "$why" "$out"
}
direct "unaffected.sh alone: no gates on the forge" "not re-run in Actions" '.checks.check_runs = []' 42
direct "unaffected.sh alone: not at the head expected" "the head moved" . 42 "$OTHER"
direct "unaffected.sh alone: a label that only contains the name" "no release:skip" \
  '.pr.labels |= map(if .name == "release:skip" then .name = "x release:skip y" else . end)' 42
direct "unaffected.sh alone: what is stacked on it cannot be moved" "could not move #43" \
  '.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.retarget = "refused"' 42

# change/hand-to-land.sh: what the release run concludes from what it finds
# on main, look after look. Each argument after the reason is what one look
# at the list of land.yml's runs returns (jq), or the word FAIL for a look
# that is refused; the last one repeats.
hand() { # hand <name> <landed|refused|never> <phrase it must print> <look>...
  n=$((n + 1))
  fx="$WORK/$n"
  mkdir "$fx" "$fx/land-runs.d"
  name="$1"
  wanted="$2"
  phrase="$3"
  shift 3
  k=0
  for look in "$@"; do
    k=$((k + 1))
    case "$look" in
      FAIL) : >"$fx/land-runs.d/$k.fail" ;;
      REFUSED-TO-START) : >"$fx/dispatch-refused" && jq -n '{workflow_runs: []}' >"$fx/land-runs.d/$k.json" ;;
      *) jq -n "{workflow_runs: $look}" >"$fx/land-runs.d/$k.json" ;;
    esac
  done
  rc=0
  out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_RUN_ID=777 GITHUB_RUN_ATTEMPT=1 \
    GH_TOKEN=workflow-token GUARD4_WRITES="$fx/writes" \
    HAND_WAIT_TRIES=6 HAND_ABSENT_TRIES=2 HAND_UNREAD_TRIES=3 HAND_WAIT_SLEEP=0 HAND_START_SLEEP=0 \
    ./change/hand-to-land.sh start 42 "$HEAD" 2>&1) || rc=$?
  want=0
  case "$wanted" in landed) ;; refused) want=1 ;; *) want=4 ;; esac
  got=refused
  [ "$rc" = 0 ] && got=landed
  why=ok
  [ "$rc" = "$want" ] || why="exit $rc, not $want"
  printf '%s' "$out" | grep -qF -- "$phrase" || why="${why#ok}; did not say '$phrase'"
  asked=$(grep -c "^workflow run land.yml .*-f verb=start -f pr=42 -f head=$HEAD -f run=777 -f attempt=1" "$fx/writes" || true)
  [ "$asked" -ge 1 ] || why="land.yml was not asked for with this run's inputs"
  [ "$wanted" = landed ] || wanted=refused
  report hand "$name" "$wanted" "$got" "$why" "$out"
}
T="land start #42 $HEAD 777.1"
ok_="[{display_title: \"$T\", status: \"completed\", conclusion: \"success\", html_url: \"u1\"}]"
no_="[{display_title: \"$T\", status: \"completed\", conclusion: \"failure\", html_url: \"u2\"}]"
going="[{display_title: \"$T\", status: \"in_progress\", conclusion: null, html_url: \"u\"}]"
other="[{display_title: \"land start #43 $HEAD 778.1\", status: \"completed\", conclusion: \"success\", html_url: \"u\"}]"
hand "the landing succeeded" landed "land.yml: success" "$ok_"
hand "the landing was refused" refused "refused or failed" "$no_"
hand "asked twice: one landed, the later one was refused" landed "land.yml: success" "${no_%]}, ${ok_#[}"
hand "it appears on the second look, then lands" landed "land.yml: success" "[]" "$going" "$ok_"
hand "seen running, two looks are refused, then it lands" landed "land.yml: success" "$going" FAIL FAIL "$ok_"
hand "it drops out of the list for one look, twice" landed "land.yml: success" "[]" "$going" "[]" "$ok_"
hand "only another change's landing is there" never "never appeared" "$other"
hand "the landing never finishes" never "has not finished" "$going"
hand "seen once, then three looks in a row are refused" never "3 times in a row" "$going" FAIL FAIL FAIL
hand "land.yml cannot be started" never "could not start" REFUSED-TO-START

# THE WORKFLOWS THEMSELVES. land.sh is only as good as the file that calls
# it, and the token is only out of a branch's reach if land.yml is the one
# workflow that names a secret. Four rules, read off the files; then the same
# rules against copies with one line changed, each of which must be refused
# for its own rule.
# shellcheck disable=SC2016  # ${{ }} is the workflow's syntax, matched as text
workflow_rules() { # workflow_rules <dir>; prints one line per finding
  dir="$1"
  for f in "$dir"/*.yml; do
    [ "$(basename "$f")" = land.yml ] && continue
    if grep -q 'secrets\.' "$f"; then
      echo "secret-outside-land: $(basename "$f") names a secret; only land.yml may"
    fi
  done
  land="$dir/land.yml"
  triggers=$(awk '/^on:/ {on = 1; next} /^[^ #]/ {on = 0} on && /^  [a-z_]+:/ {sub(/:.*/, "", $1); print $1}' "$land" | tr '\n' ' ')
  [ "$triggers" = "workflow_dispatch " ] ||
    echo "land-triggers: land.yml is started by '${triggers% }', not by workflow_dispatch alone"
  grep -Eq '^    environment: approver$' "$land" ||
    echo "land-environment: the land job does not name the environment approver"
  # What a caller controls may appear in three places: the run's name, the
  # concurrency group, and the right-hand side of an environment variable.
  if grep -E '\$\{\{[^}]*(inputs|github\.event|github\.head_ref|github\.ref_name)' "$land" |
    grep -Evq '^(run-name: |  group: land-\$\{\{ inputs\.pr \}\}$|      [A-Z_]+: \$\{\{ inputs\.[a-z]+ \}\}$)'; then
    echo "land-input-in-script: something the caller controls reaches land.yml as text, not as an environment variable"
  fi
}

rule_case() { # rule_case <name> <rule expected, or none> <file> <sed expression>
  n=$((n + 1))
  wf="$WORK/wf-$n"
  mkdir "$wf"
  cp .github/workflows/*.yml "$wf/"
  [ -z "$3" ] || sed "$4" ".github/workflows/$3" >"$wf/$3"
  found=$(workflow_rules "$wf")
  if [ "$2" = none ]; then
    got=passes
    [ -z "$found" ] || got=refused
    report rule "$1" passes "$got" ok "$found"
  else
    got=passes
    why=ok
    if [ -n "$found" ]; then
      got=refused
      printf '%s\n' "$found" | grep -q "^$2:" || why="refused, but not by $2"
    fi
    report rule "$1" refused "$got" "$why" "$found"
  fi
}
# shellcheck disable=SC2016  # as above: the sed expressions carry ${{ }} as text
{
  rule_case "the workflows as they are" none "" ""
  rule_case "release.yml names the token again" secret-outside-land release.yml \
    's|^      GH_TOKEN: \${{ github.token }}$|      GH_TOKEN: ${{ secrets.APPROVER_TOKEN }}|'
  rule_case "a workflow started by a push names it" secret-outside-land main-moved.yml \
    's|\${{ github.token }}|${{ secrets.APPROVER_TOKEN }}|'
  rule_case "land.yml runs on pull requests" land-triggers land.yml \
    's|^  workflow_dispatch:$|  pull_request:|'
  rule_case "the land job names no environment" land-environment land.yml \
    's|^    environment: approver$|    # environment: approver|'
  rule_case "an input is written into the script" land-input-in-script land.yml \
    's|"\$VERB" "\$PR"|"${{ inputs.verb }}" "${{ inputs.pr }}"|'
  rule_case "an input by its longer name is written in" land-input-in-script land.yml \
    's|"\$VERB" "\$PR"|"${{ github.event.inputs.verb }}" "$PR"|'
  rule_case "an input by index is written in" land-input-in-script land.yml \
    's|"\$VERB" "\$PR"|"$VERB" "${{ inputs['"'"'pr'"'"'] }}"|'
  rule_case "every input at once is written in" land-input-in-script land.yml \
    's|"\$VERB" "\$PR"|"$VERB" "${{ toJSON(inputs) }}"|'
}

if [ "$SELFTEST" = 1 ]; then
  if [ "$fails" = "$n" ]; then
    echo "  land-test: asked for another outcome on all $n rows, and all $n failed; the harness can fail"
    exit 0
  fi
  echo "  FAIL  land-test: asked for another outcome on $n rows and only $fails failed"
  exit 1
fi
echo "  land-test: $((n - fails))/$n cases, $fails failure(s)"
[ "$fails" = 0 ] || exit 1
