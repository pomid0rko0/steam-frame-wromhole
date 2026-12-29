#!/usr/bin/env bash
# main through the real OpenXR path, no headset: Monado's simulated headset with its null
# compositor (its one rate, which tests/openxr_smoke.gd checks, and its eye size, which it takes as
# the full one), then that test, and tests/openxr_cut.gd: the app killed in the middle of a speed
# check and started again.
#   tools/test_openxr.sh            (GODOT=path/to/godot to override the binary)
#   SHARES=2 tools/test_openxr.sh   the test in two runs at once, half the speed check in each: at
#                                   Monado's 20 Hz it takes minutes, and a quarter of the CPU
#   FAULT=step (or frames)          only that test, broken so: it has to fail (tools/test_faults.sh)
# Monado's socket goes into XDG_RUNTIME_DIR, here a directory of each run's own (also its logs:
# their end is printed if Monado does not start, their path if the test fails): any Godot that
# finds the socket takes Monado as its headset, so other runs' Godots must not find it; its Godot's
# user data is there too. Run it alone to keep timing measurements comparable. The indicator
# is checked against the observed counts, known windows and deliberately delayed frames.
# Exit status 0 only if each reaches its verdict with no failed check, prints no error line and exits
# by itself (run_godot.py), or, where it is to be killed, dies of just that with none of either before.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
SHARES=${SHARES:-1}
[[ $SHARES =~ ^[1-9]$ ]] || { echo "invalid SHARES: $SHARES" >&2; exit 2; }
[[ ${FAULT:-} =~ ^(|step|frames)$ ]] || { echo "invalid FAULT: $FAULT" >&2; exit 2; }
# s from one second of frames to the next (tests/util.gd, stuck), with all the shaders compiled in it
LIMIT=${LIMIT:-150}
cd "$ROOT/godot"
import_scripts || exit 2

logs=$(mktemp -d "$OUTS/openxr.XXXXXX")
SHADERS=${SHADERS:-$logs/shaders}
export XRT_COMPOSITOR_NULL=1 SIMULATED_ENABLE=1

# judge NAME CODE: what its Godot logged, and why it failed if it did
judge() {
	grep -E "^(in_xr|runtime|measured|menu|refresh|bench|dying|a frame took|PASS |FAIL )" "$run/$1.log"
	[ "$2" -ne 0 ] || return 0
	# also a crash on the way out (main.gd, _ready, says what causes one)
	echo "Godot exited with $2"
	godot_report "$run/$1.log"
	return 1
}
smoke() (   # its share of the places; the first also tests the app killed
	run=$logs/$1
	mkdir "$run"
	export XDG_RUNTIME_DIR=$run TMPDIR=$run
	on_exit     # stops Monado, and a Godot still running
	# monado-service epolls its stdin and quits at once if stdin is /dev/null or a file: give it a
	# FIFO whose write end this shell holds (fd 3) until it exits
	fifo=$run/monado-stdin; mkfifo "$fifo"
	monado-service <"$fifo" >"$run/monado-service.log" 2>&1 &
	monado=$!
	exec 3>"$fifo"
	rm -f "$fifo"
	for i in $(seq 40); do [ -S "$run/monado_comp_ipc" ] && break; sleep 0.5; done
	[ -S "$run/monado_comp_ipc" ] || { echo "monado-service did not start:"; tail -5 "$run/monado-service.log"; exit 2; }
	sleep 2

	failed=0
	shaders_in "$SHADERS" "$run/data"
	# The memory it shares with the app, there while one is connected
	until grep -oE -m1 '/dev/shm/monado_shm[^ ]*' /proc/$monado/maps > "$run/memory"; do sleep 0.5; done 2>/dev/null &
	XDG_DATA_HOME=$run/data run_godot_x openxr "$run/godot.log" $LIMIT --path . -s res://tests/openxr_smoke.gd -- "$1" "$SHARES" "${FAULT:-}"
	judge godot $? && shaders_out "$SHADERS" "$run/data" || failed=1
	case $(cat "$run/memory") in
		/dev/shm/monado_shm_*) ;;
		*) echo "FAIL Monado's memory has a name of its own: \"$(cat "$run/memory")\" (flake.nix, monado)"; failed=1 ;;
	esac
	[[ $1 = 0 && -z ${FAULT:-} ]] || exit $failed
	# The app killed in the middle of a speed check at each of its rates, and the start after.
	shaders_in "$SHADERS" "$run/cut"
	for hz in 72 144 0; do
		echo "openxr_cut $hz"
		XDG_DATA_HOME=$run/cut run_godot_x openxr "$run/cut_$hz.log" $LIMIT --path . -s res://tests/openxr_cut.gd -- $hz
		code=$?
		# Dead of its own SIGKILL, as asked, and of nothing else. It has no verdict line of its own then, and
		# run_godot.py keeps the 137, so its word on error lines is in the log only.
		if [ $hz != 0 ] && [ $code = 137 ] && grep -qE "^dying at $hz Hz.* FAILURES: 0$" "$run/cut_$hz.log" \
				&& ! grep -q "^godot_x: " "$run/cut_$hz.log"; then code=0; fi
		judge "cut_$hz" $code || failed=1
	done
	exit $failed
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
