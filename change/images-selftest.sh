#!/bin/sh
# Negative test for images.sh build, with a stub docker on PATH (no registry,
# no network). A denied push, and a push the registry never serves, must fail
# the release's build step; only a digest the registry serves may pass.
# Found by run 49673080429 (#154): the push was denied and the build step
# still passed, because `echo "digest=$(images.sh build ..)"` masked it.
set -eu
cd "$(dirname "$0")/.."
T=$(mktemp -d "${TMPDIR:-/tmp}/images-selftest.XXXXXX"); trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
cat > "$T/bin/docker" <<'STUB'
#!/bin/sh
D=sha256:1111111111111111111111111111111111111111111111111111111111111111
case "$1 $2" in
  "buildx imagetools") case "$4" in *@sha256:*) [ "$MODE" = ok ] && echo "\"$D\"" || exit 1;; *) exit 1;; esac;;
  "build -q") echo sha256:localimageid >&2;;
  "push -q") [ "$MODE" = deny ] && { echo "error from registry: denied" >&2; exit 1; }; exit 0;;
  "image inspect") echo "ghcr.io/aygp-dr/standard-change@$D";;
esac
STUB
chmod +x "$T/bin/docker"
# The build step exactly as release.yml runs it (bash -e).
step() { PATH="$T/bin:$PATH" MODE=$1 IMAGE_REPO=ghcr.io/aygp-dr/standard-change bash -ec '
  d=$(./change/images.sh build abc1234 2>/dev/null)
  case "$d" in sha256:*) ;; *) exit 1 ;; esac' ; }
fail=0
for m in deny ghost; do if step $m; then echo "FAIL $m: build step passed"; fail=1; else echo "ok   $m: build step fails"; fi; done
if step ok; then echo "ok   ok: build step passes"; else echo "FAIL ok: build step failed"; fail=1; fi
exit $fail
