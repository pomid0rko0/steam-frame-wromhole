#!/usr/bin/env bash
# What the Steam Frame's shader compiler (Mesa's ir3 in the Turnip driver, Adreno 750) makes of the
# app's shaders, without a headset: Godot runs tests/shader_programs.gd on Turnip over the drm-shim
# (tools/env.sh, turnip), and ir3 prints each program's statistics. The same sources give the same
# report, line for line, so a diff of the reports of two worktrees shows what a change did.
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
# It fails on a program with more values at hand than a core has registers: the compiler keeps the rest
# in memory (ldp, stp), and on the headset such a program took ten times as long or more.
# Code size is not what runs: a pixel runs one way through the branches, and as many rounds of a loop
# as it needs. The compute programs come last, by the names foveation.gd and field_lines.gd build
# them under: foveation's work out the floor, the sky, the lens and the bodies in the curved zone, and
# the floor's quad only samples their texture (floor_sample.gdshader).
# --full: also ir3's own lines, and Godot's generic "ubershader" programs, which draw while the
# specialised one is still compiling.
#   tools/adreno_stats.sh [--full]
# It fails if a program Godot asked for is not in the log. KEEP_LOG=file keeps the compiler's whole
# log (on the Frame a file in the repository, which the host sees too). Needs the driver from
# tools/setup.sh (mesa-fd next to Godot). Timings are not measured: there is no GPU; the speed check
# in the headset (bench.gd) measures.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
FULL=""
for a in "$@"; do
	case $a in
		--full) FULL=1 ;;
		*) echo "unknown option '$a'. Usage: tools/adreno_stats.sh [--full]" >&2; exit 2 ;;
	esac
done
[ -z "${KEEP_LOG:-}" ] || KEEP_LOG=$(realpath -m "$KEEP_LOG")
test_tmp || exit 2
LOG=$TEST_TMP/log
DATA=$TEST_TMP/data    # a fresh user:// each run: Godot's pipeline cache would skip the compiler
mkdir "$DATA"
turnip "$DATA" || exit 2
cd "$ROOT/godot"
import_scripts || exit 2
# VK_ENABLE_PIPELINE_CACHE: Mesa's cache in memory would skip a program it has compiled already, as
# it has the app's by the time shader_programs.gd compiles them one by one.
# godot_x: Godot can hang in its own exit after the scene's last line (env.sh); the scene has waited
# for every program by then.
( on_exit
  export XDG_DATA_HOME=$DATA "${TURNIP[@]}" MESA_SHADER_CACHE_DISABLE=true VK_ENABLE_PIPELINE_CACHE=false
  export IR3_SHADER_DEBUG=fs,vs,cs,nocache
  godot_x "$LOG" 300 --path . --resolution 320x180 --render-thread safe -s res://tests/shader_programs.gd ) &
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
python3 "$ROOT/tools/adreno_stats.py" "$LOG" "$FULL"
