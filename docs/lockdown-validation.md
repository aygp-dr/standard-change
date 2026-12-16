# Lockdown: collaborators only

standard-change is public. Before this change, anyone with a GitHub account
could open a pull request, comment on one, or submit a review, and three
release checks read those without asking who wrote them:

- `change/evidence.sh latest` took the newest `<!-- observation v1 ... -->`
  marker from any commenter. `change/settle.sh` and `change/guard4.sh` act on
  that result.
- `change/guard4.sh` named any APPROVED review of the head as its approval.
- `change/review.sh` counted any APPROVED review of the head as confirmation.

Separately, `release.yml` put `APPROVER_TOKEN` in the env of the job that runs
the pull request's own code (`change/ephemeral.sh production`).

Each control below has its validation steps and the expected result.
"Audit" records what was run on 2026-12-16 and what it showed.

## C1. Release checks read markers only from collaborators

Change: `evidence.sh latest` keeps a comment only when its
`author_association` is OWNER, MEMBER or COLLABORATOR, or its author is
`github-actions[bot]` (this repository's own workflows; fork runs get a
read-only token and cannot comment).

| step | command | expected |
|---|---|---|
| V1.1 | `./gates/observation-test.sh` | `guard4 outsider-marker refused`, 11/11 cases |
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

## C3. The approver token never shares a runner with PR code

Change: `release.yml` moves approve, merge and the PIR into a new `approve`
job that checks nothing out and runs only `gh`. `production` no longer has
`APPROVER_TOKEN`, and its checkout keeps no credentials. `failed` also
watches `approve`.

| step | command | expected |
|---|---|---|
| V3.1 | parse `release.yml`; list jobs whose env reads `secrets.APPROVER_TOKEN` and what each checks out | `skip`, `end`, `failed` (check out main) and `approve` (checks out nothing); never `claim`, `staging` or `production` |
| V3.2 | next `release:start` run | jobs claim, staging, production, approve; approve has no checkout step |
| V3.3 | `gh api repos/aygp-dr/standard-change/actions/secrets` | `APPROVER_TOKEN` listed, with its `updated_at` |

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
Store it only as the repository secret `APPROVER_TOKEN`.

| step | command | expected |
|---|---|---|
| V6.1 | the token's page in the second identity's developer settings | fine-grained, 1 repository, the three permissions, an expiry |
| V6.2 | `GH_TOKEN=<token> gh api repos/aygp-dr/other-repo` | 404 or 403 |
