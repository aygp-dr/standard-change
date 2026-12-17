#!/bin/sh
# images.sh -- build once, promote by digest (ADR 0007).
#
# The risk this represents: what production runs must be byte-for-byte what
# staging proved. Rebuilding for production, or deploying by a tag that can
# move, breaks that silently -- the source sha matches and the bytes do not.
# So an image is built once per head, every deploy names it by digest, and
# the running container is checked against that digest, not against a tag.
#
# ghcr cannot make a tag immutable (ECR can). The rule stands in for the
# setting: a sha-<short> tag that already exists is never pushed again; the
# build answers with the digest that is already there.
#
#   build <short>            build and push sha-<short> unless it exists; prints the digest
#   run <digest>             start the estate container, router on 127.0.0.1:$BASE_PORT
#   stop                     stop it
#   verify <digest> <short>  the running container is that digest and that revision
#   promote <digest>         :production-previous := :production; :production := digest
#   previous                 the rollback target's digest (exit 1 if there is none)
#
# Exit: 0 ok; 1 not found; 3 verify failed; 2 usage.
set -eu
cd "$(dirname "$0")/.."
IMG="${IMAGE_REPO:-ghcr.io/aygp-dr/standard-change}"
NAME="estate-${CHANGE_ENV:-staging}"

digest_of() { docker buildx imagetools inspect "$1" --format '{{json .Manifest.Digest}}' 2>/dev/null | tr -d '"'; }

case "${1:-}" in
build)
  s="${2:?usage: images.sh build <short-sha>}"
  if d=$(digest_of "$IMG:sha-$s") && [ -n "$d" ]; then
    echo "sha-$s exists; not rebuilt" >&2
    echo "$d"
    exit 0
  fi
  docker build -q --build-arg BUILD_SHA="$s" -t "$IMG:sha-$s" . >&2
  docker push -q "$IMG:sha-$s" >&2
  d=$(docker image inspect "$IMG:sha-$s" --format '{{range .RepoDigests}}{{println .}}{{end}}' | grep "^$IMG@" | head -1 | cut -d@ -f2)
  [ -n "$d" ] || { echo "pushed sha-$s but no digest came back" >&2; exit 1; }
  # Print a digest only once the registry serves it: a release must never be
  # handed an image that exists on this runner alone.
  r=$(digest_of "$IMG@$d") || r=""
  [ "$r" = "$d" ] || { echo "registry does not serve $IMG@$d (got '${r:-nothing}')" >&2; exit 1; }
  echo "$d"
  ;;
run)
  d="${2:?usage: images.sh run <digest>}"
  : "${BASE_PORT:?BASE_PORT unset: source .env.ports first}"
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker run -d --rm --name "$NAME" -e BASE_PORT="$BASE_PORT" -e BLOCK="${CHANGE_ENV:-staging}" \
    -p "127.0.0.1:$BASE_PORT:$BASE_PORT" "$IMG@$d" >/dev/null
  echo "$NAME up from $IMG@$d on 127.0.0.1:$BASE_PORT"
  ;;
stop) docker rm -f "$NAME" >/dev/null 2>&1 || true ;;
verify)
  d="${2:?usage: images.sh verify <digest> <short>}"; s="${3:?usage: images.sh verify <digest> <short>}"
  running=$(docker inspect "$NAME" --format '{{.Image}}')
  want=$(docker image inspect "$IMG@$d" --format '{{.Id}}')
  rev=$(docker image inspect "$IMG@$d" --format '{{index .Config.Labels "org.opencontainers.image.revision"}}')
  rc=0
  [ "$running" = "$want" ] || { echo "verify: $NAME runs $running, not $IMG@$d ($want)" >&2; rc=3; }
  [ "$rev" = "$s" ] || { echo "verify: $IMG@$d is revision $rev, not $s" >&2; rc=3; }
  [ "$rc" = 0 ] && echo "verify: $NAME runs $IMG@$d, revision $s"
  exit $rc
  ;;
promote)
  d="${2:?usage: images.sh promote <digest>}"
  cur=$(digest_of "$IMG:production" || true)
  if [ -n "$cur" ] && [ "$cur" != "$d" ]; then
    docker buildx imagetools create -t "$IMG:production-previous" "$IMG@$cur" >/dev/null
  fi
  docker buildx imagetools create -t "$IMG:production" "$IMG@$d" >/dev/null
  echo "production := $IMG@$d${cur:+ (previous $cur)}"
  ;;
previous)
  d=$(digest_of "$IMG:production-previous" || true)
  [ -n "$d" ] || { echo "no :production-previous: nothing to roll back to" >&2; exit 1; }
  echo "$d"
  ;;
*) echo "usage: images.sh {build <short>|run <digest>|stop|verify <digest> <short>|promote <digest>|previous}" >&2; exit 2 ;;
esac
