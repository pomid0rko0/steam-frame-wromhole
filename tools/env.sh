# Sourced first thing by the tools, after they set ROOT: the same commands in a cloud session, on
# NixOS and on the Steam Frame.
# On NixOS the tool is in flake.nix's shell by now (tools/repo.sh). On a machine without apt
# outside that shell (the Frame's SteamOS) it runs the calling script again, with its arguments, in
# tools/box.sh's container (box.sh says why; without podman it stops), and the script goes on there
# past this line. Where the tests run (a cloud session, the container, the flake's shell) it sets
# GODOT, the Godot the tools run (the godot on PATH: setup.sh's, the flake's), MESA, the Frame's
# driver (setup.sh builds it next to Godot, the flake sets MESA), OUTS, where runs keep their files
# (in the repository: the host sees them too), import_scripts and godot_x.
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
# Without a session bus to use, Godot starts one, and with it gvfsd, which outlives the run and keeps
# a FUSE mount in its folder. This address means there is none and none is to be started.
export DBUS_SESSION_BUS_ADDRESS=disabled:
# A shell that starts jobs calls this first, with what to do once they are over. However it ends, also
# by a signal (Ctrl-C, a stopped task), its jobs then stop and clean up before it does: one left
# running would write into the folders already deleted. A job that is a shell with jobs of its own
# calls it too. Bash holds a signal back while a command runs in the foreground, so the long ones
# (run_godot_x) run as jobs.
on_exit() {
	exit_command=${1:-:}
	trap 'exit 129' HUP
	trap 'exit 130' INT
	trap 'exit 143' TERM
	trap 'trap "" HUP INT TERM; stop_jobs; eval "$exit_command"' EXIT
}
stop_jobs() {
	local i
	kill $(jobs -rp) 2>/dev/null || true
	for ((i = 0; i < 100; i++)); do
		[ -n "$(jobs -rp)" ] || return 0
		sleep 0.1
	done
	kill -KILL $(jobs -rp) 2>/dev/null || true
}
# A run's own folder TEST_TMP, deleted when it ends, for all it writes that is no result (TMPDIR: its
# programs' temporary files too). It is among the runs' folders, so what a killed run leaves
# goes a day later.
test_tmp() {
	TEST_TMP=$(mktemp -d "$OUTS/tmp.XXXXXX") || return 2
	export TMPDIR=$TEST_TMP
	on_exit 'rm -rf "$TEST_TMP"'
}
# What a Turnip library calls itself, version and commit. tools/frame.sh reads the headset's alike.
turnip_name() { grep -aom1 'Mesa [0-9][^(]*(git-[0-9a-f]*)' "$1" || echo unknown; }
# Godot on Turnip (Mesa's driver for the Frame's Adreno 750) over Mesa's "noop" drm-shim (no GPU,
# nothing is drawn): turnip DIR writes the driver's manifest into DIR, pointing at the library where
# it is now (the installed one has the build's path), and sets TURNIP, the environment to run
# under (env "${TURNIP[@]}" ...), and TURNIP_NAME, what that driver calls itself; exit status 2
# without setup.sh's or the flake's Turnip, also if it is of another commit than MESA_COMMIT.
turnip() {
	local lib=$MESA/lib/$(uname -m)-linux-gnu   # Debian's place for libraries; the flake's: lib/
	[ -d "$lib" ] || lib=$MESA/lib
	[ -f "$lib/libfreedreno_noop_drm_shim.so" ] || { echo "no Turnip build in $MESA: run tools/setup.sh" >&2; return 2; }
	local commit
	commit=$(sed -n 's/^MESA_COMMIT=//p' "$ROOT/tools/setup.sh")
	TURNIP_NAME=$(turnip_name "$lib/libvulkan_freedreno.so")
	[[ $TURNIP_NAME == *"(git-${commit:0:10})" ]] \
		|| { echo "the Turnip in $MESA is $TURNIP_NAME, tools/setup.sh has $commit: run it (on NixOS enter the shell anew)" >&2; return 2; }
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
# Compiling the shaders is most of what a test's Godot run costs when it starts with nothing: 19 s
# (23 s of CPU) for a render of curved_check.gd, 6 s (8 s) with both caches full. Neither can give a
# changed shader its old program, as each file is under a hash of what it was compiled from:
#   Mesa's, SPIR-V to the software renderer's machine code: the shader, Mesa's and LLVM's builds, but
#   of the processor only a part, so never take it to another model (.github/actions/shaders says
#   why). Its runs share it by themselves, in MESA_SHADER_CACHE_DIR (without it the user's own).
#   Godot's, its user data's shader_cache: the source and Godot's build, to SPIR-V. A tool's runs share
#   theirs through a folder, $1 below: shaders_in puts a copy of it into a run's own user data ($2, the
#   run's XDG_DATA_HOME: its settings and logs stay its own) before the run, shaders_out what the run
#   compiled into it after a run that passed (one that failed may have been stopped halfway through a
#   file). Godot writes a cache file in place: a run never writes the shared folder itself, and a file
#   goes in under a name of its own and is then renamed, so a copy never takes half of one.
# SHADERS, that folder: this suite's own, unless the environment has one kept between suites (CI's:
# .github/actions/shaders).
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
	test_tmp || return 2
	SHADERS=${SHADERS:-$TEST_TMP/shaders}
	unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET XAUTHORITY VK_DRIVER_FILES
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
# godot_x LOG LIMIT [Godot arguments...]: a run without a headset. Its exit status is 0 only if the
# script made a check and reached its verdict with no failure and no unexpected error line
# (run_godot.py says which are expected). A hung shutdown after the verdict gets 30 s. OpenXR uses
# run_godot_x directly and requires a clean exit.
EXIT_GRACE=30
run_godot_x() {
	local log=$1 limit=$2
	shift 2
	# There is no sound server here, and ALSA can wait for one indefinitely.
	python3 "$ROOT/tools/run_godot.py" "$log" "$limit" "$EXIT_GRACE" "$GODOT" --audio-driver Dummy "$@" \
		> "$log" 2>&1 < /dev/null &
	wait "$!"
}
# Why it failed: the failed checks, then what run_godot.py and godot_x wrote after Godot's own lines.
# Without a verdict or such a line, the last ones.
godot_report() {
	grep -E '^FAIL|^FAILURES' "$1"
	sed -n '/^godot_x: /,$p' "$1"
	grep -qE '^(godot_x|FAILURES): ' "$1" || tail -3 "$1"
}
godot_x() {
	local log=$1 limit=$2 device=$test_device gpu=() flag
	shift 2
	for flag in "$@"; do
		case $flag in --) break ;; --headless) device=; break ;; esac
	done
	if [[ -n $device && -n $radv_gpu ]]; then gpu=(--gpu-index "$radv_gpu"); fi
	# Godot looks for an OpenXR runtime's socket in XDG_RUNTIME_DIR. It must find none, and nothing
	# may leave a file there, so this is no folder.
	XDG_RUNTIME_DIR=/dev/null run_godot_x "$log" "$limit" "${gpu[@]}" "$@" || return $?
	# "sw" selects the X11 copy. Check which device rendered, even after a pass.
	# A test failure or a wrong device must never cause a retry on another driver.
	[[ -z $device ]] || grep -qE "^Vulkan .*Using Device $device" "$log" || {
		echo "godot_x: expected Vulkan device ($device) missing from Godot's log" >> "$log"
		return 2
	}
}
