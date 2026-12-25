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
#   {pr, events, run, jobs, files, checks, collaborators, stacked, repo,
#    tokens, reviews, comments, main, audits, moved,
#    env: {ref, token, retarget, limit, rounds, approval, reviews, author,
#          push, dispatched, dispatch, heal, audits, main, merge, expect}}
#
# so a case differs from the one that lands in exactly what its row says. A
# refusal counts only if it gives the reason the row names: a case refused
# for some other reason has not tested its own.
#
# WHAT IS STACKED ON THE CHANGE. `stacked` is the pull requests based on
# branches of the repository, as the stub's stacked.json (gates/fixtures/gh);
# in the base there are none. A landing deletes the change's branch, and the
# forge closes a pull request whose base branch is deleted, so what is stacked
# on the change is pointed at main first (change/retarget.sh), by
# change/land.sh, with the workflow's own token, after every check and before
# anything is approved or merged. Each entry may say what is expected of it:
#
#   expect: "moved"         (the default) pointed at main, by the workflow's
#                           token, on a line before the merge, and the change
#                           is told "#N moved to main"
#   expect: "left-unasked"  no change of base is even asked for, and the
#                           change is told "#N left"
#   expect: "left-refused"  the move is asked for and refused, the landing
#                           goes on, and the change is told "#N left"
#   expect: "untouched"     nothing is asked and nothing is said
#
# and EVERY case is held to it, whatever its outcome:
#   - one that lands: each entry as it expects, and no other base changed;
#   - one that stops because a move, the list or the branch could not be
#     dealt with: whatever was moved before it stopped is on the change's
#     record;
#   - one refused for any other reason: no change of base was asked for at
#     all. A refusal that moves someone's pull request first has still done
#     something.
#   - and under change/land.sh, always: the second identity listed nothing
#     and moved nothing, the change was told once at most, and if nothing was
#     stacked the branch was not asked about at all.
# `repo` is {default, protected: [...], deletion: [...]}: the default branch,
# the branches the forge calls protected, and those a deletion rule applies
# to. env.retarget = "unlisted" makes the list unreadable; env.repo =
# "default", "branch", "rules" or "all" makes those reads about the branch
# unreadable; env.limit and env.rounds bound the lists.
#
# Three outcomes are told apart, by exit code and by what was written to the
# forge and with whose token (the stub records it):
#
#   landed      exit 0; THIS commit approved by the second identity (now,
#               or already: an approval that stands is not posted again),
#               then merged by it
#   refused     not 0; nothing approved, nothing merged
#   unmerged    not 0; the second identity's approval was posted, the forge's
#               record does not show it standing, and nothing was merged
# and anything else is reported as what was seen: an approval or a merge
# made with any other token is never one of the three.
#
# THE APPROVAL IS A CONTROL THAT MUST OPERATE (ADR 0008). There used to be a
# fourth outcome, "unapproved": exit 0, merged by the workflow's own token,
# no approval. It was what happened with no token for the second identity,
# and a case here expected it. Now `tokens` says whose each credential is
# ({token: {login, type}}), `reviews` is what the forge already has, and
# env.approval says what becomes of the approval that is posted: "refused",
# "unrecorded", "lost" (recorded, and the call fails), or a jq program that
# changes the review the forge records. env.reviews = "unreadable" makes the
# reviews unreadable, "unreadable-after" once the approval is posted;
# env.author = "unreadable" makes the change's author unreadable. `comments`
# is what has been said on the change; what a landing says is added to it.
# A landing that exits 0 by any other road than "approved, then merged" is
# reported as what was seen, and fails its case.
#
# WHAT IS ON MAIN HAS BEEN AUDITED, OR NOTHING LANDS (ADR 0009). `main` is
# main's head; `audits` and `moved` are the runs of trunk-audit.yml and
# main-moved.yml the forge already has, each written run(workflow; commit;
# event; conclusion or "running"; who started it; hour). In the base main's
# head has a successful audit, started by a push, and it is the latest.
# env.push names the workflows a push to main starts once the change is
# merged (both, in the base); env.dispatched says how a run started through
# the stub ends (success, failure, running, never, or slow: queued, then
# running, then done); env.dispatch = "refused" refuses to start one;
# env.heal is AUDIT_HEAL; env.audits, env.main and env.merge = "unreadable"
# refuse those reads (env.main = "once": the first read only). env.then is
# main's head once the gates have been
# read (or "unreadable"), and then_audits the audits the forge has once
# main has moved there. `compare` is how the forge says two commits stand
# ("base...head" -> {status}): in the base the commits lie on one line,
# oldest first HEAD, OTHER, EARLIER, MAIN, NEWER, MERGED, and each is on
# main; a pair that is deleted is one the forge does not know, and a pair
# named in `unreadable` is refused. EVERY case is held to env.expect,
# which says what the landing may start:
#
#   ""            (the default) neither workflow is started by the landing
#   pre           trunk-audit is started once for main's head, naming that
#                 commit and no other, before anything is approved, and the
#                 change is told
#   pre-refused   the same, and the landing is then refused
#   post          after the merge both are started for the merge commit, and
#                 the change is told
#   post-moved    after the merge main-moved alone is started
#   post-missing  it lands, and the change is told neither is on record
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
# Who the second identity is, in every case here, and no pause between two
# reads of the approval's record.
export APPROVER_LOGIN=second-identity
export APPROVE_READ_SLEEP=0
# main's head, the commit a merge through the stub makes, and an earlier
# commit of main. No pause between two looks for a run, and few looks.
MAIN=4444444444444444444444444444444444444444
MERGED=3333333333333333333333333333333333333333
EARLIER=5555555555555555555555555555555555555555
NEWER=6666666666666666666666666666666666666666
export AUDIT_APPEAR_SLEEP=0 AUDIT_WAIT_SLEEP=0 AUDIT_APPEAR_TRIES=2 AUDIT_WAIT_TRIES=5
BOT='github-actions[bot]'

