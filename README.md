<p align="center">
<img alt="spec 0.5" src="https://img.shields.io/badge/spec-0.5_establishing-blue">
<img alt="ITIL 4" src="https://img.shields.io/badge/ITIL_4-change_enablement-5b2d8e">
<img alt="TLA+" src="https://img.shields.io/badge/TLA%2B-negative_tested-2e7d32">
<img alt="gates" src="https://img.shields.io/badge/gate--selftest-negative_tested-2e7d32">
</p>

# What this is

A person says one of five labels on a pull request. A runner answers. Gates and guards decide everything else; nobody clicks deploy. Shown on four fixture apps (`core`, `plp`, `pdp`, `checkout`); `spec.org` governs; the why is in `docs/design-notes.org`.

# The proposal: five verbs

```mermaid
flowchart LR
    P(("person")) --> S["release:start"] & K["release:skip"] & E["release:end"] & H["release:hold"] & C["release:schedule"]
    S --> S1["staging → production → merge"]
    K --> K1["merge, no deploy"]
    E --> E1{"production<br/>serving it?"}
    E1 -->|yes| E2["settle → merge"]
    E1 -->|no| E3["close, no merge"]
    H --> H1["stay in staging,<br/>no auto-promotion"]
    C --> C1["book a window"]
```

| person says | means | runner answers | outcome |
|---|----|---|----|
| `release:start` | ship it | `release:started` | staging, then production automatically, then merge |
| `release:skip` | nothing to deploy | `release:skipped` | merge once gates are green; refused if the diff touches an app |
| `release:end` | stop now | `release:ended` | merge if production already serves it, otherwise close |
| `release:hold` | not to production yet | `release:held` | promotion refused until the person lifts it |
| `release:schedule` | go in a window | `release:scheduled` | a window is booked; start waits for it |

# The path to more control

Adopt one level at a time.

```mermaid
flowchart LR
    L0["<b>0 Base</b><br/>start · end · skip"] --> L1["<b>1 Acknowledged</b><br/>runner answers<br/>each verb"]
    L1 --> L2["<b>2 Held</b><br/>release:hold"]
    L2 --> L3["<b>3 Scheduled</b><br/>windows, freeze"]
    L3 --> L4["<b>4 Estate</b><br/>berth, guards,<br/>blue/green, emergency"]
    L4 -.-> L5["<b>5 Risk tiers</b><br/>reviewers by risk<br/>(proposed)"]
    style L4 fill:#bbf7d0,stroke:#15803d,color:#000
    style L5 stroke-dasharray: 5 5
```

| level | adds | you get | here |
|---|----|---|----|
| 0 Base | `start`, `end`, `skip`, a runner | say go, stop, nothing to deploy | built |
| 1 Acknowledged | participles (`started`, `ended`, `skipped`) | "is anything listening?" from the PR alone | partial: `started`, `ended` written; `skipped`, `held` not |
| 2 Held | `release:hold` | a person looks before production | built |
| 3 Scheduled | `release:schedule`, windows, freeze | change windows, freeze, lapsed slots reaped | windows built; `schedule` label only |
| 4 Estate | one staging berth, guards, `itil:*`, blue/green | cannot skip staging; production before merge | built |
| 5 Risk tiers | tier from the diff; 0 / 1 / 2 human approvals | low-risk changes ship without a reviewer | proposed |

# The flow, for a standard change

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Opened: labeller sets app and itil labels
    Opened --> Merged: skip, no app label, gates green
    Opened --> Staging: start, guards 0 and 1, berth claimed
    Staging --> Verified: guard 5, e2e, smoke, uat
    Verified --> Held: hold
    Held --> Verified: hold lifted
    Verified --> Production: guards 2, 4, 4b, promote.yml
    Production --> Merged: guard 5 on production, settle
    Production --> Merged: end
    Staging --> Closed: end before production
    Verified --> Closed: end before production
    Merged --> [*]: PIR posted, labels cleared
    Closed --> [*]: ended, with a closure code
```

# Guards

| guard | refuses when | where | exit |
|---|----|---|----|
| 0 up to date | branch behind `main` by a change that matters | `change/queue.sh` | 6 |
| 1 berth | another PR holds staging | `change/queue.sh` | 5 |
| 2 gates | CI jobs `gate-selftest`, `lint`, `test`, `e2e` not green on the head SHA | `promote.yml`, `preflight.sh` | 1 |
| 3 window | no booked window is open | `change/activate.sh` | 7 |
| 4 authorized | no approval, gate or observation on this head SHA | `change/guard4.sh` | 1 |
| 4b diverged | `main` moved under you by an app or hotfix change | `change/release.sh`, `settle.sh` (classes: `divergence.sh`) | 8 |
| 5 served | production is not serving the head SHA | `gates/health.sh` | 7 |
| 6 prod first | merge before production took it | `production-first.yml` | 1 |
| preflight | freeze (3), lock (2), calendar unreachable (4) | `gates/preflight.sh` | 2-4 |

# Who signs

| change | approval needed | by |
|---|----|---|
| `release:skip` | one, on the head SHA, after gates are green | second identity (`aygp-dr`) under a standing delegation |
| `release:start` | one, on the head SHA, before production (guard 4) | a reviewer; the second identity counts today |
| proposed: level 5 | low 0 · medium 1 · high 2 humans, tier from the diff | people; a bot never fills a human slot |

# Environments

```mermaid
flowchart LR
    W["worktree<br/>9000-9099"] --> T["team envs<br/>9100-9199<br/>cannot promote"]
    W -->|release:start| S["staging 9200<br/>one change at a time"]
    S --> P["production<br/>blue 9210 / green 9220<br/>front 9230"]
    P --> M["merge to main"]
    T -.-x P
    style S fill:#fde68a,stroke:#a16207,color:#000
    style P fill:#bbf7d0,stroke:#15803d,color:#000
