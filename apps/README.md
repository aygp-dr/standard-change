# apps/: notes for storefront developers

> Workshop fixture. These four apps are a pretend storefront; this page is
> written for the pretend team that owns them. Changes here are how the
> change process gets exercised, so make them feel like real feature work.

## The apps

| app | serves | port offset | tests |
|---|---|---|---|
| `core` | home, `/cart`, static assets | 1 | `apps/core/tests/unit` |
| `plp` | listing, `/search` | 2 | `apps/plp/tests/unit` |
| `pdp` | product page, add to cart | 3 | `apps/pdp/tests/unit` |
| `checkout` | shipping, payment, confirm | 4 | `apps/checkout/tests/unit` |
| `shared/oneui.js` | chrome and `esc()` for all four | n/a | `shared/tests` |

Node, no dependencies. Each app's `routes.json` is its contract: routes,
health path, and the journeys e2e walks.

## Shipping a feature

```mermaid
flowchart LR
    S["spec it<br/>(spec-kit, optional)"] --> B["branch + code + tests"]
    B --> PR["PR: labeller adds app:*"]
    PR --> R["/code-review<br/>(REVIEW.md)"]
    R --> L["say release:start"]
    L --> D["staging, then production, then merged"]
```

1. **Spec it, if it's a feature.** Use [spec-kit](https://github.com/github/spec-kit)
   (`/speckit-specify`, `/speckit-plan`, `/speckit-tasks`) and put the spec in
   the PR description. A bug fix or a copy change doesn't need one.
2. **Change one app if you can.** The labeller adds `app:<name>` for each app
   you touch; `shared/` adds all four. `gmake simulate app=<name>` shows which
   label a path would get.
3. **Run the gates locally:** `gmake gate app=<name>` (lint, test, e2e, smoke).
4. **Open the PR, run `/code-review`.** It follows [`REVIEW.md`](../REVIEW.md),
   which also says the risk tier.
5. **Say `release:start`** when you want it live. The pipeline takes it
   from there; the [README](../README.md) shows the path and how to stop it.

## Feature ideas for practice PRs

| app | idea | touches |
|---|---|---|
| `pdp` | show "only N left" (adds a stock count to the catalogue) | `pdp` |
| `plp` | sort by price | `plp` |
| `core` | cart item count in the header | `core` (and `shared/` if the header lives there) |
| `checkout` | validate postcode format | `checkout`, high tier |
| `shared` | dark mode | all four, high tier |