# verb ~ case ~ wanted ~ the reason it must give ~ the change (jq)
cat >"$WORK/cases" <<TABLE
start~released by a person~landed~~.
skip~skipped by a person~landed~~.
start~said by someone with write, not admin~landed~~.collaborators["a-person"] = "write"
start~the run was created in the second the word was said~landed~~.run.created_at = "2026-12-01T10:00:00Z"
skip~touches an app, and a person said labeler:skip~landed~~.files += [{filename: "shared/oneui.js"}] | .pr.changedFiles = 3 | .pr.labels += [{name: "labeler:skip"}] | .events += [{event: "labeled", label: {name: "labeler:skip"}, actor: {login: "a-person", type: "User"}, created_at: "2026-12-01T09:59:00Z"}]
start~no token for the second identity~refused~no credential for the second identity~.env.token = ""
skip~no token for the second identity~refused~no credential for the second identity~.env.token = ""
start~the token is someone else's~refused~credential is someone-else's, not second-identity's~.tokens["second-token"].login = "someone-else"
skip~the token is someone else's~refused~credential is someone-else's, not second-identity's~.tokens["second-token"].login = "someone-else"
start~the token is the workflow's own~refused~credential is github-actions[bot]'s, not second-identity's~.env.token = "workflow-token"
start~the token is an app's that took the name~refused~credential is second-identity's, which is not a person's account~.tokens["second-token"].type = "Bot"
start~the forge does not know the token~refused~would not say whose~.tokens |= del(.["second-token"])
start~the second identity wrote the change~refused~second-identity is the author of #42~.pr.author = {login: "second-identity"}
skip~the second identity wrote the change~refused~second-identity is the author of #42~.pr.author = {login: "second-identity"}
start~the author of the change cannot be read~refused~would not say who the author of #42 is~.env.author = "unreadable"
start~the forge refuses the approval~refused~the forge did not accept the approval of 1111111 by second-identity: gh: Unprocessable Entity~.env.approval = "refused"
skip~the forge refuses the approval~refused~the forge did not accept the approval of 1111111 by second-identity~.env.approval = "refused"
start~the forge refuses the approval, and another's approval of this commit is on record~refused~the forge did not accept the approval~.reviews = [{id: 5, user: {login: "a-person"}, state: "APPROVED", commit_id: "$HEAD"}] | .env.approval = "refused"
start~the approval is not on the forge's record~unmerged~shows no approval of 1111111 by second-identity~.env.approval = "unrecorded"
skip~the approval is not on the forge's record~unmerged~shows no approval of 1111111 by second-identity~.env.approval = "unrecorded"
start~the approval on record is of another commit~unmerged~shows no approval of 1111111~.env.approval = ".commit_id = \"$OTHER\""
start~the approval on record is a comment~unmerged~shows no approval of 1111111~.env.approval = ".state = \"COMMENTED\""
start~the approval on record is someone else's~unmerged~shows no approval of 1111111~.env.approval = ".user.login = \"someone-else\""
start~the approval on record is dismissed~unmerged~shows no approval of 1111111~.env.approval = ".state = \"DISMISSED\""
start~the forge accepts the approval and its answer is lost~landed~~.env.approval = "lost"
skip~the forge accepts the approval and its answer is lost~landed~~.env.approval = "lost"
start~the second identity's approval of this commit already stands~landed~~.reviews = [{id: 5, user: {login: "second-identity"}, state: "APPROVED", commit_id: "$HEAD"}]
skip~the second identity's approval of this commit already stands~landed~~.reviews = [{id: 5, user: {login: "second-identity"}, state: "APPROVED", commit_id: "$HEAD"}]
start~the second identity approved this commit and then asked for changes~landed~~.reviews = [{id: 5, user: {login: "second-identity"}, state: "APPROVED", commit_id: "$HEAD"}, {id: 6, user: {login: "second-identity"}, state: "CHANGES_REQUESTED", commit_id: "$HEAD"}]
start~the second identity's approval was dismissed, and the forge refuses another~refused~the forge did not accept the approval~.reviews = [{id: 5, user: {login: "second-identity"}, state: "DISMISSED", commit_id: "$HEAD"}] | .env.approval = "refused"
start~the reviews cannot be read before the approval~refused~could not read the reviews of #42~.env.reviews = "unreadable"
start~the reviews cannot be read once the approval is posted~unmerged~could not read the reviews of #42~.env.reviews = "unreadable-after"
skip~the reviews cannot be read once the approval is posted~unmerged~could not read the reviews of #42~.env.reviews = "unreadable-after"
start~an old approval of another commit is on record~landed~~.reviews = [{id: 5, user: {login: "second-identity"}, state: "APPROVED", commit_id: "$OTHER"}]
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
start~the word came from a workflow, and main's head has no audit: none is started~refused~nobody said release:start~.audits = [] | .events |= map(if .label.name == "release:start" and .actor.login == "a-person" then .actor = {login: "github-actions[bot]", type: "Bot"} else . end)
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
start~main's head has no audit, and an earlier one names a commit~landed~~.audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.expect = "pre"
skip~main's head has no audit, and an earlier one names a commit~landed~~.audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.expect = "pre"
start~main's head has no audit, with something stacked on the change~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.expect = "pre"
start~main's head has no audit, and this landing may start none~refused~none is started at this look (AUDIT_HEAL=never)~.audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.heal = "never"
skip~main's head has no audit, and this landing may start none~refused~gh workflow run trunk-audit.yml --repo o/r --ref main -f after=$MAIN~.audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.heal = "never"
start~main's head has no audit, none may be started, and something is stacked on the change: it is not moved~refused~none is started at this look (AUDIT_HEAL=never)~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.heal = "never"
skip~main's head has no audit, none may be started, and something is stacked on the change: it is not moved~refused~none is started at this look (AUDIT_HEAL=never)~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.heal = "never"
start~main's head has no audit, and no run of it is on record at all~landed~~.audits = [] | .env.expect = "pre"
start~main's head has no audit, and the earlier ones carry no commit in their names~landed~~.audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08") | .display_title = "docs: a commit message"] | .env.expect = "pre"
start~main went back to a commit audited earlier, and an audit is started~landed~~.audits = [run("trunk-audit"; "$OTHER"; "push"; "success"; "a-person"; "09"), run("trunk-audit"; "$MAIN"; "push"; "success"; "a-person"; "08")] | .compare["$OTHER...main"].status = "behind" | .env.expect = "pre"
skip~main went back to a commit audited earlier, and this landing may start none~refused~main went back, or was rewritten, since that audit~.audits = [run("trunk-audit"; "$OTHER"; "push"; "success"; "a-person"; "09"), run("trunk-audit"; "$MAIN"; "push"; "success"; "a-person"; "08")] | .compare["$OTHER...main"].status = "behind" | .env.heal = "never"
start~the commit the latest audit names is gone from the forge~refused~main went back, or was rewritten, since that audit~.audits = [run("trunk-audit"; "$OTHER"; "push"; "success"; "a-person"; "09"), run("trunk-audit"; "$MAIN"; "push"; "success"; "a-person"; "08")] | del(.compare["$OTHER...main"]) | .env.heal = "never"
start~a later audit of an earlier commit was started by hand: main's head is audited all the same~landed~~.audits = [run("trunk-audit"; "$OTHER"; "workflow_dispatch"; "success"; "a-person"; "10"), run("trunk-audit"; "$MAIN"; "push"; "success"; "a-person"; "09")]
start~a later audit of an earlier commit, and whether main still has it cannot be read~refused~could not read how~.audits = [run("trunk-audit"; "$OTHER"; "workflow_dispatch"; "success"; "a-person"; "10"), run("trunk-audit"; "$MAIN"; "push"; "success"; "a-person"; "09")] | .unreadable = ["$OTHER...main"]
start~an audit of main's head is queued, and none is started~refused~has not finished~.audits = [run("trunk-audit"; "$MAIN"; "push"; "running"; "a-person"; "09") | .status = "queued", run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")]
start~the audit started for main's head is queued, then running, then done~landed~~.audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.dispatched = "slow" | .env.expect = "pre"
start~main moved while the landing waited, and its new head is audited~landed~~.env.then = "$NEWER" | .then_audits = [run("trunk-audit"; "$NEWER"; "push"; "success"; "a-person"; "10"), run("trunk-audit"; "$MAIN"; "push"; "success"; "a-person"; "09")]
skip~main moved while the landing waited, and its new head is audited~landed~~.env.then = "$NEWER" | .then_audits = [run("trunk-audit"; "$NEWER"; "push"; "success"; "a-person"; "10"), run("trunk-audit"; "$MAIN"; "push"; "success"; "a-person"; "09")]
start~main moved while the landing waited, and its new head has no audit~refused~no successful run of trunk-audit for 6666666 on main~.env.then = "$NEWER"
skip~main moved while the landing waited, and its new head has no audit~refused~no successful run of trunk-audit for 6666666 on main~.env.then = "$NEWER"
start~main moved while the landing waited, its new head has no audit, and something is stacked on the change: it is not moved~refused~no successful run of trunk-audit for 6666666 on main~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.then = "$NEWER"
skip~main moved while the landing waited, its new head has no audit, and something is stacked on the change: it is not moved~refused~no successful run of trunk-audit for 6666666 on main~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.then = "$NEWER"
start~main moved while the landing waited, and its new head's audit is still running~refused~has not finished~.env.then = "$NEWER" | .then_audits = [run("trunk-audit"; "$NEWER"; "push"; "running"; "a-person"; "10"), run("trunk-audit"; "$MAIN"; "push"; "success"; "a-person"; "09")]
skip~main's head cannot be read again after the gates~refused~not landed: could not read main's head from the forge, after the gates~.env.then = "unreadable"
start~main's head cannot be read again after the gates~refused~not landed: could not read main's head from the forge, after the gates~.env.then = "unreadable"
start~main's head has no audit, and one cannot be started~refused~could not start trunk-audit on main for 4444444~.audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.dispatch = "refused" | .env.expect = "pre-refused"
start~the audit started for main's head fails~refused~the run of trunk-audit for 4444444 failed~.audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.dispatched = "failure" | .env.expect = "pre-refused"
start~the audit started for main's head never appears~refused~never appeared~.audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.dispatched = "never" | .env.expect = "pre-refused"
skip~the audit started for main's head never finishes~refused~has not finished~.audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.dispatched = "running" | .env.expect = "pre-refused"
start~the audit of main's head is still running~refused~has not finished~.audits = [run("trunk-audit"; "$MAIN"; "push"; "running"; "a-person"; "09")] | .env.expect = "unwaited"
start~the only audit of main's head failed, and one is started again~landed~~.audits = [run("trunk-audit"; "$MAIN"; "push"; "failure"; "a-person"; "09"), run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.expect = "pre"
start~the only audit of main's head failed, and the one started again fails~refused~the run of trunk-audit for 4444444 failed~.audits = [run("trunk-audit"; "$MAIN"; "push"; "failure"; "a-person"; "09"), run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.dispatched = "failure" | .env.expect = "pre-refused"
start~the last three audits were all started by a landing, and main's head has none~refused~does not start itself~.audits = [run("trunk-audit"; "$EARLIER"; "workflow_dispatch"; "success"; "$BOT"; "08"), run("trunk-audit"; "$OTHER"; "workflow_dispatch"; "success"; "$BOT"; "07"), run("trunk-audit"; "$HEAD"; "workflow_dispatch"; "failure"; "$BOT"; "06")] | .env.expect = "unwaited"
start~the last three were started by a landing, and the audit of main's head is one of them~landed~~.audits = [run("trunk-audit"; "$MAIN"; "workflow_dispatch"; "success"; "$BOT"; "08"), run("trunk-audit"; "$OTHER"; "workflow_dispatch"; "success"; "$BOT"; "07"), run("trunk-audit"; "$HEAD"; "workflow_dispatch"; "success"; "$BOT"; "06")]
start~two of the last three were started by a landing and one by a person~landed~~.audits = [run("trunk-audit"; "$EARLIER"; "workflow_dispatch"; "success"; "$BOT"; "08"), run("trunk-audit"; "$OTHER"; "workflow_dispatch"; "success"; "a-person"; "07"), run("trunk-audit"; "$HEAD"; "workflow_dispatch"; "success"; "$BOT"; "06")] | .env.expect = "pre"
start~two were started by a landing, and a third is still running~landed~~.audits = [run("trunk-audit"; "$EARLIER"; "workflow_dispatch"; "success"; "$BOT"; "08"), run("trunk-audit"; "$OTHER"; "workflow_dispatch"; "success"; "$BOT"; "07"), run("trunk-audit"; "$HEAD"; "workflow_dispatch"; "running"; "$BOT"; "09")] | .env.expect = "pre"
start~the audits of main cannot be read~refused~could not read the runs of trunk-audit on main~.env.audits = "unreadable" | .env.expect = "unwaited"
start~main's head cannot be read~refused~not landed: could not read main's head from the forge~.env.main = "unreadable" | .env.expect = "unwaited"
start~main's head cannot be read once, and can be the next time~landed~~.env.main = "once"
start~the audits of main cannot be read, and the change is told that was not learned~refused~told: and whether it operated could not be learned from the forge~.env.audits = "unreadable" | .env.expect = "unwaited"
start~main's head has no audit and none may be started, and the change is told the control did not operate~refused~told: is a control on this path, and it did not operate~.audits = [run("trunk-audit"; "$EARLIER"; "push"; "success"; "a-person"; "08")] | .env.heal = "never"
start~the audit of main's head ran on another branch~refused~no successful run of trunk-audit for 4444444 on main~.audits[0].head_branch = "feat/thing" | .env.heal = "never" | .env.expect = "unwaited"
start~a run of another workflow carries the audit's name~refused~no successful run of trunk-audit for 4444444 on main~.audits[0].path = ".github/workflows/gate.yml" | .env.heal = "never" | .env.expect = "unwaited"
start~a run started by a push carries the name and is of another commit~refused~no successful run of trunk-audit for 4444444 on main~.audits[0].head_sha = "$OTHER" | .env.heal = "never" | .env.expect = "unwaited"
start~a run started by a pull request carries the name~refused~no successful run of trunk-audit for 4444444 on main~.audits[0].event = "pull_request" | .env.heal = "never" | .env.expect = "unwaited"
start~the audit of main's head was started by hand~landed~~.audits[0].event = "workflow_dispatch" | .audits[0].head_sha = "$OTHER"
start~the push starts neither workflow for the merge~landed~~.env.push = "" | .env.expect = "post"
skip~the push starts neither workflow for the merge~landed~~.env.push = "" | .env.expect = "post"
start~the push starts the audit and not main-moved~landed~~.env.push = "trunk-audit" | .env.expect = "post-moved"
start~the push starts neither, and this landing may start none~landed~~.env.push = "" | .env.heal = "never" | .env.expect = "post-missing"
start~by the time the landing looks, a later push has been audited and the merge commit is inside it~landed~~.env.push = "main-moved" | .merged_audits = [run("trunk-audit"; "$NEWER"; "push"; "success"; "a-person"; "14"), run("trunk-audit"; "$MAIN"; "push"; "success"; "a-person"; "09")] | .compare["$MERGED...$NEWER"].status = "ahead" | .env.expect = "post-covered"
start~the change is merged and the forge does not say so yet: no run is started for the commit it names~landed~~.env.merged = "lags" | .env.expect = "post-lag"
start~main's head is answered with no commit~refused~could not read main's head from the forge (it answered 'null')~.main.sha = null | .env.expect = "unwaited"
start~main's head is answered with no commit after the gates~refused~could not read main's head from the forge, after the gates (it answered 'null')~.env.then = "null"
skip~the push starts neither, and neither can be started~landed~~.env.push = "" | .env.dispatch = "refused" | .env.expect = "post-missing"
start~the push starts neither, and the ones started fail~landed~~.env.push = "" | .env.dispatched = "failure" | .env.expect = "post-missing"
start~the merge commit cannot be read~landed~~.env.merge = "unreadable" | .env.expect = "post-missing"
start~a pull request is stacked on it~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}]
skip~a pull request is stacked on it~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}]
start~two are stacked on it, and one on another branch~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}, {number: 44, baseRefName: "feat/thing"}, {number: 45, baseRefName: "feat/other", expect: "untouched"}]
skip~one is stacked on another branch, none on this~landed~~.stacked = [{number: 45, baseRefName: "feat/other", expect: "untouched"}]
start~stacked on it, and no token for the second identity~refused~no credential for the second identity~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.token = ""
skip~stacked on it, and the token is someone else's~refused~credential is someone-else's~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .tokens["second-token"].login = "someone-else"
start~stacked on it, and the forge refuses the approval~refused~the forge did not accept the approval~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.approval = "refused"
skip~stacked on it, and the approval is not on the forge's record~unmerged~shows no approval of 1111111~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.approval = "unrecorded"
start~one stacked on it is closed~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}, {number: 46, baseRefName: "feat/thing", state: "CLOSED", expect: "untouched"}]
start~one from another repository is stacked on it~landed~~.stacked = [{number: 48, baseRefName: "feat/thing", isCrossRepository: true, headRefName: "main"}]
start~three stacked on it, and a list holds two~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}, {number: 44, baseRefName: "feat/thing"}, {number: 46, baseRefName: "feat/thing"}] | .env.limit = "2"
start~three stacked on it, a list holds two, one list allowed~refused~are still stacked on feat/thing~.stacked = [{number: 43, baseRefName: "feat/thing"}, {number: 44, baseRefName: "feat/thing"}, {number: 46, baseRefName: "feat/thing"}] | .env.limit = "2" | .env.rounds = "1"
start~its branch is protected~landed~~.stacked = [{number: 43, baseRefName: "feat/thing", expect: "untouched"}] | .repo.protected += ["feat/thing"]
skip~a rule against deletion applies to its branch, which is not called protected~landed~~.stacked = [{number: 43, baseRefName: "feat/thing", expect: "untouched"}] | .repo.deletion = ["feat/thing"]
start~its branch is the default branch~landed~~.stacked = [{number: 43, baseRefName: "feat/thing", expect: "untouched"}] | .repo.default = "feat/thing"
start~its branch is protected and its name needs encoding in a URL~landed~~.pr.headRefName = "feat/a#b" | .run.head_branch = "feat/a#b" | .stacked = [{number: 43, baseRefName: "feat/a#b", expect: "untouched"}] | .repo.protected += ["feat/a#b"]
start~other branches are protected and ruled, not this one~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .repo.protected += ["feat/other"] | .repo.deletion = ["release"]
start~something is stacked, and the default branch cannot be read~refused~could not read which branch of o/r is the default~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.repo = "default"
start~something is stacked, and whether its branch is protected cannot be read~refused~could not read whether feat/thing is protected~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.repo = "branch"
skip~something is stacked, and the rules on its branch cannot be read~refused~could not read the rules that apply to feat/thing~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .env.repo = "rules"
start~nothing is stacked, and nothing about the branch could be read~landed~~.env.repo = "all"
skip~nothing is stacked, and nothing about the branch could be read~landed~~.env.repo = "all"
start~only a closed one is on its branch, and nothing about the branch could be read~landed~~.stacked = [{number: 46, baseRefName: "feat/thing", state: "CLOSED", expect: "untouched"}] | .env.repo = "all"
start~two that are left fill the list, and one of ours is behind them~refused~could not see past the 2 pull requests already dealt with on feat/thing~.stacked = [{number: 47, baseRefName: "feat/thing", headRefName: "main", expect: "left-unasked"}, {number: 48, baseRefName: "feat/thing", isCrossRepository: true, refuse: "GraphQL: an outsider's pull request (updatePullRequest)", expect: "left-refused"}, {number: 49, baseRefName: "feat/thing"}] | .env.limit = "2"
start~two that are left and one of ours, in one list~landed~~.stacked = [{number: 47, baseRefName: "feat/thing", headRefName: "main", expect: "left-unasked"}, {number: 48, baseRefName: "feat/thing", isCrossRepository: true, refuse: "GraphQL: an outsider's pull request (updatePullRequest)", expect: "left-refused"}, {number: 49, baseRefName: "feat/thing"}] | .env.limit = "3"
start~stacked on it is a pull request from main~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}, {number: 47, baseRefName: "feat/thing", headRefName: "main", expect: "left-unasked"}]
skip~stacked on it is a pull request from main~landed~~.stacked = [{number: 47, baseRefName: "feat/thing", headRefName: "main", expect: "left-unasked"}]
start~one from another repository cannot be moved~landed~~.stacked = [{number: 43, baseRefName: "feat/thing"}, {number: 48, baseRefName: "feat/thing", isCrossRepository: true, refuse: "GraphQL: an outsider's pull request (updatePullRequest)", expect: "left-refused"}]
skip~one from another repository cannot be moved~landed~~.stacked = [{number: 48, baseRefName: "feat/thing", isCrossRepository: true, refuse: "GraphQL: an outsider's pull request (updatePullRequest)", expect: "left-refused"}]
start~one of ours cannot be moved, after another was~refused~could not move #44 to main: GraphQL: Something went wrong (updatePullRequest); point it at main by hand, or close it~.stacked = [{number: 43, baseRefName: "feat/thing"}, {number: 44, baseRefName: "feat/thing", refuse: "GraphQL: Something went wrong (updatePullRequest)", expect: "left-refused"}]
skip~one of ours cannot be moved~refused~could not move #43 to main: GraphQL: Something went wrong (updatePullRequest); point it at main by hand, or close it~.stacked = [{number: 43, baseRefName: "feat/thing", refuse: "GraphQL: Something went wrong (updatePullRequest)", expect: "left-refused"}]
start~what is stacked on it cannot be listed~refused~could not list the pull requests stacked on feat/thing~.env.retarget = "unlisted"
skip~what is stacked on it cannot be listed~refused~could not list the pull requests stacked on feat/thing~.env.retarget = "unlisted"
start~a draft, with something stacked on it~refused~is a draft~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .pr.isDraft = true
start~the run is over, with something stacked on it~refused~a finished run lands nothing~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .run.status = "completed"
skip~the run is over, with something stacked on it~refused~a finished run lands nothing~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .run.status = "completed"
start~the word came from a workflow, with something stacked on it~refused~nobody said release:start~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .events |= map(if .label.name == "release:start" and .actor.login == "a-person" then .actor = {login: "github-actions[bot]", type: "Bot"} else . end)
skip~the word came from a workflow, with something stacked on it~refused~nobody said release:skip~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .events |= map(if .label.name == "release:skip" then .actor = {login: "github-actions[bot]", type: "Bot"} else . end)
start~production failed, with something stacked on it~refused~the production job is 'failure'~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .jobs.jobs |= map(if .name == "production" then .conclusion = "failure" else . end)
start~the change alters a workflow, with something stacked on it~refused~alters the process~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .files += [{filename: ".github/workflows/release.yml"}] | .pr.changedFiles = 3
start~a gate is red, with something stacked on it~refused~3 of 4~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .checks.check_runs |= map(if .name == "e2e" then .conclusion = "failure" else . end)
skip~a gate is red, with something stacked on it~refused~gates not green~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .checks.check_runs |= map(if .name == "e2e" then .conclusion = "failure" else . end)
skip~a gate never reports, with something stacked on it~refused~3 of 4~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .checks.check_runs |= map(select(.name != "lint"))
skip~the labeller found an app, with something stacked on it~refused~unaffected with app:plp~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .pr.labels += [{name: "app:plp"}]
skip~touches the mock, with something stacked on it~refused~touches the deployable estate~.stacked = [{number: 43, baseRefName: "feat/thing"}] | .files += [{filename: "external/mock/server.js"}] | .pr.changedFiles = 3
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
  jq -n --arg main "$MAIN" --argjson line "[\"$HEAD\", \"$OTHER\", \"$EARLIER\", \"$MAIN\", \"$NEWER\", \"$MERGED\"]" \
    --slurpfile pr "$BASE/pr.json" --slurpfile events "$BASE/events.json" \
    --slurpfile run "$BASE/run.json" --slurpfile jobs "$BASE/$jobs" \
    --slurpfile files "$BASE/$files" --slurpfile checks "$BASE/check-runs.json" \
    --slurpfile collaborators "$BASE/collaborators.json" \
    "def run(\$w; \$c; \$event; \$how; \$who; \$at):
       {id: (\$at | tonumber), display_title: \"\\(\$w) \\(\$c)\", event: \$event, head_sha: \$c, head_branch: \"main\",
        path: \".github/workflows/\\(\$w).yml\",
        status: (if \$how == \"running\" then \"in_progress\" else \"completed\" end),
        conclusion: (if \$how == \"running\" then null else \$how end),
        triggering_actor: {login: \$who}, created_at: \"2026-12-01T\\(\$at):00:00Z\",
        html_url: \"\\(\$w)-\\(\$c[0:4])-\\(\$at)\"};
     {pr: \$pr[0], events: \$events[0], run: \$run[0], jobs: \$jobs[0], files: \$files[0],
      checks: \$checks[0], collaborators: \$collaborators[0], stacked: [],
      repo: {default: \"main\", protected: [\"main\"], deletion: []},
      tokens: {\"second-token\": {login: \"second-identity\", type: \"User\"},
               \"workflow-token\": {login: \"github-actions[bot]\", type: \"Bot\"}},
      reviews: [], comments: [],
      main: {sha: \$main},
      audits: [run(\"trunk-audit\"; \$main; \"push\"; \"success\"; \"a-person\"; \"09\")],
      then_audits: [],
      merged_audits: [],
      compare: ([\$line[] | {key: \"\\(.)...main\", value: {status: \"ahead\"}}]
                + [range(0; \$line | length) as \$i | range(0; \$line | length) as \$j | select(\$i != \$j)
                   | {key: \"\\(\$line[\$i])...\\(\$line[\$j])\", value: {status: (if \$i < \$j then \"ahead\" else \"behind\" end)}}]
                | from_entries),
      unreadable: [],
      moved: [],
      env: {ref: \"refs/heads/main\", token: \"second-token\", retarget: \"\", repo: \"\",
            limit: \"\", rounds: \"\", approval: \"\", reviews: \"\", author: \"\",
            push: \"trunk-audit main-moved\", dispatched: \"\", dispatch: \"\", heal: \"once\",
            audits: \"\", main: \"\", then: \"\", merge: \"\", merged: \"\", expect: \"\"}} | ($3)" >"$1/all.json"
  for pair in pr:pr events:events run:run jobs:jobs files:files checks:check-runs collaborators:collaborators stacked:stacked repo:repo tokens:tokens reviews:reviews comments:comments main:main audits:audit-runs moved:moved-runs compare:compare; do
    jq ".${pair%%:*}" "$1/all.json" >"$1/${pair#*:}.json"
  done
  [ "$(jq -r .env.approval "$1/all.json")" = "" ] || jq -r .env.approval "$1/all.json" >"$1/approval"
  [ "$(jq -r .env.reviews "$1/all.json")" != unreadable-after ] || : >"$1/reviews-unreadable-after"
  [ "$(jq -r .env.reviews "$1/all.json")" != unreadable ] || : >"$1/reviews-unreadable"
  : >"$1/comments-live"
  [ "$(jq -r .env.author "$1/all.json")" != unreadable ] || : >"$1/author-unreadable"
  jq -r .env.push "$1/all.json" >"$1/push-starts"
  [ "$(jq -r .env.dispatched "$1/all.json")" = "" ] || jq -r .env.dispatched "$1/all.json" >"$1/dispatched"
  [ "$(jq -r .env.dispatch "$1/all.json")" != refused ] || : >"$1/dispatch-refused"
  [ "$(jq -r .env.audits "$1/all.json")" != unreadable ] || : >"$1/runs-unreadable-trunk-audit"
  [ "$(jq -r .env.main "$1/all.json")" != unreadable ] || : >"$1/main-unreadable"
  [ "$(jq -r .env.main "$1/all.json")" != once ] || : >"$1/main-unreadable-once"
  case "$(jq -r .env.then "$1/all.json")" in
    '') ;;
    unreadable) : >"$1/main-then-unreadable" ;;
    *) jq '{sha: .env.then}' "$1/all.json" >"$1/main-then.json" ;;
  esac
  [ "$(jq '.then_audits | length' "$1/all.json")" = 0 ] || jq .then_audits "$1/all.json" >"$1/audit-runs-then.json"
  [ "$(jq '.merged_audits | length' "$1/all.json")" = 0 ] || jq .merged_audits "$1/all.json" >"$1/audit-runs-merged.json"
  [ "$(jq -r .env.merged "$1/all.json")" != lags ] || : >"$1/merged-lags"
  jq -r '.unreadable[]' "$1/all.json" >"$1/compare-unreadable"
  [ "$(jq -r .env.merge "$1/all.json")" != unreadable ] || : >"$1/merge-unreadable"
  [ "$(jq -r .env.retarget "$1/all.json")" != unlisted ] || : >"$1/stacked-unreadable"
  for read in default branch rules; do
    case "$(jq -r .env.repo "$1/all.json")" in "$read" | all) : >"$1/repo-unreadable-$read" ;; esac
  done
  : >"$1/writes"
  : >"$1/reads"
}

# A change of base that was made, in the stub's record: "pr edit N ... --base
# B [as:token]". One that was refused ends in "refused" instead.
MADE='^pr edit [0-9]* .*--base [^ ]* \[as:[a-z-]*\]$'
ASKED='^pr edit [0-9]* .*--base '
# The end of a line of a comment's body, in the stub's record: the body's
# last line also carries the token the comment was made with.
TAIL='\( \[as:[a-z-]*\]\)\{0,1\}$'

# moves <dir> <token>: ok, or the first thing wrong with what a landing did
# about the pull requests stacked on the change. Each entry on the change's
# branch is held to what it expects (see the top of this file); <token> is
# the one that must have made the moves.
moves() {
  w="$1/writes"
  branch=$(jq -r .pr.headRefName "$1/all.json")
  to=$(jq -r .pr.baseRefName "$1/all.json")
  merge_at=$(grep -n '^pr merge 42 ' "$w" | head -1 | cut -d: -f1)
  want=0
  jq -r '.stacked[] | "\(.number) \(.expect // "moved") \(.baseRefName)"' "$1/all.json" >"$1/expected"
  while read -r k expect base; do
    [ "$base" = "$branch" ] || expect=untouched
    case "$expect" in
      moved)
        want=$((want + 1))
        at=$(grep -n "^pr edit $k --repo o/r --base $to \[as:$2\]\$" "$w" | head -1 | cut -d: -f1)
        if [ -z "$at" ]; then
          echo "#$k is stacked on the change and was not pointed at $to by $2"
          return
        fi
        if [ "$at" -ge "${merge_at:-0}" ]; then
          echo "#$k was pointed at $to, but not before the merge"
          return
        fi
        grep -q "^- #$k moved to $to$TAIL" "$w" || {
          echo "the change was not told that #$k was moved"
          return
        }
        ;;
      left-unasked | left-refused)
        if grep -q "^pr edit $k .*--base .*\]\$" "$w"; then
          echo "#$k was to be left, and its base was changed"
          return
        fi
        if [ "$expect" = left-unasked ] && grep -q "^pr edit $k .*--base " "$w"; then
          echo "#$k cannot be moved in principle, and a move was asked for"
          return
        fi
        if [ "$expect" = left-refused ] && ! grep -q "^pr edit $k .*--base $to \[as:$2\] refused\$" "$w"; then
          echo "#$k: no move was asked for by $2 and refused"
          return
        fi
        grep -q "^- #$k left: " "$w" || {
          echo "the change was not told that #$k was left"
          return
        }
        ;;
      untouched)
        if grep -q "^pr edit $k .*--base " "$w" || grep -q "^- #$k " "$w"; then
          echo "#$k is not stacked on a branch this merge deletes, and it was touched"
          return
        fi
        ;;
      *)
        echo "the case expects '$expect' of #$k, which is not a thing to expect"
        return
        ;;
    esac
  done <"$1/expected"
  made=$(grep -c "$MADE" "$w" || true)
  if [ "$made" != "$want" ]; then
    echo "$made pull requests had their base changed, and $want were to be moved"
    return
  fi
  # Nothing open is stacked on the branch: the list said so, and that one
  # read is all. No question about the branch can then stop a landing.
  open=$(jq --arg b "$branch" '[.stacked[] | select(.baseRefName == $b and (.state // "OPEN") == "OPEN")] | length' "$1/all.json")
  if [ "$open" = 0 ] && grep -Eq '^(default|branch|rules) ' "$1/reads"; then
    echo "nothing is stacked on the change, and the branch was asked about: $(grep -Ec '^(default|branch|rules) ' "$1/reads") reads"
    return
  fi
  # Under change/land.sh the move is land.sh's, made once, with the
  # workflow's token. The second identity lists nothing, asks for no change
  # of base, and the change is told once at most.
  if [ "$2" = workflow-token ] && [ "$(jq -r .env.token "$1/all.json")" != "" ]; then
    if grep -q '\[as:second-token\]' "$1/reads"; then
      echo "the second identity read what is stacked: $(grep -c '\[as:second-token\]' "$1/reads") reads"
      return
    fi
    if grep "$ASKED" "$w" | grep -q '\[as:second-token\]'; then
      echo "the second identity asked for a change of base"
      return
    fi
    told=$(grep -c '^pr comment 42 .*What is stacked on this change' "$w" || true)
    if [ "$told" -gt 1 ]; then
      echo "the change was told $told times what is stacked on it"
      return
    fi
  fi
  echo ok
}

# recorded <dir>: for a landing that stopped at the move. Whatever was moved
# before it stopped is on the change's record, so a second attempt, which
# finds those already at main and says nothing of them, does not lose them.
recorded() {
  w="$1/writes"
  for k in $(grep "$MADE" "$w" | cut -d' ' -f3); do
    grep -q "^- #$k moved to [^ ]*$TAIL" "$w" || {
      echo "#$k was moved before the landing stopped, and the change was not told"
      return
    }
  done
  echo ok
}

# unmoved <dir>: for a refusal that has nothing to do with what is stacked.
# No change of base was asked for, made or refused.
unmoved() {
  if grep -q "$ASKED" "$1/writes"; then
    echo "the landing was refused, and a pull request stacked on the change had its base changed first"
  else
    echo ok
  fi
}

# moved_then_stopped <dir> <token>: for a landing stopped at the approval,
# which comes after the move. Everything stacked on the change that was to be
# moved HAS been moved, by that token, and the change's record says so.
moved_then_stopped() {
  w="$1/writes"
  branch=$(jq -r .pr.headRefName "$1/all.json")
  to=$(jq -r .pr.baseRefName "$1/all.json")
  for k in $(jq -r --arg b "$branch" '.stacked[] | select(.baseRefName == $b and (.expect // "moved") == "moved") | .number' "$1/all.json"); do
    grep -q "^pr edit $k --repo o/r --base $to \[as:$2\]\$" "$w" || {
      echo "the landing stopped at the approval, and #$k had not been pointed at $to by $2 first"
      return
    }
  done
  recorded "$1"
}

# stopped_right <dir> <reason> [token]: which of these a refusal is held to.
stopped_right() {
  case "$2" in
    # The audit of main's head is asked for before anything is moved.
    *"trunk-audit"* | *"main's head"*) unmoved "$1" ;;
    "could not "* | *"still stacked"*) recorded "$1" ;;
    *"did not accept the approval"* | *"shows no approval"*) moved_then_stopped "$1" "${3:-workflow-token}" ;;
    *) unmoved "$1" ;;
  esac
}

