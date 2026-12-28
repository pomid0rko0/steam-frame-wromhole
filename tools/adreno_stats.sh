#!/usr/bin/env bash
# What the Steam Frame's shader compiler (Mesa's ir3 in the Turnip driver, Adreno 750) makes of the
# app's shaders, without a headset: Godot runs tests/shader_programs.gd on Turnip over Mesa's "noop"
# drm-shim (no GPU, nothing is drawn), and ir3 prints each program's statistics. The same sources
# give the same report, line for line, so a diff of the reports of two worktrees shows what a change did.
# A line is a program the headset draws both eyes with: the shader's file, the stage ("vertex for
# binning" is the vertex shader once more, only for the places of the triangles in the tiles), then
#   instr (nops)     code size; nops are cycles the shader waits for a result
#   full regs        registers per pixel or vertex, in vec4: the fewer, the more waves
#   waves            how many waves of 64 (128) a core keeps at once (ir3's max_waves)
#   cat4             transcendental instructions (exp, log, sqrt, rcp, sin...)
#   cat5             texture-unit instructions (samples, derivatives)
#   loops
#   constants        vec4 of uniforms and numbers the program has at hand
#   code             the start of the machine code's hash: it differs if anything in the code does
# Code size is not what runs: a pixel runs one way through the branches, and as many rounds of a loop
# as it needs. The compute programs come last, by the names foveation.gd and zone_sections.gd build
# them under: under foveation, the headset's default, they work out the floor and the tail, and the
# floor's quad only samples their texture (floor_sample.gdshader).
# --paths: instead, the floor's fragment program for each path of a pixel's ray.
# --paths=name: only the named path from godot/tests/floor_paths.json.
# --full: also ir3's own lines, and Godot's generic "ubershader" programs, which draw while the
# specialised one is still compiling.
#   tools/adreno_stats.sh [--full] [--paths[=name]]
# It fails if a program Godot asked for is not in the log, or if the compiler got an array's index wrong
# in one, as it does (ir3_wrong_index.patch, which makes it say so). KEEP_LOG=file keeps the compiler's whole
# log. Timings are not measured: there is no GPU; the speed check in the headset (bench.gd) measures.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
FULL=""
MODE=app
FLOOR_PATH=""
for a in "$@"; do
	case $a in
		--full) FULL=1 ;;
		--paths) MODE=paths; FLOOR_PATH="" ;;
		--paths=?*) MODE=paths; FLOOR_PATH=${a#--paths=} ;;
		*) echo "unknown option '$a'. Usage: tools/adreno_stats.sh [--full] [--paths[=name]]" >&2; exit 2 ;;
	esac
done
[ -z "${KEEP_LOG:-}" ] || KEEP_LOG=$(realpath -m "$KEEP_LOG")
# The driver this tree's flake.nix names, whatever shell the tool was started from.
TURNIP=$(nix --extra-experimental-features "nix-command flakes" build --option warn-dirty false \
	--no-link --print-out-paths "$ROOT#turnip") || exit 2
test_tmp || exit 2
LOG=$TEST_TMP/log
DATA=$TEST_TMP/data    # a fresh user:// each run: Godot's pipeline cache would skip the compiler
mkdir "$DATA"
case $MODE in
	app) SCENE=res://tests/shader_programs.gd; ARGS=() ;;
	paths) SCENE=res://tests/floor_paths.gd; ARGS=(${FLOOR_PATH:+"$FLOOR_PATH"}) ;;
esac
cd "$ROOT/godot"
import_scripts || exit 2
# VK_ENABLE_PIPELINE_CACHE: Mesa's cache in memory would skip a program it has compiled already, as
# it has the app's by the time shader_programs.gd compiles them one by one.
( on_exit
  export XDG_DATA_HOME=$DATA MESA_SHADER_CACHE_DISABLE=true VK_ENABLE_PIPELINE_CACHE=false
  export FD_GPU_ID=750 MESA_VK_WSI_DEBUG=sw
  export VK_ICD_FILENAMES=$(echo "$TURNIP"/share/vulkan/icd.d/*.json) LD_PRELOAD=$TURNIP/lib/libfreedreno_noop_drm_shim.so
  export IR3_SHADER_DEBUG=fs,vs,cs,nocache
  godot_x "$LOG" 300 --path . --resolution 320x180 --render-thread safe -s "$SCENE" -- "${ARGS[@]}" ) &
wait "$!"
code=$?
[ -z "${KEEP_LOG:-}" ] || cp "$LOG" "$KEEP_LOG"
if [ "$code" != 0 ]; then
	echo "Godot exited with $code"
	# what went wrong, not what went well or leaked after the verdict
	grep -vE '^(MESA: info:|PASS |compiled )' "$LOG" | sed '/^FAILURES: /q; /^godot_x: /,$d' | tail -30
	sed -n '/^godot_x: /,$p' "$LOG"
	exit "$code"
fi >&2
grep -q "Turnip Adreno" "$LOG" || { echo "Godot did not run on Turnip:"; tail -20 "$LOG"; exit 1; } >&2
# What the driver calls itself, version and commit. tools/frame.sh reads the headset's alike.
name=$(grep -aom1 'Mesa [0-9][^(]*(git-[0-9a-f]*)' "$TURNIP/lib/libvulkan_freedreno.so")
echo "compiler: $name, for the headset's $(sed -n 's/^ *FRAME_DRIVER = "\(.*\)";$/\1/p' "$ROOT/flake.nix")"
python3 "$ROOT/tools/adreno_stats.py" "$LOG" "$MODE" "$FLOOR_PATH" "$FULL"
