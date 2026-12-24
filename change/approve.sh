#!/bin/sh
# approve.sh check <pr>                  can the second identity approve this change? Writes nothing.
# approve.sh approve <pr> <head> <body>  approve THAT commit, then read the approval back.
# approve.sh standing <pr> <head>        does its approval of THAT commit stand? Writes nothing,
#                                        and needs no credential but the caller's own.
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
#   the approval    if the second identity's approval of THIS commit already
#                   stands, nothing is posted. Otherwise it is posted with
#                   commit_id, so it is of the build that was checked and
#                   of no later one.
#   the record      the reviews of the change are then read back from the
#                   forge, a few times if need be: the second identity's
#                   last deciding review must be an approval of that commit.
#                   The call's exit code is not the evidence; the forge's
#                   record is. A call that failed and whose approval is on
#                   record all the same has operated.
#
# `standing` is for a merge made somewhere the second identity's token is not
# (change/merge-approved.sh): it reads the same record by the same rule, and
# answers 5 when no approval of that commit stands.
#
# Out: `check` prints the login; `approve` and `standing` print
# "<login> <review id>".
#
# Exit: 0 the control operated (check: it can);
#       5 it did not, or cannot: one line on stderr beginning
#         "approval control not operating:". Nothing is to be merged.
#       1 the reviews could not be read, or what the forge sent for them
#         could not be made sense of: before the approval (nothing was
#         posted) or after it (not known to have operated). Nothing is to
#         be merged.
#       2 usage.
set -eu
usage() {
  echo "usage: approve.sh check <pr> | approve <pr> <head> <body> | standing <pr> <head>" >&2
  exit 2
}
# A commit is forty characters of lower-case hex and nothing else: no second
# line, no shorter name the forge would have to guess at.
is_commit() {
  case "$1" in '' | *[!0-9a-f]*) return 1 ;; esac
  [ "${#1}" = 40 ]
}
MODE="${1:-}"
PR="${2:-}"
case "$PR" in '' | *[!0-9]* | 0*) usage ;; esac
case "$MODE" in
  check) [ "$#" = 2 ] || usage ;;
  approve)
    [ "$#" = 4 ] || usage
    HEAD="$3"
    BODY="$4"
    is_commit "$HEAD" || usage
    ;;
  standing)
    [ "$#" = 3 ] || usage
    HEAD="$3"
    is_commit "$HEAD" || usage
    ;;
  *) usage ;;
esac
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
LOGIN="${APPROVER_LOGIN:-aygp-dr}"
TRIES="${APPROVE_READ_TRIES:-3}"
NAP="${APPROVE_READ_SLEEP:-2}"

idle() {
  printf '%s\n' "approval control not operating: $1" >&2
  exit 5
}
first_line() { grep -v -e '^hint:' -e '^  ' | head -1; }

# The reviews of the change, as the caller may read them. A read that fails
# is tried again: "could not ask" is never "it is not there".
read_reviews() {
  k=0
  while :; do
    k=$((k + 1))
    if listed=$(gh api "repos/$R/pulls/$PR/reviews?per_page=100" --paginate --jq '.[]' 2>/dev/null) &&
      reviews=$(printf '%s\n' "$listed" | jq -s -c . 2>/dev/null); then
      return 0
    fi
    [ "$k" -lt "$TRIES" ] || return 1
    sleep "$NAP"
  done
}
unconfirmed() {
  echo "could not read the reviews of #$PR from the forge, $TRIES times: $1" >&2
  exit 1
}
# What the forge sent was read and is not a list of reviews. That is "could
# not ask" too, and it must not leave with jq's own exit code, which is 5.
garbled() {
  echo "what the forge sent for the reviews of #$PR is not a list of reviews: $1" >&2
  exit 1
}
# standing: the id of the second identity's approval of THIS commit, if that
# is where it stands. Its last review that decides anything must be an
# approval, and of this commit: one it has since dismissed or followed with
# a request for changes does not stand, and neither does one of an earlier
# commit.
standing() {
  printf '%s' "$reviews" | jq -r --arg l "$LOGIN" --arg c "$HEAD" '
    [.[] | select(.user.login == $l)
         | select(.state == "APPROVED" or .state == "CHANGES_REQUESTED" or .state == "DISMISSED")]
    | last // {} | select(.state == "APPROVED" and .commit_id == $c) | .id'
}

if [ "$MODE" = standing ]; then
  short=$(printf '%s' "$HEAD" | cut -c1-7)
  read_reviews || unconfirmed "whether an approval of $short stands is not known"
  id=$(standing 2>/dev/null) || garbled "whether an approval of $short stands is not known"
  [ -n "$id" ] || idle "no approval of $short by $LOGIN stands on #$PR"
  echo "$LOGIN $id"
  exit 0
fi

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
# What gh says on stderr is kept apart from its answer: some versions print
# advice there on a call that succeeded.
said=$(mktemp) || idle "no file could be made to keep the forge's words in; nothing was posted"
trap 'rm -f "$said" 2>/dev/null' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Asked first. An approval that already stands is not posted again: a second
# attempt at a landing, or a scheduler asking every twenty seconds, finds
# its own earlier act and does not repeat it.
read_reviews || unconfirmed "nothing was posted"
id=$(standing 2>/dev/null) || garbled "nothing was posted"
if [ -n "$id" ]; then
  echo "$LOGIN $id"
  exit 0
fi

rc=0
posted=$(GH_TOKEN="$token" gh api "repos/$R/pulls/$PR/reviews" -X POST \
  -f commit_id="$HEAD" -f event=APPROVE -f body="$BODY" --jq .id 2>"$said") || rc=$?

# The record, not the call. A call that failed may still have been accepted
# (the answer can be lost on the way back), and one that succeeded proves
# nothing until the review is there. Read a few times: the forge may be a
# moment behind.
i=0
while :; do
  i=$((i + 1))
  read_reviews || unconfirmed "an approval of $short may have been posted and is not confirmed"
  id=$(standing 2>/dev/null) || garbled "an approval of $short may have been posted and is not confirmed"
  [ -z "$id" ] || break
  [ "$i" -lt "$TRIES" ] || break
  sleep "$NAP"
done
if [ -z "$id" ]; then
  [ "$rc" = 0 ] || idle "the forge did not accept the approval of $short by $LOGIN: $(first_line <"$said")"
  # The id the call answered with is not in the reason: asked again, this
  # must say the same thing in the same words.
  echo "the forge answered the approval with review ${posted:-(no id)}" >&2
  idle "an approval was posted, and the forge's record shows no approval of $short by $LOGIN"
fi
echo "$LOGIN $id"
