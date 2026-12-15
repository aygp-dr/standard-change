# REVIEW.md: storefront code review

> Workshop fixture. The shop is fictional; these are the review rules a team
> owning `apps/` would keep. `/code-review` reads this file. It reviews the app
> code, not the change process (`change/`, `gates/`, `tla/`), which has its own
> spec. Nothing here is enforced by a gate yet.

## The estate

| path | owns | blast radius |
|---|---|---|
| `apps/core` | home, `/cart`, static assets | one app |
| `apps/plp` | listing, `/search` | one app |
| `apps/pdp` | product page, add to cart | one app |
| `apps/checkout` | shipping, payment, confirm | one app, but money |
| `shared/oneui.js` | page chrome, `esc()`, estate | **every app** |
| `apps/*/routes.json` | routes, health path, journeys | router, labeller, e2e are generated from it |

## Always flag

| rule | why |
|---|---|
| Any value off the wire reaches HTML without `esc()` | We shipped a reflected XSS once (#13). Attribute context is the short path out. |
| A route added in code but not in `routes.json`, or the reverse | Router and e2e are generated from `routes.json`; the route will 404 in every real environment. |
| A hand-edited generated file (`router/`, `.github/labeler.yml`) | Edit `routes.json`, regenerate. |
| A response without `x-build-sha`, or a health route that is cached | Deploys verify the served SHA from that header. No header, no deploy. |
| Price arithmetic in floats, or a price formatted outside `money()` | One formatter, one place to get currency right. |
| A form that changes to POST, or a URL that stops being shareable | Gates and support both probe pages by URL. |
| A new dependency in any `package.json` | The apps have none. Adding one is a design decision, not a review nit. |
| Binding to anything but `127.0.0.1` by default | `BIND` exists for the one host that needs it. |
| A change to a page's journey without the e2e/UAT journey changing with it | `gmake uat` refuses a changed flow; the review should catch it first. |

## Risk tier (proposed, not enforced)

| tier | paths | reviewers |
|---|---|---|
| low | copy, styling, `apps/*/tests/` | none once the gates are green |
| medium | `apps/core`, `apps/plp`, `apps/pdp` code | one |
| high | `apps/checkout`, `shared/`, any `routes.json` | two |

Say the tier at the top of the review, from the paths in the diff.

## Skip

- Formatting and naming: no linter disagreement is a finding.
- Fixture copy and catalogue data in `apps/pdp/tests/fixtures/` unless it breaks a test.
- Colours (`BACKGROUND`): each app's colour is deliberate.
- Comments that explain a past incident: they are kept on purpose.

## Report

Findings first, most severe first, each with `file:line` and the input that
breaks it. No praise, no summary of the diff. If nothing survives, say "no
findings" and the tier.