# outcome <dir> <exit code>: landed, refused, unmerged, or what was seen.
# An approval is the second identity's only if it names the commit: one made
# with `gh pr review` is of whatever the head is by then.
POSTED='^api repos/o/r/pulls/42/reviews -X POST '
outcome() {
  w="$1/writes"
  merged=none
  approved=none
  if [ -f "$w" ]; then
    if grep -q '^pr merge 42 ' "$w"; then
      merged=another
      grep -q "^pr merge 42 .*--match-head-commit $HEAD .*\[as:second-token\]$" "$w" && merged=second
      [ "$(grep -c '^pr merge 42 ' "$w")" = 1 ] || merged="more than once"
    fi
    if grep -q "$POSTED" "$w"; then
      # One the forge refused was asked for and is not an approval. One made
      # with any other token, or not of this commit, is not the second
      # identity's approval of it.
      made=$(grep "$POSTED" "$w" | grep -v ' refused$' || true)
      if [ -z "$made" ]; then
        approved=none
      elif [ "$(printf '%s\n' "$made" | grep -c .)" != 1 ]; then
        approved="more than once"
      elif printf '%s\n' "$made" | grep -q "$POSTED-f commit_id=$HEAD -f event=APPROVE .*\[as:second-token\]$"; then
        approved=second
      else
        approved=another
      fi
    elif [ -f "$1/all.json" ] && [ "$(jq -r --arg c "$HEAD" '
        [.reviews[]? | select(.user.login == "second-identity")
          | select(.state == "APPROVED" or .state == "CHANGES_REQUESTED" or .state == "DISMISSED")]
        | last // {} | .state == "APPROVED" and .commit_id == $c' "$1/all.json")" = true ]; then
      # Nothing was posted because the approval already stood.
      approved=second
    fi
    grep -q '^pr review 42 ' "$w" && approved=unpinned
    if [ "$merged:$approved" = second:second ] && grep -q "$POSTED" "$w"; then
      at=$(grep -n "$POSTED" "$w" | head -1 | cut -d: -f1)
      [ "$at" -lt "$(grep -n '^pr merge 42 ' "$w" | head -1 | cut -d: -f1)" ] || merged="second, before the approval"
    fi
  fi
  case "$2:$merged:$approved" in
    0:second:second) echo landed ;;
    0:*) echo "exit 0, merged by $merged, approved by $approved" ;;
    *:none:none) echo refused ;;
    *:none:second) echo unmerged ;;
    *) echo "exit $2, merged by $merged, approved by $approved" ;;
  esac
}

# said <dir> <exit code> <output>: ok, or what a landing or a refusal failed
# to put on record about the approval. One that lands names the approver, the
# review and the commit in the PIR and in the log. One stopped by the
# approval exits 5 (1 if its record could not be read) and tells the change.
said() {
  w="$1/writes"
  case "$3" in
    *"approval control not operating:"*)
      [ "$2" = 5 ] || {
        echo "the approval did not operate, and the exit code is $2, not 5"
        return
      }
      grep -q '^- approval control not operating: ' "$w" || {
        echo "the approval did not operate, and the change was not told why"
        return
      }
      ;;
    *"not landed: trunk-audit not on record:"*)
      [ "$2" = 5 ] || {
        echo "main's head has no audit on record, and the exit code is $2, not 5"
        return
      }
      grep -q '^- trunk-audit not on record: ' "$w" || {
        echo "main's head has no audit on record, and the change was not told why"
        return
      }
      ;;
    *"not landed: could not read main's head"*)
      [ "$2" = 1 ] || {
        echo "main's head could not be read, and the exit code is $2, not 1"
        return
      }
      grep -q "^- could not read main's head" "$w" || {
        echo "main's head could not be read, and the change was not told"
        return
      }
      ;;
    *"not landed: could not read the runs of trunk-audit"* | *"not landed: could not read how "*)
      [ "$2" = 1 ] || {
        echo "the audits could not be read, and the exit code is $2, not 1"
        return
      }
      grep -q -e '^- could not read the runs of trunk-audit' -e '^- could not read how ' "$w" || {
        echo "the audits could not be read, and the change was not told"
        return
      }
      ;;
    *"could not read the reviews of #42"*)
      [ "$2" = 1 ] || {
        echo "the approval's record could not be read, and the exit code is $2, not 1"
        return
      }
      grep -q '^- could not read the reviews of #42' "$w" || {
        echo "the approval's record could not be read, and the change was not told"
        return
      }
      ;;
    *)
      [ "$2" != 0 ] || {
        printf '%s' "$3" | grep -q '^control approval: operated: second-identity, review [0-9]* on 1111111' || {
          echo "landed, and the log does not say the approval operated"
          return
        }
        grep -q '^| approval | second-identity, under its standing delegation: review [0-9]* on `1111111`' "$w" || {
          echo "landed, and the PIR does not name the approver, the review and the commit"
          return
        }
      }
      ;;
  esac
  echo ok
}

