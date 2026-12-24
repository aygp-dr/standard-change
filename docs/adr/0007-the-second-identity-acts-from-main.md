# ADR 0007: the second identity acts from main

Date: 2026-12-22. Status: accepted (owner: "code first, settings after").
Built in three steps; the first two are code and are done.

## Context

ADR 0006 put the approval and the merge in `release.yml`, which runs on a
pull request's label event and reads the second identity's token from a
repository secret.

A workflow started by a pull request event is read from the pull request, not
from `main`. So the file that received the token was whatever the branch said
it was, and a repository secret is given to any workflow in the repository
that names it. Read on 2026-12-22: the token is a repository secret, the
`staging` and `production` environments have no rules, and `main` requires no
review and accepts a direct push. Nothing but the contents of the branch
decided what ran with that token.

Two more things were found while reading the six places that check the gates:

- None of them asked who had reported a result. A check run is a name and a
  conclusion, and a commit status under `local/` can be posted by any account
  that can push.
- `change/unaffected.sh`, when the forge reported no gates on a head, checked
  out the pull request's head and ran its `gates/report.sh`. In Actions that
  ran the branch's script in the process that held the token.

## Decision

The second identity's token is used by one workflow, `land.yml`, which is
started on `main` (`workflow_dispatch`) and runs `main`'s scripts. Its job
names the environment `approver`. Once that environment is restricted to
`main` and the token is moved into it, a job from any other ref is refused
before it starts, and a workflow on a branch can no longer read the token.

It can still start `land.yml`, with any pull request number. So
`change/land.sh` believes nothing it is passed and reads each fact from the
forge:

| it requires | read from |
|---|---|
| the run is on `main` | the run's own ref |
| the change is open, not a draft, from this repository, to `main`, and at the head named | the pull request, read at once and, for `release:skip`, again after the wait for the gates |
| a `release.yml` run, started by a pull request event on that head and branch, is not over; the job that hands over is running in the attempt named; and the run was run by the account that started it | the workflow run and its jobs, read at once and again just before anything is approved or merged |
| the last label that run's starter added before it was created is the verb, added at most a minute before, by a person's account with write or admin | the pull request's events; the account's role |
| the change's base has not been changed since the word | the pull request's events |
| every changed file could be listed | the pull request's file count against the list |
| all four gates are green on that head, reported by the app that runs the workflows | `change/gates.sh` |

A label says a word but not which build it was said of, and `release:skip`
stays on a change after a refusal. The run is what ties the word to a head:
it carries the head the label event saw, and it can only be used while it is
still running. A finished run lands nothing, and a run that is run again
lands only if the account that started it ran it again, so an old word
cannot be replayed against a later push. A person who cancels the run while `release:skip` waits for the
gates has taken the word back: the run is read again before the merge.

For `release:start`, where the run also vouches for the estates:

| it requires | read from |
|---|---|
| `claim`, `staging` and `production` each succeeded, once, in the attempt named | the run's jobs |
| the change alters nothing under `.github/`, `change/` or `gates/`, nothing in `router/` but the generated `routes.json`, and not the `Makefile` | the pull request's files |

The last row changes what a person can do. A release run executes the pull
request's own copy of the workflow and the scripts, so a change to them
vouches for itself. Such a change lands by `release:skip`, on a person's word
and the gates, and a change that mixes it with an app is split. Among the
last 200 commits on `main`, 29 changed `apps/` or `shared/`, and one of those
also touched `.github/`, `change/` or `gates/`.

For `release:skip`, where a person says the estate is untouched:

| it requires | read from |
|---|---|
| nothing in an app's directory, `shared/` or `external/mock/` is changed (what the labeller derives `app:*` from), unless a person said `labeler:skip` and it is still on | the pull request's files and events |
| the label was not added again, by anyone, after the person said it | the pull request's events, read at once and again after the wait for the gates |
| no `app:*` label | `change/unaffected.sh` |

`change/gates.sh` is the one read of the gates. It returns the latest result
per gate, counts a check run only from the app that runs this repository's
workflows (`GATE_APP_ID`, 15368 on github.com), and reads every page. A
`local/` status counts only from a person's account; where a bot posted
last, the context reads as not green. All six readers now require all four
gates to be present: they used to ask how many of those found were not green,
and with one green gate, or none, that was zero.

In Actions, `change/unaffected.sh` no longer re-runs the gates when the forge
has none: it refuses. On a host it still does.

