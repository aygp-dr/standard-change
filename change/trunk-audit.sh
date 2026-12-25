#!/bin/sh
# trunk-audit.sh <after> [forced] -- what reached main since the last audit,
# up to <after>, audited.
#
# Run by trunk-audit.yml: on a push to main, with the commit pushed; and
# when started by hand or by a landing, with the commit the caller names
# (ADR 0009). WHERE IT STARTS IS NOT THE CALLER'S TO SAY. It starts at the
# commit the latest successful audit names (change/audited.sh last), so the
# audits join up: a commit that reached main while nothing ran for it is in
# the next audit's range, and no audit can be of nothing in particular.
# Before the first audit in this form, it starts at the anchor that script
# keeps. And of what the caller does name:
#
#   after is on main       it is main's head or an ancestor of it. An audit of
#                          a commit that is not on main says nothing of main.
#   history was rewritten  the push says it was forced, or the commit the
#                          last audit names is not an ancestor of after:
#                          main was rewritten, or went back. That is a force
#                          push, however it is learned of.
#   a deployable change    a commit in the range that touches apps/ (a file
#   with no pull request   in it now, or one moved out of it) and has no
#                          pull request behind it reached the artifact
#                          without a window, a berth or an observation. A
#                          control-plane commit landing directly is the
#                          expected case here, not an incident.
#
#   after is already       after is behind the commit the last audit names,
#   inside an audit        and that commit is still on main. Nothing is read,
#                          and the run ends as a failure (exit 4): A RUN THAT
#                          READ NOTHING IS NOT A RECORD, or the next audit
#                          would start from wherever someone last asked.
#   the last audited       the forge cannot compare it with main any more.
#   commit is gone         That is said, and the audit starts at the latest
#                          commit an earlier audit names that main still
#                          follows, or at the anchor.
#
# The findings of one audit are one comment on the estate issue. THE RUN'S
# CONCLUSION SAYS THAT THE AUDIT OPERATED, NOT THAT IT FOUND NOTHING: it
# succeeds with findings, and fails only when it could not do its work or
# had none to do. A read that fails is asked again (TRUNK_AUDIT_TRIES); one
# that still fails, or answers with something that is not what was asked
# for, fails the run; and a landing that does not find main's head audited
# refuses (change/audited.sh).
#
# TRUNK_AUDIT_DRY=1 prints findings and writes nothing. Only then may
# TRUNK_AUDIT_FROM name the start: for reading, by hand, what an audit of a
# range would say. A dry run is not a workflow's run and is no record.
#
# Exit: 0 audited; 3 what was named is not auditable (after is not on main,
#       or main was deleted); 4 nothing to audit: after is already inside an
#       audit, and this run is no record; 1 the forge could not be read or
#       told; 2 usage.
set -eu
AFTER="${1:-}"
FORCED="${2:-false}"
R="${GH_REPO:-${GITHUB_REPOSITORY:-aygp-dr/standard-change}}"
ISSUE="${ESTATE_ISSUE:-1}"
TRIES="${TRUNK_AUDIT_TRIES:-3}"
NAP="${TRUNK_AUDIT_SLEEP:-5}"
BACK="${TRUNK_AUDIT_BACK:-10}"
COMMENT_MAX="${TRUNK_AUDIT_COMMENT_MAX:-60000}"
ZERO=0000000000000000000000000000000000000000
is_commit() {
  case "$1" in '' | *[!0-9a-f]*) return 1 ;; esac
  [ "${#1}" = 40 ]
}
usage() {
  echo "usage: trunk-audit.sh <after> [forced], the commit all 40 characters" >&2
  echo "       TRUNK_AUDIT_FROM=<commit> names the start, and only with TRUNK_AUDIT_DRY=1" >&2
  exit 2
}
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || usage
is_commit "$AFTER" || usage
case "$FORCED" in true | false) ;; *) usage ;; esac
cd "$(dirname "$0")/.."
short() { printf '%s' "$1" | cut -c1-7; }
# What the forge said goes with it: a refusal for want of permission and a
# server's bad moment are not the same thing to whoever reads the run.
unreadable() {
  heard=''
  [ -z "${said:-}" ] || heard=$(grep -v -e '^hint:' -e '^  ' "$said" 2>/dev/null | tail -1 | cut -c1-200)
  echo "::error::could not read $1 from the forge${heard:+ (it said: $heard)}; nothing is audited"
  exit 1
}
finding() {
  gh issue comment "$ISSUE" --repo "$R" --body "$1" >/dev/null || {
    echo "::error::a finding could not be written to issue #$ISSUE"
    exit 1
  }
}
[ "$AFTER" != "$ZERO" ] || {
  echo "::error::main was deleted: there is no commit to audit"
  exit 3
}