# audits_right <dir> <exit code> <output>: ok, or the first thing wrong with
# what the landing started, measured against env.expect. STARTED is a run of
# trunk-audit or main-moved asked for through the stub, with the token.
STARTED='^workflow run [a-z-]*\.yml '
audits_right() {
  w="$1/writes"
  expect=$(jq -r .env.expect "$1/all.json")
  merge_at=$(grep -n '^pr merge 42 ' "$w" | head -1 | cut -d: -f1)
  post_at=$(grep -n "$POSTED" "$w" | head -1 | cut -d: -f1)
  pre="workflow run trunk-audit.yml --repo o/r --ref main -f after=$MAIN [as:workflow-token]"
  after_audit="workflow run trunk-audit.yml --repo o/r --ref main -f after=$MERGED [as:workflow-token]"
  after_moved="workflow run main-moved.yml --repo o/r --ref main -f after=$MERGED [as:workflow-token]"
  count=$(grep -c "$STARTED" "$w" || true)
  case "$expect" in
    "")
      [ "$count" = 0 ] || {
        echo "the landing started $count run(s) of the workflows that answer a push, and none was due"
        return
      }
      if [ "$2" = 0 ] && [ -n "$merge_at" ]; then
        printf '%s' "$3" | grep -q "^control audit: operated: main's head 4444444 has one on record" || {
          echo "landed, and the log does not say main's head had an audit on record"
          return
        }
        for k in trunk-audit main-moved; do
          printf '%s' "$3" | grep -q "^control $k: operated: 3333333: push, pushed-$k" || {
            echo "landed, and the log does not say $k ran for the merge commit"
            return
          }
        done
        ! grep -q '^pr comment 42 .*After the merge' "$w" || {
          echo "both were started by the push, and the change was told as if they were not"
          return
        }
      fi
      ;;
    pre | pre-refused)
      at=$(grep -nxF -- "$pre" "$w" | head -1 | cut -d: -f1)
      [ -n "$at" ] || {
        echo "main's head had no audit, and none was started for it from the commit the latest audit names"
        return
      }
      [ "$(grep -c '^workflow run trunk-audit\.yml .*-f after='"$MAIN" "$w")" = 1 ] || {
        echo "the audit of main's head was started more than once"
        return
      }
      [ "$at" -lt "${post_at:-999999}" ] && [ "$at" -lt "${merge_at:-999999}" ] || {
        echo "the audit of main's head was started after the approval or the merge"
        return
      }
      if [ "$expect" = pre-refused ] && [ -f "$1/gates-were-read" ]; then
        echo "main's head had no audit, and the gates were waited for before the landing said so"
        return
      fi
      if [ "$expect" = pre ]; then
        grep -q "^pr comment 42 .*had no audit on record. This landing started one and it succeeded" "$w" || {
          echo "the audit of main's head was started here, and the change was not told"
          return
        }
        printf '%s' "$3" | grep -q "^control audit: operated: main's head 4444444 had no audit on record; one was started by this landing" || {
          echo "the audit of main's head was started here, and the log does not say so"
          return
        }
      fi
      ;;
    unwaited)
      [ "$count" = 0 ] || {
        echo "the landing started $count run(s) of the workflows that answer a push, and none was due"
        return
      }
      [ ! -f "$1/gates-were-read" ] || {
        echo "main's head had no audit, and the gates were waited for before the landing said so"
        return
      }
      ;;
    post | post-moved)
      [ -n "$merge_at" ] || {
        echo "nothing was merged"
        return
      }
      wanted="$after_moved"
      [ "$expect" = post-moved ] || wanted="$after_audit
$after_moved"
      [ "$count" = "$(printf '%s\n' "$wanted" | grep -c .)" ] || {
        echo "$count run(s) were started, and that is not what was due"
        return
      }
      printf '%s\n' "$wanted" >"$1/wanted"
      while read -r line; do
        at=$(grep -nxF -- "$line" "$w" | head -1 | cut -d: -f1)
        [ -n "$at" ] && [ "$at" -gt "$merge_at" ] || {
          echo "not started after the merge: $line"
          return
        }
      done <"$1/wanted"
      grep -q '^pr comment 42 .*## After the merge' "$w" && grep -q 'on record, but the push did not start it (started-here)' "$w" || {
        echo "a workflow was started by the landing after the merge, and the change was not told"
        return
      }
      ;;
    post-covered)
      [ "$count" = 0 ] || {
        echo "the landing started $count run(s) of the workflows that answer a push, and none was due"
        return
      }
      printf '%s' "$3" | grep -q '^control trunk-audit: operated: 3333333: covered, ' || {
        echo "the merge commit is inside a later audit, and the log does not say so"
        return
      }
      ! grep -q '^pr comment 42 .*After the merge' "$w" || {
        echo "the merge commit is inside a later audit, and the change was told something was amiss"
        return
      }
      ;;
    post-lag)
      [ "$2" = 0 ] && [ -n "$merge_at" ] || {
        echo "the change is merged by then, and the landing did not exit 0 (exit $2)"
        return
      }
      [ "$count" = 0 ] || {
        echo "the forge did not yet say the change was merged, and $count run(s) were started for a commit that is not the merge commit"
        return
      }
      [ "$(grep -c 'NOT ON RECORD: could not read the merge commit of #42' "$w")" = 2 ] || {
        echo "the merge commit could not be learned, and the change was not told so of both workflows"
        return
      }
      ;;
    post-missing)
      [ "$2" = 0 ] && [ -n "$merge_at" ] || {
        echo "the change is merged by then, and the landing did not exit 0 (exit $2)"
        return
      }
      [ "$(grep -c -e '^| `trunk-audit` | NOT ON RECORD: ' -e '^| `main-moved` | NOT ON RECORD: ' "$w")" = 2 ] || {
        echo "neither workflow is on record for the merge commit, and the change was not told so of both"
        return
      }
      printf '%s' "$3" | grep -q '^::error::after the merge: ' || {
        echo "neither workflow is on record for the merge commit, and the log has no error"
        return
      }
      ;;
    *)
      echo "the case expects '$expect' of the audits, which is not a thing to expect"
      return
      ;;
  esac
  echo ok
}

# report <kind> <name> <wanted> <got> <why, or ok> <output>
report() {
  expect="$3"
  why="$5"
  if [ "$SELFTEST" = 1 ]; then
    case "$3" in refused) expect=landed ;; *) expect=refused ;; esac # passes, landed, unmerged -> refused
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
    LAND_WAIT_TRIES=2 LAND_WAIT_SLEEP=0 AUDIT_HEAL="$(jq -r .env.heal "$fx/all.json")" \
    RETARGET_LIMIT="$(jq -r '.env.limit | if . == "" then "100" else . end' "$fx/all.json")" \
    RETARGET_ROUNDS="$(jq -r '.env.rounds | if . == "" then "10" else . end' "$fx/all.json")" \
    ./change/land.sh "$verb" 42 "$HEAD" 777 1 2>&1) || rc=$?
  got=$(outcome "$fx" "$rc")
  why=ok
  case "$got" in
    refused | unmerged)
      # A reason that begins "told: " is looked for in what was written to
      # the change, not in what the script printed.
      case "$reason" in
        '') ;;
        "told: "*) grep -qF -- "${reason#told: }" "$fx/writes" || why="$got, but the change was not told '${reason#told: }'" ;;
        *) printf '%s' "$out" | grep -qF -- "$reason" || why="$got, but not for '$reason'" ;;
      esac
      ;;
  esac
  if [ "$why" = ok ]; then
    case "$got" in
      landed) why=$(moves "$fx" workflow-token) ;;
      refused) why=$(stopped_right "$fx" "$reason") ;;
      unmerged) why=$(moved_then_stopped "$fx" workflow-token) ;;
    esac
  fi
  [ "$why" != ok ] || why=$(said "$fx" "$rc" "$out")
  [ "$why" != ok ] || why=$(audits_right "$fx" "$rc" "$out")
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
  [ "$why" != ok ] || why=$(unmoved "$fx")
  report "$1" "$2" refused "$got" "$why" "$out"
}
ONE='.stacked = [{number: 43, baseRefName: "feat/thing"}]'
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
late start "the run was cancelled before the approval, with something stacked on it" "the land job is 'cancelled'" jobs \
  '.jobs |= map(if .name == "land" then .conclusion = "cancelled" else . end)' "$ONE"
late skip "the run was cancelled while the gates ran, with something stacked on it" "the skip job is 'cancelled'" jobs \
  '.jobs |= map(if .name == "skip" then .conclusion = "cancelled" else . end)' "$ONE"

# AND THEN IT CHANGED, AFTER THE MOVE. Everything that is read before the
# move is read once more between the move and the approval. Here one of
# those reads changes exactly then: the reads before the move find what the
# base says, the one after does not. What was stacked has been moved by
# then, rightly, and the change's record says so; nothing is approved or
# merged.
after_move() { # after_move <verb> <name> <reason> <jobs|events|pr> <reads before the move> <jq for the read after> [jq change to the base]
  n=$((n + 1))
  fx="$WORK/$n"
  mkdir "$fx"
  build "$fx" "$1" "$ONE | (${7:-.})"
  mkdir "$fx/$4.d"
  k=0
  while [ "$k" -lt "$5" ]; do
    k=$((k + 1))
    cp "$fx/$4.json" "$fx/$4.d/$k.json"
  done
  jq "$6" "$fx/$4.json" >"$fx/$4.d/$((k + 1)).json"
  rc=0
  out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_ACTIONS=true GITHUB_RUN_ID=999 \
    GITHUB_REF=refs/heads/main GH_TOKEN=workflow-token APPROVER_TOKEN=second-token \
    GUARD4_WRITES="$fx/writes" LAND_WAIT_TRIES=2 LAND_WAIT_SLEEP=0 \
    ./change/land.sh "$1" 42 "$HEAD" 777 1 2>&1) || rc=$?
  got=$(outcome "$fx" "$rc")
  why=ok
  printf '%s' "$out" | grep -qF -- "$3" || why="refused, but not for '$3'"
  if [ "$why" = ok ]; then
    grep -q '^pr edit 43 --repo o/r --base main \[as:workflow-token\]$' "$fx/writes" ||
      why="every question was answered when the move was due, and #43 was not moved"
  fi
  [ "$why" != ok ] || why=$(recorded "$fx")
  report "$1" "$2" refused "$got" "$why" "$out"
}
after_move start "the run was cancelled between the move and the approval" "the land job is 'cancelled'" jobs 2 \
  '.jobs |= map(if .name == "land" then .conclusion = "cancelled" else . end)'
after_move skip "the run was cancelled between the move and the merge" "the skip job is 'cancelled'" jobs 2 \
  '.jobs |= map(if .name == "skip" then .conclusion = "cancelled" else . end)'
after_move skip "the change was pushed to between the move and the merge" "the head moved" pr 3 \
  ".headRefOid = \"$OTHER\""
after_move skip "a workflow added the label again between the move and the merge" "added to #42 again" events 2 \
  '. + [{event: "labeled", label: {name: "release:skip"}, actor: {login: "github-actions[bot]", type: "Bot"}, created_at: "2026-12-01T10:10:00Z"}]'
after_move skip "the word was taken off between the move and the merge" "no release:skip on #42" pr 3 \
  '.labels |= map(select(.name != "release:skip"))'
after_move skip "labeler:skip was taken off between the move and the merge" "touches the deployable estate" pr 3 \
  '.labels |= map(select(.name != "labeler:skip"))' \
  '.files += [{filename: "shared/oneui.js"}] | .pr.changedFiles = 3 | .pr.labels += [{name: "labeler:skip"}] | .events += [{event: "labeled", label: {name: "labeler:skip"}, actor: {login: "a-person", type: "User"}, created_at: "2026-12-01T09:59:00Z"}]'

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
  [ "$why" != ok ] || why=$(unmoved "$fx")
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
direct() { # direct <name> <landed|refused|asked> <reason, or what it must say> <jq change> <args to unaffected.sh...>
  n=$((n + 1))
  fx="$WORK/$n"
  mkdir "$fx"
  build "$fx" skip "$4"
  name="$1"
  wanted="$2"
  reason="$3"
  shift 4
  rc=0
  out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_ACTIONS=true GH_TOKEN=second-token \
    APPROVER_TOKEN="${DIRECT_TOKEN-second-token}" GUARD4_WRITES="$fx/writes" ./change/unaffected.sh "$@" 2>&1) || rc=$?
  got=$(outcome "$fx" "$rc")
  why=ok
  case "$wanted" in
    landed)
      why=$(moves "$fx" second-token)
      [ "$why" != ok ] || why=$(said "$fx" "$rc" "$out")
      ;;
    refused | unmerged)
      printf '%s' "$out" | grep -qF -- "$reason" || why="$wanted, but not for '$reason'"
      [ "$why" != ok ] || why=$(stopped_right "$fx" "$reason" second-token)
      # --check was not asked to act, and says nothing on the change about
      # an approval nobody asked it to make.
      case " $* " in
        *" --check "*) ! grep -q 'approval control not operating' "$fx/writes" || why="--check told the change about the approval" ;;
        *) [ "$why" != ok ] || why=$(said "$fx" "$rc" "$out") ;;
      esac
      ;;
    asked)
      # --check: it says it would merge, exits 0, and has written nothing
      # but, at most, words.
      wanted=landed
      if [ "$rc" = 0 ] && ! grep -Eq '^(pr (merge|review|edit)|api .* -X POST) ' "$fx/writes"; then got=landed; fi
      printf '%s' "$out" | grep -qF -- "$reason" || why="did not say '$reason'"
      ;;
  esac
  report skip "$name" "$wanted" "$got" "$why" "$out"
}
direct "unaffected.sh alone: no gates on the forge" refused "not re-run in Actions" '.checks.check_runs = []' 42
direct "unaffected.sh alone: not at the head expected" refused "the head moved" . 42 "$OTHER"
direct "unaffected.sh alone: a label that only contains the name" refused "no release:skip" \
  '.pr.labels |= map(if .name == "release:skip" then .name = "x release:skip y" else . end)' 42
