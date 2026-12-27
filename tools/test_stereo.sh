#!/usr/bin/env bash
# Stereo correctness through Godot's real multiview path (the one OpenXR uses), no headset:
# in each eye, what the app's renderer draws must coincide with what Godot's standard renderer
# draws at the same place, in the flat universe; in the curved zone, where Godot has nothing to
# compare with, with rays traced independently (tools/compare/curved.py: it also spoils each eye's
# background on purpose, and an eye whose spoiling goes unnoticed fails). Run it on every headset
# build's source (CLAUDE.md, the hard rule).
#   tools/test_stereo.sh            (GODOT=path/to/godot to override the binary, OUT=dir for images:
#                                    default a new one under .wt/.out each run, printed at the end;
#                                    JOBS=n renders at once; UNITS="..." only those of the suite's
#                                    parts, ALL_UNITS below; PART=n the parts of tools/stereo_parts.txt's
#                                    line n, CI's share of them among its machines)
#   tools/test_stereo.sh [--radv | --lavapipe]   compare drivers (default: automatic)
# --full is the exporter's contract: no selectors, fresh results and an explicit
# completion record in its private tree. A partial CI run must never create one.
# Exit status 0 only if every check passes.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
case "$#:${1:-}" in
	0:|1:--radv|1:--lavapipe|1:--full) ;;
	*) echo "usage: tools/test_stereo.sh [--radv | --lavapipe | --full]" >&2; exit 2 ;;
esac
if [ "${1:-}" = --full ]; then
	[ -z "${PART:-}${UNITS:-}" ] || { echo "full stereo required: unset PART and UNITS" >&2; exit 2; }
	unset OUT
