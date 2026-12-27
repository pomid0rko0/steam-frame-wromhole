#!/usr/bin/env bash
# The Steam Frame from here (the PC, or the Frame itself): puts a headset build where its Steam
# library entry runs it, starts and stops it the way the library's button does, runs the speed
# check (bench.gd) with nobody in the headset, and reads its log. Only while the owner said in the
# chat that the headset is not on them, or let it run (CLAUDE.md).
#   tools/frame.sh put [--check] <build>     a local ZIP from tools/export.sh --verify, or
#                                            a commit or branch for CI (--check for one eye)
#   tools/frame.sh run [--bench [--tour|--play|--angles|--copies]] [[--check] <build>]   install and start it;
#                                            --bench quits after the speed check; --angles times
#                                            BenchAngles (--angles=3,0 selects forward steps to
#                                            repeat, --angles=crowd a group) and --copies counts
#                                            instead of timing it;
#                                            --tour and --play (=3: laps) skip the comparison and
#                                            fly the tour or play a scripted game (BenchPlay)
#   tools/frame.sh stop                      stops it; the headset stands by again unworn
#   tools/frame.sh log [lines]               the last start's log (the running one's)
#   tools/frame.sh mcp                       local tool list, SSH to the game on first use
# A local ZIP needs its own full stereo result. A commit/branch selects a successful
# CI run and its exact artifact. Even a bare run rechecks the installed executable.
# put and run leave alone an app in the middle of a speed check (one the owner started from the menu)
# and one in a headset that is worn or has just been moved.
# Nobody wearing it, the Frame stands by after 5 s (vrserver.txt: "entering standby"): SteamVR
# pauses its compositor, the session never gets visible and Godot draws nothing (the log's
# "refresh:" lines: gpu 0.00 ms, no "XR session visible"). run sets power.pauseCompositorOnStandby
# off and power.turnOffScreensTimeout to an hour through vrcmd, which SteamVR takes at once; stop
# and the end of --bench set SteamVR's defaults back (true, 5 s).
# Where: WH_FRAME (default steamos@frame.local; .local names through avahi where the system's
# resolver has no mDNS), by an SSH key (ssh-copy-id once); on the Frame itself, right here.
set -euo pipefail
usage() { sed -n '6,19s/^# //p' "$0"; }
case ${1:-} in
	--help|-h) usage; exit 0 ;;
	--here|run|put|log|stop|mcp|--mcp-transport) ;;
	*) usage >&2; exit 2 ;;
esac
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP=wormhole-vr/wormhole_vr.arm64     # under the Frame's $HOME: the Steam library's entry
DATA=".local/share/godot/app_userdata/Wormhole VR"   # the app's user data there