# What is stacked on the change, when unaffected.sh is the one that lands it:
# moved by whoever runs it, after its own questions and before its approval.
direct "unaffected.sh alone: something is stacked on it" landed "" "$ONE" 42
direct "unaffected.sh alone: one of ours cannot be moved" refused "could not move #43 to main: GraphQL: Something went wrong" \
  '.stacked = [{number: 43, baseRefName: "feat/thing", refuse: "GraphQL: Something went wrong (updatePullRequest)"}]' 42
direct "unaffected.sh alone: the labeller found an app, with something stacked" refused "unaffected with app:plp" \
  "$ONE | .pr.labels += [{name: \"app:plp\"}]" 42
direct "unaffected.sh alone: a gate is red, with something stacked" refused "gates not green" \
  "$ONE | .checks.check_runs |= map(if .name == \"e2e\" then .conclusion = \"failure\" else . end)" 42
direct "unaffected.sh alone: a draft, with something stacked" refused "is a draft" "$ONE | .pr.isDraft = true" 42
# A head in another repository: a branch of that name here is someone else's
# branch, and what is stacked on it is none of this landing's business.
direct "unaffected.sh alone: the head is a fork's, and a branch of its name here has one stacked" landed "" \
  '.pr.isCrossRepository = true | .stacked = [{number: 43, baseRefName: "feat/thing", expect: "untouched"}]' 42
# A pull request FROM main into another branch. Its head is the default
# branch, which no merge deletes; without that question every open pull
# request based on main would be pointed at the other branch.
direct "unaffected.sh alone: main into a release branch, and three are based on main" landed "" \
  '.pr.headRefName = "main" | .pr.baseRefName = "release-1" | .stacked = [{number: 43, baseRefName: "main", expect: "untouched"}, {number: 44, baseRefName: "main", expect: "untouched"}, {number: 46, baseRefName: "main", expect: "untouched"}]' 42
direct "unaffected.sh alone: into a release branch, and one is stacked on it" landed "" \
  '.pr.baseRefName = "release-1" | .stacked = [{number: 43, baseRefName: "feat/thing"}]' 42
# --check: every question, and nothing done.
direct "unaffected.sh --check: would be merged, and nothing is done" asked "would be merged as unaffected" "$ONE" 42 "$HEAD" --check
direct "unaffected.sh --check: a gate is red" refused "gates not green" \
  '.checks.check_runs |= map(if .name == "e2e" then .conclusion = "failure" else . end)' 42 "$HEAD" --check
# The approval, when unaffected.sh is called alone. --check asks whether it
# can be made, and says nothing on the change: nobody asked it to act.
direct "unaffected.sh alone: the forge refuses the approval, with something stacked" refused "the forge did not accept the approval of 1111111" \
  "$ONE | .env.approval = \"refused\"" 42
direct "unaffected.sh alone: the approval is not on the forge's record" unmerged "shows no approval of 1111111 by second-identity" \
  '.env.approval = "unrecorded"' 42
direct "unaffected.sh alone: the second identity wrote the change, with something stacked" refused "second-identity is the author of #42" \
  "$ONE | .stacked[0].expect = \"untouched\" | .pr.author = {login: \"second-identity\"}" 42
DIRECT_TOKEN=''
direct "unaffected.sh alone, in Actions: no token for the second identity, with something stacked" refused "no credential for the second identity" \
  "$ONE | .stacked[0].expect = \"untouched\"" 42
unset DIRECT_TOKEN
direct "unaffected.sh --check: the token is someone else's" refused "credential is someone-else's, not second-identity's" \
  "$ONE | .tokens[\"second-token\"].login = \"someone-else\"" 42 "$HEAD" --check
direct "unaffected.sh: a third word that is not --check" refused "usage: unaffected.sh" . 42 "$HEAD" --merge
direct "unaffected.sh --check with no head named" refused "usage: unaffected.sh" . 42 --check
direct "unaffected.sh --check with an empty head" refused "usage: unaffected.sh" . 42 "" --check
direct "unaffected.sh with a fourth word" refused "usage: unaffected.sh" . 42 "$HEAD" --check now
direct "unaffected.sh with an empty pull request word" refused "usage: unaffected.sh" . "" "$HEAD"
direct "unaffected.sh with a pull request word that is not a number" refused "usage: unaffected.sh" . 42/../43 "$HEAD"
# LAND_MOVED_STACKED=1 is change/land.sh saying the move is made: nothing is
# listed, nothing moved, nothing said about stacking. (Under land.sh itself,
# every case that lands checks the second identity read and moved nothing.)
n=$((n + 1))
fx="$WORK/$n"
mkdir "$fx"
build "$fx" skip "$ONE | .stacked[0].expect = \"untouched\""
rc=0
out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_ACTIONS=true GH_TOKEN=second-token \
  APPROVER_TOKEN=second-token GUARD4_WRITES="$fx/writes" LAND_MOVED_STACKED=1 \
  ./change/unaffected.sh 42 "$HEAD" 2>&1) || rc=$?
got=$(outcome "$fx" "$rc")
why=$(moves "$fx" second-token)
if [ "$why" = ok ] && [ -s "$fx/reads" ]; then why="told the move was made, it still read: $(tr '\n' ';' <"$fx/reads")"; fi
report skip "unaffected.sh told the move is made: lists and moves nothing" landed "$got" "$why" "$out"
# --check off Actions, with no gates on the forge: the call that merges would
# run the head's gates here, in a worktree, and post their statuses. --check
# does nothing, so it does not. (SKIP_CHECK_WT keeps a wrong answer's worktree
# inside this run's own directory.)
n=$((n + 1))
fx="$WORK/$n"
mkdir "$fx"
build "$fx" skip '.checks.check_runs = []'
rc=0
out=$(env -u GITHUB_ACTIONS FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GH_TOKEN=second-token \
  APPROVER_TOKEN=second-token GUARD4_WRITES="$fx/writes" SKIP_CHECK_WT="$fx/wt" \
  ./change/unaffected.sh 42 "$HEAD" --check 2>&1) || rc=$?
got=$(outcome "$fx" "$rc")
why=ok
[ "$rc" = 4 ] || why="exit $rc, not 4"
printf '%s' "$out" | grep -qF -- "--check does not run them here" || why="${why#ok}; did not say it does not run the gates"
[ ! -e "$fx/wt" ] || why="a worktree was made for the gates"
report skip "unaffected.sh --check on a host, no gates on the forge" refused "$got" "$why" "$out"

# On a host there is no workflow to hand the token in: change/approve.sh asks
# the keychain for the second identity's. With none there (the stub knows no
# `gh auth`), the approval cannot operate, and a host is held to that too.
n=$((n + 1))
fx="$WORK/$n"
mkdir "$fx"
build "$fx" skip "$ONE | .stacked[0].expect = \"untouched\""
rc=0
out=$(env -u GITHUB_ACTIONS -u APPROVER_TOKEN FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GH_TOKEN=a-person-token \
  GUARD4_WRITES="$fx/writes" SKIP_CHECK_WT="$fx/wt" ./change/unaffected.sh 42 "$HEAD" 2>&1) || rc=$?
got=$(outcome "$fx" "$rc")
why=ok
printf '%s' "$out" | grep -qF -- "no credential for the second identity" || why="refused, but not for want of a credential"
[ "$why" != ok ] || why=$(unmoved "$fx")
[ "$why" != ok ] || why=$(said "$fx" "$rc" "$out")
report skip "unaffected.sh on a host, nothing in the keychain for the second identity" refused "$got" "$why" "$out"

# ... and with the second identity's token in the keychain, a host lands it:
# the approval is the second identity's, of this commit, and the merge is
# the operator's own, after it.
n=$((n + 1))
fx="$WORK/$n"
mkdir "$fx"
build "$fx" skip .
jq -n '{"second-identity": "second-token"}' >"$fx/keychain.json"
rc=0
out=$(env -u GITHUB_ACTIONS -u APPROVER_TOKEN FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GH_TOKEN=a-person-token \
  GUARD4_WRITES="$fx/writes" SKIP_CHECK_WT="$fx/wt" ./change/unaffected.sh 42 "$HEAD" 2>&1) || rc=$?
got=refused
[ "$rc" != 0 ] || got=landed
why=ok
at=$(grep -n "$POSTED-f commit_id=$HEAD -f event=APPROVE .*\[as:second-token\]$" "$fx/writes" | head -1 | cut -d: -f1)
by=$(grep -n "^pr merge 42 .*--match-head-commit $HEAD .*\[as:a-person-token\]$" "$fx/writes" | head -1 | cut -d: -f1)
if [ -z "$at" ] || [ -z "$by" ] || [ "$at" -ge "$by" ]; then
  why="not approved by the keychain's token and then merged by the operator's"
fi
report skip "unaffected.sh on a host, the keychain has the second identity's token" landed "$got" "$why" "$out"

# change/land.sh takes the token from APPROVER_TOKEN and nowhere else. Run
# off Actions with a keychain that has one, it must not approve with the
# keychain's and then merge with whatever token it was started with.
n=$((n + 1))
fx="$WORK/$n"
mkdir "$fx"
build "$fx" start "$ONE"
jq -n '{"second-identity": "second-token"}' >"$fx/keychain.json"
rc=0
out=$(env -u GITHUB_ACTIONS -u APPROVER_TOKEN FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_RUN_ID=999 \
  GITHUB_REF=refs/heads/main GH_TOKEN=workflow-token GUARD4_WRITES="$fx/writes" \
  LAND_WAIT_TRIES=2 LAND_WAIT_SLEEP=0 ./change/land.sh start 42 "$HEAD" 777 1 2>&1) || rc=$?
got=$(outcome "$fx" "$rc")
why=ok
printf '%s' "$out" | grep -qF -- "takes it from APPROVER_TOKEN and nowhere else" || why="refused, but not for want of APPROVER_TOKEN"
[ "$why" != ok ] || why=$(unmoved "$fx")
[ "$why" != ok ] || why=$(said "$fx" "$rc" "$out")
report start "land.sh off Actions, a token in the keychain and none handed in" refused "$got" "$why" "$out"

# THE SCHEDULER ASKS AGAIN. On a host change/unaffected.sh is called every
# twenty seconds for as long as release:skip is on the change. Asked twice
# about a change the second identity cannot approve, it tells the change
# once; asked twice when the approval is posted and never shows, it tells
# the change once.
twice() { # twice <name> <jq change> <what the change is told>
  n=$((n + 1))
  fx="$WORK/$n"
  mkdir "$fx"
  build "$fx" skip "$2"
  asked=0
  while [ "$asked" -lt 2 ]; do
    asked=$((asked + 1))
    rc=0
    out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_ACTIONS=true GH_TOKEN=second-token \
      APPROVER_TOKEN=second-token GUARD4_WRITES="$fx/writes" ./change/unaffected.sh 42 2>&1) || rc=$?
  done
  got=refused
  [ "$rc" != 0 ] || got=landed
  why=ok
  told=$(grep -cF -- "$3" "$fx/writes" || true)
  [ "$told" = 1 ] || why="asked twice, and the change was told $told times"
  ! grep -q '^pr merge ' "$fx/writes" || why="${why#ok}; and it was merged"
  report skip "$1" refused "$got" "${why#; }" "$out"
}
twice "asked twice about a change the second identity wrote" '.pr.author = {login: "second-identity"}' \
  "- approval control not operating: second-identity is the author of #42"
twice "asked twice, and the approval posted never shows" '.env.approval = "unrecorded"' \
  "- approval control not operating: an approval was posted"
# An approval that stands is found, not posted again: the first call is
# refused by a red gate after nothing, the approval is made by hand in
# between (here: it is in the fixture), and the second identity posts none.
n=$((n + 1))
fx="$WORK/$n"
mkdir "$fx"
build "$fx" skip ".reviews = [{id: 5, user: {login: \"second-identity\"}, state: \"APPROVED\", commit_id: \"$HEAD\"}]"
rc=0
out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GITHUB_ACTIONS=true GH_TOKEN=second-token \
  APPROVER_TOKEN=second-token GUARD4_WRITES="$fx/writes" ./change/unaffected.sh 42 2>&1) || rc=$?
got=$(outcome "$fx" "$rc")
why=ok
! grep -q "$POSTED" "$fx/writes" || why="the approval already stood, and another was posted"
printf '%s' "$out" | grep -q '^control approval: operated: second-identity, review 5 on 1111111' || why="${why#ok}; the log does not name the approval that stood"
report skip "unaffected.sh alone: the approval already stands" landed "$got" "${why#; }" "$out"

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