```

The port number is the tier. Deploys go to FreeBSD jails (`targets/bastille`) or node processes (`targets/node`).

# Testing procedure

Prerequisites: `gmake`, `gh`, `jq`, node; Java and `tla2tools.jar` for `tla/check.sh`. Health and settle run on a host that can reach the estate (hydra), not on a GitHub runner.

| what | run | passes when |
|---|----|---|
| every gate can fail | `gmake gate-selftest` | each gate rejects its `fixtures/<gate>/fail/` input, then passes |
| the guards, formally | `tla/check.sh` | each guard off → TLC names its violated invariant; all on → no error |
| one app's gates | `gmake gate app=plp` | lint, test, e2e, smoke green |
| labels are modelled first | `gmake label-model` | every declared label appears in a model |
| the live PR state | `gmake pr-audit` | the five invariants hold on the forge |
| `release:skip`, end to end | PR touching docs only → add `release:skip` | `release.yml` hands it to `land.yml` on `main`, which merges once the gates are green; PIR (#145; ADR 0007) |
| `release:start` in Actions | `gmake simulate app=pdp` → PR → `release:start` | claim → ephemeral staging → ephemeral production → `land.yml` on `main` approves and merges (#146); ADR 0006, 0007 |
| the second identity lands only what the record supports | `gmake land-selftest` | one recorded change lands; each falsified fact is refused for its reason |
| `release:end`, not deployed | PR → `release:end` | `abort.sh` ends it `failed` (#147) |
| `release:start`, end to end | edit a file under `apps/pdp/` → PR (labeller adds `app:pdp`) → `release:start` → scheduler | staging → production → merge; PIR names the served SHA |
| roll back | `targets/<backend>/switch.sh` to the prior colour, then `./change/abort.sh <pr> "<reason>" --backed-out --to <sha>` | production serves `<sha>`; change closed `backed-out` |
| scenarios | `scenarios.org` | each scenario's expected outcome observed |

# Status

| part | state |
|---|----|
| `start`, `skip`, `hold`, gates, guards | built, run on hydra (FreeBSD 14.4) and macOS |
| `start`, `skip`, `end` heard by GitHub Actions | built (`release.yml`, ADR 0006); `start` deploys to an estate inside the runner; the approval and merge run from `main` (`land.yml`, ADR 0007) |
| `end` → merge when production serves it | built; not yet exercised end to end |
| `skipped`, `held`, `schedule` labels | exist on the forge; not yet written or read |
| verb/participle model | `tla/Grammar.tla`, on branch `agent/release-participles` |
| GitHub merge queue | unavailable: needs an organization-owned repository |
| container images by digest | designed, not built |
| risk tiers | proposed |

# Prior art

| project | same | different here |
|---|---|---|
| [github/branch-deploy](https://github.com/github/branch-deploy) | deploy to production before merge; deploy lock; refuses an out-of-date branch; roll back by deploying `main` | labels, not comments; a staging slot, change calendar, served-SHA check, negative-tested gates, docs-only path |
| [Atlantis](https://www.runatlantis.io/docs/command-requirements) | apply before merge; approval on an up-to-date branch; lock until merge | any deploy, not only Terraform |
| [ServiceNow Change Velocity](https://www.servicenow.com/docs/r/zurich/it-service-management/devops-change-velocity/dev-ops-change-acceleration.html), [JSM deployment gating](https://support.atlassian.com/jira-service-management-cloud/docs/use-deployment-gating-with-github) | ITIL change approval for a pipeline | driven from the PR, not a ticket |
| [Mergify](https://mergify.com/blog/how-we-formally-verified-our-merge-queue-with-tla-plus), [Aviator](https://dev.to/aviator_co/modeling-a-merge-queue-with-tla-2h10), [Hillel Wayne](https://www.hillelwayne.com/post/modeling-deployments/) | TLA+ models of a merge queue or a rollout | each rule is negative-tested: disabled, it must break its own invariant |

Longer survey: `research/history/`.

# Where things are

| path | what |
|---|----|
| `spec.org` | governing spec |
| `docs/design-notes.org` | the rationale and incidents behind each rule |
| `scenarios.org` | the test plan |
| `tla/`, `sim/` | formal model and simulator |
| `change/` | runner: scheduler, queue, settle, abort |
| `gates/` | lint, test, e2e, smoke, uat, preflight, health |
| `.github/workflows/` | gate, promote, deploy, merge-on-healthy |
| `apps/`, `router/`, `targets/` | fixtures, router, deploy backends |
