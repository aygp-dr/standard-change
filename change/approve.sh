#!/bin/sh
# approve.sh check <pr>                  can the second identity approve this change? Writes nothing.
# approve.sh approve <pr> <head> <body>  approve THAT commit, then read the approval back.
#
# THE APPROVAL IS A CONTROL, AND A CONTROL THAT DID NOT OPERATE REFUSES THE
# LANDING (ADR 0008). Before this, a landing with no token for the second
# identity went on, merged by the workflow's own token, and the
# post-implementation review said "approval: NONE". Nine changes landed that
# way between 2026-12-15 and 2026-12-23, with no review on any of them. The
# line was accurate and nothing read it.
#
# So the approval is made in one place, here, and each thing it depends on
# is asked of the forge:
#
#   a credential    APPROVER_TOKEN. On a host, where there is no workflow to
#                   hand one in, the keychain's token for the login below.
#   whose it is     `GET /user` with that credential: the login named in
#                   APPROVER_LOGIN (aygp-dr unless said otherwise), and a
#                   person's account. The login is what someone wrote down;
#                   the answer is who the credential is (change/review.sh).
#   not the author  the forge refuses an approval by a change's author, so
#                   for such a change this control cannot operate at all.
#                   Said here as a rule, before anything is moved or posted.
#   the approval    posted with commit_id, so it is of the build that was
#                   checked and of no later one.
#   the record      the reviews of the change are then read with the
#                   caller's own credential: the review just posted, by that
#                   login, APPROVED, on that commit. The call's exit code is
#                   not the evidence; the forge's record is.
#
# Out: `check` prints the login; `approve` prints "<login> <review id>".
#
# Exit: 0 the control operated (check: it can);
#       5 it did not, or cannot: one line on stderr beginning
#         "approval control not operating:". Nothing is to be merged.
#       1 the approval was posted and the forge's record of it could not be
#         read: not known to have operated, so nothing is to be merged.
#       2 usage.
set -eu
usage() {
  echo "usage: approve.sh check <pr> | approve <pr> <head> <body>" >&2
  exit 2
}
MODE="${1:-}"
PR="${2:-}"
case "$PR" in '' | *[!0-9]*) usage ;; esac
case "$MODE" in
  check) [ "$#" = 2 ] || usage ;;
  approve)
    [ "$#" = 4 ] || usage
    HEAD="$3"
    BODY="$4"
    printf '%s' "$HEAD" | grep -Eq '^[0-9a-f]{40}$' || usage
    ;;
  *) usage ;;
esac
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
LOGIN="${APPROVER_LOGIN:-aygp-dr}"
TRIES="${APPROVE_READ_TRIES:-3}"
NAP="${APPROVE_READ_SLEEP:-2}"

idle() {
  echo "approval control not operating: $1" >&2
  exit 5
}
first_line() { grep -v -e '^hint:' -e '^  ' | head -1; }

# The credential is read into a shell variable and handed to the two calls
# that are the second identity's. It is never exported: gh prefers GH_TOKEN
# to everything else, and every later call in the process would be made in
# the second identity's name.
token="${APPROVER_TOKEN:-}"
if [ -z "$token" ] && [ -z "${GITHUB_ACTIONS:-}" ]; then
  token=$(gh auth token --user "$LOGIN" 2>/dev/null || true)
fi
[ -n "$token" ] || idle "no credential for the second identity ($LOGIN) here"

is=$(GH_TOKEN="$token" gh api user --jq '.login + " " + .type' 2>/dev/null) ||
  idle "the forge would not say whose the second identity's credential is"
[ "${is%% *}" = "$LOGIN" ] ||
  idle "the second identity's credential is ${is%% *}'s, not $LOGIN's"
[ "${is#* }" = User ] ||
  idle "the second identity's credential is $LOGIN's, which is not a person's account"

author=$(gh api "repos/$R/pulls/$PR" --jq .user.login 2>/dev/null) ||
  idle "the forge would not say who the author of #$PR is"
[ "$author" != "$LOGIN" ] ||
  idle "$LOGIN is the author of #$PR, and nobody approves their own change"

if [ "$MODE" = check ]; then
  echo "$LOGIN"
  exit 0
fi

short=$(printf '%s' "$HEAD" | cut -c1-7)
# What gh says on stderr is kept apart from the answer: some versions print
# advice there on a call that succeeded.
said=$(mktemp)
trap 'rm -f "$said"' EXIT INT TERM
posted=$(GH_TOKEN="$token" gh api "repos/$R/pulls/$PR/reviews" -X POST \
  -f commit_id="$HEAD" -f event=APPROVE -f body="$BODY" --jq .id 2>"$said") ||
  idle "the forge refused the approval of $short by $LOGIN: $(first_line <"$said")"
case "$posted" in '' | *[!0-9]*) idle "the forge answered the approval of $short with no review id" ;; esac

# The record, read as the caller. A read that fails is tried again a few
# times: the approval is already posted, and "could not ask" is not "it is
# not there".
i=0
while :; do
  i=$((i + 1))
  if reviews=$(gh api "repos/$R/pulls/$PR/reviews?per_page=100" --paginate --jq '.[]' 2>/dev/null); then
    break
  fi
  if [ "$i" -ge "$TRIES" ]; then
    echo "could not read the reviews of #$PR from the forge, $i times: review $posted was posted and is not confirmed" >&2
    exit 1
  fi
  sleep "$NAP"
done
found=$(printf '%s\n' "$reviews" | jq -s --arg l "$LOGIN" --arg c "$HEAD" --argjson id "$posted" \
  '[.[] | select(.id == $id and .user.login == $l and .state == "APPROVED" and .commit_id == $c)] | length')
[ "$found" = 1 ] ||
  idle "review $posted was posted, and the forge's record shows no approval of $short by $LOGIN under that id"
echo "$LOGIN $posted"
