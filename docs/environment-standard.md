# Environment standard: dev, staging, production

| | |
|---|---|
| status | **draft**: no repository has adopted it yet |
| applies to | any repository that serves a web interface, whether or not it has a real host |
| keywords | MUST, MUST NOT, SHOULD and MAY as in RFC 2119 |

One build is promoted through three environments, and only configuration differs between them. A repository with no real host runs the same flow against a **mock tier** of loopback instances, so promotion and end-to-end tests are real even when nothing is public.

```mermaid
flowchart LR
  B[build once: sha + digest] --> D[dev]
  D -->|gate green for sha| S[staging]
  S -->|staging smoke green for same sha + approval record| P[production]
  P -->|failure| R[re-promote previous sha]
```

## 1. Why

Each rule below answers a failure that happened in practice:

| incident | what went wrong | rule that prevents it |
|---|---|---|
| a build step hid a failed push | `echo "digest=$(build)"` reported success when the image push was refused; staging then ran the source tree instead of an image | §3 B2, B3; §6 G1 |
| deploys bypassed their own gate | an override flag meant for emergencies became the normal path, so the gate never decided anything | §6 G4 |
| main went straight to live | every merge deployed to production with no staging run for that build | §6 G2 |

## 2. Environments

| name | purpose | real-host URL pattern | mock-tier URL |
|---|---|---|---|
| `dev` | a developer's or agent's working copy; disposable | none, or `dev.<app>.<domain>` | `http://127.0.0.1:<dev port>` |
| `staging` | the build that is about to be production, measured | `staging.<app>.<domain>` | `http://127.0.0.1:<staging port>` |
| `production` | what users get | `<app>.<domain>` | `http://127.0.0.1:<production port>` |

- **E1.** These three names, exactly. No `prod`, `stage`, `qa` aliases in configuration, labels or records.
- **E2.** Staging and production MUST be separate instances: separate processes, separate ports or hosts, separate state.

## 3. The build

- **B1. Build once.** A build is identified by its commit sha, and by an image digest where there is an image. The same build moves dev → staging → production; production never rebuilds.
- **B2. A build that was not published does not exist.** Where a build is pushed to a registry, the pipeline reads the digest back from the registry before any environment may use it.
- **B3. Fail closed.** Capture a command's output before reporting it, so its failure fails the step (`d=$(build) && echo "digest=$d"`, never `echo "digest=$(build)"`). An empty or malformed build id MUST stop the deploy; there is no fallback to "whatever is in the working tree".
- **B4. Every environment says what it runs.** Every response carries a build header, `x-build: <sha>`, and `GET /health` returns `200` with a body naming the same sha. A deploy is not done until the environment's URL answers with the sha that was promoted.
  - **The names are fixed: `x-build` and `/health`, the same in every repository.** The reason is the test: one smoke suite, and one deploy check, can assert "the header `x-build` equals the sha I promoted, and `/health` names it" against any app without first reading that app's documentation. A per-app name (`x-<app>-build`, declared in the repository) keeps what already ships, and costs every suite and every tool a lookup that can be wrong or missing.
  - **An app that already ships its own names adds the standard ones; it need not remove its own.** A header such as `x-<app>-build`, or a path such as `/healthz`, MAY stay as an alias for whatever reads it today. The alias MUST carry the same sha, and tests assert the standard names only. Header names are case-insensitive (`X-Build` is `x-build`); the sha is the full commit sha, lower case.

## 4. What differs per environment: configuration only

- **C1.** Code is identical across environments. Behaviour that differs is selected by configuration read at start-up.
- **C2.** Per-environment configuration is limited to: feature-flag defaults, data directory, ports or hostnames, log level, external endpoints (real or mock), and the presence of dev-only tooling.
- **C3. Production proves absence.** Dev-only tooling (review notes, debug panels, seed endpoints, fixtures) MUST be absent in production, and the production smoke test MUST check that it is absent: a profile check that requests each dev-only route and requires `404`. Presence is not proved by not having looked.
- **C4.** State is separate per environment. In the mock tier, each environment has its own directory under the user's XDG state home (`$XDG_STATE_HOME/<app>/<env>/`), never a shared one.

## 5. The mock tier

For repositories with no real host. Staging and production are real processes, just not public.

- **M1.** Each environment is its own instance bound to `127.0.0.1`. Nothing listens on a wider address.
- **M2.** Ports come from a port registry, never from literals in code or docs, and the registry keeps dev, staging and production in separate ranges, so a port number tells you which environment it is.
- **M3.** Promotion in the mock tier is the same act as on a real host: stop the instance, start it on the promoted build, wait for B4, then run the smoke test. Running staging from a different checkout than production is fine; running it from the working tree is not (B1).
- **M4.** A repository MAY run the mock tier inside CI (start, smoke, stop within one job). Then the record of §7 is the only thing that persists.

## 6. Gates

- **G1. Into staging:** the repository's checks (lint, tests, its own gate) are green **for that sha**.
- **G2. Into production:** the staging smoke test is green **for the same sha**, and an approval record exists (a review, a label, a recorded decision: whatever the repository uses, as long as it is written down and names the sha).
- **G3. Rollback** is promotion of the previous production sha, through the same steps (B4, smoke). There is no separate rollback path.
- **G4. No standing override.** An emergency bypass, if one exists, MUST be recorded per use with who and why, and MUST NOT be the default path. A bypass used for routine deploys is a gate that decides nothing.

## 7. End-to-end tests

- **T1.** After every deploy or promotion, a Playwright smoke run goes against **that environment's URL**: the pages load, links resolve, the build header matches, and (production) dev-only routes are absent (C3).
- **T2.** The smoke suite has a known-bad fixture that MUST fail: a page or build that should be refused. A run in which the fixture passes produces no verdict.
- **T3.** Results are recorded with the build sha and the environment: in a CI job summary, a deployment record, or a PR comment.

## 8. Where the promotion record lives

The record of what each environment runs, and why, MUST live somewhere a later reader can find from the change itself:

- with a forge: deployment records on the forge's `staging` and `production` environments, linked from the pull request;
- without one: an append-only file in the repository's state directory (`$XDG_STATE_HOME/<app>/promotions.log`): timestamp, environment, sha, approver, smoke result.

## 9. Adoption

Maturity: an early repository MAY adopt the mock tier only (sections 2–5 and 7), with no gates beyond "checks green". Add §6 when something depends on main, or a second contributor arrives.

Checklist:

- [ ] `x-build` header and `/health` naming the sha, under those names; an older name kept only as an alias (B4)
- [ ] configuration read at start-up; dev-only tooling behind it (C1–C3)
- [ ] staging and production as separate loopback instances with ports from the registry and separate state (M1–M4)
- [ ] one script that promotes a sha to an environment and waits for it (M3, G3)
- [ ] Playwright smoke against each environment's URL, with a known-bad fixture (T1–T3)
- [ ] build step fails closed and reads the published digest back (B2, B3)
- [ ] promotion record (§8)
- [ ] gates G1–G2, and the override rule G4, once the repository is mature