```mermaid
flowchart LR
  subgraph PR["release.yml, on the pull request's label event: no secret"]
    W[a person's word] --> E[claim, staging, production]
    E --> H[hand-to-land.sh: start land.yml on main, wait]
  end
  subgraph MAIN["land.yml, on main: environment approver"]
    H --> V[land.sh: read the record]
    V -- agrees --> M[approve, merge this head, PIR]
    V -. does not .-> R[refused: the release run is red]
  end
```

## Steps

1. This change: `change/gates.sh` and its six callers; `land.yml`,
   `change/land.sh`, `change/hand-to-land.sh`; `gates/land-test.sh`.
   `release.yml` still approves and merges as before, so nothing depends on
   `land.yml` yet and it can be started by hand to see it refuse.
2. `release.yml` hands `release:skip` and `release:start` to `land.yml` and
   names no secret. That change's own `release:skip` is the first landing
   through `land.yml`.
3. Settings, by the owner: restrict the `approver` environment to `main`,
   put the token there, delete the repository secret, and decide what may
   change `main` (see the first limit below). The environment takes no
   reviewer and no wait timer: the release run waits 45 minutes for the
   landing and reads a longer wait as a failure.

   Decided by the owner, 2026-12-22: only admins and the second identity may
   update `main`. It is a setting, and it comes last: with that rule on and
   no working token for the second identity, nothing could land through the
   workflows. So the token goes into the environment first, a landing shows
   that it works, and then the rule is set.

Until step 3 the token is still a repository secret and step 2 protects
nothing by itself; it only makes step 3 possible without stopping releases.

## Consequences

- A release in Actions is two runs: the one on the pull request, and the
  landing on `main`. The first waits for the second and is red if it was
  refused, so the existing `failed` job still ends the release.
- `land.yml` cannot be used by hand to land anything: with no release run
  in progress it refuses. By hand it is only a way to see it refuse.
- Only a change to `main` can be released or skipped in Actions. A stacked
  change waits for its base to merge. When that base lands, what is stacked
  on it is pointed at `main` before the merge (`change/retarget.sh`), so it
  is still open afterwards. Its author then merges `main` into it before
  releasing it; see "What the first landings showed" for why.
- A change that alters the process and an app cannot be released in Actions
  as one change.
- A person who adds another label in the seconds between saying the verb and
  the run being created is refused, and says the verb again. So is anyone
  whose run the forge creates more than a minute after the label.

## What this does not establish

- **`main` is the trust.** `land.yml` runs `main`'s scripts with the token.
  Whatever can change `main` can change what runs with it. Today a workflow
  on a branch that grants itself `contents: write` can push to `main`, or
  open a pull request and merge it, with the workflow's own token: `main`
  requires no review. Restricting the environment keeps the token from being
  read off a branch; it does not keep a branch from choosing what `main`
  runs. That needs a rule on `main` that the workflow's token cannot
  satisfy, which is a setting (step 3) and has a cost: every merge then
  needs an approval the workflows cannot give themselves.
- **The gates can be forged from inside the repository.** Every workflow
  acts as the same app. A workflow on any branch that grants itself
  `checks: write` can post four green gates on any commit, and they carry
  the pinned app id. A person's word and a live release run are still
  required.
- **The release run is not a sandbox.** It executes the code it releases in
  the same job as the smoke that judges it. The process rule keeps a change
  from rewriting its judge in the open.
- **`release:skip` on a process change** is a person's word and the gates
  that change itself defines. The run that heard it is also that change's
  own copy of `release.yml`. `main`'s copy listens to label events only; a
  copy that listens to more gets runs from the person's other activity, and
  then only the one-minute window stands between such a run and a push made
  after the word.
- **Two pull requests from one branch.** A run belongs to a head and a
  branch, not to a pull request. If a person says the verb on both within a
  minute, the run from one is accepted for the other. It is the same build.
- **A run on a doctored base.** A release run merges the head into the
  change's base at that moment. The base must be `main` when landing and
  must not have changed since the word; a base changed before the word and
  back again is not seen.
- **Without the second identity's token the merge is still made**, by the
  workflow's own token, with no approval, and the PIR says so. That is ADR
  0006's behaviour, kept. (Ended by ADR 0008, after nine landings were made
  that way: the approval is required, and without the token nothing lands.)
- The role check does not tell a person from an agent using a person's
  account.

## Checked

