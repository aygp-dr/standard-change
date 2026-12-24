# ADR 0008: A control that did not operate refuses the landing

Status: proposed, 2026-12-24. Not in force until this change is on `main`.

## Context

ADR 0007 gave the second identity one place to act: `land.yml`, started on
`main`, running `change/land.sh`. Its token was to live in the `approver`
environment. Until that token exists the secret is empty, and the scripts
were written to go on without it: the workflow's own token merged, and the
post-implementation review carried the line `approval | NONE`.

What that produced, read from the forge on 2026-12-24
(`gh pr view N --json mergedBy,reviews,reviewDecision`):

| change | merged | merged by | reviews | review decision |
|---|---|---|---|---|
| #148 | 2026-12-15 | `app/github-actions` | 0 | none |
| #155 | 2026-12-16 | `app/github-actions` | 0 | none |
| #158 | 2026-12-17 | `app/github-actions` | 0 | none |
| #160 | 2026-12-23 | `app/github-actions` | 0 | none |
| #161 | 2026-12-23 | `app/github-actions` | 0 | none |
| #162 | 2026-12-23 | `app/github-actions` | 0 | none |
| #163 | 2026-12-23 | `app/github-actions` | 0 | none |
| #164 | 2026-12-23 | `app/github-actions` | 0 | none |
| #165 | 2026-12-23 | `app/github-actions` | 0 | none |

Nine landings, none approved by anyone. Each one said so, accurately, in its
own PIR and in its run's log. Nothing read those lines, and nothing had to.

The approval step was a control that was configured, was not operating, and
passed. A report of a control's absence is not the control.

## Decision

**The second identity's approval is required for `release:start` and
`release:skip`. If it did not operate, the landing is refused with a named
reason and nothing is merged.**

1. The approval is made in one place, `change/approve.sh`. `change/land.sh`
   and `change/unaffected.sh` call it and do nothing in the second
   identity's name without it.
2. Everything the approval depends on is asked of the forge, not assumed:
   - there is a credential (`APPROVER_TOKEN`; on a host, the keychain's
     token for the login);
   - the credential is the second identity's: `GET /user` answers the login
     named in `APPROVER_LOGIN` (default `aygp-dr`) and an account of type
     `User`;
   - the second identity is not the change's author.
3. These three are asked **before** anything is moved, approved or merged,
   and for `release:skip` before the wait for the gates: `approve.sh check`.
4. **An approval that already stands is not posted again.** The reviews are
   read first. If the second identity's last deciding review is an approval
   of this commit, that is the approval. A second attempt at a landing, or a
   scheduler that asks every twenty seconds, finds its own earlier act.
5. Otherwise the approval is posted with `commit_id`, so it is of the commit
   that was checked. `gh pr review --approve` approves whatever the head is
   when the call arrives.
6. The approval is then **read back** from the forge's list of reviews, up
   to three times: the second identity's last deciding review must be an
   approval of that commit. One it has since dismissed, or followed with a
   request for changes, does not stand. The exit code of the call that
   posted it is not the evidence either way: a call that failed, whose
   approval is on record all the same, has operated.
7. `as_second` in `change/land.sh` no longer falls back to the workflow's
   own token, and `change/land.sh` takes the second identity's token from
   `APPROVER_TOKEN` and nowhere else. There is no second road to a merge.
8. What operated is written down where it is read: one line a control in
   the run's log and step summary (`control approval: operated: ...`), and
   the PIR names the approver, the review id and the commit.

## What is refused, and how it ends

Each row is a case in `gates/land-test.sh`, planted in the recorded forge
that the scripts run against unmodified. "Nothing moved" means no pull
request stacked on the change had its base changed.

| planted fault | where it stops | exit | final state |
|---|---|---|---|
| no token for the second identity | `approve.sh check` | 5 | nothing moved, approved or merged; the change is told |
| the token is another account's | `approve.sh check` | 5 | same |
| the token is the workflow's own | `approve.sh check` | 5 | same |
| the token is an app's, under the expected name | `approve.sh check` | 5 | same |
| the forge does not know the token | `approve.sh check` | 5 | same |
| the second identity wrote the change | `approve.sh check` | 5 | same |
| the change's author cannot be read | `approve.sh check` | 5 | same |
| the reviews cannot be read before the approval | `approve.sh approve`, three tries | 1 | nothing posted; nothing merged; the change is told |
| the forge does not accept the approval | `approve.sh approve` | 5 | what was stacked is moved and on record; nothing approved or merged |
| the approval is not on the forge's record after three reads | read-back | 5 | approval posted; nothing merged; the change is told |
| the record is of another commit, a comment, another login, or dismissed | read-back | 5 | same |
| the reviews cannot be read once the approval is posted | read-back, three tries | 1 | approval posted and unconfirmed; nothing merged; the change is told |
| the forge accepts the approval and its answer is lost | read-back | 0 | the approval is found on record; the change lands |
| the approval of this commit already stands | first read | 0 | nothing is posted again; the change lands |
| asked twice about a change that cannot be approved | `unaffected.sh` | 5, twice | the change is told once |

Exit 5 is new and means only this: the approval did not operate, or cannot.
It is not a refusal of the change (3) and not the gates (4). A release run
that hands over to `land.yml` reports the landing as refused or failed, as
it does for the other codes.

## Consequences

- **Until the second identity's token is in the `approver` environment,
  neither verb lands anything.** Every landing stops at the first check
  with "no credential for the second identity". That is the decision, not a
  side effect: the alternative is the table above.
- The landing of this change itself is made by `main`'s copy of the
  scripts, which is the copy from before it. It can land without the token.
  The first landing after it cannot.
