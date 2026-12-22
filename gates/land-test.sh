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
# released, on a head whose gates and release run are green. Both verbs land
# it. Every other case is that state with one fact changed, and the change is
# written in the table below, so a case differs from the one that lands in
# exactly what its row says. A refusal counts only if it gives the reason the
# row names: a case that is refused for some other reason has not tested its
# own.
#
#   ./gates/land-test.sh             run the cases
#   ./gates/land-test.sh --selftest  expect the opposite of every row, and
#                                    require every row to FAIL: a harness that
#                                    cannot report a failure reports nothing
#
# `gh` is answered from the fixture by gates/fixtures/gh; the jq filters are
# land.sh's own.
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

# verb | case | wanted | the reason it must give | file changed | the change (jq)
# The file `ref` is not a file: its change is the ref the run was started on.
# The base records an earlier release:start said by an app, which the base
# ignores: the run was started by the person. "The word came from an app" is
# the run that the app's word started.
cat >"$WORK/cases" <<TABLE
start|released by a person|landed||pr.json|.
skip|skipped by a person|landed||pr.json|.
start|started on a branch|refused|from main only|ref|refs/heads/agent/anything
skip|started on a branch|refused|from main only|ref|refs/heads/agent/anything
start|the head moved|refused|the head moved|pr.json|.headRefOid = "$OTHER"
skip|the head moved|refused|the head moved|pr.json|.headRefOid = "$OTHER"
start|closed|refused|not open|pr.json|.state = "CLOSED"
start|a draft|refused|is a draft|pr.json|.isDraft = true
start|from a fork|refused|another repository|pr.json|.isCrossRepository = true
start|to another branch|refused|not a change to main|pr.json|.baseRefName = "release"
start|no release in flight|refused|no release:started|pr.json|.labels |= map(select(.name != "release:started"))
skip|no word on the change|refused|no release:skip|pr.json|.labels |= map(select(.name != "release:skip"))
start|the word came from a workflow|refused|nobody said release:start|events.json|map(if .label.name == "release:start" then .actor = {login: "github-actions[bot]", type: "Bot"} else . end)
skip|the word came from a workflow|refused|not a person's account|events.json|map(if .label.name == "release:skip" then .actor = {login: "github-actions[bot]", type: "Bot"} else . end)
start|the word came from an app|refused|not a person's account|run.json|.actor = {login: "some-app[bot]", type: "Bot"} | .created_at = "2026-12-01T09:00:03Z"
start|the word came after the run|refused|nobody said release:start|events.json|map(if .label.name == "release:start" then .created_at = "2026-12-01T10:05:00Z" else . end)
start|said by someone who cannot write|refused|may not write here|collaborators.json|."a-person" = "read"
skip|said by someone who cannot write|refused|may not write here|collaborators.json|."a-person" = "read"
start|another workflow vouches|refused|not the release|run.json|.path = ".github/workflows/gate.yml"
start|the run was started by hand|refused|not by this change's label|run.json|.event = "workflow_dispatch"
start|the run released another build|refused|released 2222222|run.json|.head_sha = "$OTHER"
start|the run is another branch's|refused|not this change's|run.json|.head_branch = "feat/other"
start|another attempt is named|refused|is at attempt 2|run.json|.run_attempt = 2
start|production failed|refused|the production job is 'failure'|jobs.json|.jobs |= map(if .name == "production" then .conclusion = "failure" else . end)
start|staging was skipped|refused|the staging job is 'skipped'|jobs.json|.jobs |= map(if .name == "staging" then .conclusion = "skipped" else . end)
start|no claim job|refused|the claim job is 'absent'|jobs.json|.jobs |= map(select(.name != "claim"))
start|production still running|refused|the production job is 'running'|jobs.json|.jobs |= map(if .name == "production" then .conclusion = null else . end)
start|two production jobs|refused|the production job is 'success,success'|jobs.json|.jobs += [{name: "production", status: "completed", conclusion: "success"}]
start|the change alters a workflow|refused|alters the process|files.json|. += [{filename: ".github/workflows/release.yml"}]
start|the change alters a gate|refused|alters the process|files.json|. += [{filename: "gates/smoke.sh"}]
start|the change moves a script out|refused|alters the process|files.json|. += [{filename: "apps/plp/ephemeral.sh", previous_filename: "change/ephemeral.sh"}]
start|a gate is red|refused|3 of 4|check-runs.json|.check_runs |= map(if .name == "e2e" then .conclusion = "failure" else . end)
start|a gate is missing|refused|3 of 4|check-runs.json|.check_runs |= map(select(.name != "lint"))
start|the gates were reported by another app|refused|0 of 4|check-runs.json|.check_runs |= map(.app.id = 99999)
skip|a gate is red|refused|gates not green|check-runs.json|.check_runs |= map(if .name == "e2e" then .conclusion = "failure" else . end)
skip|a gate never reports|refused|3 of 4|check-runs.json|.check_runs |= map(select(.name != "lint"))
skip|the gates were reported by another app|refused|0 of 4|check-runs.json|.check_runs |= map(.app.id = 99999)
skip|the labeller found an app|refused|unaffected with app:plp|pr.json|.labels += [{name: "app:plp"}]
TABLE

