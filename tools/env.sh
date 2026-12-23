# Sourced first thing by the tools, after they set ROOT: the same commands in a cloud session, on
# NixOS and on the Steam Frame.
# On NixOS the tool is in flake.nix's shell by now (tools/repo.sh). On a machine without apt
# outside that shell (the Frame's SteamOS) it runs the calling script again, with its arguments, in
# tools/box.sh's container (box.sh says why; without podman it stops), and the script goes on there
# past this line. Where the tests run (a cloud session, the container, the flake's shell) it sets
# GODOT, the Godot the tools run (the godot on PATH: setup.sh's, the flake's), MESA, the Frame's
# driver (setup.sh builds it next to Godot, the flake sets MESA), OUTS, where runs keep their files
# (in the repository: the host sees them too), import_scripts and x_display.
. "$ROOT/tools/repo.sh"
if ! command -v apt-get >/dev/null && [ -z "${WORMHOLE_SHELL:-}" ]; then
	exec "$ROOT/tools/box.sh" "$(readlink -f "$0")" "$@"
fi
GODOT=${GODOT:-$(command -v godot || true)}
MESA=${MESA:-$(dirname "$(readlink -f "$GODOT")")/mesa-fd}
OUTS=$REPO/.wt/.out
mkdir -p "$OUTS"
# runs' folders a day old go: nothing else deletes them (the tools' timeouts end a run sooner)
find "$OUTS" -mindepth 1 -maxdepth 1 -type d -mmin +1440 -exec rm -rf {} + 2>/dev/null || true
# Godot on Turnip (Mesa's driver for the Frame's Adreno 750) over Mesa's "noop" drm-shim (no GPU,
# nothing is drawn): turnip DIR writes the driver's manifest into DIR, pointing at the library where
# it is now (the installed one has the build's path), and sets TURNIP, the environment to run
# under (env "${TURNIP[@]}" ...); exit status 2 without setup.sh's or the flake's Turnip.
turnip() {
	local lib=$MESA/lib/$(uname -m)-linux-gnu   # Debian's place for libraries; the flake's: lib/
	[ -d "$lib" ] || lib=$MESA/lib
	[ -f "$lib/libfreedreno_noop_drm_shim.so" ] || { echo "no Turnip build in $MESA: run tools/setup.sh"; return 2; }
	sed "s#\"library_path\": *\"[^\"]*\"#\"library_path\": \"$lib/libvulkan_freedreno.so\"#" \
		"$MESA"/share/vulkan/icd.d/freedreno_icd.*.json > "$1/icd.json"
	TURNIP=(LD_PRELOAD="$lib/libfreedreno_noop_drm_shim.so" FD_GPU_ID=750 MESA_VK_WSI_DEBUG=sw VK_ICD_FILENAMES="$1/icd.json")
}
# A Godot run with -s knows the project's script classes (WormholeSpace...) only from an import:
# import when there was none or a script changed since (the stamp's time: the import's start), one
# run of this tree at a time.
import_scripts() {
	local stamp=$ROOT/godot/.godot/scripts_imported     # a file: Godot's own imported/ is a folder
	mkdir -p "$ROOT/godot/.godot"
	(
		flock 8
		[ -f "$stamp" ] && [ -z "$(find "$ROOT/godot" -name '*.gd' -newer "$stamp" -print -quit)" ] && exit 0
		touch "$stamp.new"
		"$GODOT" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 && mv "$stamp.new" "$stamp"
	) 8>"$ROOT/godot/.godot/import.lock"
}
# An X display no other run holds, also another task's: from $1 on, the first without an X server
# whose reservation (a directory: mkdir makes it or fails, never both for two runs) this run gets.
# A run stopped before free_display leaves its reservation: one older than an hour goes (the tools'
# timeouts end every run before that).
x_display() {
	local d=$1
	find /tmp -maxdepth 1 -name '.wormhole-X*' -type d -mmin +60 -exec rmdir {} + 2>/dev/null || true
	while [ -e "/tmp/.X$d-lock" ] || [ -e "/tmp/.X11-unix/X$d" ] || ! mkdir "/tmp/.wormhole-X$d" 2>/dev/null; do
		d=$((d + 1))
	done
	echo "$d"
}
free_display() { rmdir "/tmp/.wormhole-X$1" 2>/dev/null || true; }
# Godot's shader cache (its user data's shader_cache: each shader compiled to SPIR-V, a file under a
# hash of its source) is half of what a test's Godot run costs when it starts empty
# (tests/multiview_hmd.gd: 29 s of CPU, 14 s with the cache; the Vulkan pipeline cache saves nothing on
# lavapipe). So a tool's runs share theirs through a folder, $1 below: shaders_in puts a copy of it
# into a run's own user data ($2, the run's XDG_DATA_HOME: its settings and logs stay its own) before
# the run, shaders_out what the run compiled into it after a run that passed (one that failed may have
# been stopped halfway through a file). Godot writes a cache file in place: a run never writes the
# shared folder itself, and a file goes in under a name of its own and is then renamed, so a copy never
# takes half of one.
CACHE_DIR="godot/app_userdata/Wormhole VR/shader_cache"   # project.godot's config/name
shaders_in() {
	mkdir -p "$1" "$2/$CACHE_DIR"
	cp -r "$1/." "$2/$CACHE_DIR/"
}
shaders_out() {
	local c="$2/$CACHE_DIR" f
	( cd "$c" && find . -type f -name '*.cache' ) | while read -r f; do
		[ -e "$1/$f" ] && continue
		mkdir -p "$(dirname "$1/$f")"
		cp "$c/$f" "$1/$f.$BASHPID" && mv -f "$1/$f.$BASHPID" "$1/$f"
	done
}
# Choose once per suite, before any render starts. The RADV manifest alone
# proves nothing: an inaccessible render node or just an integrated GPU is
# common. Probe with the same ICD and disabled layers that Godot will use.
radv_device() {
	local info
	[[ ${WORMHOLE_SHELL:-} == nix && -z ${CI:-} && -r ${RADV_ICD:-} ]] || return 1
	# Run tests only on a free PC. Guard against the usual VR, game and
	# streaming processes as well. A failed process check is not an all-clear.
	local status=0
	pgrep -ix 'vrserver|vrmonitor|vrcompositor|vrstartup|steamstreaming|streaming_clien|steam_link|wineserver(64)?|gamescope|reaper|obs' >/dev/null || status=$?
	[ "$status" = 1 ] || return 1
	info=$(VK_ICD_FILENAMES="$RADV_ICD" MESA_VK_WSI_DEBUG=sw timeout 5 vulkaninfo --summary 2>/dev/null) || return 1
	# Even one AMD PC can have two RADV devices. Keep the index within
	# this ICD and pass it to Godot instead of assuming device zero.
	awk '
		/^GPU[0-9]+:$/ { gpu = substr($1, 4, length($1)-4); discrete = radv = 0 }
		$1 == "deviceType" { discrete = $3 == "PHYSICAL_DEVICE_TYPE_DISCRETE_GPU" }
		$1 == "driverID" { radv = $3 == "DRIVER_ID_MESA_RADV" }
		discrete && radv { print gpu; exit }
	' <<<"$info"
}

