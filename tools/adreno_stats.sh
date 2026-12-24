#!/usr/bin/env bash
# What the Steam Frame's shader compiler (Mesa's ir3 in the Turnip driver, Adreno 750) makes of the
# renderer's shaders, without a headset: Godot runs tests/shots.gd on Turnip over the drm-shim
# (tools/env.sh, turnip), and ir3 prints each program's statistics. Per program:
#   instr (nops)     code size; nops are cycles the shader waits for a result
#   full regs        registers per pixel or vertex, in vec4: the fewer, the more waves
#   waves            how many waves of 64 (128) a core keeps at once (ir3's max_waves)
#   cat4             transcendental instructions (exp, log, sqrt, rcp, sin...)
#   cat5             texture-unit instructions (samples, derivatives)
# The fragment programs of more than a third of the biggest one's size: the biggest are the tail's
# (zone_tail.gdshader: its search for the first way into a body, per pixel of its sectors only;
# several, as Godot compiles each material's: a generic "ubershader" first, then the one
# specialised for the scene, which runs from then on, and its passes); the floor's (floor.gdshader)
# and Godot's own StandardMaterial3D's (the menu's and the gaze dot's) are a fraction of them, below
# the line. The vertex programs likewise: the bodies' (body.gdshaderinc). Code size is not what
# runs: a pixel runs one way through the branches, and as many rounds of a loop as it needs.
# --paths: the specialised program for each path of a floor pixel's ray.
# --paths=name: only the named path from godot/tests/floor_paths.json.
# --fov: instead, foveation's compute programs (foveation.gd: the eyes, the way out's table, the
# floor plain and coloured by gravity, the tail of the zone's bodies' images, with searches for
# balls and for cubes, general and just on the cylinder; tests/multiview_check.gd
# with fov), which work out the floor and the tail in the headset by default: the floor's quad then
# only samples their texture.
#   tools/adreno_stats.sh [--full] [--paths[=name] | --fov]      (--full: ir3's own lines too)
# KEEP_LOG=file keeps the compiler's whole log (on the Frame a file in the repository, which the host
# sees too). Needs the driver from tools/setup.sh (mesa-fd next to Godot). Timings are not measured:
# there is no GPU; the speed check in the headset (bench.gd) measures.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
FULL=""
MODE=scene
STAGES=fs,vs
FLOOR_PATH=""
for a in "$@"; do
	if [[ $a != --full && $MODE != scene ]]; then
		echo "choose one of --paths[=name] and --fov" >&2; exit 2
	fi
	case $a in
		--full) FULL=1 ;;
		--paths) MODE=paths ;;
		--paths=?*) MODE=paths; FLOOR_PATH=${a#--paths=} ;;
		--fov) MODE=fov; STAGES=cs ;;
		*) echo "unknown option '$a'. Usage: tools/adreno_stats.sh [--full] [--paths[=name] | --fov]" >&2; exit 2 ;;
	esac
done
[ -z "${KEEP_LOG:-}" ] || KEEP_LOG=$(realpath -m "$KEEP_LOG")
LOG=$(mktemp)
DATA=$(mktemp -d)    # a fresh user:// each run: Godot's pipeline cache would skip the compiler
SHOTS=$(mktemp -d)
trap 'rm -rf "$LOG" "$DATA" "$SHOTS"' EXIT
case $MODE in
	scene) SCENE=res://tests/shots.gd; ARGS=("$SHOTS/s") ;;
	paths)
		SCENE=res://tests/floor_paths.gd
		ARGS=()
		[ -z "$FLOOR_PATH" ] || ARGS=("$FLOOR_PATH")
		;;
	fov) SCENE=res://tests/multiview_check.gd; ARGS=("$SHOTS" 0 f+fov:app) ;;
esac
turnip "$DATA" || exit 2
cd "$ROOT/godot"
import_scripts || exit 2
# godot_x: Godot can hang in its own exit after the scene's last line (env.sh); everything this
# reads is in the log by then
( export XDG_DATA_HOME=$DATA "${TURNIP[@]}" MESA_SHADER_CACHE_DISABLE=true IR3_SHADER_DEBUG=$STAGES,nocache
  godot_x "$LOG" 300 --path . --resolution 320x180 -s "$SCENE" -- "${ARGS[@]}" )
code=$?
[ -z "${KEEP_LOG:-}" ] || cp "$LOG" "$KEEP_LOG"
[ "$code" = 0 ] || { echo "Godot exited with $code" >&2; grep -v 'MESA: info:' "$LOG" | tail -20 >&2; exit "$code"; }
if grep -qE "SCRIPT ERROR|SHADER ERROR" "$LOG"; then grep -E "SCRIPT ERROR|SHADER ERROR" -B8 -A3 "$LOG" | grep -v "MESA: info"; exit 1; fi
grep -q "Turnip Adreno" "$LOG" || { echo "Godot did not run on Turnip:"; tail -20 "$LOG"; exit 1; }
python3 "$ROOT/tools/adreno_stats.py" "$LOG" "$MODE" "$FLOOR_PATH" "$FULL"
