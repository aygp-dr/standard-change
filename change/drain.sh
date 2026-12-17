#!/bin/sh
# drain.sh -- the schedule's drain: start the window that is open now.
#
# Run by schedule.yml every ten minutes, on dispatch, and by release.yml when a
# release ends. The schedule (refs/idp/schedule on the forge) is the queue:
# booking order is the order, because `schedule.sh block` places each booking
# behind the last open window (ADR 0003). This script only decides, for the
# window covering now, whether to start it, refuse it or let it lapse.
#
#   - a window whose end has passed without a start: closed `expired`, and the
#     change is told to book again. No reslotting (ADR 0003).
#   - the window covering now, with less than DRAIN_FLOOR_MIN minutes left:
#     closed `expired` (cron runs late; a window that cannot hold the work is
#     not a reservation).
#   - a freeze in the store over it, or the `freeze` label on any open PR, and
#     the change is not itil:emergency: closed `refused-freeze`.
#   - otherwise: release:started, and release.yml dispatched with pr and window.
#     The berth (release.yml's concurrency group) still serialises it against
#     a person's release:start.
#
# Exit: 0 decided (including "nothing to do"); 4 the schedule is unreachable.
set -eu
cd "$(dirname "$0")/.."
export SCHEDULE_REMOTE="${SCHEDULE_REMOTE:-origin}"
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"; export GH_REPO="$R"
floor="${DRAIN_FLOOR_MIN:-8}"
DRY="${DRAIN_DRY_RUN:-}"
act() { if [ -n "$DRY" ]; then echo "DRY: $*"; else "$@"; fi; }
say() { act gh pr comment "$1" --body "$2" >/dev/null 2>&1 || true; }
lapse() {  # lapse <id> <pr> <result> <why>
  act ./change/schedule.sh close "$1" "$3"
  act gh pr edit "$2" --remove-label release:scheduled >/dev/null 2>&1 || true
  say "$2" "Window \`$1\` closed \`$3\`: $4 Say \`release:schedule\` to book the next one."
}

body=$(./change/schedule.sh show)
now=$(date -u +%FT%TZ)

# windows that ended without a start
printf '%s\n' "$body" | jq -r --arg t "$now" \
  '.windows[] | select(.result==null and .env=="staging" and .end <= $t) | "\(.id) \(.pr)"' |
  while read -r id pr; do
    labels=$(gh pr view "$pr" --json labels,state -q '"\(.state) " + ([.labels[].name]|join(" "))' 2>/dev/null || echo "GONE")
    case " $labels " in *" release:started "*) continue ;; esac   # running: release.yml closes it
    lapse "$id" "$pr" expired "its end passed before it started (the drain runs every ten minutes, best effort)."
  done

w=$(printf '%s\n' "$body" | jq -c --arg t "$now" \
  '[.windows[] | select(.result==null and .env=="staging" and .start <= $t and .end > $t)] | sort_by(.start) | first // empty')
[ -n "$w" ] || { echo "no window open at $now"; exit 0; }
id=$(printf '%s' "$w" | jq -r .id); pr=$(printf '%s' "$w" | jq -r .pr); end=$(printf '%s' "$w" | jq -r .end)

j=$(gh pr view "$pr" --json state,labels)
state=$(printf '%s' "$j" | jq -r .state); labels=$(printf '%s' "$j" | jq -r '[.labels[].name]|join(" ")')
[ "$state" = OPEN ] || { lapse "$id" "$pr" abandoned "the pull request is $state."; exit 0; }
case " $labels " in *" release:started "*) echo "$id: #$pr already started"; exit 0 ;; esac

left=$(jq -n --arg e "$end" '(($e | fromdateiso8601) - now) / 60 | floor')
if [ "$left" -lt "$floor" ]; then
  lapse "$id" "$pr" expired "${left}m were left when the drain reached it, and a release needs ${floor}m."
  exit 0
fi

emergency=no; case " $labels " in *" itil:emergency "*) emergency=yes ;; esac
if [ "$emergency" = no ]; then
  rc=0; ./change/schedule.sh check "$id" >/dev/null 2>&1 || rc=$?
  frozen_by=$(gh pr list --state open --label freeze --json number -q '[.[].number]|map("#\(.)")|join(" ")')
  if [ "$rc" = 3 ] || [ -n "$frozen_by" ]; then
    lapse "$id" "$pr" refused-freeze "a freeze covers it (${frozen_by:+the \`freeze\` label on $frozen_by}${frozen_by:+; }store check exit $rc). Only itil:emergency crosses a freeze."
    exit 0
  fi
fi

act gh pr edit "$pr" --add-label release:started >/dev/null
act gh workflow run release.yml -f pr="$pr" -f window="$id"
echo "$id: started #$pr (${left}m left)"
