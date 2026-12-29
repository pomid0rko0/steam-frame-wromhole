#!/usr/bin/env bash
# The Godot tests, godot/tests/<name>_test.gd, each with the flags its header gives (its line
# "##   godot <flags> -s res://tests/<name>_test.gd"), up to JOBS at a time (default: one per core),
# each with private user data and each render its own X display. Only the shader cache is shared
# (env.sh, shaders_in). Report a line per test, with what failed.
#   tools/test.sh                  all of them
#   tools/test.sh grab walking_xr  those named
#   tools/test.sh -length_hold     all but those named so
#   tools/test.sh --radv [names...]  on the PC's video card (default: software Vulkan, env.sh)
# Exit status 0 only if each one makes a check, reaches its verdict with none failed, prints no
# unexpected error line and ends by itself (env.sh's godot_x). Whole logs in
# $OUT/<name>.log (OUT default: a new directory under .wt/.out each run, printed at the end; env.sh
# deletes it a day later). The stereo and OpenXR tests are tools/test_stereo.sh and
# tools/test_openxr.sh.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
driver=
case ${1:-} in --radv) driver=$1; shift ;; esac
cd "$ROOT/godot"
names=() but=()
for t in "$@"; do
	case $t in -*) but+=("${t#-}") ;; *) names+=("$t") ;; esac
done
if [ ${#names[@]} = 0 ]; then
	# the longest first, or one of them is left running alone at the end
	names=(bench capacity tail_cost grab scene_mcp)
	names+=($(ls tests/*_test.gd | sed 's#^tests/##; s#_test\.gd$##' | grep -vxF "$(printf '%s\n' "${names[@]}")"))
fi
for b in "${but[@]}"; do
	kept=()
	for t in "${names[@]}"; do [ "$t" = "$b" ] || kept+=("$t"); done
	[ ${#kept[@]} -lt ${#names[@]} ] || { echo "no test $b to leave out"; exit 2; }
	names=("${kept[@]}")
done
[ ${#names[@]} -gt 0 ] || { echo "no tests in godot/tests"; exit 2; }
LIMIT=900    # s a test may run, or go without a sign of life if it gives them (run_godot.py, ALIVE)
# every test's flags before any starts: a name that is wrong stops the run with none left running
declare -A flags_of
for t in "${names[@]}"; do
	f=tests/${t}_test.gd
	[ -f "$f" ] || { echo "no godot/$f"; exit 2; }
	line=$(grep -m1 -E "^##\s+godot .*-s res://$f" "$f") || { echo "godot/$f: no run line in its header"; exit 2; }
	flags=${line#*godot }
	flags=${flags%%-s res://*}
	flags_of[$t]=${flags//--path . /}
done
test_session "$driver" || exit 2
DATA=$TEST_TMP
import_scripts || exit 2
OUT=${OUT:-$(mktemp -d "$OUTS/tests.XXXXXX")}; mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
JOBS=${JOBS:-$(nproc)}
for t in "${names[@]}"; do
	f=tests/${t}_test.gd
	flags=${flags_of[$t]}
	while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n; done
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
done
wait
failed=0
for t in "${names[@]}"; do
	# no status: something killed the job itself
	read -r code secs < "$DATA/$t.status" || { code=none secs=?; }
	if [ "$code" = 0 ]; then
		echo "PASS $t (${secs} s, $(grep -c "^PASS " "$OUT/$t.log") checks)"
		# what is measured by time (godot/tests/yardstick.gd) or in instructions: seen here, a limit does not come near unnoticed
		grep -aE "^PASS .*(yardsticks|runs [0-9]+ million instructions)" "$OUT/$t.log" | sed 's/^PASS /    /' | cut -c1-230
		continue
	fi
	failed=1
	case $code in
		124) echo "FAIL $t: killed (${secs} s)" ;;
		*) echo "FAIL $t: exit status $code (${secs} s)" ;;
	esac
	godot_report "$OUT/$t.log" | grep -v '^$' | head -20 | sed 's/^/    /'
done
if [ -n "$radv_gpu" ]; then
	for t in "${names[@]}"; do grep '^Vulkan .*Using Device ' "$OUT/$t.log"; done | sort -u
fi
echo "logs: $OUT"
exit $failed
