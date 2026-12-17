# ADR 0007: release:schedule books a window; production runs the digest staging proved

Date: 2026-12-15. Status: proposed (owner chose "build with ghcr", hq 20261215-174242-95423).

## Context

ADR 0006 moved `release:start` into Actions with one berth: a concurrency
group. A group keeps one running and one pending run, and a third arrival
cancels the pending one, so it is a mutex, not a queue. The queue this repo
already has is the change schedule (`change/schedule.sh`: booking order,
freezes, first fit behind the last open window, ADR 0003), but it lived in a
git ref on one host, which a hosted runner cannot read.

The ephemeral estate also ran the head's source tree directly. Nothing showed
that production ran the same bytes staging proved, and there was no rollback
target.

GitHub's merge queue is not available (the repo is owned by a personal
account), and it tests a future main rather than deploying before the merge.
`sim/queue_sim.py` models it anyway and holds the rules this design keeps:
one release at a time, rollback on failure, nothing starts while production
differs from main.

## Decision

**One calendar, on the forge.** `refs/idp/schedule` is pushed to origin. With
`SCHEDULE_REMOTE` set, `schedule.sh` takes the forge's copy before every
operation and writes each change as a commit pushed with `--force-with-lease`.
GitHub enforces the lease on the server: a stale one is refused as
`stale info` (observed on #152). An unreachable forge exits 4, which blocks.

**The verb.** `release:schedule` is a person's request for the next window.
`schedule.yml` books it (`schedule.sh block`), consumes the label and answers
with `release:scheduled`. The drain (cron every ten minutes, on dispatch, and
when a release ends) starts the window covering now. It never adds
`release:start`, because that label belongs to a person.

```mermaid
flowchart LR
  L[release:schedule] --> B[schedule.yml book: block behind last open window]
  B --> S[(refs/idp/schedule on origin)]
  C[cron / dispatch / release end] --> D[drain.sh]
  S --> D
  D -->|window open, floor met, no freeze| R[release.yml dispatch pr + window]
  D -->|end passed / too little left| X[close expired]
  D -->|freeze, not emergency| F[close refused-freeze]
  R --> K[claim: up to date, gates green]
  K --> I[build once: ghcr sha-short]
  I --> ST[staging runs digest]
  ST --> P[production runs digest]
  P --> M[promote :production, merge, or restore]
  M --> Z[close window always]
```

**Build once, promote by digest.** `release.yml` builds the head into one image
(the four apps, the mock and the router, started by `change/estate.mjs`) and
pushes `ghcr.io/aygp-dr/standard-change:sha-<short>`. Staging and production
run `@<digest>`; production never builds. `ephemeral.sh` with `IMAGE_DIGEST`
checks three things: smoke, health (`x-build-sha` = HEAD), and that the running
container is that digest with that revision label. `:production` moves only
after production is healthy, with `:production-previous` as the rollback
target. If the merge is then refused, `:production` is put back, so the tag
never names a build that main doesn't contain.

## Consequences

- ghcr cannot make tags immutable (ECR can), so `images.sh build` refuses to
  push a `sha-` tag that already exists and answers with its digest instead.
- New dependencies, approved: the `node:22-alpine` base image (pinned by
  digest), a ghcr package, and `packages: write` on the build and production
  jobs. A new package starts private. Making it public cannot be undone, and
  that choice is the owner's.
- Cron runs late and may drop runs. `DRAIN_FLOOR_MIN` (8) lets a window lapse
  when too little of it is left, rather than starting a release that cannot
  finish. There is no reslotting (ADR 0003); the person books again.
- `groups.sh` reads `app:*` labels. While the labeller is down, booking refuses
  a PR without them and says how to declare them by hand (`labeler:skip`).
- The hydra scheduler must set `SCHEDULE_REMOTE=origin` or it keeps a second
  calendar. Its first write migrates its local history to the forge.
- `release:schedule` is modelled in `sim/label_sim.py` and `tla/Labels.tla`
  (rule ScheduleBooks) before this workflow lands (ADR 0005).
- The production job holds `APPROVER_TOKEN` and runs the head's scripts, so
  anyone with push can reach the token. See the lockdown research (C6, C7):
  make the token a fine-grained production-environment secret and add a
  required reviewer.
