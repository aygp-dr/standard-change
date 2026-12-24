#!/bin/sh
# observation-test.sh -- can a measurement of build A authorize build B?
#
# Issue #16 in one sentence. #11's head moved 9d85a33 -> baed821, the labeller's
# withdrawal step did not fire, and `staging:e2e staging:smoke staging:uat` sat
# on the PR authorizing a build nobody had measured. Every part of the
# machinery was working as written; nothing in the suite could have noticed,
# because the only assertion about staleness was that a cleanup step existed.
#
# Two guards authorize on observations, and both had the hole:
#
#   change/guard4.sh            may this change reach production?
#   gates/production-first.sh   may this change reach main?
#
# outsider-marker: the stale-marker PR, plus pass markers for the head posted
# by an account with no write access (author_association NONE/CONTRIBUTOR).
# The repository is public, so anyone can comment; the guard must refuse.
#
# Both are run here against recorded PR state, offline, with `gh` answered from
# gates/fixtures/gh.
#
#   ./gates/observation-test.sh            run both suites
#   ./gates/observation-test.sh --selftest run guard 4's cases against the guard
#                                          as it was BEFORE #16, and require the
#                                          stale-marker case to be AUTHORIZED
#
# --selftest is not decoration. A suite whose cases pass against the broken
# guard as well as the fixed one has established nothing (spec.org,
# Verification contract). The frozen pre-#16 guard is checked in beside the
# fixtures for exactly this, and the suite must be able to catch it.
set -eu
cd "$(dirname "$0")/.."
FX="$PWD/gates/fixtures/observations"
STUB="$PWD/gates/fixtures"

SELFTEST=0
[ "${1:-}" = "--selftest" ] && SELFTEST=1

# guard : case : expected
#   authorized  the guard says yes        refused  the guard says no
CASES="guard4:current:authorized
guard4:stale-marker:refused
guard4:no-record:refused
guard4:failed-rerun:refused
guard4:uat-withdrawn:refused
guard4:foreign-app:refused
guard4:no-gates:refused
guard4:local-by-person:authorized
guard4:local-by-bot:refused
guard4:local-red-then-bot:refused
guard4:outsider-marker:refused
production-first:current:authorized
production-first:stale-marker:refused
production-first:no-record:refused
production-first:not-deployed:refused
production-first:nothing-deploys:authorized"

script_for() {
  case "$1" in
    guard4)           echo "./change/guard4.sh" ;;
    production-first) echo "./gates/production-first.sh" ;;
  esac
}

show()    { FIXTURE="$FX/$1/$2" PATH="$STUB:$PATH" GH_REPO=o/r "$3" 42 2>&1 || true; }
verdict() { FIXTURE="$FX/$1/$2" PATH="$STUB:$PATH" GH_REPO=o/r "$3" 42 >/dev/null 2>&1 \
              && echo authorized || echo refused; }

fails=0
n=0

if [ "$SELFTEST" = 1 ]; then
  # Against the pre-#16 guard, assert only the thing that matters: the
  # stale-marker case must sail through. If it does not, the fixture is not
  # reproducing #16 and its pass against the current guard is worth nothing.
  old="$FX/guard4-before-16.sh"
  got=$(verdict guard4 stale-marker "$old")
  if [ "$got" != authorized ]; then
    echo "  FAIL  stale-marker   the pre-#16 guard refused it. This fixture does not"
    echo "        reproduce #16, so nothing here establishes that the fix fixed anything."
    exit 1
  fi
  echo "  ok    stale-marker   the pre-#16 guard AUTHORIZES a build measured on 9d85a33"
  echo "        so this suite can detect the defect; the current guard must refuse it"
  # WHO REPORTED, AND WHETHER ANYTHING DID. Each of these cases has to be
  # shown to refuse for the reason it is named for.
  #   foreign-app, no-gates   the frozen guard asked neither who wrote a check
  #                           run nor whether all four were there, so it must
  #                           authorize both.
  #   foreign-app             the current guard, told that the other app is
  #                           the one that runs the workflows here, must
  #                           authorize it: the reporter is all that is wrong.
  #   local-by-bot            must differ from local-by-person, which is
  #                           authorized, in who posted and in nothing else.
  for c in foreign-app no-gates; do
    got=$(verdict guard4 "$c" "$old")
    if [ "$got" != authorized ]; then
      echo "  FAIL  $c   the guard that asked neither question refused it; the case proves nothing"
      exit 1
    fi
    echo "  ok    $c   authorized by the guard that asked neither question"
  done
  got=$(GATE_APP_ID=99999 verdict guard4 foreign-app ./change/guard4.sh)
  if [ "$got" != authorized ]; then
    echo "  FAIL  foreign-app   refused even with that app pinned: something else is wrong with the fixture"
    exit 1
  fi
  echo "  ok    foreign-app   authorized once that app is the pinned one"
  person="$FX/guard4/local-by-person"
  bot="$FX/guard4/local-by-bot"
  differ=$(diff -rq "$person" "$bot" | grep -c . || true)
  same=$(jq -n --slurpfile a "$person/statuses.json" --slurpfile b "$bot/statuses.json" \
    '($a[0] | map(del(.creator))) == ($b[0] | map(del(.creator)))')
  if [ "$differ" != 1 ] || [ "$same" != true ] || [ "$(verdict guard4 local-by-person ./change/guard4.sh)" != authorized ]; then
    echo "  FAIL  local-by-bot   it must differ from the authorized local-by-person only in who posted"
    exit 1
  fi
  echo "  ok    local-by-bot   differs from the authorized local-by-person only in who posted"
  echo "  observation-test: the suite detects #16 and an unpinned reporter"
  exit 0
fi

for row in $CASES; do
  guard=${row%%:*}; rest=${row#*:}; case_=${rest%%:*}; want=${rest#*:}
  script=$(script_for "$guard")
  n=$((n + 1))
  got=$(verdict "$guard" "$case_" "$script")
  if [ "$got" = "$want" ]; then
    printf '  ok    %-16s %-16s %s\n' "$guard" "$case_" "$want"
  else
    printf '  FAIL  %-16s %-16s want %s, got %s\n' "$guard" "$case_" "$want" "$got"
    show "$guard" "$case_" "$script" | sed 's/^/          /'
    fails=$((fails + 1))
  fi
done

echo "  observation-test: $((n - fails))/$n cases, $fails failure(s)"
[ "$fails" = 0 ] || exit 1
