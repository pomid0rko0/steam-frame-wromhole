#!/usr/bin/env bash
# main through the real OpenXR path, no headset: Monado's simulated headset with its null
# compositor (its one rate, which tests/openxr_smoke.gd checks, and its eye size, which it takes as
# the full one: Ubuntu's Monado and nixpkgs' differ in it), then that test, and tests/openxr_cut.gd:
# the app killed in the middle of a speed check and started again.
#   tools/test_openxr.sh            (GODOT=path/to/godot to override the binary)
# Monado's socket goes into XDG_RUNTIME_DIR, here a directory of this run's own (also its logs:
# their end is printed if Monado does not start, their path if the test fails): any Godot that
# finds the socket takes Monado as its headset, so other runs' Godots must not find it; its Godot's
# user data is there too. Run it alone to keep timing measurements comparable. The indicator
# is checked against the observed counts, known windows and deliberately delayed frames.
# Exit status 0 only if both pass and no script error was printed.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
[ -x "$GODOT" ] || { echo "no Godot: run tools/setup.sh or set GODOT"; exit 2; }
command -v monado-service >/dev/null || { echo "no monado-service: run tools/setup.sh"; exit 2; }
cd "$ROOT/godot"
import_scripts

run=$(mktemp -d "$OUTS/openxr.XXXXXX")
export XRT_COMPOSITOR_NULL=1 SIMULATED_ENABLE=1 XDG_RUNTIME_DIR=$run
# monado-service epolls its stdin and quits at once if stdin is /dev/null or a file: give it a
# FIFO whose write end this shell holds (fd 3) until it exits
fifo=$run/monado-stdin; mkfifo "$fifo"
monado-service <"$fifo" >"$run/monado-service.log" 2>&1 &
monado=$!
exec 3>"$fifo"
rm -f "$fifo"
trap 'kill $monado 2>/dev/null' EXIT
for i in $(seq 40); do [ -S "$run/monado_comp_ipc" ] && break; sleep 0.5; done
[ -S "$run/monado_comp_ipc" ] || { echo "monado-service did not start:"; tail -5 "$run/monado-service.log"; exit 2; }
sleep 2

failed=0
# judge NAME CODE: what its Godot logged and how it ended
judge() {
	local log
	log=$(<"$run/$1.log")
	grep -E "^(in_xr|runtime|measured|menu|refresh|bench|dying|PASS |FAIL )" <<<"$log"
	if grep -qE "SCRIPT ERROR|SHADER ERROR" <<<"$log"; then grep -E "SCRIPT ERROR|SHADER ERROR" -A3 <<<"$log"; failed=1; fi
	grep -qE "^(dying .*)?FAILURES: 0$" <<<"$log" || failed=1
	# a crash on the way out (main.gd, _ready, says what causes one)
	[ "$2" -eq 0 ] || { echo "Godot exited with $2"; tail -3 <<<"$log"; failed=1; }
}
XDG_DATA_HOME=$run/data EXIT_GRACE=0 run_godot_x "$run/godot.log" 600 --path . -s res://tests/openxr_smoke.gd
judge godot $?
# The app killed in the middle of a speed check at each of its rates, and the start after.
for hz in 72 144 0; do
	echo "openxr_cut $hz"
	XDG_DATA_HOME=$run/cut EXIT_GRACE=0 run_godot_x "$run/cut_$hz.log" 200 --path . -s res://tests/openxr_cut.gd -- $hz
	code=$?
	if [ $hz != 0 ]; then
		# dead of its own SIGKILL, as asked, and of nothing else
		if [ $code = 137 ] && grep -q "^dying at $hz Hz" "$run/cut_$hz.log"; then code=0; fi
	fi
	judge "cut_$hz" $code
done
kill $monado 2>/dev/null
if [ $failed -eq 0 ]; then echo "PASS"; else echo "FAILED (logs: $run)"; fi
exit $failed