# Findings are kept until the whole range has been read, and written then,
# in one comment: a run that cannot finish has said nothing, and its retry
# says nothing twice.
notes=$(mktemp) && said=$(mktemp) || {
  echo "::error::no file could be made to keep findings in; nothing is audited"
  exit 1
}
trap 'rm -f "$notes" "$said" 2>/dev/null' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
findings=0
note() {
  printf '%s\n' "$1" >>"$notes"
  findings=$((findings + 1))
}

# A read of the forge that fails is asked again before it fails the audit:
# one refusal from a server is not the end of an audit, and not the end of
# the landing that waits on it. Out: what was read. Return: 0; 4 when the
# last answer was that the forge does not know it (404); 1 otherwise.
asked() {
  k=0
  while :; do
    k=$((k + 1))
    if got=$("$@" 2>"$said"); then
      printf '%s\n' "$got"
      return 0
    fi
    [ "$k" -lt "$TRIES" ] || break
    sleep "$NAP"
  done
  if grep -q 'HTTP 404' "$said"; then return 4; fi
  return 1
}
# How one commit stands to another is one of four words, or the forge does
# not know one of them. Anything else is not an answer.
stands() { # stands <base> <head> <what is being asked, for the error>: sets word
  rc=0
  word=$(asked gh api "repos/$R/compare/$1...$2" --jq .status) || rc=$?
  case "$rc" in
    0) ;;
    4) word=gone ;;
    *) unreadable "$3" ;;
  esac
  case "$word" in
    identical | ahead | behind | diverged | gone) ;;
    *) unreadable "$3 (it answered '$word')" ;;
  esac
}

# A commit the forge does not know is not on main.
stands "$AFTER" main "whether $(short "$AFTER") is on main"
on_main="$word"
case "$on_main" in
  identical | ahead) ;;
  *)
    [ "$on_main" != gone ] || on_main="unknown to the forge"
    echo "::error::$(short "$AFTER") is not on main ($on_main): an audit of it says nothing of main"
    exit 3
    ;;
esac

# Where this audit starts: where the last one ended. And, should the forge
# no longer be able to compare that commit with main, where the ones before
# it ended, and last the anchor.
if [ -n "${TRUNK_AUDIT_FROM:-}" ]; then
  [ "${TRUNK_AUDIT_DRY:-}" = 1 ] || usage
  is_commit "$TRUNK_AUDIT_FROM" || usage
  starts="$TRUNK_AUDIT_FROM hand"
else
  starts=$(./change/audited.sh starts trunk-audit) || unreadable "which commit the last audit names"
fi
last=$(printf '%s\n' "$starts" | head -1)
BEFORE="${last%% *}"
is_commit "$BEFORE" || unreadable "which commit the last audit names (it answered '$last')"
case "${last#* }" in
  record)
    from="the commit the latest successful audit names"
    whose="which the latest audit names"
    named="the commit the last audit names"
    ;;
  hand)
    from="named by hand, for a dry run"
    whose="which was named by hand"
    named="the commit named by hand"
    ;;
  *)
    from="the anchor: no successful audit in this form is on record yet"
    whose="where audits in this form begin"
    named="the anchor, where audits in this form begin"
    ;;
