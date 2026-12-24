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

What the audit would have said, had it run (`TRUNK_AUDIT_DRY=1
change/trunk-audit.sh 189ef0a... f1920e0...`, read-only, 2026-12-24):
`audited 9 commit(s), 189ef0a..f1920e0: 0 finding(s)`. Each of the nine
commits has one pull request behind it; one touches `apps/` (#164). Of the
changes open today, none has carried `staging:passed` since 2026-09-13, so
`main-moved` had nothing to withdraw.

Two further things were wrong inside the audit itself:

- A read that failed was counted as "no pull request" or "no files touched"
  (`|| echo 0`), so an audit that could not read the forge passed.
- Its steps were written in the workflow file, where no test ran them.

## Decision

**A landing does not go ahead while `main`'s head has no successful audit on
`main`'s record. After a merge, the landing looks for both workflows' runs
for the merge commit, and says what it found.**

1. **The audit is a script**, `change/trunk-audit.sh <before> <after>
   [forced]`, run by `trunk-audit.yml` and tested by `gates/land-test.sh`.
   It fails when it cannot read or write; it succeeds with findings. Its
   conclusion says the audit operated, not that it found nothing.
2. **Both workflows can be started for a named commit**
   (`workflow_dispatch`), as well as by a push. `workflow_dispatch` is one
   of the two events a workflow's own token may start a run with. What the
   caller names is checked: the commit must be on `main`, and the range is
   read from the forge. History rewritten between the two commits is a
   force push, however it is learned of.
3. **The run's name carries the commit**: `trunk-audit <sha>`,
   `main-moved <sha>`. The record of an audit is a run of that workflow
   file, on `main`, started by a push or by `workflow_dispatch`, with that
   name, that succeeded. A run started by a push must also be of that
   commit. `change/audited.sh` reads it.
4. **Before a landing** (`change/land.sh`, once a person's word is
   established and before anything is moved): `main`'s head must have that
   record. If it has none, the behaviour is one setting, `AUDIT_HEAL` in
   `land.yml`:
   - `once` (the default): the landing starts the audit for `main`'s head,
     from the commit the latest successful audit names, once; waits a
     bounded time; requires success; says in the log and on the change that
     the audit was missing and was started by this landing. Still missing or
     failed: refused, exit 5, with the command a person can run.
   - `never`: refused at once, exit 5, with that command.
5. **A run that has to be started every time is not starting itself.** If
   the latest three finished audits on `main` were all started by a landing
   (`AUDIT_HEALS_MAX`), no further one is started and the landing is
   refused: the control is not operating, and a person should see why.
6. **After the merge**, for the merge commit and for both workflows: wait
   briefly for the run the push started; if there is none, start one (same
   setting) and wait for it. What was found is printed, one line a control.
   The change is told only when something was not as it should be: a run
   the landing had to start, or one that is not on record.
7. **A merged change stays merged, and the landing still exits 0** when a
   run is not on record afterwards. The enforcement is rule 4 at the next
   landing, which finds `main`'s head unaudited.

## Planted faults and where each ends

Each row is a case in `gates/land-test.sh`.

| planted fault | final state |
|---|---|
| `main`'s head has no audit; an earlier audit names a commit | audit started once, before the approval; it succeeds; the change lands and is told |
| the same, `AUDIT_HEAL=never` | refused, exit 5, with the exact command; nothing moved, approved or merged |
| no audit on record at all, or none whose name carries a commit | refused, exit 5: a person names the range |
| the audit cannot be started | refused, exit 5 |
| the audit that was started fails, never appears, or never finishes | refused, exit 5, after a bounded wait |
| an audit of `main`'s head is still running and does not finish | refused, exit 5; none is started |
| the last three audits were all started by a landing | refused, exit 5: it does not start itself |
| the audits, or `main`'s head, cannot be read | refused, exit 1 |
| a run with the audit's name on another branch, from another workflow file, from a pull request, or by a push of another commit | not the record |
| after the merge, the push starts neither workflow | both started for the merge commit; landed; the change is told |
| after the merge, neither is started and neither can be | landed, exit 0; the change is told neither is on record; the log has an error |

And for `change/trunk-audit.sh` itself: a commit not on `main` (exit 3,
nothing written); a rewritten range and a push that says it was forced
(finding); a deployable commit with no pull request (finding); a
control-plane commit with none (no finding); a range, a commit's pull
requests or its files that cannot be read, and a list shorter than the
range (exit 1); a finding that cannot be written (exit 1).

## Consequences

- **The first landing after this one needs a starting point.** No run on
  record today carries a commit in its name, so rule 4 has nothing to start
  from and refuses with "a person names the range". One hand-started audit
  of `189ef0a..<main's head>` on `main` ends that, and audits the nine
  commits for real.
- `land.yml`'s job gains `actions: write`, which starting a workflow needs.
- With the second identity's token present (ADR 0008), the merge is made by
  a person's token and the push starts both workflows. Rule 6 then finds
  them and starts nothing. Rules 4 to 6 are for the day that stops being
  true, and for a push that reaches `main` by another road.
- A landing may now wait for an audit: up to five minutes before it gives
  up (`AUDIT_WAIT_TRIES` × `AUDIT_WAIT_SLEEP`), inside the job's 45.
- `main-moved.yml` no longer checks the repository out, and a list of
  changes it cannot read fails the run instead of reading as empty.

## What this does not establish

- That an audit with findings stops anything. Findings go to the estate
  issue. A landing asks whether the audit ran, not what it said.
- That the record cannot be made by something else. Anyone who can start a
  workflow on `main` can start the audit, and it is `main`'s file that runs.
  A run on another branch, or of another file, is not the record.
- That a push between the audit and the landing is seen. `main`'s head is
  read once, before the approval.
- That `main-moved` ran before a landing. Only the audit is required there;
  `main-moved` is looked for after a merge and reported.

## Evidence

- `sh gates/land-test.sh`, and `--selftest`.
- `change/trunk-audit.sh` and `change/audited.sh check` were run read-only
  against this repository (the dry audit above; `check` answers "not on
  record" for `main`'s head today, exit 5).
- Not run: either workflow in its new form on GitHub; a start of either by
  `land.yml`; the wait for a started run.