# --- on the Frame ------------------------------------------------------------------------------
if [ "${1:-}" = --here ]; then
	shift
	EXE=$HOME/$APP
	# Outside the library directory: unpacking a ZIP there cannot supply proof.
	RECEIPT=$HOME/.local/state/wormhole-vr/installed
	LOGS=$HOME/$DATA/logs
	VRCMD=/opt/steamvr/bin/linuxarm64/vrcmd
	vrcmd() { env LD_PRELOAD= LD_LIBRARY_PATH="${VRCMD%/*}" "$VRCMD" "$@"; }
	running() { pgrep -f "^$EXE" >/dev/null; }
	busy() {   # the running app is in a speed check (the menu's, or another run's): left alone
		running && [ "$(grep -E '^bench: (start|done|stopped)' "$LOGS/godot.log" | tail -1 | cut -c1-12)" = "bench: start" ] \
			&& echo "a speed check runs in the app now: not touching it (tools/frame.sh stop ends it)"
	}
	worn() {   # by the running app's own journal (godot/scene/wear.gd). Other apps leave none.
		local said
		running && said=$(grep '^headset: ' "$LOGS/godot.log" | tail -1) && [ "$said" != "headset: free" ] \
			&& echo "the headset may be in use (${said#headset: }): not replacing the app in it"
	}
	awake() {   # on: the headset draws unworn; off: SteamVR's defaults
		if [ "$1" = on ]; then
			vrcmd --set-settings-bool power.pauseCompositorOnStandby 0
			vrcmd --set-settings-float power.turnOffScreensTimeout 3600
		else
			vrcmd --set-settings-bool power.pauseCompositorOnStandby 1
			vrcmd --set-settings-float power.turnOffScreensTimeout 5
		fi
		vrcmd --handlewakeup >/dev/null 2>&1 &   # it stays running: it waits for SteamVR's events
		sleep 1
		kill $! 2>/dev/null || true
	}
	stop() {
		pkill -f "^$EXE" 2>/dev/null || true
		for _ in $(seq 20); do running || break; sleep 0.5; done
		pkill -9 -f "^$EXE" 2>/dev/null || true
	}
	game_id() {   # the library's id of the shortcut that runs $EXE: steam://rungameid/<it>
		python3 - "$EXE" <<'EOF'
import glob, os, struct, sys
exe = sys.argv[1].encode()
for f in glob.glob(os.path.expanduser("~/.local/share/Steam/userdata/*/config/shortcuts.vdf")):
    d = open(f, "rb").read()
    i = d.find(b'"' + exe + b'"')
    j = d.rfind(b"\x02appid\x00", 0, i) if i >= 0 else -1
    if j >= 0:
        app = struct.unpack("<I", d[j + 7:j + 11])[0]
        print(app << 32 | 0x02000000)
        break
EOF
	}
	# The receipt comes from the verifying machine over the same SSH connection.
	# Check the transferred bytes before replacing anything, then the actual library
	# entry on every launch. Hold the lock through startup, including put + run.
	verified() {
		[[ $2 =~ ^[0-9a-f]{64}$ ]] && [ -f "$1" ] && [ ! -L "$1" ] \
			&& [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$2" ] \
			|| { echo "$1: missing or changed executable, install a verified build again" >&2; exit 1; }
	}
	read_receipt() {
		[ -f "$RECEIPT" ] && read -r digest label variant source origin < "$RECEIPT" || return 1
		[[ $label =~ ^[0-9a-f]{7,40}\+?$ && $variant =~ ^steam_frame(_check)?$ ]] || return 1
		[[ $origin = local && $source =~ ^[0-9a-f]{64}$ ]] \
			|| [[ $origin =~ ^ci-[0-9]+-[0-9]+-[0-9]+$ && $source =~ ^[0-9a-f]{40}$ ]]
	}
	if [ "$1" = put ]; then
		[[ $2 =~ ^\.wormhole-put\.[a-zA-Z0-9]+\.arm64$ ]] || exit 2
		upload=$HOME/$2
		trap 'rm -f "$upload" "$upload.verified"' EXIT
	fi
	if [ "$1" = put ] || [ "$1" = run ]; then
		mkdir -p "${EXE%/*}" "${RECEIPT%/*}"
		exec 8>"${EXE%/*}/.install.lock"
		flock -n 8 || { echo "another installation or launch is in progress" >&2; exit 1; }
	fi
	if [ "$1" = put ]; then
		shift 2
		verified "$upload" "$1"
		if busy || worn; then exit 1; fi
		printf '%s %s %s %s %s\n' "$1" "$2" "$3" "$4" "$5" > "$upload.verified"
		echo "verified $2 ($3, $5) inputs $4 executable $1"
		shift 5
		stop
		awake off >/dev/null
		chmod +x "$upload"
		mv -f "$upload" "$EXE"
		mv -f "$upload.verified" "$RECEIPT"
		trap - EXIT
		[ -n "$(game_id)" ] || echo "not in the Steam library yet: steamos-add-to-steam $EXE adds it (once)"
		[ $# -gt 0 ] || exit 0
	fi
	case $1 in
		run)
			if ! read_receipt; then
				echo "no installation verification: use tools/frame.sh put with a verified ZIP or commit" >&2
				exit 1
			fi
			verified "$EXE" "$digest"
			echo "on the Frame: $label ($variant, $origin) executable $digest"
			id=$(game_id)
			[ -n "$id" ] || { echo "$EXE is not in the Steam library: steamos-add-to-steam $EXE adds it (once)"; exit 1; }
			if busy || worn; then exit 1; fi
			stop
			ASK=$HOME/$DATA/bench_at_start   # bench.gd's ASKED
			if [ "${2:-}" = --bench ]; then
				mkdir -p "${ASK%/*}"
				printf '%s' "${3:-}" > "$ASK"
			fi
			awake on
			before=$(stat -c '%i %y' "$LOGS/godot.log" 2>/dev/null || true)
			steam "steam://rungameid/$id" 8>&- >/dev/null 2>&1 &
			started=
			for _ in $(seq 60); do
				if [ "$(stat -c '%i %y' "$LOGS/godot.log" 2>/dev/null || true)" != "$before" ] \
					&& grep -Fx "build: $label" "$LOGS/godot.log" 2>/dev/null; then
					started=1
					break
				fi
				sleep 1
			done
			if [ -z "$started" ]; then
				echo "no new log for build $label within a minute" >&2
				stop
				rm -f "$ASK"
				awake off
				exit 1
			fi
			exec 8>&-
			[ "${2:-}" = --bench ] || exit 0
			# the check takes minutes; the app quits after it (bench.gd, start_if_asked)
			for _ in $(seq 3600); do running || break; sleep 1; done
			running && { echo "the speed check did not end within an hour"; stop; }
			awake off
			grep -q '^bench: done' "$LOGS/godot.log" || { echo "the speed check did not finish:"; tail -5 "$LOGS/godot.log"; exit 1; }
			if [[ ${3:-} = --angles* || ${3:-} = --copies ]] && ! grep -q '^angles: done' "$LOGS/godot.log"; then
				echo "the build did not complete the angle comparison" >&2
				exit 1
			fi
			if [ "${3:-}" = --copies ] && ! grep -q '^copies: ' "$LOGS/godot.log"; then
				echo "the build did not count copies" >&2
				exit 1
			fi
			grep -E '^(bench: (start|compared)|angles: done|steam: (done|step )|tour: (start|done)|tour: .*: [1-9][0-9]* of [0-9]+ refreshes)' "$LOGS/godot.log"
			;;
		stop) stop; rm -f "$HOME/$DATA/bench_at_start"; awake off ;;
		log) tail -n "${2:-60}" "$LOGS/godot.log" ;;
		cat)
			cat "$LOGS/godot.log"
			# a speed check's line per frame, in the file this very log names (journal.gd)
			frames=$(sed -n 's/^every frame: \(frames_[0-9]*\.log\)$/\1/p' "$LOGS/godot.log" | tail -1)
			[ -z "$frames" ] || cat "$LOGS/$frames"
			;;
	esac
	exit 0
