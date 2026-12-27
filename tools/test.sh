#!/usr/bin/env bash
# The Godot tests, godot/tests/<name>_test.gd, each with the flags its header gives (its line
# "##   godot <flags> -s res://tests/<name>_test.gd"), up to JOBS at a time (default: one per core; on the
# Frame tools/box.sh sets it), each with private user data and each render its own X display. Only
# the shader cache is shared (env.sh, shaders_in). Report a line per test, with what failed.
#   tools/test.sh                  all of them
#   tools/test.sh grab walking_xr  those named
#   tools/test.sh [--radv | --lavapipe] [names...]  compare drivers (default: automatic)
# Exit status 0 only if each one makes a check, reaches its verdict with none failed and prints no
# unexpected error line (one that hangs in Godot's own exit after its verdict ends with that verdict:
# env.sh's godot_x). Whole logs in
# $OUT/<name>.log (OUT default: a new directory under .wt/.out each run, printed at the end; env.sh
# deletes it a day later). The stereo and OpenXR tests are tools/test_stereo.sh and
# tools/test_openxr.sh.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
[ -x "$GODOT" ] || { echo "no Godot: run tools/setup.sh"; exit 2; }
driver=
case ${1:-} in --radv|--lavapipe) driver=$1; shift ;; esac
cd "$ROOT/godot"
names=("$@")
if [ ${#names[@]} = 0 ]; then
	# the longest first, or one of them is left running alone at the end
	names=(bench capacity tail_cost grab scene_mcp)
	names+=($(ls tests/*_test.gd | sed 's#^tests/##; s#_test\.gd$##' | grep -vxF "$(printf '%s\n' "${names[@]}")"))
fi
[ ${#names[@]} -gt 0 ] || { echo "no tests in godot/tests"; exit 2; }
LIMIT=900    # s a test may run
# every test's flags before any starts: a name that is wrong stops the run with none left running
declare -A flags_of
# length checks the worst frame's script time against a real-time budget. Run it
# alone before another Godot can compete for the CPU, and reuse its shader cache.
serial=()
parallel=()
renders=0
for t in "${names[@]}"; do
	f=tests/${t}_test.gd
	[ -f "$f" ] || { echo "no godot/$f"; exit 2; }
	line=$(grep -m1 -E "^##\s+godot .*-s res://$f" "$f") || { echo "godot/$f: no run line in its header"; exit 2; }
	flags=${line#*godot }
	flags=${flags%%-s res://*}
	if [ "$t" = length ]; then serial+=("$t"); else parallel+=("$t"); fi
	flags_of[$t]=${flags//--path . /}
	[[ " $flags " == *" --headless "* ]] || renders=1
done
# No Vulkan probe for a purely headless selection.
if [[ -z $driver && $renders = 0 ]]; then driver=--lavapipe; fi
test_session "$driver" || exit 2
DATA=$TEST_TMP
import_scripts || exit 2
OUT=${OUT:-$(mktemp -d "$OUTS/tests.XXXXXX")}; mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
JOBS=${JOBS:-$(nproc)}
i=0
for t in "${serial[@]}" "${parallel[@]}"; do
	f=tests/${t}_test.gd
	flags=${flags_of[$t]}
	while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n; done
	i=$((i + 1))
	(
		on_exit
		start=$SECONDS
		export XDG_DATA_HOME=$DATA/$t
		shaders_in "$SHADERS" "$XDG_DATA_HOME"
		godot_x "$OUT/$t.log" $LIMIT --path . $flags -s "res://$f"
		code=$?
		echo "$code $((SECONDS - start))" > "$DATA/$t.status"
		[ $code != 0 ] || shaders_out "$SHADERS" "$XDG_DATA_HOME"
	) &
	if (( i <= ${#serial[@]} )); then wait; fi
done
wait
failed=0
for t in "${names[@]}"; do
	# no status: something killed the job itself
	read -r code secs < "$DATA/$t.status" || { code=none secs=?; }
	hung=$(grep -q "^godot_x: still in Godot's exit" "$OUT/$t.log" && echo ", hung in Godot's exit after its verdict: killed")
	if [ "$code" = 0 ]; then
		echo "PASS $t (${secs} s, $(grep -c "^PASS " "$OUT/$t.log") checks$hung)"
		continue
	fi
	failed=1
	case $code in
		124) echo "FAIL $t: still running after $LIMIT s" ;;
		*) echo "FAIL $t: exit status $code (${secs} s)" ;;
	esac
	godot_report "$OUT/$t.log" | grep -v '^$' | head -20 | sed 's/^/    /'
done
if [ -n "$radv_gpu" ]; then
	for t in "${names[@]}"; do grep '^Vulkan .*Using Device ' "$OUT/$t.log"; done | sort -u
fi
echo "logs: $OUT"
exit $failed
