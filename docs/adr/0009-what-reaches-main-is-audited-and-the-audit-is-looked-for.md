# ADR 0009: What reaches main is audited, and the audit is looked for

Status: proposed, 2026-12-24. Stacked on ADR 0008. Not in force until this
change is on `main`.

## Context

Two workflows listen for a push to `main`:

- `trunk-audit.yml` reports a force push, and a commit that touches `apps/`
  with no pull request behind it.
- `main-moved.yml` withdraws staging verdicts that `main` has outrun.

A merge made with a workflow's own token is a push that starts no workflow
(ADR 0006, Consequences). Since ADR 0006 every landing has been made that
way, because the second identity's token was empty. Read from the forge on
2026-12-24:

- `gh run list --workflow trunk-audit.yml --limit 1`: last run 2026-12-15
  19:27Z, on `189ef0a`. The same for `main-moved.yml`.
- `GET /repos/{repo}/activity?ref=main` since then: nine entries, each
  `pr_merge` by `github-actions[bot]`. No force push.

So for nine landings both workflows were configured, neither ran, and
nothing said so. This is the defect of ADR 0008 in a second place: a control
whose absence is silent.

What the audit would have said, had it run (a dry run of
`change/trunk-audit.sh` from `189ef0a` to `f1920e0`, read-only,
2026-12-24):
`audited 9 commit(s), 189ef0a..f1920e0: 0 finding(s)`. Each of the nine
commits has one pull request behind it; one touches `apps/` (#164). Of the
changes open today, none has carried `staging:passed` since 2026-09-13, so
`main-moved` had nothing to withdraw.

The tenth landing, ADR 0008's own (#167, `0fa98ca`, 2026-12-24 21:53Z), was
merged by the second identity, and both workflows ran for it in their
earlier form. A run in the earlier form does not carry the commit in its
name, so it is not a record in the sense decided below.

Two further things were wrong inside the audit itself:

- A read that failed was counted as "no pull request" or "no files touched"
  (`|| echo 0`), so an audit that could not read the forge passed.
- Its steps were written in the workflow file, where no test ran them.

## Decision

**A landing does not go ahead unless `main`'s head lies within what the
audits on record have covered, and `main` has not gone back or been
rewritten since the latest of them. Each audit starts where the last one
ended, so the audits join up. After a merge, the landing looks for both
workflows' runs for the merge commit, and says what it found.**

1. **The audit is a script**, `change/trunk-audit.sh <after> [forced]`, run
   by `trunk-audit.yml` and tested by `gates/land-test.sh`. A read that
   fails is asked again, three times in all, in this script and in
   `change/audited.sh`, and that includes an answer that the forge does
   not know a commit. The landing asks for `main`'s head as often. What
   the forge said is printed with the failure. It
   fails when it still cannot
   read, cannot write, or is answered with something that is not what it
   asked for (a list that is not a list, a comparison with no word for how
   two commits stand, a run with no name or no time): an answer that
   cannot be made sense of is "could not ask", exit 1, never "not on
   record". It succeeds with findings, and the findings of one audit are
   one comment, so a run that fails while writing has written nothing. Its
   conclusion says the audit operated, not that it found nothing.
2. **Where an audit starts is nobody's to say.** It starts at the commit
   the latest successful audit names (`change/audited.sh last`), whoever
   started it and whatever the push said. A commit that reached `main`
   while nothing ran for it, and is still part of `main`, is therefore in
   the next audit's range. An audit cannot be of an empty range someone
   chose, or skip a stretch. Nor can the start be moved back by asking for
   an audit of an earlier commit: once the later commit's audit has
   succeeded, a run asked to end behind it reads nothing and is no record
   (rule 3). What this does not reach is two audits that overlap, and a
   commit that
   came and went between two audits; see "What this does not establish".
   Before the first audit in this form there is no last one: it starts at
   an anchor kept in `change/audited.sh`, `189ef0a`, the last commit the
   audit ran for in its earlier form before the gap. The first run
   therefore covers the nine commits above, the landing after them and
   this change's own merge, eleven in all, with nothing started by hand.
3. **History rewritten since the last audit is a force push, however it is
   learned of**: the push says it was forced; or the commit the last audit
   names has diverged from the one audited now; or it is ahead of it and no
   longer on `main` (`main` went back); or the forge can no longer compare
   the two. In that last case the audit does not read nothing: it starts
   instead at the latest commit an earlier audit names that `main` still
   follows, or at the anchor, and reads everything since. An audit asked
   for a commit that is merely behind the last audited one, while that one
   is still on `main`, is none of these: it is an old run tried again, two
   runs that finished out of order, or a merge commit once a later push
   was audited. It reads nothing, reports nothing, and **ends as a failure
   (exit 4) so that it is not a record**. Were it one, it would be the
   latest: the next audit would start from that earlier commit, and a
   `main` that later went back to it would read audited. The same holds
   on every road to it: when the start had to be replaced because the last
   audited commit was lost, and when the push said it was forced. In that
   last case the force push is said on the estate issue first, and the run
   is still no record; it is the one failure that has written something.
4. **Both workflows can be started for a named commit**
   (`workflow_dispatch`), as well as by a push. `workflow_dispatch` is one
   of the two events a workflow's own token may start a run with. The
   commit named must be on `main`.
5. **The run's name carries the commit**: `trunk-audit <sha>`,
   `main-moved <sha>`. A record is a run of that workflow file, on `main`,
   started by a push or by `workflow_dispatch`, with that name, that
   succeeded. A run started by a push must also be of that commit.
6. **"Audited" is asked of the forge, by ancestry.** With L the commit the
   latest successful audit names:
   - L is the commit: audited.
   - L is no longer on `main`, or the forge cannot compare it: not audited,
     whatever else is on record. `main` went back or was rewritten, and the
     audit then started begins at L and reports it (rule 3).
   - the commit is behind L: audited, inside L's audit.
   - the commit is ahead of L: audited only if it has a successful audit of
     its own. A later audit of an earlier commit takes nothing away, and a
     second run of the commit that is still queued does not make it wait.

   "Latest" is by when the run was made. Since a run that read nothing is
   no record (rule 3), a later-made record names an earlier commit when an
   audit found `main` gone back to it and said so, or when two audits
   overlapped; the second is in "What this does not establish".
7. **Before a landing** (`change/land.sh`, once a person's word is
   established and before anything is moved): `main`'s head must be
   audited. If it is not, the behaviour is one setting, `AUDIT_HEAL` in
   `land.yml`, which is `once` or `never` and nothing else:
   - `once` (the default): the landing starts the audit for `main`'s head,
     once; waits a bounded time; requires success; says in the log and on
     the change that the audit was missing and was started by this landing.
     Still missing or failed: refused, exit 5, with the command a person
     can run.
   - `never`: refused at once, exit 5, with that command.
8. **And again once the gates are in.** The gates may be waited for for
   half an hour, and `main` may have moved. Its head, as it is then, must
   be audited. This time nothing is started: the push that moved `main`
   should have started the audit, and the landing waits a little for that
   one, also when `main` went back to a commit that has an older audit of
   its own. Not there: refused, exit 5, with nothing moved. It is asked before
   what is stacked on the change is moved and before the last look at the
   release run, so what follows it is the move, that look, and the
   approval: a wait for an audit never sits between the last look at the
   person's word and the act.
9. **A run that has to be started every time is not starting itself.** If
   the latest three finished runs of a workflow on `main` were all started
   by a landing (`AUDIT_HEALS_MAX`), no further one is started. For the
   audit before a landing, that refuses the landing.
10. **After the merge**, for the merge commit and for both workflows: wait
    briefly for the run the push started; if there is none, start one (same
    setting) and wait for it. What was found is printed, one line a control.
    The change is told only when something was not as it should be: a run
    the landing had to start, or one that is not on record.
11. **A merged change stays merged, and the landing still exits 0** when a
    run is not on record afterwards. The enforcement is rule 7 at the next
    landing. Because of rule 2 that holds whatever lands in between: the
    next audit that does run starts at the last one on record.

## Planted faults and where each ends

Each row is a case in `gates/land-test.sh`.

| planted fault | final state |
|---|---|
| `main`'s head has no audit | audit started once, before the approval, naming that commit and no start; it succeeds; the change lands and is told |
| the same, `AUDIT_HEAL=never` | refused, exit 5, with the exact command; nothing moved, approved or merged. The command is then run as printed, and `main`'s head is on record |
| no audit in this form on record at all | the same as the first row; the audit itself starts at the anchor |
| `main` went back to a commit audited earlier | not audited: the latest audit is of a commit `main` no longer includes. One is started (or refused with `never`) |
| the commit the latest audit names is gone from the forge | the same |
| a later audit of an earlier commit was started by hand | audited all the same; the landing goes on |
| whether `main` still includes the commit the latest audit names cannot be read | refused, exit 1; the change is told |
| an audit of `main`'s head is queued | waited for; none is started |
| the audit cannot be started | refused, exit 5 |
| the audit that was started fails, never appears, or never finishes | refused, exit 5, after a bounded wait |
| the audit that was started is queued, then running, then done | waited for; the change lands |
| an audit of `main`'s head is still running and does not finish | refused, exit 5; none is started |
| the last three audits were all started by a landing | refused, exit 5: it does not start itself |
| the audits, or `main`'s head, cannot be read | refused, exit 1; the change is told, and told that whether the control operated could not be learned, not that it did not operate |
| `main`'s head cannot be read once, and can be the next time | asked again; lands |
| a run with the audit's name on another branch, from another workflow file, from a pull request, or by a push of another commit | not a record |
| the word came from a workflow, and `main`'s head has no audit | refused for the word; no audit is started |
| `main` moved while the landing waited, and its new head is audited | lands |
| `main` moved while the landing waited, and its new head is not audited, or its audit is still running | refused, exit 5; none is started; nothing moved, approved or merged |
| `main`'s head cannot be read again after the gates | refused, exit 1; the change is told |
| after the merge, the push starts neither workflow | both started for the merge commit; landed; the change is told |
| after the merge, neither is started and neither can be | landed, exit 0; the change is told neither is on record; the log has an error |
| after the merge, a later push has already been audited | the merge commit is inside that audit; nothing is started; the change is told nothing |
| after the merge, the forge does not yet say the change is merged | no run is started for the commit it names; landed, exit 0; the change is told the merge commit could not be read |
| `main`'s head is answered with something that is not a commit | refused, exit 1, before the gates; the change is told |
| a commit with an audit of its own that does not share a line with the latest audited one | not audited |
| `main` went back to a commit audited earlier, and a new audit of it is running | waited for |
| the forge does not know the latest audited commit once, and does the next time | asked again; audited |
| the last three runs were started by a workflow and do not say who started them | counted as the workflow's own: no fourth is started |

And for `change/trunk-audit.sh` itself:

- it starts at the commit the latest successful audit names, at the later
  of two, and at the anchor when there is none, or none that succeeded on
  `main`;
- a commit not on `main` (exit 3, nothing written);
- a range rewritten since the last audit, a `main` that went back, and a
  push that says it was forced (finding); a last audited commit the forge
  no longer knows (finding, and the audit starts at an earlier audited
  commit `main` still follows, passing over one it does not, or at the
  anchor; with none of those, finding, and nothing can be listed); an
  audit asked for a commit behind the last audited one, or behind the
  anchor, which is still on `main` (exit 4, nothing read, no record); the
  same when the start had to be replaced, and when the push says it was
  forced (the force push is written first; exit 4);
- a deployable commit with no pull request, and a file moved out of
  `apps/` with none (finding, naming the commit's author); a control-plane
  commit with none (no finding); a commit with none that changes 3000
  files or more, which is as many as the forge will list (finding: not
  known to be clear of `apps/`; the audit goes on);
- the audit's own runs, a range, a commit's pull requests or its files that
  cannot be read, a list shorter than the range, an answer that is not a
  list, a comparison with no word for how the two stand, and a run on the
  list with no name or no time (exit 1); a range refused once and answered
  the next time (audited). Findings are written only once the whole range
  has been read, so a run that fails this way has written none;
- two findings (one comment); more than a comment holds (the rest are
  counted in its last line); a finding that cannot be written (exit 1);
- a start named by hand outside a dry run (usage).

## Consequences

- **The first run of the audit in this form is the push of this change's
  own merge**, if the second identity's token makes that merge (ADR 0008).
  It starts at the anchor and covers everything since `189ef0a`: eleven
  commits, this change's merge among them.
- **The landing after this one is the first that requires it.** If the
  audit cannot run under the workflow's token, that landing refuses, and
  so does every one after it, including one that would fix the audit. The
  command a refusal prints does not help then: the same script fails
  again. The way out is a person's own merge of the fix, which is not a
  landing, and which is in the next audit's range like any other commit.
  This is the cost of a control that fails closed, and it is why the first
  run should be read before anything else is landed.
- **Two things that used to stop the audit for good are findings now.** A
  commit too large for the forge to list, and a last audited commit the
  forge can no longer compare with `main`, are each said on the estate
  issue, and the audit goes on. The alternative was every later audit
  failing on the same commit, with no way out but a change to the script.
  For the second, going on means starting further back: what lies between
  the earlier start and the lost commit is read, and reported, a second
  time.
- **A run can end red with nothing to do.** An audit asked for a commit
  that is already inside one fails so that it is no record (rule 3). A
  landing reads that commit as covered and is not held up by it; the run
  says in its own words that nothing needs doing.
- Both push workflows now end after fifteen minutes if they have not
  finished. A landing reads that as "not on record".
- `land.yml`'s job gains `actions: write`, which starting a workflow needs.
  `trunk-audit.yml`'s job gains `actions: read`, for the list of its own
  runs, and `pull-requests: read`.
- With the second identity's token present, the merge is made by a person's
  token and the push starts both workflows. Rule 10 then finds them and
  starts nothing. Rules 7 to 10 are for the day that stops being true, and
  for a push that reaches `main` by another road.
- **The waits fit the job.** Worst case for `release:skip`: 30 minutes for
  the gates; 3 minutes for an audit started before the landing
  (`AUDIT_WAIT_TRIES` 18 × `AUDIT_WAIT_SLEEP` 10 s); half a minute and
  then 3 minutes once the gates are in, if `main` moved and its audit is
  still running; and after the merge, for each of the two workflows, half
  a minute and then 2 minutes (`AUDIT_AFTER_TRIES` 12). That is about 42
  minutes of waiting inside the job's 45.
- Two pushes close together can each be audited from the same earlier
  commit, because the second starts before the first has succeeded. The
  ranges overlap and a finding in the overlap is written twice. If the
  audit of the later commit succeeds before the other has started reading,
  that other one finds its commit already inside an audit, reads nothing
  and ends as a failure (rule 3); the record goes on naming the later
  commit. No commit that is still part of `main` is missed.
- A landing in the degraded state, where merges start no workflow, can
  refuse another: its second look starts nothing and gives up after half
  a minute, while the landing that moved `main` has not yet started the
  audit for its merge. The refused landing has moved nothing and can be
  asked for again.
- The 45 minutes leave about three for the calls themselves. If they take
  longer, the job is cancelled inside the look after the merge: the change
  is merged, and the next landing does the asking.
- `main-moved.yml` no longer checks the repository out, and a list of
  changes it cannot read fails the run instead of reading as empty.

## What this does not establish

- That an audit with findings stops anything. Findings go to the estate
  issue. A landing asks whether the audit ran, not what it said.
- That the record cannot be made by something else. Anyone who can start a
  workflow on `main` can start the audit, and it is `main`'s file that
  runs. What they cannot do is choose where it starts, or move that back.
- That the record cannot be unmade. `land.yml`'s `actions: write` is what
  starting a workflow needs, and it also lets that token cancel, run again
  or delete a run. A deleted record reads as "not audited" and the next
  audit starts further back; nothing here says a run was deleted.
- That the script which audits a direct push is the one that was there
  before it. The workflow runs `main`'s `change/trunk-audit.sh`, so a
  direct push that changes the script is audited by what it delivered. It
  has no pull request behind it and the script is not under `apps/`, so
  the audit it would have had says nothing either.
- **That two audits which overlap leave the right one as the latest.** An
  audit started for an earlier commit, after a later commit's audit was
  started and before that one has succeeded, reads its own range and
  succeeds, and it is the later-made record. So does a failed audit run
  again after an audit of an earlier commit was started, if a run started
  again keeps the time it was first made (not observed here: no such run
  exists in this repository). No commit is skipped, and `main`'s head
  still needs its own record. But the next audit starts from the earlier
  commit, and a `main` that then went back to that commit, by a push that
  starts no workflow, would read audited and the rewind would not be
  reported. Serialising the audits, or choosing the latest by position
  instead of by time, would close it; neither is done here. The rule on
  `main` that refuses such a push is what stands in the way today.
- That a run with no path or no branch on the list is an error. It is read
  as a run that is no record. The time, name, status, event, commit and
  conclusion of every run are checked.
- **That a `main` replaced entirely is listed.** When the forge can no
  longer compare the last audited commit with `main`, and no commit an
  earlier audit names, nor the anchor, is one `main` still follows, there
  is no start to list from. That is said on the estate issue as a force
  push with "IS NOT AUDITED", and the next audit starts at the new head.
  The same happens if the forge answers 404 for every one of those
  comparisons while they do exist; each is asked three times.
- **That a commit which came and went is seen.** The audit covers what is
  still part of `main` when it runs. A push that starts no workflow and
  moves `main` away, followed by one that moves it back, leaves the latest
  audit naming `main`'s head and nothing in between audited. So does a
  push of new commits, with nothing run for it, followed by a forced push
  that replaces them on top of the last audited commit: the comparison
  says "ahead" and nothing says "forced". The forge's activity log for
  `main` has every such move, with who made it; nothing here reads it.
  What prevents these pushes is the rule on `main`, which is a setting.
- That the look after the merge happens when telling the change about the
  merge fails, for `release:start`. That comment is written first, as it
  was before this change, and a failure there ends the landing before the
  look. The next landing's first look does the asking.
- That `main` cannot move between the second look and the merge. That look
  is now a move and one read before the approval, not half an hour. The
  run the push starts for the merge still begins at the last audit on
  record, so what moved in that gap and stayed is audited, after the fact.
- That a pull request behind a commit means the commit was reviewed. Any
  pull request counts, including one the forge marked merged because its
  head was pushed to `main` directly.
- That the name in a finding is who pushed. It is the commit's author,
  which the one who pushes can choose.
- That more than the newest hundred runs are read. If none of them is a
  successful audit, the next one starts at the anchor: a longer range, and
  nothing skipped.
- That a commit of more than 300 files is read whole. The script asks for
  every page, and reports a commit whose list reaches the forge's limit of
  3000 without touching `apps/`; neither was run against a commit that
  large.
- That anything but `apps/` is looked at. A direct push to `shared/` or to
  the mock is not a finding, as before this change.
- That a run on a tag named `main` is told from one on the branch. The
  record is recognised by `head_branch`; what the forge puts there for a
  tag was not checked. It needs the same access as a push to `main`.
- That `main-moved` ran before a landing. Only the audit is required
  there; `main-moved` is looked for after a merge and reported. Its steps
  are still written in its workflow file, where no test runs them: the
  weakness this ADR faults the old audit for, and it is left as it is.

## Evidence

- `sh gates/land-test.sh`, and `--selftest`.
- An independent read of the first form of this change found that the
  record proved one commit's run and not that the audits joined up; rules
  2, 3, 6 and 8 are the answer. A second read, of that answer, found that
  an audit of an earlier commit was reported as a force push and could
  leave `main`'s head reading unaudited, that findings were written before
  a run knew it could finish, and that a commit the audit could not read
  stopped it for good; rules 3 and 6 as they now stand, and the two
  consequences above, are the answer to those. A third read, of that,
  found that an audit which read nothing was still a record, so that it
  became the latest: a later rewind to its commit read audited, and anyone
  could move the next audit's start back; that one 404 moved the record
  forward with nothing read; that a malformed answer ended in exit 5
  through `jq`'s own status; and that a failure part-way through writing
  left findings written twice. Rules 1, 2 and 3 as they now stand are the
  answer. A fourth read found nothing critical and three claims false as
  written: two audits that overlap can leave the earlier commit as the
  latest (now stated, not closed); the "no record without a read" rule
  was missing where the start had been replaced and where the push said
  it was forced (closed); and the rule tying the workflow files to the
  scripts let seven edits through (closed for those seven). It also found
  that a failed read did not say what the forge had said, that one 404 in
  `change/audited.sh` was a verdict, and that a commit's older audit
  outranked a new one still running (closed). All four sets of findings
  are on the pull request.
- Checked against the forge by the second reader, read-only: the shape and
  order of a workflow's run list, that a run started with a workflow's
  token names `github-actions[bot]` as its starter, the answer for a
  commit that is behind another, paging of a comparison, the two reads of
  a commit, and that `gh api --jq` exits non-zero when its filter raises
  an error.
- `change/trunk-audit.sh` and `change/audited.sh check` in their first
  form were run read-only against this repository (the dry audit above;
  `check` answered "not on record" for `main`'s head, exit 5).
- In this form, read-only against this repository, 2026-12-24, with `main`
  at `0fa98ca`: `change/audited.sh last trunk-audit` answered
  `189ef0a49da8e50bb34a6cdbd12961347c8dec6b anchor`;
  `TRUNK_AUDIT_DRY=1 change/trunk-audit.sh` to `0fa98ca` printed
  `audited 10 commit(s), 189ef0a..0fa98ca: 0 finding(s)`; `check` answered
  "not on record", exit 5, for both workflows at `0fa98ca`, whose runs in
  the earlier form had succeeded.
  A comparison with a commit the forge does not know answered
  `gh: Not Found (HTTP 404)`, the words both scripts look for.
- Not run: either workflow in its new form on GitHub; a start of either
  workflow by `land.yml`; the wait for a started run.
