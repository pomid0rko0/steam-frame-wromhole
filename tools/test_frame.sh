#!/usr/bin/env bash
# tools/frame.sh gives the headset back as it took it: however a run ends, SteamVR has the
# owner's settings again and no speed check is left asked for. Both ends run here for real, over a
# made-up connection, with a stand-in for SteamVR (fake_vrcmd.sh), Steam and the game. No Godot and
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
trap 'kill -9 $(on_device) 2>/dev/null || true; rm -rf "$box"' EXIT

mkdir -p "$box"/{bin,tools} "$DEVICE/wormhole-vr" "$state" "$data/logs" "$DEVICE/.local/share/Steam/userdata/1/config"
git init -q "$box"   # or frame.sh would keep its logs in this repository
cp "$ROOT/tools/repo.sh" "$box/tools/"
sed 's|VRCMD=/opt/steamvr/bin/linuxarm64/vrcmd|VRCMD=$DEVICE/vrcmd|' "$ROOT/tools/frame.sh" > "$box/tools/frame.sh"
grep -q 'VRCMD=$DEVICE/vrcmd' "$box/tools/frame.sh"
chmod +x "$box/tools/frame.sh"
cp "$ROOT/tools/fake_vrcmd.sh" "$DEVICE/vrcmd"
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
# The Ubuntu of CI has no procps.
cat > "$box/bin/pgrep" <<'EOS'
#!/usr/bin/env bash
signal=-TERM found=1
while [[ $1 == -* ]]; do [ "$1" = -f ] || signal=$1; shift; done
for p in /proc/[0-9]*; do
	mapfile -d '' -t args 2>/dev/null < "$p/cmdline" || continue
	[[ "${args[*]}" =~ $1 ]] || continue
	found=0
	[ "${0##*/}" = pgrep ] || kill "$signal" "${p#/proc/}" 2>/dev/null || true
done
exit $found
EOS
cp "$box/bin/pgrep" "$box/bin/pkill"
# Twenty times faster.
cat > "$box/bin/sleep" <<'EOS'
#!/usr/bin/env bash
exec "$REAL_SLEEP" "$(awk "BEGIN { print $1 / 20 }")"
EOS
chmod +x "$box"/bin/*
export PATH="$box/bin:$PATH"
cd "$box"

owner() { printf '%s\n' "power.pauseCompositorOnStandby=$1" "power.turnOffScreensTimeout=$2" power.other=7.000000; }
awake=$(owner false 3601.000000)
begin() {   # what the case is, the owner's settings. Clears up after a case that failed.
	name=$1
	was=$(owner "${@:2}")
	kill -9 $(on_device) 2>/dev/null || true
	rm -f "$state"/steamvr* "$ASK"
	echo "$was" > "$DEVICE/steamvr"
	rm -f "$DEVICE"/steamvr.* "$LOG"
}
fail() {
	echo "FAIL $name: $1"
	echo "SteamVR has:"; cat "$DEVICE/steamvr" || true
	echo "what frame.sh set:"; cat "$DEVICE/steamvr.log" 2>/dev/null || true
	echo "its output:"; cat out 2>/dev/null || true
	exit 1
}
frame() { tools/frame.sh "$@" > out 2>&1; }
until_true() { local i; for i in $(seq 200); do ! "$@" || return 0; "$REAL_SLEEP" 0.1; done; return 1; }
game() { pgrep -f "^$EXE"; }
kept_awake() { [ "$(cat "$DEVICE/steamvr")" = "$awake" ] || fail "the headset would stand by, the game would draw nothing"; }
as_it_was() { [ "$(cat "$DEVICE/steamvr")" = "$was" ] && [ ! -e "$ASK" ]; }
given_back() {   # by the time the command has returned
	as_it_was || fail "not as it was: $was"
	! game || fail "the game still runs"
	until_true nobody || fail "something still runs on the headset"
	as_it_was || fail "changed again later"
	echo "PASS $name"
}
nobody() { [ -z "$(on_device)" ]; }
later() { until_true as_it_was || fail "not as it was: $was"; given_back; }   # with nobody asking
untouched() { [ ! -e "$DEVICE/steamvr.log" ] || fail "changed SteamVR"; }
put() {
	echo game > "$DEVICE/.wormhole-put.test.arm64"
	HOME=$DEVICE bash tools/frame.sh --here put .wormhole-put.test.arm64 "$sha" 1234567 steam_frame "$sha" local > out 2>&1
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
	begin "settings that already keep it awake" false 7200.000000
	frame run || fail "did not start"
	frame stop || fail "stop failed"
	given_back
) || failed=1
(
	begin "a speed check to its end" true 0.500000
	frame run --bench || fail "the speed check failed"
	grep -q "^power.turnOffScreensTimeout=3601" "$DEVICE/steamvr.log" || fail "it never kept the headset awake"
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
	begin "put with nothing started" true 60.000000
	put || fail "put failed"
	untouched
	given_back
) || failed=1
(
	begin "stop with nothing started" true 60.000000
	frame stop || fail "stop failed"
	untouched
	given_back
) || failed=1
(
	begin "stop with nothing started and no SteamVR" true 60.000000
	mv "$DEVICE/steamvr" "$DEVICE/off"
	frame stop || fail "stop failed"
	mv "$DEVICE/off" "$DEVICE/steamvr"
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
	game || fail "the game ended with the connection"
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
	begin "SteamVR crashes and starts again" true 60.000000
	frame run || fail "did not start"
	mv "$DEVICE/steamvr" "$DEVICE/off"
	if frame stop; then fail "SteamVR was away, stop said it was done"; fi
	grep -q "settings are not back yet" out || fail "failed for another reason"
	"$REAL_SLEEP" 1
	mv "$DEVICE/off" "$DEVICE/steamvr"   # with what run had set: SteamVR writes that to disk
	later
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
	echo "$was" | grep -v turnOffScreens > "$DEVICE/steamvr"
	was=$(cat "$DEVICE/steamvr")
	if frame run; then fail "said the headset would stay awake"; fi
	[ ! -e "$LOG" ] || fail "started the game all the same"
	given_back
) || failed=1
(
	begin "the owner sets another time during the run" true 60.000000
	frame run || fail "did not start"
	sed -i 's/^power.turnOffScreensTimeout=.*/power.turnOffScreensTimeout=300.000000/' "$DEVICE/steamvr"
	frame stop || fail "stop failed"
	was=$(owner true 300.000000)
	given_back
) || failed=1
(
	begin "the terminal on the headset closes, then the game crashes" true 60.000000
	frame run || fail "did not start"
	kill -HUP $(on_device | grep -vxF "$(game)") 2>/dev/null || true
	"$REAL_SLEEP" 0.5
	pkill -9 -f "^$EXE"
	later
) || failed=1
(
	begin "the headset is shut down" true 60.000000
	frame run || fail "did not start"
	kill -TERM $(on_device) 2>/dev/null || true
	later
) || failed=1
for command in "frame stop" put; do
	(
		begin "the power goes, then ${command#frame }" true 60.000000
		frame run || fail "did not start"
		kill -9 $(on_device)
		until_true nobody || fail "could not stop everything"
		kept_awake
		echo --angles > "$ASK"
		$command || fail "$command failed"
		given_back
	) || failed=1
done
(
	begin "the power goes, then run and stop" true 60.000000
	frame run || fail "did not start"
	kill -9 $(on_device)
	until_true nobody || fail "could not stop everything"
	frame run || fail "did not start"
	kept_awake
	frame stop || fail "stop failed"
	given_back
) || failed=1
if [ $failed = 0 ]; then echo "ALL PASS"; else echo FAILED; fi
exit $failed
