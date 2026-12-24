# Lockdown: collaborators only

standard-change is public. Before this change, anyone with a GitHub account
could open a pull request, comment on one, or submit a review, and three
release checks read those without asking who wrote them:

- `change/evidence.sh latest` took the newest `<!-- observation v1 ... -->`
  marker from any commenter. `change/settle.sh` and `change/guard4.sh` act on
  that result.
- `change/guard4.sh` named any APPROVED review of the head as its approval.
- `change/review.sh` counted any APPROVED review of the head as confirmation.

This change filters all three by `author_association`. The approver token was
also checked: on main, ADR 0007 already moved it out of the jobs that run pull
request code, so this change leaves the workflows alone (C3).

Each control below has its validation steps and the expected result. The
Audit section at the end records what was run and what it showed.

## C1. Release checks read markers only from collaborators

Change: `evidence.sh latest` keeps a comment only when its
`author_association` is OWNER, MEMBER or COLLABORATOR, or its author is
`github-actions[bot]` (this repository's own workflows; fork runs get a
read-only token and cannot comment).

| step | command | expected |
|---|---|---|
| V1.1 | `./gates/observation-test.sh` | `guard4 outsider-marker refused`, 16/16 cases |
| V1.2 | run case `outsider-marker` against `evidence.sh` from main before this change | `authorized` (the case can see the hole) |
| V1.3 | for every PR with a marker, count markers kept by the new filter | kept = total (no real observation lost) |
| V1.4 | after merge, from an account with no write access, comment a pass marker for a test PR's head; run `./change/evidence.sh latest <pr> staging smoke` | that account is not the author printed; if C4 is on, GitHub refuses the comment first |

## C2. Reviews count only from collaborators

Change: `guard4.sh` and `review.sh` keep only APPROVED reviews whose
`author_association` is OWNER, MEMBER or COLLABORATOR.

| step | command | expected |
|---|---|---|
| V2.1 | `gh api repos/aygp-dr/standard-change/pulls/137/reviews --jq '<guard4 filter>'` | `aygp-dr` (the existing approval still counts) |
| V2.2 | list reviews on every PR whose author has no write access | none so far |
| V2.3 | after merge, an outside account approves a test PR's head; run `./change/guard4.sh <pr>` | `FAIL review APPROVED, but not of <sha>` |

## C3. The approver token never shares a runner with PR code (already on main)

No change here. Since ADR 0007, `land.yml` is the only workflow that names
`APPROVER_TOKEN`. It runs from `workflow_dispatch` in the `approver`
environment, checks out `main` with `persist-credentials: false`, and runs
`change/land.sh`, which asks GitHub whether each label's actor has write
access before it acts.

| step | command | expected |
|---|---|---|
| V3.1 | `grep -rn 'secrets.APPROVER_TOKEN' .github/workflows/` | one hit, in `land.yml` |
| V3.2 | read `land.yml`'s `land` job | `environment: approver`; checkout `ref: main`, `persist-credentials: false` |
| V3.3 | Settings > Environments > approver | deployment branches limited to `main`; `APPROVER_TOKEN` stored here, not as a repository secret |

## C4. Only collaborators can open pull requests, comment or review (setting)

Settings > Moderation options > Interaction limits > Limit to repository
collaborators. GitHub ends a limit after at most six months, so renew it.

| step | command | expected |
|---|---|---|
| V4.1 | `gh api repos/aygp-dr/standard-change/interaction-limits` | `"limit": "collaborators_only"` and an `expires_at` |
| V4.2 | from an account with no write access, open a PR or comment | GitHub refuses |

## C5. Fork PR workflows wait for approval (setting)

Settings > Actions > General > Approval for running fork pull request
workflows from contributors > Require approval for all external contributors.

| step | command | expected |
|---|---|---|
| V5.1 | `gh api repos/aygp-dr/standard-change/actions/permissions/fork-pr-contributor-approval` | `"approval_policy": "all_external_contributors"` |

## C6. Approver token scope (owner's account settings)

The approvals on record come from `aygp-dr`, which owns this repository, so a
classic token for it can do anything the owner can. Use a fine-grained token:
repository access `aygp-dr/standard-change` only; Contents read and write,
Pull requests read and write, Metadata read; an expiry of 90 days or less.
Store it only as the `APPROVER_TOKEN` secret of the `approver` environment.

| step | command | expected |
|---|---|---|
| V6.1 | the token's page in the second identity's developer settings | fine-grained, 1 repository, the three permissions, an expiry |
| V6.2 | `GH_TOKEN=<token> gh api repos/aygp-dr/other-repo` | 404 or 403 |

## Audit

Run 2026-12-16 against live repository data, and the tests again on
2026-12-24 on top of main `f1920e0`.

| step | result |
|---|---|
| V1.1 | 16/16 cases pass; `--selftest` still detects #16 |
| V1.2 | main's `evidence.sh` authorizes `outsider-marker`; on the old base, `evidence.sh latest 42 staging smoke` printed `pass baed821 drive-by-stranger` |
| V1.3 | 483 of 483 markers kept across every PR that has one (all from `aygp-dr` or `jwalsh`, both OWNER) |
| V2.1 | `aygp-dr` |
| V2.2 | 0 reviews from accounts without write access across 116 PRs |
| V3.1, V3.2 | as expected |
| repo history | no comments from accounts without write access other than `github-actions[bot]`; one outside PR (#123, dependabot) |
| V1.4, V2.3, V4, V5, V6, V3.3 | not run: they need settings or accounts this audit could not reach |
