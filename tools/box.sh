#!/usr/bin/env bash
# Runs a command where the tests run: on the Steam Frame (SteamOS: no apt, a read-only root, no
# lavapipe, no Monado) in an Ubuntu container (podman), set up once with all of tools/setup.sh. It
# is made from the image CI publishes of setup.sh (tools/box_image.sh), where setup.sh then finds
# all done; without that image (setup.sh changed and not pushed yet, a private package, no network),
# from plain Ubuntu, where setup.sh downloads and builds it all. It
# sees only this repository, at the same path: no GPU, no display, no SteamVR, so a test can't reach
# the headset the owner is wearing, and its renders run on the CPU cores Steam gives desktop apps
# (they inherit the editor's affinity).
# On the Frame's host Godot takes SteamVR as its OpenXR runtime unless XR_RUNTIME_JSON points
# elsewhere, and gamescope's Vulkan layer puts its swapchains on the owner's screen even under
# xvfb-run; without the layer Turnip finds no queue that presents to Xvfb, and there is no lavapipe.
# Anywhere with apt (a cloud session, the container itself) it runs the command right here; on
# NixOS, in flake.nix's shell (tools/repo.sh enters it), which isolates OpenXR from SteamVR and
# defaults to software Vulkan (tools/env.sh selects RADV only for an explicit --radv test).
#   tools/box.sh godot --headless --path godot --import   (any command, in the same directory
#                                                          there; from outside the repository, at its top)
# The tools and ref/'s checks go there by themselves (tools/env.sh, ref/in_box.py), so this is for
# commands of one's own.
# Made on first use and kept, stopped or not; `podman rm -f wormhole-box` throws it away. It
# mounts only the repository's folder, and every task's runs share it: a task's git worktree goes
# under .wt/, one per task (git worktree add --detach .wt/<branch> <branch>), and each run of the
# tests keeps its files and its Monado in a directory of its own (test.sh, test_stereo.sh,
# test_openxr.sh). The worktree stays where it was made: commit, move it to the commit
# (git -C .wt/<branch> checkout --detach <branch>), then run there, and export a headset build
# there too: its stereo test must have run on exactly its source (CLAUDE.md).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/repo.sh"
if command -v apt-get >/dev/null || [ -n "${WORMHOLE_SHELL:-}" ]; then exec "$@"; fi
command -v podman >/dev/null || { echo "tools/box.sh: no apt and no podman: no place to run this off the headset" >&2; exit 2; }
NAME=wormhole-box
IMAGE=docker.io/library/ubuntu:24.04
# SteamVR and the owner's view share this machine's memory and cores with the container: a stereo
# test's renders, run at once with no memory limit, can take enough to crash SteamVR. So the
# container gets at most CPUS cores' time and MEM of memory, no swap (a run that needs more fails
# in here, not SteamVR), runs take JOBS renders at once (its default below), and a run stops when
# the Frame has less than MIN_FREE left.
CPUS=1
MEM=4g
MIN_FREE=1500   # MiB
# what setup.sh and this script set up: a change to either sets the container up again
SETUP=$(cat "$ROOT/tools/setup.sh" "$0" | sha1sum | cut -c1-12)
# the tools' own settings go along (JOBS=3 tools/test_stereo.sh), nothing else of this machine's
# environment: Steam's and the session's would point Godot at SteamVR and the owner's screen
envs=()
for v in $(compgen -e); do
	case $v in JOBS|OUT|GODOT|MESA|KEEP_LOG|WH_*) envs+=(-e "$v=${!v}") ;; esac
