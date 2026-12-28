#!/usr/bin/env bash
# tools/frame.sh gives the headset back as it took it: however a run ends, SteamVR has the
# owner's settings again and no speed check is left asked for. And while the game times or the headset
# is in use, it leaves the game there. Both ends run here for real, over a
# made-up connection, with a stand-in for SteamVR (fake_steamvr.sh), Steam and the game. No Godot and
# no headset. Installing and starting a build that has not passed stereo: test_export.sh.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/repo.sh"
mkdir -p "$REPO/.wt/.out"
box=$(mktemp -d "$REPO/.wt/.out/test-frame.XXXXXX")
export DEVICE=$box/device WH_FRAME=frame.invalid REAL_SLEEP=$(command -v sleep)
export EXE=$DEVICE/wormhole-vr/wormhole_vr.arm64
data="$DEVICE/.local/share/godot/app_userdata/Wormhole VR"
export ASK=$data/bench_at_start LOG=$data/logs/godot.log
state=$DEVICE/.local/state/wormhole-vr
# Everything that runs "on the headset" has its home there.
on_device() { grep -lzxF "HOME=$DEVICE" /proc/[0-9]*/environ 2>/dev/null | cut -d/ -f3; }
but_steamvr() {
	local p
	for p in $(on_device); do grep -qszxF FAKE_STEAMVR=1 "/proc/$p/environ" || [ ! -e "/proc/$p" ] || echo "$p"; done
}
trap 'kill -9 $(on_device) 2>/dev/null || true; rm -rf "$box"' EXIT

mkdir -p "$box"/{bin,tools} "$DEVICE/wormhole-vr" "$state" "$data/logs" "$DEVICE/.local/share/Steam/userdata/1/config"
git init -q "$box"   # or frame.sh would keep its logs in this repository
cp "$ROOT/tools/repo.sh" "$box/tools/"
cp "$ROOT/flake.nix" "$box/"
sed 's|VRCMD=/opt/steamvr/bin/linuxarm64/vrcmd|VRCMD=$DEVICE/vrcmd|' "$ROOT/tools/frame.sh" > "$box/tools/frame.sh"
grep -q 'VRCMD=$DEVICE/vrcmd' "$box/tools/frame.sh"
chmod +x "$box/tools/frame.sh"
cp "$ROOT/tools/fake_steamvr.sh" "$DEVICE/vrcmd"
config=$DEVICE/.config/openvr/config
mkdir -p "$config"
printf '{"config": ["%s", "/elsewhere"], "version": 1}' "$config" > "${config%/*}/openvrpaths.vrpath"
echo game > "$EXE"
sha=$(sha256sum "$EXE" | cut -d' ' -f1)
echo "$sha 1234567 steam_frame $sha local" > "$state/installed"
printf '\002appid\000\001\000\000\000"%s"' "$EXE" > "$DEVICE/.local/share/Steam/userdata/1/config/shortcuts.vdf"

# The game: a process under the installed program's name. Asked for a speed check, it quits after it.
cat > "$box/bin/steam" <<'EOS'
#!/usr/bin/env bash
if [ "${GAME:-}" = none ]; then exit 0; fi
exec -a "$EXE" bash -c '
	echo "build: 1234567" > "$LOG"
	if [ -e "$ASK" ]; then
		rm "$ASK"
		echo "bench: start" >> "$LOG"
		for _ in $(seq 40); do sleep 1; done
		echo "bench: done" >> "$LOG"
		exit
	fi
	while :; do sleep 1; done'
EOS
# LINK=cut: the connection breaks once the game runs. Nobody reads what the other end writes
# then, and nobody tells it. LINK=killed: the script at the other end dies as well.
cat > "$box/bin/ssh" <<'EOS'
#!/usr/bin/env bash
set -eu
[ "$1" != -G ] || { printf 'hostname frame.invalid\nport 22\n'; exit; }
while [ "$1" != -- ]; do shift; done
shift 2
[ "$1" != true ] || exit 0
export HOME=$DEVICE
[ -n "${LINK:-}" ] || exec "$@"
mkfifo "$DEVICE/link.$$"
setsid "$@" <&0 > "$DEVICE/link.$$" 2>&1 &
while read -r line; do
	echo "$line"
	case $line in build:*) break ;; esac