# change/trunk-audit.sh: what reached main since the last audit. The forge
# is compare.json ("base...head" -> {status, total_commits, commits}),
# commits.json (commit -> {pulls, files, by}) and the audit's own runs. A
# commit that is not there cannot be read; a pair that is not there is one
# the forge does not know (404); a pair named in `unreadable` is refused as
# a server refuses. A is the commit the
# latest successful audit names, B and C came after it, and main's head is
# C. X is on no branch of main's. N is the anchor: where the first audit in
# this form starts, when none is on record.
A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
C=cccccccccccccccccccccccccccccccccccccccc
X=dddddddddddddddddddddddddddddddddddddddd
N=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
ZERO=0000000000000000000000000000000000000000
taudit() { # taudit <name> <exit wanted> <phrase it must print> <findings written> <jq change> <last audited, or -> <args...>
  n=$((n + 1))
  fx="$WORK/$n"
  mkdir "$fx"
  name="$1"
  want="$2"
  phrase="$3"
  written="$4"
  change="$5"
  last="$6"
  shift 6
  jq -n --arg a "$A" --arg b "$B" --arg c "$C" --arg x "$X" --arg anchor "$N" --arg last "$last" "
    def run(\$c; \$at): {id: (\$at | tonumber), display_title: \"trunk-audit \(\$c)\", event: \"push\", head_sha: \$c, head_branch: \"main\",
      path: \".github/workflows/trunk-audit.yml\", status: \"completed\", conclusion: \"success\",
      triggering_actor: {login: \"a-person\"}, created_at: \"2026-12-01T\(\$at):00:00Z\", html_url: \"audit-\(\$c[0:4])\"};
    {compare: {\"\(\$c)...main\": {status: \"identical\"}, \"\(\$b)...main\": {status: \"ahead\"},
               \"\(\$a)...main\": {status: \"ahead\"}, \"\(\$x)...main\": {status: \"diverged\"},
               \"\(\$c)...\(\$a)\": {status: \"behind\", total_commits: 0, commits: []},
               \"\(\$b)...\(\$c)\": {status: \"ahead\", total_commits: 1, commits: [{sha: \$c}]},
               \"\(\$c)...\(\$x)\": {status: \"diverged\", total_commits: 1, commits: [{sha: \$x}]},
               \"\(\$a)...\(\$c)\": {status: \"ahead\", total_commits: 2, commits: [{sha: \$b}, {sha: \$c}]},
               \"\(\$anchor)...\(\$c)\": {status: \"ahead\", total_commits: 2, commits: [{sha: \$b}, {sha: \$c}]},
               \"\(\$a)...\(\$b)\": {status: \"ahead\", total_commits: 1, commits: [{sha: \$b}]},
               \"\(\$c)...\(\$c)\": {status: \"identical\", total_commits: 0, commits: []},
               \"\(\$c)...\(\$b)\": {status: \"behind\", total_commits: 0, commits: []}},
     commits: {(\$b): {pulls: [{number: 7}], files: [\"apps/plp/src/server.js\"]},
               (\$c): {pulls: [], files: [\"gates/smoke.sh\"]}},
     audits: (if \$last == \"-\" then [] else [run(\$last; \"09\")] end),
     unreadable: [], once: [], gone_once: [], refuse: \"\"} | ($change)" >"$fx/all.json"
  jq .compare "$fx/all.json" >"$fx/compare.json"
  jq .commits "$fx/all.json" >"$fx/commits.json"
  jq .audits "$fx/all.json" >"$fx/audit-runs.json"
  jq -r '.unreadable[]' "$fx/all.json" >"$fx/compare-unreadable"
  jq -r '.once[]' "$fx/all.json" >"$fx/compare-once"
  jq -r '.gone_once[]' "$fx/all.json" >"$fx/compare-gone-once"
  [ "$(jq -r .refuse "$fx/all.json")" != issue ] || : >"$fx/issue-refused"
  [ "$(jq -r .refuse "$fx/all.json")" != runs ] || : >"$fx/runs-unreadable-trunk-audit"
  : >"$fx/writes"
  rc=0
  out=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GH_TOKEN=workflow-token GITHUB_ACTOR=a-person \
    AUDIT_ANCHOR="$N" AUDIT_APPEAR_SLEEP=0 AUDIT_WAIT_SLEEP=0 TRUNK_AUDIT_SLEEP=0 GUARD4_WRITES="$fx/writes" "$@" 2>&1) || rc=$?
  why=ok
  [ "$rc" = "$want" ] || why="exit $rc, not $want"
  printf '%s' "$out" | grep -qF -- "$phrase" || why="${why#ok}; did not say '$phrase'"
  # The findings of one audit are one comment, a line each.
  got=$(grep -c -e '^- FORCE PUSH ' -e '^- DIRECT PUSH ' -e '^- TOO LARGE ' -e '^- AND [0-9]* MORE ' "$fx/writes" || true)
  [ "$got" = "$written" ] || why="${why#ok}; $got finding(s) written to the issue, not $written"
  comments=$(grep -c '^issue comment 1 ' "$fx/writes" || true)
  [ "$comments" -le 1 ] || why="${why#ok}; $comments comments written to the issue for one audit"
  [ "$written" = 0 ] || [ "$comments" = 1 ] || why="${why#ok}; findings were due and $comments comment(s) were written"
  # Told apart as the landings are: 0 is "landed", anything else "refused".
  wanted=refused
  [ "$want" != 0 ] || wanted=landed
  seen=refused
  [ "$rc" != 0 ] || seen=landed
  report audit "$name" "$wanted" "$seen" "${why#; }" "$out"
}
T=./change/trunk-audit.sh
taudit "two commits, one behind a pull request, one to the control plane" 0 "audited 2 commit(s), aaaaaaa..ccccccc: 0 finding(s)" 0 . "$A" $T "$C"
taudit "it starts at the commit the latest successful audit names" 0 "auditing from aaaaaaa (the commit the latest successful audit names) to ccccccc" 0 . "$A" $T "$C"
taudit "of two audits on record it starts at the later one" 0 "audited 1 commit(s), bbbbbbb..ccccccc" 0 \
  ".audits += [run(\"$B\"; \"10\")] | .compare[\"$B...$C\"] = {status: \"ahead\", total_commits: 1, commits: [{sha: \"$C\"}]}" "$A" $T "$C"
taudit "no audit in this form is on record: it starts at the anchor" 0 "auditing from eeeeeee (the anchor" 0 . - $T "$C"
taudit "an audit that failed is not where the next one starts" 0 "auditing from eeeeeee (the anchor" 0 '.audits[0].conclusion = "failure"' "$A" $T "$C"
taudit "an audit on another branch is not where the next one starts" 0 "auditing from eeeeeee (the anchor" 0 '.audits[0].head_branch = "feat/thing"' "$A" $T "$C"
taudit "the audit's own runs cannot be read" 1 "could not read which commit the last audit names" 0 '.refuse = "runs"' "$A" $T "$C"
taudit "the latest audit is already of the commit named" 0 "audited 0 commit(s), ccccccc..ccccccc: 0 finding(s)" 0 . "$C" $T "$C"
taudit "a commit to an app with no pull request" 0 "1 finding(s)" 1 ".commits[\"$B\"].pulls = []" "$A" $T "$C"
taudit "the finding names the commit" 0 "$B changed apps/ and reached main without a pull request" 1 ".commits[\"$B\"].pulls = []" "$A" $T "$C"
taudit "two commits to apps with no pull request" 0 "2 finding(s)" 2 ".commits[\"$B\"].pulls = [] | .commits[\"$C\"].files = [\"apps/pdp/x.js\"]" "$A" $T "$C"
taudit "a file moved out of an app with no pull request" 0 "1 finding(s)" 1 \
  ".commits[\"$C\"].files = [{filename: \"docs/x.js\", previous_filename: \"apps/pdp/x.js\"}]" "$A" $T "$C"
taudit "a file moved within the control plane with no pull request" 0 "0 finding(s)" 0 \
  ".commits[\"$C\"].files = [{filename: \"gates/y.sh\", previous_filename: \"gates/x.sh\"}]" "$A" $T "$C"
taudit "history was rewritten since the last audit" 0 "force push to main detected" 1 ".compare[\"$A...$C\"].status = \"diverged\"" "$A" $T "$C"
taudit "the push says it was forced" 0 "force push to main detected" 1 . "$A" $T "$C" true
taudit "the commit named is not on main" 3 "is not on main (diverged)" 0 . "$A" $T "$X"
taudit "an audit asked for a commit behind the last audited one, which is still on main, reads nothing and is no record" 4 \
  "bbbbbbb is behind ccccccc, which the latest audit names and which is still on main: it is already inside an audit. Nothing was read, and this run is not a record" 0 . "$C" $T "$B"
taudit "an audit asked for a commit behind the anchor, with none on record, is no record either" 4 "where audits in this form begin and which is still on main" 0 \
  ".compare[\"$N...$A\"] = {status: \"behind\", total_commits: 0, commits: []} | .compare[\"$N...main\"] = {status: \"ahead\"}" - $T "$A"
taudit "main went back behind what was last audited" 0 "main went back" 1 \
  ".compare[\"$C...main\"].status = \"behind\" | .compare[\"$B...main\"].status = \"identical\"" "$C" $T "$B"
taudit "main went back, and whether the last audited commit is still on main cannot be read" 1 "could not read whether ccccccc is still on main" 0 \
  ".compare[\"$B...main\"].status = \"identical\" | .unreadable = [\"$C...main\"]" "$C" $T "$B"
taudit "the commit the last audit names is gone from the forge: the audit starts at the anchor and reads everything since" 0 \
  "audited 2 commit(s), eeeeeee..ccccccc: 1 finding(s)" 1 "del(.compare[\"$A...$C\"])" "$A" $T "$C"
taudit "gone, and it says where it started instead" 0 "This audit starts instead at \`eeeeeee\`, the latest audited commit main still follows" 1 \
  "del(.compare[\"$A...$C\"])" "$A" $T "$C"
taudit "gone, and an earlier audit names a commit main still follows: it starts there, and what it finds is in the one comment" 0 \
  "audited 1 commit(s), bbbbbbb..ccccccc: 2 finding(s)" 2 \
  ".audits = [run(\"$X\"; \"10\"), run(\"$B\"; \"09\")] | del(.compare[\"$X...$C\"]) | .commits[\"$C\"].files = [\"apps/pdp/x.js\"]" - $T "$C"
taudit "gone, and the earlier audit names a commit main does not follow: it is passed over for the anchor" 0 \
  "audited 2 commit(s), eeeeeee..ccccccc: 1 finding(s)" 1 \
  ".audits = [run(\"$A\"; \"10\"), run(\"$X\"; \"09\")] | del(.compare[\"$A...$C\"]) | .compare[\"$X...$C\"] = {status: \"diverged\", total_commits: 1, commits: [{sha: \"$C\"}]}" - $T "$C"
taudit "gone, and neither an earlier audit nor the anchor is a commit main follows: said, and nothing can be listed" 0 "IS NOT AUDITED" 1 \
  "del(.compare[\"$A...$C\"]) | del(.compare[\"$N...$C\"])" "$A" $T "$C"
taudit "gone, and the range from the anchor cannot be read" 1 "could not read the commits from eeeeeee to ccccccc" 0 \
  "del(.compare[\"$A...$C\"]) | .unreadable = [\"$N...$C\"]" "$A" $T "$C"
taudit "gone, and the commit named is behind one an earlier audit names, which is still on main: no record" 4 \
  "bbbbbbb is behind ccccccc, which an earlier audit names and which is still on main: it is already inside an audit. Nothing was read, and this run is not a record" 0 \
  ".audits = [run(\"$X\"; \"10\"), run(\"$C\"; \"09\"), run(\"$A\"; \"08\")]" - $T "$B"
taudit "gone, and the commit named is behind the anchor, which is still on main: no record" 4 \
  "aaaaaaa is behind eeeeeee, where audits in this form begin and which is still on main" 0 \
  ".audits = [run(\"$X\"; \"10\")] | .compare[\"$N...$A\"] = {status: \"behind\", total_commits: 0, commits: []} | .compare[\"$N...main\"] = {status: \"ahead\"}" - $T "$A"
taudit "a push that says it was forced, of a commit behind the last audited one, which is on main again: said, and no record" 4 \
  "this run is not a record" 1 . "$C" $T "$B" true
n=$((n + 1))
got=landed
grep -q '^- FORCE PUSH to main, .*the push said it was forced. It left main at `bbbbbbb' "$fx/writes" || got=refused
report audit "the comment says the push was forced and where it left main" landed "$got" ok "$(cut -c1-200 "$fx/writes")"
taudit "a range that cannot be read says what the forge said" 1 "(it said: gh stub: HTTP 502)" 0 ".unreadable = [\"$A...$C\"]" "$A" $T "$C"
taudit "the range is refused once and answered the next time it is asked" 0 "audited 2 commit(s), aaaaaaa..ccccccc: 0 finding(s)" 0 ".once = [\"$A...$C\"]" "$A" $T "$C"
taudit "whether the commit is on main is answered with no word for it" 1 "whether ccccccc is on main (it answered 'null')" 0 \
  ".compare[\"$C...main\"].status = null" "$A" $T "$C"
taudit "the range is answered with no word for how the two stand" 1 "how ccccccc stands to aaaaaaa (it answered 'null')" 0 \
  ".compare[\"$A...$C\"] |= del(.status)" "$A" $T "$C"
taudit "whether it is on main cannot be read" 1 "could not read whether ccccccc is on main" 0 ".unreadable = [\"$C...main\"]" "$A" $T "$C"
taudit "the commit named is one the forge does not know" 3 "is not on main (unknown to the forge)" 0 "del(.compare[\"$C...main\"])" "$A" $T "$C"
taudit "the range cannot be read" 1 "could not read the commits from aaaaaaa to ccccccc" 0 ".unreadable = [\"$A...$C\"]" "$A" $T "$C"
taudit "a forced push whose range then cannot be finished writes nothing" 1 "could not read the pull requests behind ccccccc" 0 \
  ".commits[\"$C\"] |= del(.pulls)" "$A" $T "$C" true
taudit "a finding, and then a commit that cannot be read: nothing is written" 1 "could not read the pull requests behind ccccccc" 0 \
  ".commits[\"$B\"].pulls = [] | .commits[\"$C\"] |= del(.pulls)" "$A" $T "$C"
taudit "a commit with no pull request, too large to read whole" 0 "is too large to read whole" 1 \
  ".commits[\"$C\"].files = [range(3000) | \"docs/f\(.)\"]" "$A" $T "$C"
taudit "a commit of 1500 renames outside the apps is read whole" 0 "0 finding(s)" 0 \
  ".commits[\"$C\"].files = [range(1500) | {filename: \"docs/f\(.)\", previous_filename: \"docs/g\(.)\"}]" "$A" $T "$C"
taudit "a commit answered with no list of files" 1 "could not read the files of ccccccc" 0 ".commits[\"$C\"].files = \"none\"" "$A" $T "$C"
taudit "fewer commits are listed than the range holds" 1 "could not read all 3 commits" 0 ".compare[\"$A...$C\"].total_commits = 3" "$A" $T "$C"
taudit "a rewritten range that is not all listed writes no finding" 1 "could not read all 3 commits" 0 \
  ".compare[\"$A...$C\"].total_commits = 3 | .compare[\"$A...$C\"].status = \"diverged\"" "$A" $T "$C"
taudit "the pull requests behind a commit cannot be read" 1 "could not read the pull requests behind ccccccc" 0 ".commits[\"$C\"] |= del(.pulls)" "$A" $T "$C"
taudit "the pull requests behind a commit are answered with something that is not a list" 1 "could not read the pull requests behind ccccccc" 0 \
  ".commits[\"$C\"].pulls = {message: \"Server Error\"}" "$A" $T "$C"
taudit "the files of a commit cannot be read" 1 "could not read the files of ccccccc" 0 ".commits[\"$C\"] |= del(.files)" "$A" $T "$C"
taudit "a finding cannot be written" 1 "a finding could not be written to issue #1" 0 ".commits[\"$B\"].pulls = [] | .refuse = \"issue\"" "$A" $T "$C"
taudit "the finding says who made the commit" 0 "1 finding(s)" 1 ".commits[\"$B\"].pulls = [] | .commits[\"$B\"].by = \"someone-else\"" "$A" $T "$C"
n=$((n + 1))
got=landed
grep -q '^- DIRECT PUSH .*authored by `someone-else`, touches 1 file' "$fx/writes" || got=refused
report audit "the finding on the issue names who made the commit" landed "$got" ok "$(cut -c1-200 "$fx/writes")"
taudit "two findings, and room in a comment for one: the other is counted in its last line" 0 "2 finding(s)" 2 \
  ".commits[\"$B\"].pulls = [] | .commits[\"$C\"].files = [\"apps/pdp/x.js\"]" "$A" env TRUNK_AUDIT_COMMENT_MAX=450 $T "$C"
n=$((n + 1))
got=landed
grep -q '^- AND 1 MORE finding(s) that do not fit in one comment' "$fx/writes" && [ "$(grep -c '^- DIRECT PUSH ' "$fx/writes")" = 1 ] || got=refused
report audit "the comment says one more finding did not fit" landed "$got" ok "$(cut -c1-200 "$fx/writes")"
taudit "main was deleted" 3 "main was deleted" 0 . "$A" $T "$ZERO"
taudit "a commit named by seven characters" 2 "usage: trunk-audit.sh" 0 . "$A" $T ccccccc
taudit "a commit named with a second line after it" 2 "usage: trunk-audit.sh" 0 . "$A" $T "$C
x"
taudit "no commit named" 2 "usage: trunk-audit.sh" 0 . "$A" $T ""
taudit "two commits named, as it used to be asked" 2 "usage: trunk-audit.sh" 0 . "$A" $T "$A" "$C" false
taudit "the start is named by hand, and it is not a dry run" 2 "only with TRUNK_AUDIT_DRY=1" 0 . "$A" env TRUNK_AUDIT_FROM="$A" $T "$C"
taudit "a dry run from a start named by hand writes nothing" 0 "finding (not written): DIRECT PUSH" 0 ".commits[\"$B\"].pulls = [] | .audits = []" - \
  env TRUNK_AUDIT_DRY=1 TRUNK_AUDIT_FROM="$A" $T "$C"

# change/audited.sh, asked directly. AUDITED MEANS THE LATEST SUCCESSFUL
# AUDIT IS OF THIS COMMIT; and when it is not, the command the refusal
# prints is run as printed, and the answer must then be yes.
taudit "audited: the latest successful audit is of the commit" 0 "push audit-cccc" 0 . "$C" ./change/audited.sh check trunk-audit "$C"
taudit "not audited: the latest is of an earlier commit" 5 "no successful run of trunk-audit for ccccccc on main (none)" 0 . "$A" ./change/audited.sh check trunk-audit "$C"
taudit "audited: a later audit of an earlier commit takes nothing away" 0 "push audit-cccc" 0 \
  ".audits += [run(\"$B\"; \"10\")]" "$C" ./change/audited.sh check trunk-audit "$C"
taudit "audited: the commit is behind the one the latest audit names" 0 "covered audit-cccc" 0 . "$C" ./change/audited.sh check trunk-audit "$B"
taudit "not audited: the latest audit is of a commit main no longer includes" 5 "main went back, or was rewritten, since that audit" 0 \
  ".audits += [run(\"$X\"; \"10\")]" "$C" ./change/audited.sh check trunk-audit "$C"
taudit "not audited: the latest audit is of a commit the forge no longer knows" 5 "main went back, or was rewritten, since that audit" 0 \
  ".audits += [run(\"$N\"; \"10\")]" "$C" ./change/audited.sh check trunk-audit "$C"
taudit "whether main still includes the commit the latest audit names cannot be read" 1 "could not read how" 0 \
  ".audits += [run(\"$B\"; \"10\")] | .unreadable = [\"$B...main\"]" "$C" ./change/audited.sh check trunk-audit "$C"
taudit "not audited: the commit has an audit of its own and does not share a line with the one the latest audit names" 5 \
  "main went back, or was rewritten, since that audit" 0 \
  ".audits = [run(\"$B\"; \"10\"), run(\"$C\"; \"09\")] | .compare[\"$C...$B\"].status = \"diverged\"" - ./change/audited.sh check trunk-audit "$C"
taudit "audited: the commit has a successful audit of its own, and a second run of it is queued" 0 "push audit-cccc" 0 \
  ".audits = [run(\"$C\"; \"11\") + {status: \"queued\", conclusion: null, event: \"workflow_dispatch\", html_url: \"queued\"}, run(\"$B\"; \"10\"), run(\"$C\"; \"09\")]" - \
  ./change/audited.sh check trunk-audit "$C"
taudit "audited by a push and by a run started later: the answer names the push" 0 "push audit-cccc" 0 \
  ".audits = [run(\"$C\"; \"10\") + {event: \"workflow_dispatch\", html_url: \"started-later\"}, run(\"$C\"; \"09\")]" - ./change/audited.sh check trunk-audit "$C"
taudit "a run on the list has no name: that is not an answer, and it is not 'not on record'" 1 "not in the shape expected" 0 \
  ".audits += [run(\"$B\"; \"08\") + {display_title: null}]" "$C" ./change/audited.sh check trunk-audit "$C"
taudit "last: a run on the list has no time" 1 "not in the shape expected" 0 \
  ".audits += [run(\"$B\"; \"08\") | del(.created_at)]" "$C" ./change/audited.sh last trunk-audit
taudit "a run on the list ends in something that is not a word: that is not an answer either" 1 "not in the shape expected" 0 \
  ".audits += [run(\"$B\"; \"08\") | .conclusion = 7]" "$C" ./change/audited.sh check trunk-audit "$C"
taudit "how the latest audited commit stands to main is answered with no word for it" 1 "could not read how" 0 \
  ".audits += [run(\"$B\"; \"10\")] | .compare[\"$B...main\"] |= del(.status)" "$C" ./change/audited.sh check trunk-audit "$C"
taudit "starts: the latest, then the earlier ones each once, then the anchor" 0 "$A record" 0 \
  ".audits = [run(\"$B\"; \"11\"), run(\"$A\"; \"10\"), run(\"$B\"; \"09\")]" - ./change/audited.sh starts trunk-audit
n=$((n + 1))
got=landed
[ "$out" = "$B record
$A record
$N anchor" ] || got=refused
report audit "starts prints three lines in that order" landed "$got" ok "$out"
taudit "main went back to a commit audited earlier, and a new audit of it is running: that one is waited for" 5 \
  "no successful run of trunk-audit for bbbbbbb on main (running)" 0 \
  ".audits = [run(\"$B\"; \"11\") + {status: \"in_progress\", conclusion: null}, run(\"$C\"; \"10\"), run(\"$B\"; \"09\")] | .compare[\"$C...main\"].status = \"behind\"" - \
  ./change/audited.sh check trunk-audit "$B"
taudit "the forge does not know the latest audited commit once, and does the next time it is asked" 0 "push audit-cccc" 0 \
  ".audits += [run(\"$B\"; \"10\")] | .gone_once = [\"$B...main\"]" "$C" ./change/audited.sh check trunk-audit "$C"
taudit "the runs cannot be read, and it says what the forge said" 1 "the forge refused (gh stub: HTTP 502)" 0 '.refuse = "runs"' "$C" \
  ./change/audited.sh check trunk-audit "$C"
taudit "the last three were started by a workflow and do not say who started them: no fourth is started" 5 "it does not start itself" 0 \
  ".audits = [run(\"$A\"; \"09\"), run(\"$A\"; \"08\"), run(\"$A\"; \"07\")] | .audits |= map(.event = \"workflow_dispatch\" | del(.triggering_actor))" - \
  env AUDIT_APPEAR_TRIES=1 ./change/audited.sh ensure trunk-audit "$C"
taudit "an audit started here for a commit that has an older one: the answer is the run started here" 0 "started-here started-trunk-audit-1" 0 \
  ".audits = [run(\"$X\"; \"10\"), run(\"$C\"; \"09\")]" - env AUDIT_APPEAR_TRIES=1 AUDIT_WAIT_TRIES=5 ./change/audited.sh ensure trunk-audit "$C"
taudit "last: of two runs made in the same second, the one the forge numbered later" 0 "$B record" 0 \
  ".audits = [run(\"$B\"; \"09\") + {id: 2}, run(\"$A\"; \"09\") + {id: 1}]" - ./change/audited.sh last trunk-audit
taudit "last: the commit the latest successful audit names" 0 "$B record" 0 ".audits += [run(\"$B\"; \"10\")]" "$A" ./change/audited.sh last trunk-audit
taudit "last: with none on record, the anchor" 0 "$N anchor" 0 . - ./change/audited.sh last trunk-audit
taudit "last: a run started by a push for another commit than it names is no record" 0 "$N anchor" 0 ".audits[0].head_sha = \"$B\"" "$A" ./change/audited.sh last trunk-audit
taudit "AUDIT_HEAL is neither once nor never" 2 "AUDIT_HEAL is once or never" 0 . "$A" env AUDIT_HEAL=Never ./change/audited.sh ensure trunk-audit "$C"
taudit "a commit named with a second line after it, to audited.sh" 2 "usage: audited.sh" 0 . "$A" ./change/audited.sh check trunk-audit "$C
x"
taudit "ensure, and this caller may start none" 5 "gh workflow run trunk-audit.yml --repo o/r --ref main -f after=$C" 0 . "$A" \
  env AUDIT_HEAL=never AUDIT_APPEAR_TRIES=1 ./change/audited.sh ensure trunk-audit "$C"
n=$((n + 1))
why=ok
printed=$(printf '%s\n' "$out" | sed -n 's|.*A person can start one: \(gh workflow run trunk-audit\.yml --repo o/r --ref main -f after=[0-9a-f]*\)$|\1|p' | head -1)
[ "$printed" = "gh workflow run trunk-audit.yml --repo o/r --ref main -f after=$C" ] || why="the refusal did not print the run to start: '$printed'"
rc=0
# shellcheck disable=SC2086  # the command as printed
again=$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GH_TOKEN=a-person-token GUARD4_WRITES="$fx/writes" ${printed:-false} 2>&1) || rc=$?
[ "$rc" = 0 ] || why="${why#ok}; the printed command exited $rc"
rc=0
again="$again
$(FIXTURE="$fx" PATH="$STUB:$PATH" GH_REPO=o/r GH_TOKEN=workflow-token AUDIT_ANCHOR="$N" GUARD4_WRITES="$fx/writes" \
  AUDIT_HEAL=never ./change/audited.sh ensure trunk-audit "$C" 2>&1)" || rc=$?
[ "$rc" = 0 ] || why="${why#ok}; asked again, it answered $rc"
got=landed
[ "$why" = ok ] || got=refused
report audit "the command the refusal printed is run, and main's head is then on record" landed "$got" ok "${why#; }
$again"

# THE WORKFLOWS THEMSELVES. land.sh is only as good as the file that calls
# it, and the token is only out of a branch's reach if land.yml is the one
# workflow that names a secret. Six rules, read off the files; then the same
# rules against copies with one line changed, each of which must be refused
# for its own rule. The fifth is about the two workflows a push starts and
# what change/audited.sh takes for their record. The sixth is about every
# workflow, not only land.yml: no script has an expression written into it.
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
  # THE TWO WORKFLOWS A PUSH STARTS ARE KNOWN BY THEIR FILES. What
  # change/audited.sh takes for a record is a run of <workflow>.yml named
  # "<workflow> <commit>", and what it starts is that file with the one
  # input `after`. A file that names its runs otherwise, or takes another
  # input, or is no longer started by a push to main, would leave every
  # landing refused, or none looked at, with every case above still green.
  for w in trunk-audit main-moved; do
    f="$dir/$w.yml"
    [ -f "$f" ] || {
      echo "push-record: $w.yml is not there, and a record is a run of that file"
      continue
    }
    grep -qxF "run-name: \"$w \${{ inputs.after || github.sha }}\"" "$f" ||
      echo "push-record: $w.yml does not name its run '$w <commit>', which is how a record is known"
    # What starts it is these lines and no others: a push to main, any
    # path, and a start for a commit named in the one input.
    heads=$(awk '/^on:/ {on = 1; next} /^[^ #]/ {on = 0} on' "$f" | grep -v '^ *#' | sed 's/^        description: .*/        description: X/')
    [ "$heads" = '  push:
    branches: [main]
  workflow_dispatch:
    inputs:
      after:
        description: X
        required: true' ] ||
      echo "push-record: $w.yml is not started by a push to main and for a commit named in the one input after, and by nothing else"
    # A step that may fail without failing the run, or a job that may be
    # skipped, makes a success of a run that did not do the work.
    ! grep -Eq '^ *(- +)?(continue-on-error|if) *:' "$f" ||
      echo "push-record: $w.yml has a step or job that may be skipped or may fail without failing the run"
    # A run that hangs must end, and end as a failure.
    grep -Eq '^    timeout-minutes: [0-9]+$' "$f" ||
      echo "push-record: $w.yml's job has no time after which it ends"
  done
  # And the audit is run as the cases above run it: main's script, the
  # commit the push or the caller named, whether the push was forced, and
  # no setting of the script's given in the file (a dry run, another anchor).
  for line in '      AFTER: ${{ inputs.after || github.event.after }}' \
    "      FORCED: \${{ github.event.forced || 'false' }}" \
    '        with: {ref: main, persist-credentials: false}' \
    '        run: ./change/trunk-audit.sh "$AFTER" "$FORCED"'; do
    grep -qxF -- "$line" "$dir/trunk-audit.yml" 2>/dev/null ||
      echo "push-record: trunk-audit.yml does not have the line '$(printf '%s' "$line" | sed 's/^ *//')'"
  done
  ! grep -Eq '(TRUNK_AUDIT_|AUDIT_|ESTATE_)[A-Z_]* *:' "$dir/trunk-audit.yml" 2>/dev/null ||
    echo "push-record: trunk-audit.yml gives the audit script a setting of its own"
  # No workflow writes an expression into a script. A value written into a
  # run: body is part of the script before the shell reads it, so a branch
  # name, a title or a variable's value can be read as commands. It belongs
  # in env, and the script reads the variable. A run: body is the rest of the
  # key's line and every following line indented deeper than the key, which
  # covers a one-line script, a quoted one and a block. The key may be quoted
  # or have a space before its colon. Two forms cannot be read a line at a
  # time and are refused whatever they hold: a step written as a flow mapping
  # with a run key, and a script given by an alias. Not seen by this rule: a
  # double-quoted script that spells the dollar or the braces as an escape,
  # and a run key written as a complex key (? run).
  for f in "$dir"/*.yml "$dir"/*.yaml; do
    [ -f "$f" ] || continue
    awk -v name="$(basename "$f")" -v q="'" '
      function found(n, what) { print "expression-in-script: " name " line " n " " what }
      BEGIN {
        expr = "writes ${{ }} into a script; pass the value through env"
        keyre = "^ *(- +)?[\"" q "]?run[\"" q "]? *:"
        flowre = "[{,] *[\"" q "]?run[\"" q "]? *:"
      }
      { sub(/\r$/, "") }
      inbody {
        if ($0 ~ /^[ \t]*$/) next
        match($0, /^ */)
        if (RLENGTH > key) {
          if (index($0, "${{")) found(FNR, expr)
          next
        }
        inbody = 0
      }
      match($0, keyre) {
        rest = substr($0, RLENGTH + 1)
        match($0, /^ *(- +)?/)
        key = RLENGTH
        inbody = 1
        if (index(rest, "${{")) found(FNR, expr)
        if (rest ~ /^ *[*]/) found(FNR, "takes its script from an alias, which this rule cannot read; write the script in the step")
        next
      }
      $0 ~ flowre { found(FNR, "writes a step with a script as a flow mapping, which this rule cannot read; write the step as a block") }' "$f"
  done
}

rule_case() { # rule_case <name> <rule expected, or none> <file> <sed expression> [yaml]
  n=$((n + 1))
  wf="$WORK/wf-$n"
  mkdir "$wf"
  cp .github/workflows/*.yml "$wf/"
  [ -z "$3" ] || sed "$4" ".github/workflows/$3" >"$wf/$3"
  # A change that changed nothing would pass for the wrong reason.
  same=0
  if [ -n "$3" ] && cmp -s ".github/workflows/$3" "$wf/$3"; then same=1; fi
  # A fifth word, yaml, gives the changed copy the other extension GitHub reads.
  [ "${5:-}" != yaml ] || mv "$wf/$3" "$wf/${3%.yml}.yaml"
  found=$(workflow_rules "$wf")
  [ "$same" = 0 ] || found="the change to $3 changed nothing: its sed expression matched no line"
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
cr=$(printf '\r')
# shellcheck disable=SC2016  # as above: the sed expressions carry ${{ }} as text
{
  rule_case "the workflows as they are" none "" ""
  rule_case "the audit names its runs otherwise" push-record trunk-audit.yml \
    's|^run-name: "trunk-audit |run-name: "audit of |'
  rule_case "main-moved names its runs by the push alone" push-record main-moved.yml \
    's|^run-name: "main-moved \${{ inputs.after \|\| github.sha }}"$|run-name: "main-moved ${{ github.sha }}"|'
  rule_case "the audit takes its commit in an input of another name" push-record trunk-audit.yml \
    's|^      after:$|      commit:|'
  rule_case "the audit gains a second input" push-record trunk-audit.yml \
    's|^      after:$|      before:\
        required: false\
      after:|'
  rule_case "the audit is no longer started by a push" push-record trunk-audit.yml \
    's|^  push:$|  schedule:|'
  rule_case "main-moved listens on every branch" push-record main-moved.yml \
    's|^    branches: \[main\]$|    branches: ["**"]|'
  rule_case "the audit runs the script of the commit named, not main's" push-record trunk-audit.yml \
    's|with: {ref: main, persist-credentials: false}|with: {ref: "${{ inputs.after }}", persist-credentials: false}|'
  rule_case "the audit is run without being told whether the push was forced" push-record trunk-audit.yml \
    's|run: ./change/trunk-audit.sh "\$AFTER" "\$FORCED"|run: ./change/trunk-audit.sh "$AFTER"|'
  rule_case "the audit is of the commit before the one pushed" push-record trunk-audit.yml \
    's|github.event.after }}$|github.event.before }}|'
  rule_case "the audit is always told the push was not forced" push-record trunk-audit.yml \
    's|^      FORCED: .*$|      FORCED: false|'
  rule_case "the audit step may fail without failing the run" push-record trunk-audit.yml \
    's|^      - name: audit what reached main (change/trunk-audit.sh)$|      - name: audit what reached main (change/trunk-audit.sh)\
        continue-on-error: true|'
  rule_case "the audit job runs only when a condition holds" push-record trunk-audit.yml \
    's|^    runs-on: ubuntu-latest$|    runs-on: ubuntu-latest\
    if: github.actor != '"'"'someone'"'"'|'
  rule_case "the audit is made a dry run in the file" push-record trunk-audit.yml \
    's|^      GH_REPO: \(.*\)$|      GH_REPO: \1\
      TRUNK_AUDIT_DRY: 1|'
  rule_case "the audit is given another anchor in the file" push-record trunk-audit.yml \
    's|^      GH_REPO: \(.*\)$|      GH_REPO: \1\
      AUDIT_ANCHOR: ${{ github.sha }}|'
  rule_case "the audit is started only by pushes that touch the apps" push-record trunk-audit.yml \
    's|^    branches: \[main\]$|    branches: [main]\
    paths: ["apps/**"]|'
  rule_case "the audit is also started on a schedule" push-record trunk-audit.yml \
    's|^  workflow_dispatch:$|  schedule:\
    - cron: "0 0 * * *"\
  workflow_dispatch:|'
  rule_case "main-moved has no time after which it ends" push-record main-moved.yml \
    's|^    timeout-minutes: 15$|    # no limit|'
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
  rule_case "land.yml writes the run's id into the script" expression-in-script land.yml \
    's|"\$VERB" "\$PR"|"$VERB" "${{ github.run_id }}"|'
  rule_case "a block script names the pushed commit" expression-in-script main-moved.yml \
    's|(\$AFTER)|(${{ github.sha }})|'
  rule_case "a one-line script names the job status" expression-in-script deploy-production.yml \
    's|"\$PR" "\$JOB_STATUS"|"$PR" "${{ job.status }}"|'
  rule_case "a quoted one-line script names it" expression-in-script deploy-staging.yml \
    's|"\$JOB_STATUS" [|][|] echo|"${{ job.status }}" \|\| echo|'
  rule_case "a script path is built from a variable" expression-in-script deploy-staging.yml \
    's|targets/"\$DEPLOY_TARGET"/|targets/${{ vars.DEPLOY_TARGET }}/|'
  rule_case "a script reads a variable as text" expression-in-script merge-on-healthy.yml \
    's|URL="\$PRODUCTION_URL"|URL="${{ vars.PRODUCTION_URL }}"|'
  rule_case "a script says whether the push was forced, as text" expression-in-script trunk-audit.yml \
    's|"\$AFTER" "\$FORCED"|"$AFTER" "${{ github.event.forced }}"|'
  rule_case "a script reads a commit a caller named as text" expression-in-script trunk-audit.yml \
    's|"\$AFTER" "\$FORCED"|"${{ inputs.after }}" "$FORCED"|'
  rule_case "the labeller's script names the pull request" expression-in-script labeller.yml \
    's|N=\$PR_NUMBER|N=${{ github.event.number }}|'
  rule_case "promote's script names the head" expression-in-script promote.yml \
    's|sha="\$HEAD_SHA"|sha="${{ github.event.pull_request.head.sha }}"|'
  rule_case "release.yml's script names the base branch" expression-in-script release.yml \
    's|\[ "\$BASE" = main \] && exit 0|[ "${{ github.base_ref }}" = main ] \&\& exit 0|'
  rule_case "the gate's script names the event" expression-in-script gate.yml \
    's|^      - run: ./gates/docs-lint.py$|      - run: ./gates/docs-lint.py "${{ github.event_name }}"|'
  rule_case "a file named .yaml has an expression in its script" expression-in-script main-moved.yml \
    's|(\$AFTER)|(${{ github.sha }})|' yaml
  rule_case "the run key has a space before its colon" expression-in-script gate.yml \
    's|^      - run: ./gates/docs-lint.py$|      - run : ./gates/docs-lint.py "${{ github.event_name }}"|'
  rule_case "the run key is quoted" expression-in-script gate.yml \
    's|^      - run: ./gates/docs-lint.py$|      - "run": ./gates/docs-lint.py "${{ github.event_name }}"|'
  rule_case "a step with a script is a flow mapping" expression-in-script gate.yml \
    's|^      - run: ./gates/docs-lint.py$|      - {name: lint, run: "./gates/docs-lint.py ${{ github.event_name }}"}|'
  rule_case "a script comes from an alias" expression-in-script gate.yml \
    's|^      - run: ./gates/docs-lint.py$|      - run: *lint|'
  rule_case "a block script in a file with carriage returns has a blank line before the expression" expression-in-script main-moved.yml \
    's|$|'"$cr"'|; s|\(.*\)(\$AFTER)\(.*\)|'"$cr"'\
\1(${{ github.sha }})\2|'
  rule_case "a step is given one more environment variable" none main-moved.yml \
    's|^      GH_REPO: \(.*\)$|      GH_REPO: \1\
      PUSHED: ${{ github.sha }}|'
  rule_case "the step after a script has an expression for a condition" none deploy-production.yml \
    's|^      - if: failure()$|      - if: ${{ failure() }}|'
}

# EVERY WAY MAIN CAN CHANGE IS WRITTEN DOWN (change/merge-paths.tsv). The
# approval is required on the paths that go through change/approve.sh, and
# a requirement is only as wide as the paths it is on: a merge added
# somewhere else is the way round it. So the tree is searched for every
# merge of a pull request, every push, every write to a branch's ref and
# every workflow that holds contents: write, on lines that are not comments,
# in every file that is not prose or data; and what is found must be exactly
# what the table lists. A row marked yes must ask change/approve.sh for the
# approval before its merge, or run only something that does. A row marked
# no must say why. (The words searched for are put together from two halves
# so that this file does not find itself.)
merge_paths() { # merge_paths <root>; prints one line per finding
  root="$1"
  table="$root/change/merge-paths.tsv"
  [ -f "$table" ] || {
    echo "merge-path-table: change/merge-paths.tsv is not there"
    return
  }
  half='mer'
  merge="gh pr ${half}ge|pulls/[^ \"]*/${half}ge|${half}gePullRequest|[Aa]uto[Mm]erge"
  push='git pu''sh'
  ref='update-re''f[^|]*refs/heads|git/re''fs/heads'
  write='contents: *wri''te|write-a''ll'
  (cd "$root" && find . \( -name .git -o -name node_modules -o -name worktrees -o -name research \) -prune -o \
    -type f ! -name '*.md' ! -name '*.org' ! -name '*.json' ! -name '*.tsv' ! -name '*.txt' \
    ! -name '*.svg' ! -name '*.html' ! -name '*.tla' ! -name '*.cfg' -print | sed 's|^\./||' | sort) >"$WORK/paths-files"
  : >"$WORK/paths-found"
  while read -r f; do
    for kind in merge push ref write; do
      case "$kind" in
        merge) pattern="$merge" ;;
        push) pattern="$push" ;;
        ref) pattern="$ref" ;;
        *) pattern="$write" ;;
      esac
      if grep -Ev '^[[:space:]]*#' "$root/$f" 2>/dev/null | grep -Eq -- "$pattern"; then
        printf '%s\t%s\n' "$f" "$kind" >>"$WORK/paths-found"
      fi
    done
  done <"$WORK/paths-files"
  grep -v '^#' "$table" | cut -f1,2 | sort >"$WORK/paths-listed"
  sort -o "$WORK/paths-found" "$WORK/paths-found"
  comm -23 "$WORK/paths-found" "$WORK/paths-listed" | while IFS="$(printf '\t')" read -r f kind; do
    echo "merge-path-unlisted: $f has a $kind that can change main and is not in change/merge-paths.tsv"
  done
  comm -13 "$WORK/paths-found" "$WORK/paths-listed" | while IFS="$(printf '\t')" read -r f kind; do
    echo "merge-path-stale: change/merge-paths.tsv lists a $kind in $f, and there is none"
  done
  grep -v '^#' "$table" | while IFS="$(printf '\t')" read -r f kind behind reached gated; do
    case "$behind" in
      yes)
        [ "$kind" = merge ] || continue
        [ -f "$root/$f" ] || continue
        asked=$(grep -Ev '^[[:space:]]*#' "$root/$f" | grep -n 'change/approve\.sh approve ' | head -1 | cut -d: -f1)
        merged=$(grep -Ev '^[[:space:]]*#' "$root/$f" | grep -En -- "$merge" | head -1 | cut -d: -f1)
        if [ -z "$asked" ] || [ "$asked" -ge "${merged:-0}" ]; then
          echo "merge-path-not-behind-approval: $f is listed as behind the approval and does not ask change/approve.sh for it before it merges"
        fi
        ;;
      no)
        [ -n "$reached" ] && [ -n "$gated" ] ||
          echo "merge-path-unexplained: $f is listed as not behind the approval, and the table does not say who reaches it and what gates it"
        ;;
      *) echo "merge-path-table: the row for $f says '$behind' where yes or no belongs" ;;
    esac
  done
}
paths_case() { # paths_case <name> <finding expected, or none> <sh that changes the copy; runs in it>
  n=$((n + 1))
  root="$WORK/paths-$n"
  mkdir -p "$root/.github" "$root/gates"
  cp -R change "$root/change"
  cp -R .github/workflows "$root/.github/workflows"
  cp gates/land-test.sh "$root/gates/land-test.sh"
  (cd "$root" && eval "$3")
  found=$(merge_paths "$root")
  if [ "$2" = none ]; then
    got=passes
    [ -z "$found" ] || got=refused
    report paths "$1" passes "$got" ok "$found"
  else
    got=passes
    why=ok
    if [ -n "$found" ]; then
      got=refused
      printf '%s\n' "$found" | grep -q "^$2:" || why="refused, but not by $2"
    fi
    report paths "$1" refused "$got" "$why" "$found"
  fi
}
# The whole tree first, and not a copy of part of it.
n=$((n + 1))
found=$(merge_paths "$PWD")
got=passes
[ -z "$found" ] || got=refused
report paths "every way main can change is in the table" passes "$got" ok "$found"
paths_case "the scripts and workflows, copied" none :
# shellcheck disable=SC2016  # the dollars are for the script being written
paths_case "a new script merges a pull request" merge-path-unlisted \
  'printf "%s\n" "#!/bin/sh" "gh pr mer""ge \"\$1\" --squash" >change/quick.sh'