`gates/land-test.sh`: one recorded change that both verbs land, cases that
each change one fact and must be refused for the reason named, and what
`change/hand-to-land.sh` concludes from the runs it finds. `--selftest`
asks for another outcome on every case and requires all to fail. The checks
in `change/land.sh`, `change/gates.sh` and `change/unaffected.sh` were also
removed one at a time; the pull request records which and what the suite
said. `gates/observation-test.sh` gained cases for who reported the gates.
With step 2 the suite also reads the workflow files: only `land.yml` names
a secret; it is started by `workflow_dispatch` alone, names the environment
`approver`, and takes what a caller controls only as environment variables.
A fifth rule reads every workflow file (`.yml` and `.yaml`): no `run:`
script has a `${{ }}` expression written into it; a value reaches a script
as an environment variable. It reads the files a line at a time, so it
refuses outright two forms it cannot follow (a step with a script written
as a flow mapping, and a script taken from an alias), and it does not see a
double-quoted script that spells the dollar or the braces as an escape, or
a `run` key written as a complex key. Each rule is run against a copy with one line changed and must
refuse it.

When this was written, `land.yml` and `hand-to-land.sh` had not run against
the forge: a workflow can be started only once it is on `main`. They have
now, for `release:skip`; the next section says what that showed and what is
still not observed.

## What the first landings showed (2026-12-23)

Steps 1 and 2 are on `main`. Three changes landed by `release:skip`, in
order: the workflow grants (`6f3636c`), step 1 (`0e82267`) and step 2
(`d60f840`). Each squash holds exactly the tree that was reviewed.

- **The first landing through `land.yml` was step 2's own.** Release run
  51234359977 (job `skip`) asked for landing run 51234397152, which read the
  forge, found the word and the live run, and merged. 46 seconds from the
  label to the merge.
- **Started by hand, `land.yml` refused.** Run 51233876885, pointed at a
  finished release run and a draft: `refused: #162 is a draft`, exit 3.
  That first run is also when the forge created the environment `approver`,
  with no rules.
- **Seen on the forge for the first time:** a run's `display_title` is its
  `run-name` (`land skip #162 <head> 51234359977.1`), and a change of base
  appears among a pull request's events as `base_ref_changed`.