esac
echo "auditing from $(short "$BEFORE") ($from) to $(short "$AFTER")"

# The commits from a start to AFTER, every page of them. Return 4 when the
# forge cannot compare the two.
range_from() { # range_from <start>: sets status, total, commits
  rc=0
  range=$(asked gh api "repos/$R/compare/$1...$AFTER?per_page=100" --paginate \
    --jq '{status, total_commits, shas: [.commits[].sha]}') || rc=$?
  case "$rc" in
    0) ;;
    4) return 4 ;;
    *) unreadable "the commits from $(short "$1") to $(short "$AFTER")" ;;
  esac
  status=$(printf '%s\n' "$range" | jq -s -r '.[0].status') || unreadable "the commits from $(short "$1") to $(short "$AFTER")"
  total=$(printf '%s\n' "$range" | jq -s -r '.[0].total_commits') || unreadable "the commits from $(short "$1") to $(short "$AFTER")"
  commits=$(printf '%s\n' "$range" | jq -s -r '[.[].shas[]] | unique | .[]') || unreadable "the commits from $(short "$1") to $(short "$AFTER")"
  case "$total" in '' | *[!0-9]*) unreadable "how many commits there are from $(short "$1") to $(short "$AFTER") (it answered '$total')" ;; esac
  case "$status" in
    identical | ahead | behind | diverged) ;;
    *) unreadable "how $(short "$AFTER") stands to $(short "$1") (it answered '$status')" ;;
  esac
}

