#!/usr/bin/env bash
# The Steam Frame from here (the PC, or the Frame itself): puts a headset build where its Steam
# library entry runs it, starts and stops it the way the library's button does, runs the speed
# check (bench.gd) with nobody in the headset, and reads its log. Only while the owner said in the
# chat that the headset is not on them, or let it run (CLAUDE.md).
#   tools/frame.sh put [--check] <build>     a local ZIP from tools/export.sh, or
#                                            a commit or branch for CI (--check for one eye)
#   tools/frame.sh put --pc-linux [--check] <build>   the same for the PC build that streams to
#                                            the headset: into ~/wormhole-vr on this PC
#   tools/frame.sh run [--bench [--tour|--play|--angles|--copies|--pixels]] [[--check] <build>]   install and start it;
#                                            --bench quits after the speed check; --angles times
#                                            BenchAngles (--angles=3,0 selects forward steps to
#                                            repeat, --angles=crowd a group) and --copies counts
#                                            instead of timing it;
#                                            --tour and --play (=3: laps) skip the comparison and
#                                            fly the tour or play a scripted game (BenchPlay);
#                                            --pixels (=3: laps) times nothing, but flies at the
#                                            throat and checks every picture of both eyes (BenchPixels)
#   tools/frame.sh stop                      stops it; the headset stands by again unworn
#   tools/frame.sh log [lines]               the last start's log (the running one's)
#   tools/frame.sh mcp                       local tool list, SSH to the game on first use
# A local ZIP needs its own full stereo result. A commit/branch selects a successful
# CI run and its exact artifact. Even a bare run rechecks the installed executable.
#
# put and run leave alone an app in the middle of a speed check (one the owner started from the menu)
# and one in a headset that is worn or has just been moved.
# Nobody wearing it, the Frame soon stands by (vrserver.txt: "entering standby"): SteamVR
# pauses its compositor, the session never gets visible and Godot draws nothing (the log's
# "refresh:" lines: gpu 0.00 ms, no "XR session visible"). run sets power.pauseCompositorOnStandby
# off and power.turnOffScreensTimeout to an hour through vrcmd, which SteamVR takes at once. They
# are the owner's settings and SteamVR writes them to disk: whatever ends the app, they go back to
# what they were (keep_awake).
# Where: WH_FRAME (default steamos@frame.local; .local names through avahi where the system's
# resolver has no mDNS), by an SSH key (ssh-copy-id once); on the Frame itself, right here.
# So it and frame_build.py need no more than SteamOS has, and gh for a build from CI.
set -euo pipefail
usage() { sed -n '/^#   tools/,/^#$/s/^# //p' "$0"; }   # above, up to the empty line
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
	DRIVER=/usr/lib/libvulkan_freedreno.so
	vrcmd() { timeout "$1" env LD_PRELOAD= LD_LIBRARY_PATH="${VRCMD%/*}" "$VRCMD" "${@:2}" </dev/null; }   # seconds, arguments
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
	steamvr_runs() { pgrep -x vrserver >/dev/null; }
	# SteamVR's own settings file, for while it does not run: it reads it on starting. key prints
	# key=value if it is there (SteamVR leaves out what is as usual), key=value writes it.
	on_disk() {
		python3 - "$1" <<'EOF'
import json, os, sys
key, _, value = sys.argv[1].partition("=")
section, name = key.split(".")
with open(os.path.expanduser("~/.config/openvr/openvrpaths.vrpath")) as f:
    path = json.load(f)["config"][0] + "/steamvr.vrsettings"
with open(path) as f:
    settings = json.load(f)
if value:
    settings.setdefault(section, {})[name] = json.loads(value)
    with open(path + ".new", "w") as f:
        json.dump(settings, f, indent=3, ensure_ascii=False)
        f.flush()
        os.fsync(f.fileno())
    os.replace(path + ".new", path)
elif name in settings.get(section, {}):
    v = settings[section][name]
    print(f"{key}={str(v).lower() if isinstance(v, bool) else format(v, '.6f')}")
EOF
	}
	# What run sets, and what SteamVR has as it comes. As vrcmd prints them.
	AWAKE="power.pauseCompositorOnStandby=false
power.turnOffScreensTimeout=3600.000000"
	USUAL="power.pauseCompositorOnStandby=true