- **The second identity approved nothing.** `APPROVER_TOKEN` was empty in
  every job (the landing run's log prints the name with nothing after it),
  so all three were merged by the workflow's own token and each PIR says
  `approval NONE`. That is the last limit above, seen. Step 3 puts a working
  token in the environment.
- **A landing closed the change stacked on it.** Step 1 was based on the
  branch of the workflow-grants change. That change's merge deleted its
  branch two seconds later, and the forge closed step 1's pull request
  instead of pointing it at `main` (its events: `base_ref_deleted`, then
  `closed`), although the repository also deletes head branches on merge as
  a setting. It was reopened by pushing the base branch back, reopening,
  changing the base and deleting the branch again; its head never moved.

  The fix is `change/retarget.sh`. Before a merge that deletes the branch,
  the open pull requests whose base is that branch are pointed at the base
  the change is landing on, and what was moved or left is said in a comment
  on the landing change at once, whether or not the landing then succeeds.

  - **Who moves them, and when.** In Actions, `change/land.sh`, for both
    verbs, with the workflow's own token: after every check has passed and
    before anything is approved or merged. For `release:skip` it first asks
    `change/unaffected.sh --check`, which answers the labeller's and the
    gates' questions and does nothing, so nothing is moved for a change that
    would be refused. The run is read again after the move, and for
    `release:skip` so is everything else that is read at that point.
    `land.sh` then tells `unaffected.sh` the move is made
    (`LAND_MOVED_STACKED=1`), so the second identity lists nothing and moves
    nothing. On the host, `unaffected.sh`, `release.sh` and `settle.sh` make
    the call themselves before their own merges, as whoever runs them.
  - **Nothing stacked, nothing asked.** The list of what is stacked is read
    first. If it is empty, which is nearly every landing, that one read is
    all, and no other question can stop the landing.
  - **What is not moved.** Nothing, if the landing branch may outlive the
    merge: it is the default branch, or the forge calls it protected, or a
    rule of type `deletion` applies to it. Three reads that any token with
    read access can make answer that, and they err toward not moving, widely:
    the forge calls a branch protected when any rule covers it, so under a
    ruleset that covers every branch nothing would ever be moved. Such
    children are left, and the branch delete closes them, as it closed
    every stacked pull request before this. This repository has no
    rulesets today. A pull request from `main` into the landing branch can
    never be pointed at `main`; it is named and left, and the branch delete
    closes it. So is a pull request from another repository that the forge
    will not move: anyone can open one here, and it must not be able to stop
    a release at its last step.
  - **What stops the landing.** A pull request of this repository that the
    forge will not move; a list that cannot be read; with something stacked,
    a read about the branch that fails; a list full of pull requests already
    left, which hides what is behind them; or more than ten lists of a
    hundred that each hold something new. That last one means someone who
    opens a pull request on the landing branch in time with each list can
    still stop a landing: it fails closed. Nothing is approved and nothing
    is merged. `land.sh`, `unaffected.sh` and `release.sh` exit 1, which is
    neither a person's refusal nor a verdict of the gates; `settle.sh` stops
    where its own failed merge stops, with 8. The message carries the
    forge's words and says: point it at `main` by hand, or close it.
  - **What the moved pull request looks like afterwards.** Every merge here
    is a squash, so the landed change reaches `main` as a new commit and the
    forge goes on listing its files as the stacked pull request's own: step
    1, pointed at `main` after the workflow-grants change was squashed,
    listed 57 files where its own work touched 49. `land.sh` reads that
    list. So until its author merges `main` into it, a moved pull request is
    refused where the change beneath it would have been: `release:start` if
    that change touched the process, `release:skip` if it touched the
    estate. Merging `main` in changes nothing of its own work (it also
    brings in whatever else `main` has gained) and makes the list its own.
    If the landing fails after the move, the stacked pull requests stay
    pointed at `main`, showing the unlanded change's commits too.

  `gates/land-test.sh` holds every case to this, whatever its outcome: one
  that lands moved exactly what was stacked, with the workflow's token,
  before the merge, and said so once, while the second identity listed and
  moved nothing; one with nothing stacked asked nothing about the branch;
  one that stops at the move left a record of what it had already moved;
  one refused for any other reason asked for no change of base at all.

  Two limits of this. `unaffected.sh --check` reads the gates with the
  workflow's token and the call that merges reads them again as the second
  identity; a read that fails only for the second identity is "gates not
  green" after the move has been made. And the three reads about the branch
  were tried with an admin's token, not with a workflow's: if one is refused
  to the workflow's token, a landing with something stacked stops, and one
  with nothing stacked is not affected.

Not observed on the forge when this section was written: `release:start`
through `land.yml` (`claim`, the two estates, then the `land` job handing
over); the jobs of an attempt when only failed jobs are re-run (if those
carried over are not listed, such a re-run is refused and the person says
the verb again); `change/retarget.sh` moving a real pull request, and that
one so moved survives the branch's deletion (relied on as documented); its
reads about a branch made with a workflow's token; and an approval and a
merge made with the second identity's token from the environment. The next
section says which of these has been seen since.

## What the next two landings showed (2026-12-23)

Two more changes landed later the same day, one by each verb.

- **The fix for stacked changes landed by `release:skip`** as `b3a3a5e`
  (#163): release run 51361833183, landing run 51361874137. `land.yml` runs
  `main`'s scripts, so this landing ran the `change/land.sh` from before the
  fix; the fix did not take part in its own landing.
- **`release:start` went through `land.yml` for the first time** (#164, one
  line of wording in one app page). Release run 51363417312, landing run
  51363692766. The label was added at 15:02:40Z; `claim` finished at
  15:03:03Z, `staging` at 15:03:23Z, `production` at 15:03:47Z, and the
  change was merged at 15:04:21Z as `6531b14`: 101 seconds from the word to
  `main`. The squash holds exactly the tree of the head, `ac1b9d2`. The PIR
  comment was posted and `release:started` was removed after the merge.
- **`change/retarget.sh` ran on the forge for the first time** in that
  landing. Nothing was stacked on the change. By the code, that is one read
  of the list with the workflow's token and nothing else; the script prints
  nothing in that case, so the run's log shows only that the landing went
  on, which it would not have done had the read failed.
- **The second identity still approved nothing.** `APPROVER_TOKEN` is still
  empty. Both changes were merged by the workflow's own token, and the
  second landing's log says `approval not recorded: no token`.

Still not observed on the forge: `change/retarget.sh` moving a real pull
request, and that one so moved survives the branch's deletion; its three
reads about a branch made with a workflow's token; the jobs of an attempt
when only failed jobs are re-run; and an approval and a merge made with the
second identity's token from the environment.
