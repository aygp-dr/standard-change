#!/bin/sh
# simulate.sh <app> -- touch one deploy group so the labeller attaches app:<app>.
#
# THE TARGET EXISTED WITHOUT ITS SCRIPT. `gmake simulate` called this file,
# which had no history in git at all, and README's own testing procedure
# pointed at it for the release:start end-to-end run. Found by a cold review
# of the README on 2026-12-15; the first person to run the documented test
# would have hit "No such file or directory".
#
# WHAT IT TOUCHES. One line appended to apps/<app>/SIMULATED: a plain file
# that nothing in the app reads, inside the app's own labeller glob
# (apps/<app>/**). Appending, not overwriting, so every run is a diff.
#
# IT PROVES ITS EFFECT. The labeller's offline oracle (gates/labeller-test.py)
# is asked which labels that path earns, and the script fails unless the answer
# is exactly app:<app> plus the classification. A touch that quietly lands
# under no glob would otherwise look like success.
#
# It does not branch, commit or open a PR: what you do with the diff is yours.
#
# Exit: 0 touched and verified; 1 the labeller would not attach app:<app>;
#       2 usage or unknown app.
set -eu
cd "$(dirname "$0")/.."
app="${1:-}"
case "$app" in
  main|default) app=core ;;   # CLAUDE.md: main and default are aliases for core
  '') echo "usage: gmake simulate app=<$(ls apps | tr '\n' '|' | sed 's/|$//')>" >&2; exit 2 ;;
esac
[ -d "apps/$app" ] || { echo "refused: no deploy group apps/$app (groups: $(ls apps | tr '\n' ' '))" >&2; exit 2; }

path="apps/$app/SIMULATED"
printf '%s simulated change to %s -- harmless; exists so the labeller attaches app:%s\n' \
  "$(date -u +%FT%TZ)" "$app" "$app" >> "$path"

got=$(python3 - "$path" <<'PY'
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location("oracle", pathlib.Path("gates/labeller-test.py"))
oracle = importlib.util.module_from_spec(spec); spec.loader.exec_module(oracle)
print(" ".join(sorted(oracle.label_for(oracle.load_rules(), [sys.argv[1]]))))
PY
)
want_app="app:$app"
case " $got " in
  *" $want_app "*) ;;
  *) echo "FAIL: the labeller would give $path [$got], not $want_app" >&2; exit 1 ;;
esac
others=$(printf '%s\n' $got | grep '^app:' | grep -vx "$want_app" || true)
[ -z "$others" ] || { echo "FAIL: $path would also attach $others -- not a one-group change" >&2; exit 1; }

echo "touched $path"
echo "labeller (offline oracle) attaches: $got"
echo "next: commit it on a branch, open a PR, then say release:start"