# The findings are written, ALL OF THEM IN ONE COMMENT: one write is made or
# it is not, so a run that fails here has written nothing and its retry
# writes nothing twice. A comment has a largest size; findings past it are
# counted in its last line, and a dry run of the same range lists them.
# TRUNK_AUDIT_DRY=1 prints each finding and writes nothing: for reading
# what an audit of a range would say, by hand, without saying it on the
# issue.
publish() { # publish <the start> : what is in notes, to the issue
  if [ "${TRUNK_AUDIT_DRY:-}" = 1 ]; then
    sed 's/^/finding (not written): /' "$notes"
  elif [ -s "$notes" ]; then
    body=$(awk -v max="$COMMENT_MAX" -v head="trunk-audit, \`$(short "$1")..$(short "$AFTER")\`: $findings finding(s)." '
      BEGIN { print head; print ""; used = length(head) + 1 }
      { if (used + length($0) + 3 <= max) { print "- " $0; used += length($0) + 3 } else left++ }
      END { if (left) print "- AND " left " MORE finding(s) that do not fit in one comment. A dry run of this range lists them." }' "$notes")
    finding "$body"
  fi
}
# AFTER IS ALREADY INSIDE AN AUDIT: it is behind a commit an audit names,
# and that commit is still on main. Main has not gone back: someone asked
# for an audit of a commit that is already covered (an old run tried again,
# two runs that finished out of order, a merge commit once a later push was
# audited). There is nothing to read. AND A RUN THAT READ NOTHING MUST NOT
# BE A RECORD: were it one, it would be the latest, the next audit would
# start from this earlier commit, and a main that later went back to it
# would read audited. So the run ends as a failure, and says that nothing
# needs doing. If the push said it was forced, that is said on the issue
# first, and the run is still no record; it is the one failure that has
# written something, and running it again says it again.
inside() { # inside <the commit AFTER is behind> <what that commit is, in words>
  if [ "$FORCED" = true ]; then
    note "FORCE PUSH to main, found at $(date -u +%FT%TZ)${GITHUB_ACTOR:+ in a run started by $GITHUB_ACTOR}: the push said it was forced. It left main at \`$AFTER\`, which is behind \`$1\`, $2 and which is on main again by now, so there was nothing for this audit to read. A ruleset would have blocked this; on this plan it can only be recorded."
    echo "::error::force push to main detected: the push said it was forced"
    publish "$1"
  fi
  echo "::notice::$(short "$AFTER") is behind $(short "$1"), $2 and which is still on main: it is already inside an audit. Nothing was read, and this run is not a record: it ends as a failure so that it is not taken for one. Nothing needs doing."
  exit 4
}

rewritten=0
how=''
rc=0
range_from "$BEFORE" || rc=$?
if [ "$rc" = 4 ]; then
  # The forge knows AFTER: it has just compared it with main. So it is the
  # commit the last audit names that is gone from the forge, or shares
  # nothing with main: history was rewritten. THAT IS SAID, AND IT IS NOT A
  # REASON TO READ NOTHING: the audit starts instead at the latest commit an
  # earlier audit names that main still follows, or at the anchor, and reads
  # everything since. What lies between that start and the lost commit is
  # read a second time.
  lost="$BEFORE"
  BEFORE=''
  for start in $(printf '%s\n' "$starts" | sed 1d | grep ' record$' | head -n "$BACK" | cut -d' ' -f1) \
    $(printf '%s\n' "$starts" | sed 1d | grep ' anchor$' | cut -d' ' -f1); do
    rc=0
    range_from "$start" || rc=$?
    [ "$rc" = 0 ] || continue
    case "$status" in
      identical | ahead)
        BEFORE="$start"
        break
        ;;
      behind)
        # AFTER is behind this earlier start. If the start is on main,
        # AFTER is inside the audit that named it, lost commit or no.
        stands "$start" main "whether $(short "$start") is still on main"
        case "$word" in
          identical | ahead)
            if printf '%s\n' "$starts" | grep -qx "$start anchor"; then
              inside "$start" "where audits in this form begin"
            fi
            inside "$start" "which an earlier audit names"
            ;;
        esac
        ;;
    esac
  done
  rewritten=1
  if [ -n "$BEFORE" ]; then
    how="the forge can no longer compare \`$(short "$lost")\`, $named, with main: it is gone, or shares nothing with main. This audit starts instead at \`$(short "$BEFORE")\`, the latest audited commit main still follows, and reads everything since"
    echo "auditing instead from $(short "$BEFORE"): the forge can no longer compare $(short "$lost") with main"
  else
    # Not even the anchor is a commit main follows: all of main's history
    # was replaced. There is no start to list from. It is said, and the
    # next audit starts at AFTER (ADR 0009, "What this does not establish").
    BEFORE="$lost"
    status=gone
    total=0
    commits=''
    how="the forge can no longer compare \`$(short "$lost")\`, $named, with main, and no commit an earlier audit names, nor the anchor, is one main still follows: what reached main since that audit cannot be listed and IS NOT AUDITED; the next audit starts at \`$(short "$AFTER")\`"
  fi
else
  case "$status" in
    identical | ahead) ;;
    behind)
      # AFTER is behind where this audit starts. If the start is still on
      # main, AFTER is inside an audit already (see inside, above).
      stands "$BEFORE" main "whether $(short "$BEFORE") is still on main"
      kept="$word"
      case "$kept" in
        identical | ahead) inside "$BEFORE" "$whose" ;;
        *)
          rewritten=1
          how="\`$(short "$BEFORE")\` is no longer on main ($kept): main went back"
          ;;
      esac
      ;;
    *)
      rewritten=1
      how="\`$(short "$BEFORE")\` is not an ancestor of \`$(short "$AFTER")\` ($status): main was rewritten"
      ;;
  esac
fi
if [ "$FORCED" = true ]; then
  rewritten=1
  how="${how:+$how; and }the push said it was forced"
fi
# A list that is not the whole range proves nothing about the range.
listed=$(printf '%s\n' "$commits" | grep -c . || true)
[ "$listed" = "$total" ] ||
  unreadable "all $total commits from $(short "$BEFORE") to $(short "$AFTER") ($listed were listed)"