fi
[ -x "$GODOT" ] || { echo "no Godot: run tools/setup.sh or set GODOT"; exit 2; }
test_session "${1:-}" || exit 2
LOGS=$TEST_TMP
OUT=${OUT:-$(mktemp -d "$OUTS/stereo.XXXXXX")} || exit 2
mkdir -p "$OUT" && OUT=$(cd "$OUT" && pwd) || exit 2
rm -f "$OUT"/*.png      # a render that fails must not leave the last run's picture to be judged
CMP=$ROOT/tools/compare
cd "$ROOT/godot" || exit 2
failed=0
import_scripts || exit 2

# The renders are independent Godot runs: they go in parallel, JOBS at a time (default: one per
# core; on the Frame tools/box.sh sets it), each with its own X display and its own user data, but
# Godot's shader cache shared (env.sh, shaders_in), then the comparisons run in order. A render that does not exit 0 within
# LIMIT seconds fails the suite; one that hangs in Godot's own exit after its verdict ends with that
# verdict (env.sh's godot_x).
JOBS=${JOBS:-$(nproc)}
[[ $JOBS =~ ^[1-9][0-9]*$ ]] || { echo "invalid JOBS: $JOBS" >&2; exit 2; }
# the suite's parts, each its renders with their verdicts: Godot's own ball (desktop), the headset's
# balls, cubes and beams (headset), each place of curved_check.gd's PLACES, where light is bent
# (crvN; crfN with foveation, as the headset has it by default; eyeN: as the headset's own eyes see it there, the head turning), each
# case of the stereo check scene with its floor lines and foveation (checkN), each case of the
# gravity view (gravityN), and whether curved.py and shares.py fail the eyes they must (spoiled)
PLACES=$(seq 0 27)
# on the video's throat, bodies' images thinner than foveation's texels: at A's fillet, rings round the way the eyes look, and
# in the throat sideways, rings running away from it; both with bodies in the curved zone and beyond it, seen through the lens
THIN="3 5"
ALL_UNITS="desktop headset $(for p in $PLACES; do echo crv$p crf$p; done) $(for p in $THIN; do echo eye$p; done) check0
check1 check2 check3 check4 check5 gravity0 gravity1 gravity2 gravity3 spoiled"
if [ -n "${PART:-}" ]; then
	# CI's share: every part on exactly one of its lines, or a part would go unchecked
	parts=$(grep -v '^#' "$ROOT/tools/stereo_parts.txt")
	[ "$(echo $parts | tr ' ' '\n' | sort)" = "$(echo $ALL_UNITS | tr ' ' '\n' | sort)" ] \
		|| { echo "tools/stereo_parts.txt does not hold every part exactly once: $(echo $ALL_UNITS)"; exit 2; }
	UNITS=$(sed -n "${PART}p" <<<"$parts")
	[ -n "$UNITS" ] || { echo "no line $PART in tools/stereo_parts.txt"; exit 2; }
	echo "part $PART: $UNITS"
fi
UNITS=$(echo ${UNITS:-$ALL_UNITS})
[ -n "$UNITS" ] || { echo "UNITS names no part: $(echo $ALL_UNITS)"; exit 2; }
for u in $UNITS; do
	[[ " $(echo $ALL_UNITS) " == *" $u "* ]] || { echo "no part $u: $(echo $ALL_UNITS)"; exit 2; }
done
want() { [[ " $UNITS " == *" $1 "* ]]; }
LIMIT=600
n=0
render() {   # part, a Godot test script, in the background; with TRACE a script of tools/compare that then traces the part's rays
	n=$((n + 1))
	while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n; done
	local i=$n unit=$1 trace=${TRACE:-}
	shift
	( on_exit
	  export XDG_DATA_HOME=$LOGS/data$i
	  t=$SECONDS
	  shaders_in "$SHADERS" "$XDG_DATA_HOME"
	  godot_x "$LOGS/$i.log" $LIMIT --path . "$@"
	  code=$?
	  echo "$code $unit $((SECONDS - t)) $*" > "$LOGS/$i.status"
	  [ $code != 0 ] || shaders_out "$SHADERS" "$XDG_DATA_HOME"
	  [ -z "$trace" ] || {
		# each eye in a process of its own, then their lines and one verdict
		t=$SECONDS
		traces=()
		for eye in left right; do
			# The two eyes and the other scenes already run concurrently. For
			# their three- and four-column products, keep BLAS from taking
			# every core again in each process (OpenMP and pthread builds).
			OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 \
				python3 "$CMP/$trace.py" "$OUT/$unit" $eye > "$LOGS/$unit.$eye" 2>&1 &
			traces+=("$!")
		done
		ok=1
		for pid in "${traces[@]}"; do wait "$pid" || ok=0; done
		echo $((SECONDS - t)) > "$LOGS/$unit.time"
		grep -vhxE "PASS|FAIL" "$LOGS/$unit.left" "$LOGS/$unit.right"
		[ "$ok" = 1 ] && grep -qx PASS "$LOGS/$unit.left" && grep -qx PASS "$LOGS/$unit.right" && echo PASS || echo FAIL
	  } > "$LOGS/$unit.cmp" 2>&1 ) &
}
verdict() {   # name, comparison command...
	local name=$1; shift
	local res; res=$("$@") || failed=1
	echo "--- $name"; echo "$res" | sed 's/^/    /'
	grep -q "^PASS$" <<<"$res" || failed=1
}

# curved.py takes the same few rays a texel as the game: whether they draw a thin ring whole, and still as the head turns, is
# shares.py's to say, on pictures of the headset's own size. The longest: first
for p in $THIN; do
	want eye$p && TRACE=shares render eye$p -s res://tests/curved_check.gd -- "$OUT/eye$p" $p eye
done
# where light is bent: at the start looking up at the lifted throat, level with it, at the curved
# zone's edge, in A's fillet, in the throat along it and sideways, out in B looking back, far off as
# a control, under the mouth looking up, and on a long throat in it sideways, at the start and in
# A's fillet, and in one without a cylinder (curved_check.gd's PLACES); first, as their rays, traced
# after each (tools/compare/curved.py, each eye on a core of its own), take longer than the other
# renders. The same with foveation (foveation.gd): another program draws the background, the bodies
# seen through the lens and those in the curved zone (foveation.gdshaderinc) by its texels, so every place again
for p in $PLACES; do
	want crv$p && TRACE=curved render crv$p -s res://tests/curved_check.gd -- "$OUT/crv$p" $p
	want crf$p && TRACE=curved render crf$p -s res://tests/curved_check.gd -- "$OUT/crf$p" $p fov
done
# a check that lets everything through passes every picture above: this one has it judge spoiled ones
if want spoiled; then    # not "want spoiled && (...) &": a shell of its own would wait round this one, and a signal end only that
	( on_exit
	  t=$SECONDS
	  ok=PASS
	  for one in test_curved test_shares; do
		OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 python3 "$CMP/$one.py" >> "$LOGS/spoiled.cmp" 2>&1 &
		wait "$!" || ok=FAIL
	  done
	  echo $ok >> "$LOGS/spoiled.cmp"
	  echo $((SECONDS - t)) > "$LOGS/spoiled.time" ) &
fi
if want desktop; then
	render desktop --resolution 960x1080 -s res://tests/desktop_sphere.gd -- "$OUT/dsk"
	render desktop --resolution 1280x720 -s res://tests/multiview_sphere.gd -- "$OUT/sph"
fi
if want headset; then
	render headset --resolution 640x360 --fixed-fps 60 -s res://tests/scene_eyes.gd
fi
# balls and turned cubes (the toys' kinds; multiview_hmd.gd's PLACES), and the hands' beams, drawn
# by the app against Godot's own where light goes straight (lens: the rest, left out); a case a run
for c in 0 1; do
	want headset || break
	render headset --resolution 640x360 -s res://tests/multiview_hmd.gd -- "$OUT" $c balls:hmd$c cubes:cub$c beams:bea$c
done
# the stereo check scene (multiview_check.gd, a case a run), also flying (cases 4 and 5): chk with the
# balls and the cube, pln the same floor lines without them; with foveated rendering on (foveation.gd:
# the floor coarser away from where the eyes look, the bodies as ever) fov and fpl, each case at its
# level, in case 1 with the eyes tracked looking off the middle (multiview_check.gd's FOV_LEVELS,
# FOV_GAZE), case 1 also with the coarse texels tinted, to look at
for c in 0 1 2 3 4 5; do
	want check$c || continue
	g="chk$c:app,lens,floor,domain,balls,cube,both pln$c+plain:app,floor,domain"
	[ $c -ge 4 ] || g="$g fov$c+fov:app,floor,domain,balls,cube,both$([ $c = 1 ] && echo ,zones) fpl$c+plain+fov:app,floor,domain,probe"
	render check$c --resolution 640x360 --fixed-fps 60 -s res://tests/multiview_check.gd -- "$OUT" $c $g
done
# the gravity view (main.set_gravity_view): the floor coloured by gravity (gra), then also the arrows
# (arr); with the balls and the cube, and without them (grp, arp)
for c in 0 1 2 3; do
	want gravity$c || continue
	render gravity$c --resolution 640x360 --fixed-fps 60 -s res://tests/multiview_check.gd -- "$OUT" $c \
		gra$c+gravity:app,lens,floor,domain,balls,cube arr$c+arrows:app,lens,floor,domain,balls,cube \
		grp$c+gravity+plain:app,floor,domain arp$c+arrows+plain:app,floor,domain
done
wait
if [ -n "$radv_gpu" ]; then grep -h '^Vulkan .*Using Device ' "$LOGS"/*.log | sort -u; fi
# a render that did not exit 0, with its verdict and no unexpected error (godot_x), fails the suite
for ((i = 1; i <= n; i++)); do
	f=$LOGS/$i.status
	read -r code _ _ args < "$f" || { echo "render $i did not finish"; failed=1; continue; }
	[ "$code" = 0 ] || { echo "render exit status $code: $args"; godot_report "${f%.status}.log" | head -20; failed=1; }
	grep -q "^godot_x: still in Godot's exit" "${f%.status}.log" && echo "render hung in Godot's exit after its verdict, killed: $args"
done

if want desktop; then
	verdict "desktop: the app's ball vs Godot's" python3 "$CMP/one_ball.py" "$OUT/dsk_app.png" "$OUT/dsk_mesh.png"
	verdict "Godot 'Native mobile' stereo: one ball, each eye" python3 "$CMP/one_ball.py" \
		"$OUT/sph_app_left.png" "$OUT/sph_mesh_left.png" "$OUT/sph_app_right.png" "$OUT/sph_mesh_right.png"
fi
for c in 0 1; do
	want headset || break
	verdict "simulated headset, case $c: balls, each eye" python3 "$CMP/silhouettes.py" "$OUT/hmd$c"
	verdict "simulated headset, case $c: turned cubes, each eye" python3 "$CMP/silhouettes.py" "$OUT/cub$c"
	verdict "simulated headset, case $c: the hands' beams, each eye" python3 "$CMP/silhouettes.py" "$OUT/bea$c" 2
done
for p in $PLACES; do
	want crv$p || continue
	verdict "simulated headset, place $p where light is bent: the background, balls and cubes against traced rays, every image, each eye" cat "$LOGS/crv$p.cmp"
done
for p in $PLACES; do
	want crf$p || continue
	verdict "simulated headset, place $p where light is bent, our own foveation: the same" cat "$LOGS/crf$p.cmp"
done
for p in $THIN; do
	want eye$p || continue
	verdict "the headset's own eyes, place $p, our own foveation: thin images whole, and still as the head turns" cat "$LOGS/eye$p.cmp"
done
want spoiled && verdict "the check of the places where light is bent: spoiled eyes, blind limits and empty views all fail" cat "$LOGS/spoiled.cmp"
for c in 0 1 2 3 4 5; do
	want check$c || continue
	verdict "simulated headset, case $c: stereo check scene (green on white, red and magenta)" python3 "$CMP/check_scene.py" "$OUT/chk$c"
done
for c in 0 1 2 3 4 5; do
	want check$c || continue
	verdict "simulated headset, case $c: floor lines, without the balls" python3 "$CMP/check_scene.py" "$OUT/pln$c" --floor-only
done
for c in 0 1 2 3; do
	want gravity$c || continue
	verdict "simulated headset, case $c: gravity view: the floor, with the balls and the cube" python3 "$CMP/check_scene.py" "$OUT/gra$c"
done
for c in 0 1 2 3; do
	want gravity$c || continue
	verdict "simulated headset, case $c: gravity view: the arrows, with the balls and the cube" python3 "$CMP/check_scene.py" "$OUT/arr$c"
done
for c in 0 1 2 3; do
	want gravity$c || continue
	verdict "simulated headset, case $c: floor lines, gravity view: the floor, without the balls" python3 "$CMP/check_scene.py" "$OUT/grp$c" --floor-only
done
for c in 0 1 2 3; do
	want gravity$c || continue
	verdict "simulated headset, case $c: floor lines, gravity view: the arrows, without the balls" python3 "$CMP/check_scene.py" "$OUT/arp$c" --floor-only
done
for c in 0 1 2 3; do
	want check$c || continue
	verdict "simulated headset, case $c: stereo check scene, foveation on (the floor's lines in the fovea)" python3 "$CMP/check_scene.py" "$OUT/fov$c" --fovea
done
for c in 0 1 2 3; do
	want check$c || continue
	verdict "simulated headset, case $c: floor lines in the fovea, without the balls, foveation on" python3 "$CMP/check_scene.py" "$OUT/fpl$c" --floor-only --fovea
done
# foveation moves nothing: where the eyes look the picture is the same as without it, and away
# from there, where the floor is softer, every pixel takes the colour worked out at its place (the
# probe), so the checks above in the fovea hold all over
pairs=""
for c in 0 1 2 3; do want check$c && pairs="$pairs chk$c:fov$c"; done
for c in 0 1 2 3; do want check$c && pairs="$pairs pln$c:fpl$c:probe"; done
[ -z "$pairs" ] || verdict "foveation: the fovea as without it, away from it the same colours, and every pixel of the floor from its own place, each eye" python3 "$CMP/fovea.py" "$OUT" $pairs

# what each part took, its renders' seconds (each from its start to its end, JOBS at once) and its
# traces': tools/stereo_parts.txt shares the parts out by these
echo
echo "seconds by part, renders+traces ($JOBS at once on $(nproc) cores):$(for u in $UNITS; do
	printf ' %s %s+%s' $u "$(cat "$LOGS"/*.status | awk -v u=$u '$2 == u { s += $3 } END { print s + 0 }')" \
		"$(cat "$LOGS/$u.time" 2>/dev/null || echo 0)"
done)"
echo "images: $OUT"
if [ $failed -eq 0 ]; then
	if [ "$UNITS" = "$(echo $ALL_UNITS)" ]; then echo "ALL PASS"; else echo "PASS, these parts only: $UNITS"; fi
	if [ "${1:-}" = --full ]; then
		[ "$n" -gt 0 ] && [ "$UNITS" = "$(echo $ALL_UNITS)" ] || exit 1
		mkdir -p "$ROOT/.wt" && echo "$UNITS" > "$ROOT/.wt/full-stereo" || exit 1
	fi
else
	echo "FAILED"
fi
exit $failed