- With the token present the merge is made by the second identity, not by
  the workflow's own token, so the merge starts the workflows that listen
  for a push to `main`. See the next section.
- A change opened by the second identity's account can no longer land by
  `release:skip`. Before, it merged with no review (#135).
- `change/unaffected.sh --check` now also answers "can it be approved", so
  "would be merged" keeps meaning what it says.
- The host's scheduler calls `change/unaffected.sh` every twenty seconds
  while `release:skip` is on a change. A refusal for want of the approval is
  said on the change once, not at every call: the last comment is read
  first. The refusals that were there before this change are not altered.
- The host path through `change/driver.sh` is unchanged. It was already
  closed: its approval is followed by guard 4, which fails without a review
  or a proxy record on the head.

## What this does not establish

- That the forge requires the approval. `main` has no rule requiring a
  review, so the requirement is this script's. Anything that can merge
  without running `change/land.sh` is not held to it.
- That the one who approves is not the one who asked. The second identity
  may not be the author; it may be the account that said the word.
- That `GET /user` answers for a fine-grained token. The call was run here
  with the two accounts' own tokens and returned `login` and `type` as
  used. It was not run with a fine-grained token. If it does not answer,
  the landing stops at the first check and says so.
- That the read-back survives a forge that takes longer than three reads,
  two seconds apart, to show a new review. The landing then stops with the
  approval left posted, and the next attempt finds it standing.
- That the record is read by anyone but the second identity. Under
  `release:skip` in Actions the script that approves runs as the second
  identity, and reads the reviews back with the same token. What it reads
  is still the forge's record.
- That the merges outside this path ask for the approval. Two do not; see
  "Every way main can change".

## Every way main can change

A requirement is only as wide as the paths it is on. `change/merge-paths.tsv`
lists every place in this repository that merges a pull request, pushes,
writes a branch's ref, or holds `contents: write`, and `gates/land-test.sh`
fails when one appears that is not listed, when a row names something that
is gone, when a row marked as behind the approval does not ask
`change/approve.sh` before it merges, or when a row not behind it gives no
reason.

| path | reached by | behind the approval | what gates it |
|---|---|---|---|
| `change/land.sh` | `release:start`, through `release.yml` and `land.yml` on `main` | yes | a person's word, the gates, the estates, the process rule, the approval |
| `change/unaffected.sh` | `release:skip`: `land.yml` in Actions, the scheduler on the host | yes | the labeller's finding, the gates, the approval |
| `change/merge-approved.sh` | `change/settle.sh` on the host (`change/driver.sh` after guard 4; the scheduler for `release:end` on a change production is serving), and `change/release.sh` from `deploy-production.yml` and `merge-on-healthy.yml` | yes | the second identity's approval of the commit must stand on the forge's record, and that commit is what is merged |
| `land.yml` (`contents: write`) | `workflow_dispatch` on `main` | yes | it runs `change/land.sh` |
| `deploy-production.yml`, `merge-on-healthy.yml` (`contents: write`) | a pull request's label event, by an account that may write here | **no** | they run `change/release.sh`, which asks; but on a pull request's event the pull request's own copy of the workflow and the scripts is what runs, and a copy can leave the question out |

`change/settle.sh` and `change/release.sh` each had a merge of its own and
asked nobody. Both now call `change/merge-approved.sh`, which makes no
approval: it reads whether the second identity's approval of that commit
stands (`change/approve.sh standing`), merges that commit with the caller's
own token, and otherwise merges nothing (exit 5). The gate fails if either
script merges for itself again.

What that changes for the two callers:

- **`change/driver.sh`** approves a step before it settles, so nothing
  changes there.
- **`release:end` on a change production is serving** now needs an approval
  already on record. If the driver stopped between the deployment and its
  approval, settlement refuses, says how to approve, and leaves the change
  open for a person.
- **`deploy-production.yml` and `merge-on-healthy.yml`** have no step that
  approves, and cannot have one: a workflow's own token is not a reviewer,
  and only `land.yml` may name the second identity's token. They merge only
  a head the second identity has already approved by some other road.
  Otherwise they refuse, say so on the change, and hold the berth.

**One path is still not behind the control, and no script here can put it
there.** The two workflows hold `contents: write` on a pull request's event,
where the pull request's own copy of everything decides. Two things would
end that, and both are outside this change: taking the permission away (the
workflows then deploy and do not merge; the landing is `release:start`'s),
or a rule on `main` that requires a review.

Two more ways are not files, so no gate here can list them:

- A workflow on a branch can grant itself `contents: write` and push to
  `main`. Only a rule on `main` stops that, and a rule is a setting.
- A person who may write can push to `main` or use the forge's merge button.
  `main` requires no review. `trunk-audit` sees it afterwards.

## The same defect, elsewhere

`trunk-audit.yml` and `main-moved.yml` listen for a push to `main`. A merge
made with a workflow's own token starts no other workflow (ADR 0006,
Consequences), so neither has run since 2026-12-15 (`189ef0a`): the same
nine landings. One audits what reached `main`; the other withdraws staging
verdicts that `main` has outrun. Both are configured, neither operated, and
nothing said so.

This change does not fix that. With the token present the merges will start
both again, but nothing would notice if they stopped. That is a separate
change: `land.yml` starting both for the merged commit, and the next
landing refusing if `main`'s head has no audit on record.

## Evidence

- `sh gates/land-test.sh`: every case in the table above, and every earlier
  case with the approval now required. `--selftest` expects another outcome
  for every row and requires every row to fail.
- Not run: any of this against GitHub. The first landing with the token is
  the first run of `approve.sh` on the forge, and the first run of
  `main-moved` and `trunk-audit` since 2026-12-15.