done
[ -n "${JOBS:-}" ] || envs+=(-e JOBS=2)
case $PWD/ in "$ROOT"/*) dir=$PWD ;; *) dir=$ROOT ;; esac
# A command stopped here (a timeout, Ctrl-C, a background task stopped) would go on running in the
# container: podman exec does not pass the signal on. So it runs there in a session of its own,
# its id in a file, and a signal here stops every process of that session (timeout gives each
# Godot a process group of its own; found through /proc, no procps needed).
tag=""
run=""
stop() {
	[ -z "$tag" ] || podman exec $NAME sh -c '
		for i in 1 2 3 4 5 6 7 8 9 10; do [ -s "$0" ] && break; sleep 0.2; done
		g=$(cat "$0" 2>/dev/null) || exit 0
		for sig in TERM KILL; do
			for s in /proc/[0-9]*/stat; do
				read -r l 2>/dev/null < "$s" || continue
				set -- ${l##*) }
				p=${s#/proc/}
				[ "$4" != "$g" ] || kill -s $sig ${p%/stat} 2>/dev/null
			done
			[ $sig = KILL ] || sleep 2
		done
		rm -f "$0"' "$tag" 2>/dev/null
	[ -z "$run" ] || wait $run || true
	exit "$1"
}
trap 'stop 130' INT
trap 'stop 143' TERM
trap 'stop 129' HUP
inbox() {   # command...: runs it in the container, stopped with this script; its exit status
	tag=/tmp/box-$$-$RANDOM
	podman exec -i "${envs[@]}" -w "$dir" $NAME setsid -w sh -c \
		'echo $$ > "$0"; "$@"; s=$?; rm -f "$0"; exit $s' "$tag" "$@" <&0 &
	run=$!
	( while kill -0 $run 2>/dev/null; do
		a=$(awk '/^MemAvailable/ {print int($2 / 1024)}' /proc/meminfo)
		[ "$a" -ge $MIN_FREE ] || { echo "box.sh: $a MiB of memory left on the Frame: stopping the run" >&2; kill -TERM $$; break; }
		sleep 2
	  done ) &
	local s=0
	wait $run || s=$?
	tag=""
	run=""
	return $s
}
# Making, starting and setting up the container, one box.sh at a time (another task's waits).
# Starting it leaves podman's conmon running as long as the container does, keeping the
# descriptors past 0-2 that the podman command inherited: without 9>&- conmon would hold the
# lock, and every later box.sh would wait until the container stopped
mkdir -p "$REPO/.wt"
exec 9>"$REPO/.wt/.box.lock"
flock 9
if ! podman container exists $NAME; then
	image=$("$ROOT/tools/box_image.sh")
	podman pull -q "$image" >/dev/null 2>&1 || image=$IMAGE
	podman run -d --name $NAME --init --cpus $CPUS --memory $MEM --memory-swap $MEM \
		-v "$REPO:$REPO" -w "$REPO" "$image" sleep infinity >/dev/null 9>&-
fi
podman update --cpus $CPUS --memory $MEM --memory-swap $MEM $NAME >/dev/null   # also when they change
[ "$(podman inspect -f '{{.State.Running}}' $NAME)" = true ] || podman start $NAME >/dev/null 9>&-
# podman update records the swap limit but leaves the cgroup's at max: the Frame's
# swap is zram, in the same memory
cg=/sys/fs/cgroup$(podman inspect -f '{{.State.CgroupPath}}' $NAME)/memory.swap.max
[ ! -w "$cg" ] || echo 0 > "$cg"
podman inspect -f '{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' $NAME | grep -qx "$REPO" \
	|| { echo "the $NAME container does not mount $REPO: podman rm -f $NAME makes it anew" >&2; exit 2; }
# all of setup.sh; one stopped halfway runs again (dpkg first finishes what it was doing)
if [ "$(podman exec $NAME cat /box-ready 2>/dev/null)" != "$SETUP" ]; then
	echo "setting up the $NAME container"
	# what setup.sh itself needs to run, then setup.sh
	inbox sh -c 'dpkg --configure -a && apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
		curl unzip python3-pip git >/dev/null'
	inbox "$ROOT/tools/setup.sh"
	podman exec $NAME sh -c "echo $SETUP > /box-ready"
fi
exec 9>&-
inbox "$@"
