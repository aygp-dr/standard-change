#!/bin/sh
# ephemeral.sh <staging|production> -- bring the estate up at this checkout's
# HEAD inside the current machine, smoke it, check it serves HEAD, take it down.
#
# This is release.yml's estate. GitHub's hosted runners cannot reach hydra or
# the mini, so an Actions release deploys to an estate that exists for the
# length of one job: every app in apps/*, the mock, and the router, on one
# port block, exactly as gate.yml's e2e job brings them up. The GitHub
# environment of the same name (environment: staging|production in the
# workflow) is the record of the deployment; this script is the deployment.
#
# What it is evidence of: this tree starts, a browser-shaped crawl finds no
# broken links (gates/smoke.sh), and every route answers 200 with x-build-sha
# equal to HEAD (gates/health.sh). What it is NOT evidence of: anything about
# hydra's estate, which keeps its own observations. Nothing here passes --pr,
# so no staging:* or production:* observation label is written: guard 4 reads
# those as facts about the real estate (gate.yml, the contract-gate comment).
#
# With IMAGE_DIGEST set, the estate is that image (change/images.sh run), not
# this checkout's tree, and a third check is added: the running container is
# that digest and its revision label is HEAD (ADR 0007). Production is handed
# the digest staging proved; it never builds.
#
# Exit: 0 healthy; 1 smoke failed; 7 health failed; 5 never came up;
#       3 the container is not the image it was handed; 2 usage.
set -eu
env="${1:?usage: ephemeral.sh <staging|production>}"
case "$env" in staging | production) ;; *)
  echo "usage: ephemeral.sh <staging|production>" >&2
  exit 2
  ;;
esac
cd "$(dirname "$0")/.."

PORTS_REGISTRY="${PORTS_REGISTRY:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ephemeral-ports-$env.tsv}"
export PORTS_REGISTRY
./router/generate.sh >/dev/null
./change/ports.sh alloc >/dev/null
trap './change/ports.sh stop >/dev/null 2>&1 || true; CHANGE_ENV="$env" ./change/images.sh stop; ./change/ports.sh free >/dev/null 2>&1 || true' EXIT INT TERM
# shellcheck source=/dev/null
. ./.env.ports
if [ -n "${IMAGE_DIGEST:-}" ]; then
  CHANGE_ENV="$env" BASE_PORT="$BASE_PORT" ./change/images.sh run "$IMAGE_DIGEST"
else
  ./change/ports.sh run-apps
fi
url="http://127.0.0.1:$BASE_PORT"
sha=$(git rev-parse --short HEAD) # the same spelling ports.sh hands BUILD_SHA

n=0
until curl -fsS -o /dev/null --max-time 2 "$url/" 2>/dev/null; do
  n=$((n + 1))
  if [ "$n" -ge 30 ]; then
    echo "$env never answered on $url after 30s" >&2
    tail -n 5 .run/*.log >&2 2>/dev/null || true
    exit 5
  fi
  sleep 1
done
echo "== $env up: $url, sha $sha"

echo "== smoke"
CHANGE_ENV="$env" ./gates/smoke.sh "$url" || exit 1
echo "== health"
./gates/health.sh "$url" "$sha" || exit 7
if [ -n "${IMAGE_DIGEST:-}" ]; then
  echo "== image"
  CHANGE_ENV="$env" ./change/images.sh verify "$IMAGE_DIGEST" "$sha" || exit 3
fi
echo "== $env healthy on $sha (ephemeral: this machine, this job)"
