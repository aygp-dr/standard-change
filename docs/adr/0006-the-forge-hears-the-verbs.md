# ADR 0006: the forge hears the release verbs

Date: 2026-12-15. Status: accepted (owner: "split it"). The approval, the
merge and the tokens are superseded by ADR 0007 (2026-12-22): `release.yml`
names no secret and hands both acts to `land.yml` on `main`.

## Context

A person says `release:start`, `release:skip` or `release:end` with a label,
and until now nothing happened until someone ran `change/scheduler.sh` on a
host. On 2026-12-15 #144 sat with `release:skip` on it until a tick was run by
hand. The label is the whole interface; the act behind it should not depend on
somebody's terminal.

GitHub's hosted runners cannot reach the host estate (hydra, the mini), so not
every verb can move.

## Decision

`.github/workflows/release.yml` acts on the label event:

| verb | in Actions | what it does |
|---|---|---|
| `release:skip` | yes | handed to `land.yml` on `main` (ADR 0007), which waits for the gates and runs `change/unaffected.sh`: gates green, no `app:*`, approve, merge, PIR |
| `release:end`, not deployed | yes | `change/abort.sh`: closes the change `failed` |
| `release:end`, `production:healthy` | no | left on for the host's scheduler: settling measures the host estate |
| `release:start` | yes, on an ephemeral estate | below |

`release:start` in Actions deploys to an estate that exists for one job:

```mermaid
flowchart LR
  L[release:start] --> C[claim: consume the verb, on top of main, gates green]
  C --> S[staging job: ephemeral.sh staging]
  S --> P[production job: ephemeral.sh production]
  P --> M[land.yml on main: approve, merge this head, PIR]
  C -. refused .-> R[comment, release:started removed]
  S -. failed .-> A[abort.sh: closed failed]
  P -. failed .-> A
```

`change/ephemeral.sh` brings `apps/*`, the mock and the router up on one port
block inside the runner (as gate.yml's e2e job does), runs `gates/smoke.sh`,
and runs `gates/health.sh` against the head SHA. The GitHub environments
`staging` and `production` record the runs. It writes no `staging:*` or
`production:*` label: those are observations of the host estate, and guard 4
reads them as such.

One berth: every `release:start` run shares the workflow concurrency group
`berth`.

The host scheduler keeps working and is still the only path to the host
estate. A verb is consumed by whichever acts first.

## Consequences

- GitHub keeps one pending run per concurrency group: a third `release:start`
  while one runs and one waits cancels the waiting one. Ordering, windows and
  freezes belong to a release queue (`release:schedule`), not to this file.
- Tokens: with the `APPROVER_TOKEN` secret (the second identity), approval is
  recorded and the merge triggers `main-moved` and `trunk-audit`. Without it,
  the approval is recorded as refused and a merge by the default token
  triggers no other workflow. Since ADR 0007 only `land.yml` names that
  secret; `release:end` and a failed release are ended with the workflow's
  own token. (ADR 0008 ends the second sentence: without the token nothing
  is merged.)
- An Actions release is evidence that the build starts, serves and crawls
  clean. It is not evidence about the host estate, and the PIR says so.
- Guard 0 refuses a branch behind `main` instead of updating it: a push made
  with the default token would run no gates on the new head.