if [ "$rewritten" = 1 ]; then
  note "FORCE PUSH to main, found at $(date -u +%FT%TZ)${GITHUB_ACTOR:+ in a run started by $GITHUB_ACTOR}: this audit was to start at \`${lost:-$BEFORE}\` ($named) and is of \`$AFTER\`. $how. A ruleset would have blocked this; on this plan it can only be recorded, and the overwritten objects may already be unreachable."
  echo "::error::force push to main detected: $how"
fi

for sha in $commits; do
  behind=$(asked gh api "repos/$R/commits/$sha/pulls" --jq 'if type == "array" then length else error("not a list") end') ||
    unreadable "the pull requests behind $(short "$sha")"
  case "$behind" in '' | *[!0-9]*) unreadable "the pull requests behind $(short "$sha") (it answered '$behind')" ;; esac
  [ "$behind" = 0 ] || continue
  # Every page of the commit's files, and both names of a file that moved:
  # one taken out of apps/ changed the artifact as much as one put in. An
  # answer with no list of files is not "touches nothing".
  seen=$(asked gh api "repos/$R/commits/$sha" --paginate --jq '
    if (.files | type) == "array"
    then {by: (.author.login // .commit.author.name // "unknown"), files: (.files | length),
          names: [.files[] | .filename, (.previous_filename // empty)]}
    else error("no list of files") end') || unreadable "the files of $(short "$sha")"
  by=$(printf '%s\n' "$seen" | jq -s -r '.[0].by // empty') || unreadable "the files of $(short "$sha")"
  # The author's name is the pusher's to choose. It is written as code, so
  # that it mentions nobody and links nowhere.
  by=$(printf '%s' "${by:-unknown}" | tr -d '`\n\r' | cut -c1-80)
  files=$(printf '%s\n' "$seen" | jq -s -r '[.[].files] | add') || unreadable "the files of $(short "$sha")"
  touched=$(printf '%s\n' "$seen" | jq -s -r '[.[].names[] | select(startswith("apps/"))] | unique | length') ||
    unreadable "the files of $(short "$sha")"
  case "$files" in '' | *[!0-9]*) unreadable "the files of $(short "$sha") (it answered '$files')" ;; esac
  case "$touched" in '' | *[!0-9]*) unreadable "the files of $(short "$sha") (it answered '$touched')" ;; esac
  if [ "$touched" -gt 0 ]; then
    note "DIRECT PUSH of a DEPLOYABLE change: \`$sha\`, authored by \`${by:-unknown}\`, touches $touched file(s) under \`apps/\` with no pull request behind it. That is an artifact change reaching \`main\` without a window, a berth, or an observation."
    echo "::warning::$sha changed apps/ and reached main without a pull request"
  elif [ "$files" -ge 3000 ]; then
    # The forge lists at most 3000 files of a commit. One that large is not
    # known to be clear of apps/ by the part of it that was listed. It is
    # said, and the audit goes on: a commit nobody can read whole must not
    # be the end of every audit after it.
    note "TOO LARGE TO READ: \`$sha\`, authored by \`${by:-unknown}\`, has no pull request behind it and changes $files files or more, which is as many as the forge will list. It is NOT KNOWN to be clear of \`apps/\`."
    echo "::warning::$sha is too large to read whole and reached main without a pull request"
  fi
done
# The whole range has been read. Now the findings are written.
publish "$BEFORE"
echo "audited $total commit(s), $(short "$BEFORE")..$(short "$AFTER"): $findings finding(s)"
[ -z "${GITHUB_STEP_SUMMARY:-}" ] ||
  echo "trunk-audit: $total commit(s), \`$(short "$BEFORE")..$(short "$AFTER")\`, $findings finding(s)" >>"$GITHUB_STEP_SUMMARY"
