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
review. Nothing but the contents of the branch decided what ran with that
token.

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
before it starts, and no workflow on a branch can read the token.

`land.yml` can be started by anyone who can start a workflow, a workflow on a
branch included, with any pull request number. So `change/land.sh` believes
nothing it is passed and reads each fact from the forge:

| it requires | read from |
|---|---|
| the run is on `main` | the run's own ref |
| the change is open, not a draft, from this repository, to `main`, and still at the head named | the pull request |
| a person who may write here said the word | the label events: the actor is a person's account, and its role is write or admin |
| all four gates are green on that head, reported by the app that runs the workflows | `change/gates.sh` |

and for `release:start`, where a run in Actions vouches for the estates:

| it requires | read from |
|---|---|
| the run is `release.yml`, started by this change's label event, by the person who said the word, on this head and branch | the workflow run |
| `claim`, `staging` and `production` each succeeded, once, in the attempt named | the run's jobs at that attempt |
| the change alters nothing under `.github/`, `change/` or `gates/` | the pull request's files |

The last row is the one that changes what a person can do. A release run
executes the pull request's own copy of the workflow and the scripts, so a
change to the process vouches for itself. Such a change is what the labeller
calls `control-plane`; it lands by `release:skip`, on a person's word and the
gates, and a change that mixes it with an app is split. Among the last 200
commits on `main`, 29 changed `apps/` or `shared/`, and one of those also
touched those paths.

`change/gates.sh` is the one read of the gates. It returns the latest result
per gate, counts a check run only from the app that runs this repository's
workflows (`GATE_APP_ID`, 15368 on github.com) and a `local/` status only
from a person's account, and reads every page. `guard4.sh` now also requires
all four gates to be present; it used to count how many were not green, and
with none reported that count was zero.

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
   put the token there, delete the repository secret.

Until step 3 the token is still a repository secret and step 2 protects
nothing by itself; it only makes step 3 possible without stopping releases.

## Consequences

- A release in Actions is two runs: the one on the pull request, and the
  landing on `main`. The first waits for the second and is red if it was
  refused, so the existing `failed` job still ends the release.
- A change that alters the process and an app cannot be released in Actions
  as one change.
- `release:skip` is a person's word about a change that no run vouches for.
  `land.sh` checks who said it and that the gates are green; it cannot check
  that the gates a process change ran are the gates `main` would have run.

## What this does not establish

Every workflow in a repository acts as the same app. A workflow on any
branch that grants itself `checks: write` can post four green gates on any
commit, and they carry the pinned app id. A person's word on the pull
request is still required, and for `release:start` a real release run on
that head; but the gates themselves can be forged from inside the
repository. Closing that needs the gates reported by an identity a branch
cannot assume, or a rule on `main` that GitHub enforces.

The role check does not tell a person from an agent using a person's
account.

## Checked

`gates/land-test.sh`: one recorded change that both verbs land, and 37 cases
that each change one fact and must be refused for the reason named. Each
check in `change/land.sh` was also removed in turn (twelve of them); the
suite failed every time.
`--selftest` asks for the opposite of every case and requires all to fail.
`gates/observation-test.sh` gained four cases for who reported the gates.
With step 2 the suite also reads the workflow files: no workflow a pull
request can start names a secret; `land.yml` is started by
`workflow_dispatch` alone, names the environment `approver`, and takes its
inputs as environment variables. Each rule is run against a copy with one
line changed and must refuse it.
Not run before step 1 merged: `land.yml` itself. A workflow can be started
only once it is on `main`.