# test.sh and test_stereo.sh get separate data and logs in TEST_TMP.
radv_gpu=
test_device=    # adreno_stats.sh uses godot_x separately with Turnip
test_session() {   # --radv or --lavapipe for comparisons, otherwise automatic (including --full)
	# Selecting lavapipe cannot isolate OpenXR. Require the flake's
	# independent runtime and layer settings even on the software path.
	if [[ ${WORMHOLE_SHELL:-} == nix && ( ${XR_RUNTIME_JSON:-} != */openxr_monado.json ||
			! -r $XR_RUNTIME_JSON || ${VK_LOADER_LAYERS_DISABLE:-} != '~implicit~' ) ]]; then
		echo "tests need the isolated flake with Monado and implicit Vulkan layers disabled" >&2
		return 2
	fi
	TEST_TMP=$(mktemp -d) || return 2
	trap 'rm -rf "$TEST_TMP"' EXIT
	# Monado tries its Unix socket even before the first render. Give it
	# a short private path: TMPDIR can be too deep for a socket name.
	test_runtime=$(mktemp -d /tmp/wormhole-xr.XXXXXXXXXX) || return 2
	trap 'rm -rf "$TEST_TMP" "$test_runtime"' EXIT
	export XDG_RUNTIME_DIR="$test_runtime"
	unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET XAUTHORITY DBUS_SESSION_BUS_ADDRESS VK_DRIVER_FILES
	if [[ ${1:-} != --lavapipe ]] && radv_gpu=$(radv_device) && [[ $radv_gpu =~ ^[0-9]+$ ]]; then
		export VK_ICD_FILENAMES="$RADV_ICD" MESA_VK_WSI_DEBUG=sw
		test_device="#$radv_gpu: .*RADV"
		return 0
	fi
	radv_gpu=
	if [[ ${1:-} == --radv ]]; then
		echo "--radv needs the isolated flake on a free PC with an accessible discrete AMD GPU" >&2
		return 2
	fi
	test_device=".*llvmpipe"
	# The flake already chose lavapipe. Elsewhere use setup.sh's manifest.
	if [[ ${WORMHOLE_SHELL:-} != nix ]]; then
		local icds=(/usr/share/vulkan/icd.d/lvp_icd*.json)
		export VK_ICD_FILENAMES="${icds[0]}"
	fi
	[[ ${VK_ICD_FILENAMES:-} == */lvp_icd*.json && -r $VK_ICD_FILENAMES ]] || {
		echo "no lavapipe: enter the flake or run tools/setup.sh" >&2
		return 2
	}
}
# A Godot run of a test script on X display $1, its output into the file $2, for at most $3 s; the
# rest are Godot's arguments. Exit status Godot's, 124 past the limit. Godot 4.7.2 can hang in its
# own shutdown after a script has quit: the main thread waits on its worker pool, whose workers all
# wait for work (under the stereo test's load, about one render in two). A run that has printed its
# verdict (tests/util.gd's finish: "FAILURES: n", the line before it quits) and not ended
# EXIT_GRACE s later is killed, ends with that verdict (0 if n = 0, else 1), and says so in its log.
EXIT_GRACE=30
godot_x() {
	if [[ -z $test_device || " $* " == *" --headless "* ]]; then
		run_godot_x "$@"
		return
	fi
	local gpu=()
	if [ -n "$radv_gpu" ]; then gpu=(--gpu-index "$radv_gpu"); fi
	run_godot_x "$1" "$2" "$3" "${gpu[@]}" "${@:4}" || return $?
	# "sw" selects the X11 copy. Check which device rendered, even after a pass.
	# A test failure or a wrong device must never cause a retry on another driver.
	grep -qE "^Vulkan .*Using Device $test_device" "$2" || {
		echo "godot_x: expected Vulkan device ($test_device) missing from Godot's log" >> "$2"
		return 2
	}
}
run_godot_x() {
	local d=$1 log=$2 limit=$3
	shift 3
	# These tests don't use sound. An isolated run has no PipeWire socket, and ALSA
	# can wait for it indefinitely before the test script even starts.
	xvfb-run -n "$d" -s "-screen 0 1280x720x24" "$GODOT" --audio-driver Dummy "$@" > "$log" 2>&1 &
	local pid=$! t=0 seen=-1 c n
	while kill -0 $pid 2>/dev/null; do
		sleep 1
		t=$((t + 1))
		[ $seen -lt 0 ] && grep -qE "^FAILURES: [0-9]+$" "$log" && seen=$t
		if { [ $seen -ge 0 ] && [ $((t - seen)) -ge $EXIT_GRACE ]; } || [ $t -ge "$limit" ]; then
			# Godot: xvfb-run's child next to its X server (xvfb-run then takes that down)
			for c in $(pgrep -P $pid); do
				[ "$(cat /proc/$c/comm 2>/dev/null)" = Xvfb ] || kill -KILL "$c" 2>/dev/null
			done
			wait $pid 2>/dev/null
			if [ $seen -ge 0 ]; then
				n=$(grep -oE "^FAILURES: [0-9]+$" "$log" | tail -1 | grep -oE "[0-9]+$")
				echo "godot_x: still in Godot's exit $EXIT_GRACE s after the verdict (FAILURES: $n): killed, the verdict stands" >> "$log"
				[ "$n" = 0 ]
				return
			fi
			echo "godot_x: still running after $limit s: killed" >> "$log"
			return 124
		fi
	done
	wait $pid
}
