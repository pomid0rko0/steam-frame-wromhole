#!/usr/bin/env bash
# Compare actual, compiled mesh/tail splits in private Godot projects. No exports.
# tools/repeats.sh [--radv|--lavapipe]   OUT: new directory, JOBS: CPU traces at once.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
case "$#:${1:-}" in
	0:|1:--radv|1:--lavapipe) ;;
	*) echo "usage: tools/repeats.sh [--radv|--lavapipe]" >&2; exit 2 ;;
esac
test_session "${1:-}"
if [[ -n ${OUT:-} ]]; then mkdir "$OUT"; else OUT=$(mktemp -d "$OUTS/repeats.XXXXXX"); fi
OUT=$(cd "$OUT" && pwd)
echo "repeats: $OUT"
git -C "$ROOT" describe --always --dirty > "$OUT/revision"
cd "$ROOT"
# Generate each layout through the same input as both shader languages and
# GDScript. Never patch the shaders or resize the running renderer's buffers.
PYTHONPATH=tools python3 - "$TEST_TMP" "$OUT" <<'PY'
import json
from pathlib import Path
import shutil
import subprocess
import sys
from export_inputs import snapshot

work, out = map(Path, sys.argv[1:])
inputs = json.loads(Path("godot/inputs.json").read_text())
baseline = inputs["layout"]["ZONE_IMAGES"]
limits = [baseline, 1, 8, 40]
if len(set(limits)) != len(limits):
    raise SystemExit("choose distinct mesh limits")
for k in limits:
    root = work / str(k)
    project = root / "godot"
    snapshot(Path("godot"), project)
    if k != baseline:
        inputs["layout"]["ZONE_IMAGES"] = k
        (project / "inputs.json").write_text(json.dumps(inputs))
        (root / "ref").mkdir()
        generator = root / "ref/inputs.py"
        shutil.copyfile("ref/inputs.py", generator)
        subprocess.run([sys.executable, generator], check=True)
(out / "limits").write_text(" ".join(map(str, limits)) + "\n")
PY
read -ra limits < "$OUT/limits"
export XDG_DATA_HOME=$TEST_TMP/import
for k in "${limits[@]}"; do
	"$GODOT" --headless --path "$TEST_TMP/$k/godot" --import > "$OUT/import-$k.log" 2>&1
done
# Opposite orders to expose drift. Read the eyes only on the first sweep.
for order in forward reverse; do
	for i in "${!limits[@]}"; do
		if [[ $order == reverse ]]; then i=$((${#limits[@]} - 1 - i)); fi
		k=${limits[i]}
		dir=$OUT/$order-$k
		mkdir "$dir"
		export XDG_DATA_HOME=$TEST_TMP/$order-$k
		shaders_in "$TEST_TMP/shaders" "$XDG_DATA_HOME"
		echo "$order K=$k"
		flags=("$order")
		if (( i == 0 )); then flags+=(baseline); fi
		if ! godot_x "$dir/run.log" 1200 --path "$TEST_TMP/$k/godot" --resolution 640x360 --disable-vsync \
				-s res://tests/repeats.gd -- "$dir" 60 2160 "${flags[@]}" ||
				grep -qE 'SCRIPT ERROR|SHADER ERROR' "$dir/run.log" || ! grep -qx 'FAILURES: 0' "$dir/run.log"; then
			tail -60 "$dir/run.log"
			exit 1
		fi
		grep '^Vulkan .*Using Device ' "$dir/run.log"
		shaders_out "$TEST_TMP/shaders" "$XDG_DATA_HOME"
	done
done
echo "captured $OUT"
OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 python3 -u tools/compare/repeats.py "$OUT"
