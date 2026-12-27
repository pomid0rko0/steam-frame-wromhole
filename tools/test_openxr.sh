#!/usr/bin/env bash
# main through the real OpenXR path, no headset: Monado's simulated headset with its null
# compositor (its one rate, which tests/openxr_smoke.gd checks, and its eye size, which it takes as
# the full one: Ubuntu's Monado and nixpkgs' differ in it), then that test.
#   tools/test_openxr.sh            (GODOT=path/to/godot to override the binary)
#   SHARES=2 tools/test_openxr.sh   the test in two runs at once, half the speed check in each: at
#                                   Monado's 20 Hz it takes minutes, and a quarter of the CPU
# Monado's socket goes into XDG_RUNTIME_DIR, here a directory of each run's own (also its logs:
# their end is printed if Monado does not start, their path if the test fails): any Godot that
# finds the socket takes Monado as its headset, so other runs' Godots must not find it; its Godot's
# user data is there too. Run it alone to keep timing measurements comparable. The indicator
# is checked against the observed counts, known windows and deliberately delayed frames.
# Exit status 0 only if the smoke test reaches its verdict with no failed check, prints no error line
# and exits by itself (run_godot.py).
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
[ -x "$GODOT" ] || { echo "no Godot: run tools/setup.sh or set GODOT"; exit 2; }
command -v monado-service >/dev/null || { echo "no monado-service: run tools/setup.sh"; exit 2; }
SHARES=${SHARES:-1}
[[ $SHARES =~ ^[1-9]$ ]] || { echo "invalid SHARES: $SHARES" >&2; exit 2; }
cd "$ROOT/godot"
import_scripts || exit 2

logs=$(mktemp -d "$OUTS/openxr.XXXXXX")
SHADERS=${SHADERS:-$logs/shaders}
export XRT_COMPOSITOR_NULL=1 SIMULATED_ENABLE=1

smoke() (   # its share of the places
	run=$logs/$1
	mkdir "$run"
	export XDG_RUNTIME_DIR=$run TMPDIR=$run
	on_exit     # stops Monado, and a Godot still running
	# monado-service epolls its stdin and quits at once if stdin is /dev/null or a file: give it a
	# FIFO whose write end this shell holds (fd 3) until it exits
	fifo=$run/monado-stdin; mkfifo "$fifo"
	monado-service <"$fifo" >"$run/monado-service.log" 2>&1 &
	exec 3>"$fifo"
	rm -f "$fifo"
	for i in $(seq 40); do [ -S "$run/monado_comp_ipc" ] && break; sleep 0.5; done
	[ -S "$run/monado_comp_ipc" ] || { echo "monado-service did not start:"; tail -5 "$run/monado-service.log"; exit 2; }
	sleep 2

	shaders_in "$SHADERS" "$run/data"
	XDG_DATA_HOME=$run/data EXIT_GRACE=0 run_godot_x "$run/godot.log" 600 --path . -s res://tests/openxr_smoke.gd -- "$1" "$SHARES"
	code=$?
	[ $code != 0 ] || shaders_out "$SHADERS" "$run/data"
	grep -E "^(in_xr|runtime|measured|menu|refresh|bench|PASS |FAIL )" "$run/godot.log"
	[ $code != 0 ] || exit 0
	# also a crash on the way out (main.gd, _ready, says what causes one)
	echo "Godot exited with $code"
	godot_report "$run/godot.log"
	exit 1
)

runs=()
on_exit
for ((share = 0; share < SHARES; share++)); do
	smoke $share > "$logs/$share.out" 2>&1 &
	runs+=($!)
done
failed=0
for share in "${!runs[@]}"; do
	wait "${runs[share]}" || failed=1
	[ "$SHARES" = 1 ] || echo "--- share $((share + 1)) of $SHARES"
	cat "$logs/$share.out"
done
if [ $failed -eq 0 ]; then echo "PASS"; else echo "FAILED (logs: $logs)"; fi
exit $failed