fails=0
n=0
# The loop reads the table on fd 3 so that nothing inside it can eat a row.
while IFS='|' read -r verb name want reason file change <&3; do
  n=$((n + 1))
  fx="$WORK/$n"
  mkdir "$fx"
  cp "$BASE"/*.json "$fx/"
  ref=refs/heads/main
  if [ "$file" = ref ]; then
    ref="$change"
  else
    jq "$change" "$BASE/$file" >"$fx/$file"
  fi
  rc=0
  out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_REF="$ref" GITHUB_ACTIONS=true \
    GITHUB_RUN_ID=888 APPROVER_TOKEN=not-a-token GUARD4_WRITES="$fx/writes" \
    LAND_WAIT_TRIES=2 LAND_WAIT_SLEEP=0 \
    ./change/land.sh "$verb" 42 "$HEAD" 777 1 2>&1) || rc=$?
  merged=no
  approved=no
  if [ -f "$fx/writes" ]; then
    grep -q "^pr merge 42 .*--match-head-commit $HEAD" "$fx/writes" && merged=yes
    grep -q "^pr review 42 .*--approve" "$fx/writes" && approved=yes
  fi
  if [ "$rc" = 0 ] && [ "$merged" = yes ] && [ "$approved" = yes ]; then
    got=landed
  elif [ "$rc" != 0 ] && [ "$merged" = no ] && [ "$approved" = no ]; then
    got=refused
  else
    got="neither (exit $rc, merged $merged, approved $approved)"
  fi
  why=ok
  if [ "$got" = refused ] && [ -n "$reason" ]; then
    printf '%s' "$out" | grep -qF -- "$reason" || why="refused, but not for '$reason'"
  fi
  expect="$want"
  if [ "$SELFTEST" = 1 ]; then
    case "$want" in landed) expect=refused ;; *) expect=landed ;; esac
    why=ok
  fi
  if [ "$got" = "$expect" ] && [ "$why" = ok ]; then
    [ "$SELFTEST" = 1 ] || printf '  ok    %-5s %-40s %s\n' "$verb" "$name" "$want"
  else
    fails=$((fails + 1))
    if [ "$SELFTEST" = 0 ]; then
      printf '  FAIL  %-5s %-40s want %s, got %s%s\n' "$verb" "$name" "$want" "$got" \
        "$([ "$why" = ok ] || echo "; $why")"
      printf '%s\n' "$out" | tail -4 | sed 's/^/          /'
    fi
  fi
done 3<"$WORK/cases"

# change/unaffected.sh, called directly, as the host scheduler calls it and
# as release.yml did. With no gates on the forge it used to check out the
# pull request's head and run that head's gates/report.sh; in Actions that
# ran the branch's script beside the second identity's token. In Actions it
# must refuse, and say that it did not re-run them. (Outside Actions it still
# runs them, in a worktree; that is not exercised here.)
n=$((n + 1))
fx="$WORK/direct"
mkdir "$fx"
cp "$BASE"/*.json "$fx/"
jq '.check_runs = []' "$BASE/check-runs.json" >"$fx/check-runs.json"
rc=0
out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_ACTIONS=true APPROVER_TOKEN=not-a-token \
  GUARD4_WRITES="$fx/writes" ./change/unaffected.sh 42 2>&1) || rc=$?
if [ "$rc" = 4 ] && ! grep -q '^pr merge\|^pr review' "$fx/writes" &&
  printf '%s' "$out" | grep -qF 'not re-run in Actions'; then
  got=refused
else
  got="exit $rc"
fi
expect=refused
[ "$SELFTEST" = 0 ] || expect=landed
if [ "$got" = "$expect" ]; then
  [ "$SELFTEST" = 1 ] || printf '  ok    %-5s %-40s %s\n' skip "no gates, unaffected.sh called directly" refused
else
  fails=$((fails + 1))
  [ "$SELFTEST" = 1 ] || {
    printf '  FAIL  %-5s %-40s want refused, got %s\n' skip "no gates, unaffected.sh called directly" "$got"
    printf '%s\n' "$out" | tail -4 | sed 's/^/          /'
  }
fi

# THE WORKFLOWS THEMSELVES. land.sh is only as good as the file that calls
# it, and the token is only out of a branch's reach if no workflow a pull
# request can start names it. Four rules, read off the files; then the same
# rules against copies with one line changed, each of which must be refused
# for its own rule.
# shellcheck disable=SC2016  # ${{ }} is the workflow's syntax, matched as text
workflow_rules() { # workflow_rules <dir>; prints one line per finding
  dir="$1"
  for f in "$dir"/*.yml; do
    if grep -Eq '^  pull_request(_target)?:|^on:.*pull_request' "$f" &&
      grep -q 'secrets\.' "$f"; then
      echo "secret-on-pull-request: $(basename "$f") can be started by a pull request and names a secret"
    fi
  done
  land="$dir/land.yml"
  triggers=$(awk '/^on:/ {on = 1; next} /^[^ #]/ {on = 0} on && /^  [a-z_]+:/ {sub(/:.*/, "", $1); print $1}' "$land" | tr '\n' ' ')
  [ "$triggers" = "workflow_dispatch " ] ||
    echo "land-triggers: land.yml is started by '${triggers% }', not by workflow_dispatch alone"
  grep -Eq '^    environment: approver$' "$land" ||
    echo "land-environment: the land job does not name the environment approver"
  if grep -F '${{ inputs.' "$land" |
    grep -Evq '^(run-name: |  group: land-\$\{\{ inputs\.pr \}\}$|      [A-Z_]+: \$\{\{ inputs\.[a-z]+ \}\}$)'; then
    echo "land-input-in-script: an input reaches land.yml as text, not as an environment variable"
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
    [ -z "$found" ] && got=landed || got=refused
    want=landed
  else
    printf '%s' "$found" | grep -q "^$2:" && got=refused || got=landed
    want=refused
  fi
  expect="$want"
  if [ "$SELFTEST" = 1 ]; then
    case "$want" in landed) expect=refused ;; *) expect=landed ;; esac
  fi
  if [ "$got" = "$expect" ]; then
    [ "$SELFTEST" = 1 ] || printf '  ok    %-5s %-40s %s\n' rule "$1" "$([ "$want" = landed ] && echo passes || echo refused)"
  else
    fails=$((fails + 1))
    [ "$SELFTEST" = 1 ] || {
      printf '  FAIL  %-5s %-40s wanted %s\n' rule "$1" "$2"
      printf '%s\n' "$found" | sed 's/^/          /'
    }
  fi
}
# shellcheck disable=SC2016  # as above: the sed expressions carry ${{ }} as text
{
  rule_case "the workflows as they are" none "" ""
  rule_case "release.yml names the token again" secret-on-pull-request release.yml \
    's|^      GH_TOKEN: \${{ github.token }}$|      GH_TOKEN: ${{ secrets.APPROVER_TOKEN }}|'
  rule_case "land.yml runs on pull requests" land-triggers land.yml \
    's|^  workflow_dispatch:$|  pull_request:|'
  rule_case "the land job names no environment" land-environment land.yml \
    's|^    environment: approver$|    # environment: approver|'
  rule_case "an input is written into the script" land-input-in-script land.yml \
    's|"\$VERB" "\$PR"|"${{ inputs.verb }}" "${{ inputs.pr }}"|'
}

if [ "$SELFTEST" = 1 ]; then
  if [ "$fails" = "$n" ]; then
    echo "  land-test: asked for the opposite of all $n rows, and all $n failed; the harness can fail"
    exit 0
  fi
  echo "  FAIL  land-test: asked for the opposite of $n rows and only $fails failed"
  exit 1
fi
echo "  land-test: $((n - fails))/$n cases, $fails failure(s)"
[ "$fails" = 0 ] || exit 1
