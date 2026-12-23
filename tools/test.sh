#!/usr/bin/env bash
# The Godot tests, godot/tests/<name>_test.gd, each with the flags its header gives (its line
# "##   godot <flags> -s res://tests/<name>_test.gd"), up to JOBS at a time (default: one per core; on the
# Frame tools/box.sh sets it), each with its own X display and user data, but Godot's shader cache
# shared (env.sh, shaders_in); then a line per test, with what failed.
#   tools/test.sh                  all of them
#   tools/test.sh grab walking_xr  those named
#   tools/test.sh [--radv | --lavapipe] [names...]  compare drivers (default: automatic)
# Exit status 0 only if each one exits 0 with no script or shader error (one that hangs in Godot's own
# exit after its verdict ends with that verdict: env.sh's godot_x). Whole logs in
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
[ ${#names[@]} -gt 0 ] || names=($(ls tests/*_test.gd | sed 's#^tests/##; s#_test\.gd$##'))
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
	d=$(x_display 500)   # its own X display (xvfb-run -a races when several start at once)
	(
		start=$SECONDS
		export XDG_DATA_HOME=$DATA/$t
		shaders_in "$DATA/shaders" "$XDG_DATA_HOME"
		godot_x $d "$OUT/$t.log" $LIMIT --path . $flags -s "res://$f"
		code=$?
		echo "$code $((SECONDS - start))" > "$DATA/$t.status"
		free_display $d
		[ $code != 0 ] || shaders_out "$DATA/shaders" "$XDG_DATA_HOME"
	) &
	if (( i <= ${#serial[@]} )); then wait; fi
done
wait
failed=0
for t in "${names[@]}"; do
	read -r code secs < "$DATA/$t.status"
	errors=$(grep -E "SCRIPT ERROR|SHADER ERROR" -A3 "$OUT/$t.log")
	hung=$(grep -q "^godot_x: still in Godot's exit" "$OUT/$t.log" && echo ", hung in Godot's exit after its verdict: killed")
	if [ "$code" = 0 ] && [ -z "$errors" ]; then
		echo "PASS $t (${secs} s$hung)"
		continue
	fi
	failed=1
	case $code in
		0) echo "FAIL $t: script or shader errors (${secs} s)" ;;
		124) echo "FAIL $t: still running after $LIMIT s" ;;
		*) echo "FAIL $t: exit status $code (${secs} s)" ;;
	esac
	{ grep -E "^FAIL|^FAILURES" "$OUT/$t.log"; echo "$errors"; [ "$code" = 0 ] || tail -3 "$OUT/$t.log"; } \
		| grep -v '^$' | head -20 | sed 's/^/    /'
done
if [ -n "$radv_gpu" ]; then
	for t in "${names[@]}"; do grep '^Vulkan .*Using Device ' "$OUT/$t.log"; done | sort -u
fi
echo "logs: $OUT"
exit $failed