power.turnOffScreensTimeout=5.000000"
	# What SteamVR had before run changed it. The file is there only while something is still to be
	# given back, so also after a power cut.
	BEFORE=${RECEIPT%/*}/steamvr-before
	ASK=$HOME/$DATA/bench_at_start   # bench.gd's ASKED
	setting() {   # key=value: the same key with the value it has now
		local key=${1%%=*} type=float said
		case $1 in *=true|*=false) type=bool ;; esac
		if steamvr_runs; then
			said=$(vrcmd 10 "--settings-$type" "$key") || said=   # of a key it does not have it says nothing
		elif said=$(on_disk "$key") && [ -z "$said" ]; then
			said=$(grep "^$key=" <<<"$USUAL")
		fi
		[[ $said == "$key="?* ]] || { echo "SteamVR does not tell $key" >&2; return 1; }
		echo "$said"
	}
	# Then asked back: vrcmd's exit status does not say that SteamVR took it, and a SteamVR that
	# started while its file was written may have read the old one.
	set_to() {   # key=value
		local key=${1%%=*} value=${1#*=} type=float
		if steamvr_runs; then
			case $value in true) type=bool value=1 ;; false) type=bool value=0 ;; esac
			vrcmd 10 "--set-settings-$type" "$key" "$value" >/dev/null 2>&1 || true
		else
			on_disk "$1" || true
		fi
		[ "$(setting "$1")" = "$1" ] || { echo "SteamVR did not take $1" >&2; return 1; }
	}
	nudge() { vrcmd 1 --handlewakeup >/dev/null 2>&1 || true; }   # SteamVR looks at the new timeout
	# Both lock BEFORE: a stop during a launch must not find it half done.
	stay_awake() (
		exec 9>"$BEFORE.lock"
		flock 9
		steamvr_runs || { echo "SteamVR does not run" >&2; exit 1; }
		while read -r ours; do setting "$ours" || exit 1; done <<<"$AWAKE" > "$BEFORE.new"
		sync "$BEFORE.new"   # whole and there before the first change, even if the power goes
		mv -f "$BEFORE.new" "$BEFORE"
		sync "${BEFORE%/*}"
		while read -r ours; do set_to "$ours" || exit 1; done <<<"$AWAKE"
		nudge
	)
	give_back() (   # everything run leaves on the headset. If it left nothing, nothing is changed.
		rm -f "$ASK"   # or the owner's next start would be a speed check
		exec 9>"$BEFORE.lock"
		flock 9
		was=$(cat "$BEFORE" 2>/dev/null || true)
		if [ "$(sed -n 's/=..*//p' <<<"$was")" != "$(cut -d= -f1 <<<"$AWAKE")" ]; then
			# No whole record. An hour is still a run's: SteamVR's own menu ends at 5 minutes. That run
			# was an older frame.sh's, which kept no record. What the owner had is not known any more.
			hour=$(tail -n 1 <<<"$AWAKE")
			now=$(setting "$hour") || exit 1
			[ "$now" = "$hour" ] || { rm -f "$BEFORE"; exit 0; }
			echo "an earlier run was cut and left the headset awake: back to SteamVR's usual settings"
			was=$USUAL
		fi
		while read -r before; do
			now=$(setting "$before") || exit 1
			if grep -qxF "$now" <<<"$AWAKE"; then set_to "$before" || exit 1
			elif [ "$now" != "$before" ]; then echo "$now was set in SteamVR during the run: it stays"; fi
		done <<<"$was"
		nudge
		rm -f "$BEFORE"
	)
	# Beside the app, from before the first change. The app can crash or be quit from SteamVR's
	# panel, the SSH session can break and this script die with it. So a process that only waits for
	# the app to be gone gives the settings back.
	keep_awake() {
		trap '' HUP   # the terminal frame.sh runs in on the Frame itself closes
		trap shut_down TERM
		exec 8>"$LOCK"   # opened anew: the launch's own descriptor would share its lock
		# Under the lock no launch is on its way, so an app that is not there is over.
		until flock 8 && ! running && give_back; do
			flock -u 8
			sleep 2
		done
	}
	# The headset is switched off. This session is told at once, SteamVR takes some 5 s more to close
	# and writes its file at the end. What it is told meanwhile can be lost, so first let it finish.
	# But it may be waiting for this session to end, so not for long.
	shut_down() {
		for _ in $(seq 15); do steamvr_runs || break; sleep 1; done
		until give_back; do sleep 1; done
		exit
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
	LOCK=${EXE%/*}/.install.lock
	case $1 in put|run|stop) mkdir -p "${EXE%/*}" "${RECEIPT%/*}" ;; esac
	if [ "$1" = put ] || [ "$1" = run ]; then
		exec 8>"$LOCK"
		# keep_awake holds it for a few seconds at most, a launch for up to a minute.
		flock -w 10 8 || { echo "another installation or launch is in progress" >&2; exit 1; }
	fi
	if [ "$1" = put ]; then
		shift 2
		verified "$upload" "$1"
		if busy || worn; then exit 1; fi
		printf '%s %s %s %s %s\n' "$1" "$2" "$3" "$4" "$5" > "$upload.verified"
		echo "verified $2 ($3, $5) inputs $4 executable $1"
		shift 5
		stop
		give_back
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
			give_back
			keep_awake </dev/null >/dev/null 2>&1 &
			stay_awake
			if [ "${2:-}" = --bench ]; then
				mkdir -p "${ASK%/*}"
				printf '%s' "${3:-}" > "$ASK"
			fi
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
				give_back || true   # keep_awake goes on trying
				exit 1
			fi
			exec 8>&-
			[ "${2:-}" = --bench ] || exit 0
			# the check takes minutes; the app quits after it (bench.gd, start_if_asked)
			hours=1
			[[ ${3:-} != --pixels=* ]] || hours=${3#--pixels=}   # a lap is half an hour at 30 pictures a second
			for _ in $(seq $((3600 * hours))); do running || break; sleep 1; done
			running && { echo "the check did not end within $hours h"; stop; }
			give_back || true
			grep -q '^bench: done' "$LOGS/godot.log" || { echo "the speed check did not finish:"; tail -5 "$LOGS/godot.log"; exit 1; }
			if [[ ${3:-} == --pixels* ]]; then
				grep -E '^pixels: (one pass|split pass|bad|not checked|clean|BAD|FAILED)' "$LOGS/godot.log" | cut -c1-400 | tail -40
				exit 0   # judged once the whole log is on the other side
			fi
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
		stop)
			stop
			give_back || { echo "SteamVR's settings are not back yet: tools/frame.sh stop again" >&2; exit 1; }
			;;
		log) tail -n "${2:-60}" "$LOGS/godot.log" ;;
		cat)
			cat "$LOGS/godot.log"
			# a speed check's line per frame, in the file this very log names (journal.gd)
			frames=$(sed -n 's/^every frame: \(frames_[0-9]*\.log\)$/\1/p' "$LOGS/godot.log" | tail -1)
			[ -z "$frames" ] || cat "$LOGS/$frames"
			;;
		driver) grep -aom1 'Mesa [0-9][^(]*(git-[0-9a-f]*)' "$DRIVER" || echo unknown ;;   # as tools/adreno_stats.sh reads its own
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
if [[ " $* " == *" --pc-linux "* ]]; then
	# Streams from this PC: nothing to do on the Frame. The owner starts it, in their own SteamVR.
	[ "$1 $2" = "put --pc-linux" ] || { echo "a PC build is only installed: tools/frame.sh put --pc-linux <build>" >&2; exit 2; }
elif [ "$1" != --mcp-transport ] && grep -qsx 'ID=steamos' /etc/os-release; then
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
	local tmp upload proof exe new
	local -a fields
	mkdir -p "$ROOT/.wt"
	tmp=$(mktemp -d "$ROOT/.wt/put.XXXXXXXXXXXX")
	trap 'rm -rf "$tmp"' EXIT
	proof=$(python3 "$ROOT/tools/frame_build.py" "$REPO/.wt/verified" "$tmp" "$@")
	read -ra fields <<<"$proof"
	[ "${#fields[@]}" = 5 ] || { echo "missing build verification" >&2; exit 1; }
	if [ "$1" = --pc-linux ]; then
		exe=$HOME/wormhole-vr/wormhole_vr.x86_64
		new=$exe.${tmp##*.}   # its own: two at once must not write into one file
		trap 'rm -rf "$tmp" "$new"' EXIT
		mkdir -p "${exe%/*}"
		install -m 755 "$tmp/${exe##*/}" "$new"
		mv -f "$new" "$exe"   # a running game keeps the old file
		echo "$exe: ${fields[1]} (${fields[2]}, ${fields[4]}), full stereo passed"
		exit 0
	fi
	upload=.wormhole-${tmp##*/}.arm64
	copy "$tmp/wormhole_vr.arm64" "$upload"
	frame put "$upload" "${fields[@]}" "${launch[@]}"
)

# The compiler's report (tools/adreno_stats.sh) is made with the driver the headset has, and SteamOS
# updates it without a word: the last line of put and run says when it has. They have done their work
# by then, so a headset that no longer answers is no failure of theirs.
known_driver() {
	local known now
	known=$(sed -n 's/^ *FRAME_DRIVER = "\(.*\)";$/\1/p' "$ROOT/flake.nix")   # as text: the Frame has no Nix
	now=$(frame driver) || { echo "could not ask the headset which driver it has" >&2; return 0; }
	[ "$now" = "$known" ] || echo "the headset has another driver now, $now: tools/adreno_stats.sh tells of $known until FRAME_DRIVER and MESA_COMMIT in flake.nix are brought up to it" >&2
}

launch=()
case ${1:-} in
	put) shift; put "$@"; [ "${1:-}" = --pc-linux ] || known_driver ;;
	run)
		shift
		bench=()
		if [ "${1:-}" = --bench ]; then
			bench+=(--bench)
			shift
			case ${1:-} in
				--angles|--copies|--pixels) bench+=("$1"); shift ;;
				--tour|--play) bench+=("$1=1"); shift ;;
				--tour=*|--play=*|--pixels=*)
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
			[[ ${bench[1]:-} != --pixels* ]] || grep -qx 'pixels: clean' "$log" || exit 1
		fi
		known_driver
		;;
	stop) frame stop ;;
	log) frame log "${2:-60}" ;;
esac