paths_case "a script that merged nothing now does" merge-path-unlisted \
  'printf "%s\n" "gh pr mer""ge 1 --admin" >>change/scheduler.sh'
paths_case "a new script merges through the API" merge-path-unlisted \
  'printf "%s\n" "#!/bin/sh" "gh api -X PUT repos/o/r/pulls/7/mer""ge" >change/quick.sh'
paths_case "a new script turns on auto-merge" merge-path-unlisted \
  'printf "%s\n" "#!/bin/sh" "gh api graphql -f query=enablePullRequestAutoMer""ge" >change/quick.sh'
paths_case "a new script pushes" merge-path-unlisted \
  'printf "%s\n" "#!/bin/sh" "git pu""sh origin HEAD:main" >change/quick.sh'
paths_case "a new script writes a branch through the API" merge-path-unlisted \
  'printf "%s\n" "#!/bin/sh" "gh api -X PATCH repos/o/r/git/re""fs/heads/main -f sha=x" >change/quick.sh'
paths_case "a workflow is given the permission to write contents" merge-path-unlisted \
  'sed "s|^permissions: {contents: read}$|permissions: {contents: wri""te}|" .github/workflows/gate.yml >x && mv x .github/workflows/gate.yml && grep -q "contents: wri""te" .github/workflows/gate.yml'