fi

# --- here, on the PC ---------------------------------------------------------------------------
# Discovery requires only Python. Never resolve a host or touch the game for it.
if [ "$1" = mcp ]; then
	command -v python3 >/dev/null || . "$ROOT/tools/repo.sh"
	exec python3 "$ROOT/tools/frame_mcp.py"
fi
[ "$1" = --mcp-transport ] || . "$ROOT/tools/repo.sh"
HOST=${WH_FRAME:-steamos@frame.local}
if [ "$1" != --mcp-transport ] && grep -qsx 'ID=steamos' /etc/os-release; then
	frame() { bash "$ROOT/tools/frame.sh" --here "$@"; }
	copy() { cp "$1" "$HOME/$2"; }
else
	SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=yes -o UpdateHostKeys=no)
	# Ask OpenSSH for the destination after applying Host rules, without connecting
	# or reading the MCP client's stdin. WH_FRAME can itself be an SSH nickname.
	config=$(ssh -G -T "${SSH_OPTS[@]}" -- "$HOST" </dev/null)
	name=$(sed -n 's/^hostname //p' <<< "$config")
	if [[ $name == *.local ]] && ! getent hosts "$name" >/dev/null; then
		if ! ip=$(avahi-resolve -4 -n "$name" | cut -sf2) || [[ ! $ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
			echo "cannot resolve $name via the system resolver or Avahi" >&2
			exit 2
		fi
		# Only the network address comes from Avahi. Keep the configured key
		# alias, or the name OpenSSH would look up in known_hosts before substitution.
		SSH_OPTS+=(-o "HostName=$ip")
		if ! grep -q '^hostkeyalias ' <<< "$config"; then
			port=$(sed -n 's/^port //p' <<< "$config")
			[ "$port" = 22 ] || name="[$name]:$port"
			SSH_OPTS+=(-o "HostKeyAlias=$name")
		fi
	fi
	# One stream per live scene connection. Keep SSH policy identical to log and put.
	[ "$1" != --mcp-transport ] || exec ssh "${SSH_OPTS[@]}" -W 127.0.0.1:47653 -- "$HOST"
	frame() { ssh "${SSH_OPTS[@]}" -- "$HOST" bash -s -- --here "$@" < "$ROOT/tools/frame.sh"; }
	copy() { scp "${SSH_OPTS[@]}" "$1" "$HOST:$2"; }
	ssh "${SSH_OPTS[@]}" -- "$HOST" true
fi

put() (
	local tmp upload proof
	local -a fields
	mkdir -p "$ROOT/.wt"
	tmp=$(mktemp -d "$ROOT/.wt/put.XXXXXXXXXXXX")
	trap 'rm -rf "$tmp"' EXIT
	proof=$(python3 "$ROOT/tools/frame_build.py" "$REPO/.wt/verified" "$tmp" "$@")
	read -ra fields <<<"$proof"
	[ "${#fields[@]}" = 5 ] || { echo "missing build verification" >&2; exit 1; }
	upload=.wormhole-${tmp##*/}.arm64
	copy "$tmp/wormhole_vr.arm64" "$upload"
	frame put "$upload" "${fields[@]}" "${launch[@]}"
)

launch=()
case ${1:-} in
	put) shift; put "$@" ;;
	run)
		shift
		bench=()
		if [ "${1:-}" = --bench ]; then
			bench+=(--bench)
			shift
			case ${1:-} in
				--angles|--copies) bench+=("$1"); shift ;;
				--tour|--play) bench+=("$1=1"); shift ;;
				--tour=*|--play=*)
					[[ $1 =~ =[1-9][0-9]*$ ]] || { echo "expected ${1%%=*}=3 or similar" >&2; exit 2; }
					bench+=("$1")
					shift
					;;
				--angles=*)
					[[ $1 =~ ^--angles=[a-z0-9]+(,[a-z0-9]+)*$ ]] || { echo "expected --angles=3,0 or --angles=crowd" >&2; exit 2; }
					bench+=("$1")
					shift
					;;
			esac
		fi
		launch=(run "${bench[@]}")
		if [ $# = 0 ]; then frame "${launch[@]}"; else put "$@"; fi
		if [ ${#bench[@]} -gt 0 ]; then
			OUTS=$REPO/.wt/.out
			mkdir -p "$OUTS"
			log=$OUTS/frame_bench_$(date +%Y%m%d_%H%M%S).log
			frame cat > "$log"
			echo "the whole log: $log"
		fi
		;;
	stop) frame stop ;;
	log) frame log "${2:-60}" ;;
esac