done < "$DEVICE/link.$$"
[ "$LINK" = cut ] || kill -9 $!
exit 255
EOS
# The real one would find the SteamVR this PC runs.
cat > "$box/bin/pgrep" <<'EOS'
#!/usr/bin/env bash
signal=-TERM found=1 name=
while [[ $1 == -* ]]; do
	case $1 in -f) ;; -x) name=1 ;; *) signal=$1 ;; esac
	shift
done
for p in /proc/[0-9]*; do
	mapfile -d '' -t args 2>/dev/null < "$p/cmdline" || continue
	if [ -z "$name" ]; then [[ "${args[*]}" =~ $1 ]] || continue
	else [ "${args[0]##*/}" = "$1" ] && grep -qzxF "HOME=$DEVICE" "$p/environ" 2>/dev/null || continue; fi
	found=0
	if [ "${0##*/}" = pgrep ]; then echo "${p#/proc/}"; else kill "$signal" "${p#/proc/}" 2>/dev/null || true; fi
done
exit $found
EOS
cp "$box/bin/pgrep" "$box/bin/pkill"
# Faster than life.
cat > "$box/bin/sleep" <<'EOS'
#!/usr/bin/env bash
exec "$REAL_SLEEP" "$(awk "BEGIN { print $1 / ${FASTER:-20} }")"
EOS
chmod +x "$box"/bin/*
export PATH="$box/bin:$PATH"
cd "$box"

# The owner's settings as vrcmd prints them, and SteamVR's file with them among others.
owner() { printf '%s\n' "power.pauseCompositorOnStandby=$1" "power.turnOffScreensTimeout=$2" power.other=7.000000; }
awake=$(owner false 3600.000000)
to_disk() {
	python3 - "$1" "$config/steamvr.vrsettings" <<'EOP'
import json, sys
power = {k.split(".")[1]: json.loads(v) for k, v in (line.split("=") for line in sys.argv[1].split())}
usual = {"pauseCompositorOnStandby": True, "turnOffScreensTimeout": 5.0}
power = {k: v for k, v in power.items() if usual.get(k) != v}
json.dump({"power": power, "steamvr": {"sharpening": True, "installID": "1"}}, open(sys.argv[2], "w"), indent=3)
EOP
}
from_disk() {   # what SteamVR will read when it starts
	python3 - "$config/steamvr.vrsettings" <<'EOP'
import json, sys
d = json.load(open(sys.argv[1]))
power = {"pauseCompositorOnStandby": True, "turnOffScreensTimeout": 5.0, "other": 0.0, **d.pop("power", {})}
assert d == {"steamvr": {"sharpening": True, "installID": "1"}}, f"SteamVR's other settings are {d}"
for k, v in power.items():
    print(f"power.{k}={str(v).lower() if isinstance(v, bool) else format(v, '.6f')}")
EOP
}
steamvr() {   # start | end (as it does itself) | crash
	case $1 in
		start)
			HOME=$DEVICE FAKE_STEAMVR=1 setsid bash -c 'exec -a vrserver bash "$0" serve' "$ROOT/tools/fake_steamvr.sh" > /dev/null 2>&1 &
			disown
			until_true test -e "$DEVICE/steamvr" || fail "SteamVR did not start"
			;;
		end) kill -TERM $(pgrep -x vrserver); until_true away || fail "SteamVR did not end" ;;
		crash) kill -9 $(pgrep -x vrserver); rm -f "$DEVICE/steamvr" "$DEVICE/closing" ;;
	esac
}
away() { ! pgrep -x vrserver > /dev/null; }
begin() {   # what the case is, the owner's settings. Clears up after a case that failed.
	name=$1
	was=$(owner "${@:2}")
	kill -9 $(on_device) 2>/dev/null || true
	rm -f "$state"/steamvr* "$ASK" "$DEVICE"/steamvr* "$DEVICE"/{closing,let-go} "$LOG" "$box/bin/python3"
	to_disk "$was"
	steamvr start
}
fail() {
	echo "FAIL $name: $1"
	echo "SteamVR has:"; cat "$DEVICE/steamvr" 2>/dev/null || echo "(does not run)"
	echo "its file has:"; from_disk || true
	echo "what frame.sh set:"; cat "$DEVICE/steamvr.log" 2>/dev/null || true
	echo "its output:"; cat out 2>/dev/null || true
	exit 1
}
frame() { tools/frame.sh "$@" > out 2>&1; }
until_true() { local i; for i in $(seq 200); do ! "$@" || return 0; "$REAL_SLEEP" 0.1; done; return 1; }
game() { pgrep -f "^$EXE"; }
kept_awake() { [ "$(cat "$DEVICE/steamvr")" = "$awake" ] || fail "the headset would stand by, the game would draw nothing"; }
as_it_was() {   # in SteamVR if it runs, and in its file, for the next time it starts
	[ ! -e "$DEVICE/steamvr" ] || [ "$(cat "$DEVICE/steamvr")" = "$was" ] || return 1
	[ "$(from_disk)" = "$was" ] && [ ! -e "$ASK" ]
}
given_back() {   # by the time the command has returned
	as_it_was || fail "not as it was: $was"
	! game > /dev/null || fail "the game still runs"
	until_true nobody || fail "something still runs on the headset"
	as_it_was || fail "changed again later"
	echo "PASS $name"
}
nobody() { [ -z "$(but_steamvr)" ]; }
later() { until_true as_it_was || fail "not as it was: $was"; given_back; }   # with nobody asking
power_cut() {   # and the headset is on again, SteamVR with what is on the disk
	kill -9 $(on_device)
	until_true nobody && until_true away || fail "could not stop everything"
	rm -f "$DEVICE/steamvr"
	steamvr start
}
untouched() { [ ! -e "$DEVICE/steamvr.log" ] && [ "$(stat -c %i "$config/steamvr.vrsettings")" = "$1" ] || fail "changed SteamVR"; }
put() {
	echo game > "$DEVICE/.wormhole-put.test.arm64"
	HOME=$DEVICE bash tools/frame.sh --here put .wormhole-put.test.arm64 "$sha" 1234567 steam_frame "$sha" local > out 2>&1
}
refused() {   # why. The game goes on as it was, a started one begins its log anew.
	local command
	echo "the same game" >> "$LOG"
	for command in put "frame run"; do
		if $command; then fail "$command replaced the game"; fi
		grep -qF "$1" out || fail "$command failed for another reason"
	done
	game > /dev/null && grep -qx "the same game" "$LOG" || fail "the game was stopped"
	kept_awake
}

# Each case in a shell of its own, so one that fails leaves the others to be judged.
failed=0
(
	begin "run and stop" true 60.000000
	frame run || fail "did not start"
	kept_awake
	frame stop || fail "stop failed"
	given_back
) || failed=1
(
	begin "settings of the owner's that let it draw for a while" false 300.000000
	frame stop || fail "stop failed"
	[ ! -e "$DEVICE/steamvr.log" ] || fail "changed SteamVR"
	frame run || fail "did not start"
	kept_awake
	frame stop || fail "stop failed"
	given_back
) || failed=1
(
	begin "a speed check to its end" true 0.500000
	frame run --bench || fail "the speed check failed"
	grep -q "^power.turnOffScreensTimeout=3600" "$DEVICE/steamvr.log" || fail "it never kept the headset awake"
	given_back
) || failed=1
(
	begin "stop in the middle of a speed check" true 60.000000
	tools/frame.sh run --bench > bench.out 2>&1 &
	until_true grep -qsx "bench: start" "$LOG" || fail "did not start"
	kept_awake
	frame stop || fail "stop failed"
	as_it_was || fail "not as it was: $was"
	if wait $!; then fail "took a stopped speed check for a whole one"; fi
	given_back
) || failed=1
(
	begin "put and run in the middle of a speed check" true 60.000000
	tools/frame.sh run --bench > bench.out 2>&1 &
	until_true grep -qsx "bench: start" "$LOG" || fail "did not start"
	refused "a speed check runs in the app now"
	frame stop || fail "stop failed"
	if wait $!; then fail "took a stopped speed check for a whole one"; fi
	given_back
) || failed=1
for said in "The wear sensor reports the headset worn, or has not answered yet." "The headset has moved in the last 10 seconds."; do
	(
		begin "put and run while the game says: $said" true 60.000000
		frame run || fail "did not start"
		printf 'headset: %s\n' free "$said" >> "$LOG"
		refused "the headset may be in use ($said)"
		echo "headset: free" >> "$LOG"
		put || fail "put failed with the headset free again"
		given_back
	) || failed=1
done
(
	begin "put with nothing started" true 60.000000
	file=$(stat -c %i "$config/steamvr.vrsettings")
	put || fail "put failed"
	untouched "$file"
	given_back
) || failed=1
(
	begin "stop with nothing started" true 60.000000
	file=$(stat -c %i "$config/steamvr.vrsettings")
	frame stop || fail "stop failed"
	untouched "$file"
	given_back
) || failed=1
(
	begin "stop with nothing started and no SteamVR" true 60.000000
	steamvr end
	file=$(stat -c %i "$config/steamvr.vrsettings")
	frame stop || fail "stop failed"
	untouched "$file"
	given_back
) || failed=1
(
	begin "run without SteamVR" true 60.000000
	steamvr end
	if frame run; then fail "said the headset would stay awake"; fi
	grep -q "SteamVR does not run" out || fail "failed for another reason"
	[ ! -e "$LOG" ] || fail "started the game all the same"
	given_back
) || failed=1
(
	begin "put over a started build" true 60.000000
	frame run || fail "did not start"
	put || fail "put failed"
	given_back
) || failed=1
(
	begin "a second run over the first" true 60.000000
	frame run || fail "did not start"
	frame run || fail "did not start again"
	kept_awake
	"$REAL_SLEEP" 1   # what watched the first game must not take the second one's settings away
	kept_awake
	frame stop || fail "stop failed"
	given_back
) || failed=1
(
	begin "the game does not start" true 60.000000
	if GAME=none frame run --bench; then fail "started nothing and said so"; fi
	grep -q "no new log for build" out || fail "failed for another reason"
	given_back
) || failed=1
(
	begin "stop while the game is starting" true 60.000000
	GAME=none tools/frame.sh run --bench > bench.out 2>&1 &
	until_true test -e "$ASK" || fail "did not get to the start"
	frame stop || fail "stop failed"
	as_it_was || fail "not as it was: $was"
	if wait $!; then fail "started nothing and said so"; fi
	given_back
) || failed=1
(
	begin "stop while the settings are being changed" true 60.000000
	echo power.turnOffScreensTimeout > "$DEVICE/steamvr.slow"   # the second of the two
	GAME=none tools/frame.sh run > bench.out 2>&1 &
	until_true test -s "$DEVICE/steamvr.log" || fail "changed nothing"
	frame stop || fail "stop failed"
	as_it_was || fail "not as it was: $was"
	if wait $!; then fail "started nothing and said so"; fi
	given_back
) || failed=1
(
	begin "the game crashes" true 60.000000
	frame run || fail "did not start"
	pkill -9 -f "^$EXE"
	later
) || failed=1
(
	begin "the connection breaks in a speed check" true 60.000000
	if LINK=cut frame run --bench; then fail "lost the connection and did not say so"; fi
	game > /dev/null || fail "the game ended with the connection"
	kept_awake
	later
) || failed=1
(
	begin "the script dies in a speed check" true 60.000000
	if LINK=killed frame run --bench; then fail "lost the script and did not say so"; fi
	kept_awake
	later
) || failed=1
(
	begin "the connection breaks, then stop" true 60.000000
	if LINK=cut frame run; then fail "lost the connection and did not say so"; fi
	frame stop || fail "stop failed"
	given_back
) || failed=1
(
	begin "SteamVR crashes, then stop, then it starts again" true 60.000000
	frame run || fail "did not start"
	steamvr crash
	frame stop || fail "stop failed"
	as_it_was || fail "not as it was: $was"
	steamvr start
	given_back
) || failed=1
(
	begin "SteamVR crashes with the game and starts again" true 60.000000
	frame run || fail "did not start"
	steamvr crash
	pkill -9 -f "^$EXE"
	until_true as_it_was || fail "not as it was: $was"
	steamvr start
	given_back
) || failed=1
(
	begin "SteamVR starts just as its file is written" true 60.000000
	frame run || fail "did not start"
	steamvr crash
	cat > bin/python3 <<EOP
#!/usr/bin/env bash
case "\$*" in
	*=*)   # frame.sh writes: SteamVR has read the old file a moment before
		rm "$box/bin/python3"
		HOME=$DEVICE FAKE_STEAMVR=1 setsid bash -c 'exec -a vrserver bash "\$0" serve' "$ROOT/tools/fake_steamvr.sh" > /dev/null 2>&1 < /dev/null 8>&- 9>&- &   # not frame.sh's child in earnest
		until [ -e "$DEVICE/steamvr" ]; do $REAL_SLEEP 0.05; done
		;;
esac
exec $(command -v python3) "\$@"
EOP
	chmod +x bin/python3
	frame stop || true   # may have to leave it to what waits in the background
	[ ! -e bin/python3 ] || fail "its file was not written"
	until_true as_it_was || fail "not as it was: $was"
	given_back
) || failed=1
(
	begin "stop while SteamVR closes" true 60.000000
	steamvr end
	export CLOSING=held
	steamvr start
	frame run || fail "did not start"
	kill -TERM $(pgrep -x vrserver)
	until_true test -e "$DEVICE/closing" || fail "SteamVR does not close"
	if frame stop; then fail "SteamVR answered nobody, stop said it was done"; fi
	grep -q "settings are not back yet" out || fail "failed for another reason"
	touch "$DEVICE/let-go"
	until_true as_it_was || fail "not as it was: $was"   # with nobody asking again
	steamvr start
	given_back
) || failed=1
(
	begin "SteamVR takes no changes" true 60.000000
	touch "$DEVICE/steamvr.deaf"
	if frame run; then fail "said the headset would stay awake"; fi
	grep -q "SteamVR did not take" out || fail "failed for another reason"
	[ ! -e "$LOG" ] || fail "started the game all the same"
	given_back
) || failed=1
(
	begin "SteamVR does not know a setting" true 60.000000
	sed -i /turnOffScreens/d "$DEVICE/steamvr"
	if frame run; then fail "said the headset would stay awake"; fi
	[ ! -e "$LOG" ] || fail "started the game all the same"
	[ ! -e "$DEVICE/steamvr.log" ] || fail "changed SteamVR"
	echo "PASS $name"
) || failed=1
(
	begin "the owner sets another time during the run" true 60.000000
	frame run || fail "did not start"
	"$DEVICE/vrcmd" --set-settings-float power.turnOffScreensTimeout 300
	frame stop || fail "stop failed"
	was=$(owner true 300.000000)
	given_back
) || failed=1
(
	begin "the terminal on the headset closes, then the game crashes" true 60.000000
	frame run || fail "did not start"
	kill -HUP $(but_steamvr | grep -vxF "$(game)") 2>/dev/null || true
	"$REAL_SLEEP" 0.5
	pkill -9 -f "^$EXE"
	later
) || failed=1
(
	begin "the headset is shut down, SteamVR takes a while to close" true 60.000000
	steamvr end
	export CLOSING=5
	steamvr start
	frame run || fail "did not start"
	kill -TERM $(on_device) 2>/dev/null || true
	until_true away || fail "SteamVR did not end"
	until_true nobody || fail "something still runs"
	as_it_was || fail "not as it was: $was"
	steamvr start
	given_back
) || failed=1
(
	begin "the headset is shut down, the closing SteamVR forgets what it is told" true 60.000000
	steamvr end
	export CLOSING=held FORGETS=1 FASTER=5   # frame.sh waits for 3 s
	steamvr start
	frame run || fail "did not start"
	kill -TERM $(pgrep -x vrserver)
	until_true test -e "$DEVICE/steamvr.forgets" || fail "SteamVR does not close"
	kill -TERM $(but_steamvr) 2>/dev/null || true
	"$REAL_SLEEP" 1   # time enough to tell it too early
	touch "$DEVICE/let-go"
	until_true away || fail "SteamVR did not end"
	until_true nobody || fail "something still runs"
	as_it_was || fail "not as it was: $was"
	steamvr start
	given_back
) || failed=1
(
	begin "the headset is shut down, SteamVR closes for longer than frame.sh waits" true 60.000000
	steamvr end
	export CLOSING=held
	steamvr start
	frame run || fail "did not start"
	kill -TERM $(on_device) 2>/dev/null || true
	until_true test -s "$DEVICE/steamvr.refused" || fail "SteamVR was not asked"
	touch "$DEVICE/let-go"
	until_true away || fail "SteamVR did not end"
	until_true as_it_was || fail "not as it was: $was"
	steamvr start
	given_back
) || failed=1
(
	begin "the headset is shut down, SteamVR is gone first" true 60.000000
	frame run || fail "did not start"
	steamvr end
	kill -TERM $(on_device) 2>/dev/null || true
	until_true as_it_was || fail "not as it was: $was"
	steamvr start
	given_back
) || failed=1
(
	begin "the headset is shut down, SteamVR waits for this session" true 60.000000
	frame run || fail "did not start"
	kill -TERM $(but_steamvr) 2>/dev/null || true
	later
) || failed=1
for command in "frame stop" put; do
	(
		begin "the power goes, then ${command#frame }" true 60.000000
		frame run || fail "did not start"
		power_cut
		kept_awake
		echo --angles > "$ASK"
		$command || fail "$command failed"
		given_back
	) || failed=1
done
(
	begin "the power goes, then run and stop" true 60.000000
	frame run || fail "did not start"
	power_cut
	frame run || fail "did not start"
	kept_awake
	frame stop || fail "stop failed"
	given_back
) || failed=1
for record in "" "power.pauseCompositorOnStandby=true" $'power.pauseCompositorOnStandby=true\npower.turnOffScreensTimeout='; do
	(
		begin "the power goes and takes the record of what was: '${record//$'\n'/ }'" true 60.000000
		frame run || fail "did not start"
		power_cut
		printf %s "$record" > "$state/steamvr-before"
		frame stop || fail "stop failed"
		was=$(owner true 5.000000)   # nobody knows about the 60 s any more
		given_back
	) || failed=1
done
# frame.sh before it kept a record set an hour, and a cut connection could end it half done.
for left in "false 3600.000000" "true 3600.000000"; do
	for command in "frame stop" put "frame run"; do
		(
			begin "an old frame.sh was cut and left $left, then ${command#frame }" $left
			$command || fail "$command failed"
			was=$(owner true 5.000000)
			[ "$command" != "frame run" ] || frame stop || fail "stop failed"
			given_back
		) || failed=1
	done
done
if [ $failed = 0 ]; then echo "ALL PASS"; else echo FAILED; fi
exit $failed