paths_case "a new workflow may write everything" merge-path-unlisted \
  'printf "%s\n" "name: x" "on: push" "permissions: write-a""ll" "jobs: {}" >.github/workflows/x.yml'
paths_case "a merge in a comment is not a merge" none \
  'printf "%s\n" "#!/bin/sh" "# gh pr mer""ge was here once" >change/quick.sh'
paths_case "the row for change/settle.sh is taken out" merge-path-unlisted \
  'grep -v "^change/settle.sh$(printf "\t")" change/merge-paths.tsv >x && mv x change/merge-paths.tsv'
paths_case "the table lists a merge that is gone" merge-path-stale \
  'grep -v "gh pr mer""ge" change/release.sh >x && mv x change/release.sh'
paths_case "change/land.sh no longer asks for the approval" merge-path-not-behind-approval \
  'sed "s|approved=\$(./change/approve.sh approve |approved=\$(echo second-identity 1 # |" change/land.sh >x && mv x change/land.sh && ! grep -v "^ *#" change/land.sh | grep -q "change/approve.sh approve "'
paths_case "change/settle.sh is marked as behind the approval, and is not" merge-path-not-behind-approval \
  'awk -F"\t" -v OFS="\t" "\$1 == \"change/settle.sh\" { \$3 = \"yes\" } { print }" change/merge-paths.tsv >x && mv x change/merge-paths.tsv'
paths_case "a row marked no gives no reason" merge-path-unexplained \
  'awk -F"\t" -v OFS="\t" "\$1 == \"change/release.sh\" { \$5 = \"\" } { print }" change/merge-paths.tsv >x && mv x change/merge-paths.tsv'
paths_case "a row is marked maybe" merge-path-table \
  'awk -F"\t" -v OFS="\t" "\$1 == \"change/release.sh\" { \$3 = \"maybe\" } { print }" change/merge-paths.tsv >x && mv x change/merge-paths.tsv'
paths_case "the table is gone" merge-path-table 'rm change/merge-paths.tsv'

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
