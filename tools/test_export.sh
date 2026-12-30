#!/usr/bin/env bash
# Real exports, discarded here. No game, headset, network or changes to the caller's index.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
test_tmp
test_dir=$TEST_TMP

# A PC with no Godot still advertises exactly the catalog the game validates.
import_scripts
"$GODOT" --headless --xr-mode off --path "$ROOT/godot" -s "$ROOT/tools/mcp_catalog.gd" -- "$test_dir/catalog.json"
cmp "$test_dir/catalog.json" "$ROOT/tools/mcp_catalog.json" || {
	echo "Stale MCP catalog. Regenerate it with the command in tools/mcp_catalog.gd." >&2
	exit 1
}
python3 "$ROOT/tools/test_frame_mcp.py" > "$test_dir/mcp.log" 2>&1 &     # mostly waits
mcp=$!

# The fixture: a repository of its own with this whole tree, its local edits and new files too.
cd "$test_dir"
git init -q
git -C "$ROOT" --git-dir="$test_dir/.git" --work-tree="$ROOT" add -A
git checkout-index -a
resource() {
	printf '[gd_resource type="Resource" format=3]\n\n[resource]\nresource_name = "%s"\n' "$2" > "$1"
}
resource godot/tracked.tres original
git add godot
git -c user.name=Codex -c user.email=codex@openai.com -c commit.gpgSign=false commit -qm fixture
rev=$(git rev-parse --short HEAD)
full=$(git rev-parse HEAD)
# What this test itself puts beside the fixture's files is no part of its tree.
{ echo '/*'; git ls-tree --name-only HEAD | sed 's|^|!/|'; } > .git/info/exclude

# Read the actual embedded pack, with no files from the game on the search path.
mkdir inspect
echo 'config_version=5' > inspect/project.godot
# Beside what another build of Godot left in the user's cache, over which it would crash (flake.nix).
mkdir -p cache/godot
echo "another build's" > "cache/godot/editor_doc_cache-$("$GODOT" --version | cut -d. -f1,2).res"
XDG_CACHE_HOME=$PWD/cache "$GODOT" --headless --path inspect --import >/dev/null
paths=(tracked.tres renamed.tres "new file.tres" build/ignored.tres tests/excluded.tres scratch/excluded.tres)
contents() {   # executable, paths: its label and those resources, as Godot reads them
	"$GODOT" --headless --path inspect -s "$ROOT/tools/read_build.gd" -- "$@" > contents
	# The installer reads the label by itself.
	python3 - "$1" contents <<'EOF'
import json, sys
from pathlib import Path
sys.path.insert(0, "tools")
from frame_build import marker
godot = [json.loads(s.removeprefix("metadata: ")) for s in open(sys.argv[2]) if s.startswith("metadata: ")]
own = marker(Path(sys.argv[1]))
assert godot == [own], f"Godot reads {godot}, frame_build.py {own}"
EOF
	grep -E '^(build|resource): ' contents
}

# What each case does to its copy of the repository.
untracked() { resource "godot/new file.tres" new; }
staged() { untracked; git add "godot/new file.tres"; }
clean() { :; }
modified() { resource godot/tracked.tres changed; }
renamed() { mv godot/tracked.tres godot/renamed.tres; }
deleted() { rm godot/tracked.tres; }
ignored() { resource godot/build/ignored.tres ignored; }
excluded() {
	resource godot/tests/excluded.tres excluded
	mkdir -p godot/scratch godot/.godot
	touch godot/scratch/.gdignore
	resource godot/scratch/excluded.tres excluded
	echo cached > godot/.godot/cache
	echo notes > godot/notes.txt
	echo stale > godot/build.json
}
build() {   # case, suffix, expected resources (path and resource_name); check: the preset's
	local expected=$rev$2 file=wormhole_vr.arm64 source=$full flags=() zip
	[ -z "$2" ] || source=-
	[ -z "$check" ] || flags+=(--check)
	on_exit
	cd "$test_dir/cases/$1$check"
	"$1"
	tools/export.sh --export-only "${flags[@]}" "$1" &
	wait $!
	if [ "$1" = clean ]; then
		tools/export.sh --export-only --pc-linux "${flags[@]}" "$1" &
		wait $!
	fi
	zip=godot/build/wormhole_vr_$1${check}_${expected}_steam_frame.zip
	unzip -oq "$zip" "$file"
	printf '%s\n' "build: $expected $source" "${@:3}" > expected
	contents "$PWD/$file" "${paths[@]}" > actual
	diff -u expected actual
	if [ "$1" = clean ]; then
		unzip -oq "${zip/steam_frame/pc_linux}" wormhole_vr.x86_64
		contents "$PWD/wormhole_vr.x86_64" "${paths[@]}" | diff -u expected -
	fi
	[ "$1" != excluded ] || grep -qx stale godot/build.json
	# A program lying beside its ZIP would have nothing to tell whether it passed stereo.
	if ls godot/build | grep -vE '^(wormhole_vr_.*\.zip|ignored\.tres)$'; then echo "expected nothing but ZIPs"; exit 1; fi
	mv godot/build/*.zip "$test_dir/godot/build/"
	echo "PASS $1$check"
}

# An export is one thread of Godot for seconds. In turn the sixteen were CI's longest wait, so each
# gets a copy of the repository and they run side by side, one per core.
original="resource: tracked.tres original"
new="resource: new file.tres new"
mkdir -p cases godot/build
cases=()
case_() {
	while [ "$(jobs -rp | wc -l)" -gt "${JOBS:-$(nproc)}" ]; do wait -n || true; done    # and mcp
	mkdir "cases/$1$check"
	cp -r .git .gitignore godot tools inspect "cases/$1$check/"
	build "$@" &
	cases+=($!)
}
for check in "" _check; do
	case_ untracked + "$original" "$new"
	case_ staged + "$original" "$new"
	case_ clean "" "$original"
	case_ modified + "resource: tracked.tres changed"
	case_ renamed + "resource: renamed.tres original"
	case_ deleted +
	case_ ignored + "$original" "resource: build/ignored.tres ignored"
	case_ excluded "" "$original"
done
for pid in "${cases[@]}"; do wait "$pid"; done   # one that failed ends the test here
wait $mcp || { cat "$test_dir/mcp.log"; exit 1; }
cat "$test_dir/mcp.log"
# It times its small processes, so not beside the exports, which take every core. What follows
# takes one.
python3 "$ROOT/tools/test_run_godot.py" > "$test_dir/run_godot.log" 2>&1 &
run_godot=$!
rm -rf cases
zip=godot/build/wormhole_vr_excluded_check_${rev}_steam_frame.zip

# Builds that start, and every way they can fail to (the exported ones run in CI: ci.yml, builds).
mkdir started
start() {   # the lines a program prints, its exit status
	printf '#!/usr/bin/env bash\nprintf "%%s\\n" "Vulkan 1.4.318 - Forward Mobile - Using Device #0: Unknown - llvmpipe" %s\nexit %s\n' "$1" "$2" > started/program
	chmod +x started/program
	rm -f started.zip
	python3 -m zipfile -c started.zip started/program
	tools/test_build.sh started.zip > started.log 2>&1
}
start "'build: $rev'" 0 || { cat started.log; exit 1; }
for lines in "'build: $rev+'" "'build: $rev' 'SCRIPT ERROR: x'" "'build: $rev' 'ERROR: x'" \
		"'build: $rev' 'WARNING: 2 RIDs of type \"Texture\" were leaked.'"; do
	if start "$lines" 0; then echo "took a broken build: $lines"; exit 1; fi
done
if start "'build: $rev'" 134; then echo "took a crash for a start"; exit 1; fi
echo "PASS started builds"

# Run the real installer on both ends of a fake SSH connection. Only this fixture's
# copy of the script sees a fake vrcmd. No external commands reach a device or GitHub.
mkdir bin device
export PATH="$PWD/bin:$PATH" WH_FRAME=frame.invalid DEVICE=$PWD/device CALLS=$PWD/calls
export EXE=$DEVICE/wormhole-vr/wormhole_vr.arm64
receipt=$DEVICE/.local/state/wormhole-vr/installed
export LOG="$DEVICE/.local/share/godot/app_userdata/Wormhole VR/logs/godot.log"
sed -i 's|VRCMD=/opt/steamvr/bin/linuxarm64/vrcmd|VRCMD=$DEVICE/vrcmd|; s|DRIVER=/usr/lib/libvulkan_freedreno.so|DRIVER=$DEVICE/driver.so|' tools/frame.sh
grep -q 'VRCMD=$DEVICE/vrcmd' tools/frame.sh
grep -q 'DRIVER=$DEVICE/driver.so' tools/frame.sh
known=$(sed -n 's/^ *FRAME_DRIVER = "\(.*\)";$/\1/p' flake.nix)
[ -n "$known" ]
printf '\0libdrm\0%s\0ELF\0' "$known" > device/driver.so
sed -i 's|/etc/os-release|"$DEVICE/os-release"|' tools/frame.sh     # there is none yet: this is a PC
grep -q '"$DEVICE/os-release"' tools/frame.sh
mkdir -p "${LOG%/*}" "$DEVICE/.local/share/Steam/userdata/1/config"
printf '\002appid\000\001\000\000\000"%s"' "$EXE" > "$DEVICE/.local/share/Steam/userdata/1/config/shortcuts.vdf"
cat > bin/getent <<'EOF'
#!/usr/bin/env bash
[[ $* == 'hosts office.local' ]] && echo '192.0.2.1 office.local'
EOF
cat > bin/avahi-resolve <<'EOF'
#!/usr/bin/env bash
[[ $1 == -4 && $2 == -n && ( $3 == frame.local || $3 == spare.local ) ]] || exit 1
printf '%s\t192.0.2.2\n' "$3"
EOF
cat > bin/ssh <<'EOF'
#!/usr/bin/env bash
set -eu
host=${WH_FRAME:-steamos@frame.local}
name=${host#*@}
port=22
alias=
case $name in
	spare.local) port=2222 ;;
	headset) name=frame.local; alias=my-frame ;;
esac
if [[ $1 == -G ]]; then
	[[ ${!#} == "$host" ]]
	printf 'hostname %s\nport %s\n' "$name" "$port"
	if [[ -n $alias ]]; then echo "hostkeyalias $alias"; fi
	exit 0
fi
declare -A options=()
while [[ $1 == -o ]]; do options[${2%%=*}]=${2#*=}; shift 2; done
[[ ${options[BatchMode]} == yes && ${options[StrictHostKeyChecking]} == yes && ${options[UpdateHostKeys]} == no ]]
forward=
if [[ $1 == -W ]]; then forward=$2; shift 2; fi
if [[ $1 == -- ]]; then shift; fi
dest=$1
if [[ ${0##*/} == scp ]]; then dest=${2%%:*}; fi
[[ $dest == "$host" ]]
address=${options[HostName]:-$name}
case $name in
	frame.local|spare.local) [[ $address == 192.0.2.2 ]] ;;
	*) [[ $address == "$name" ]] ;;
esac
# Trust only the original known_hosts entry, never the address from Avahi.
key=${options[HostKeyAlias]:-${alias:-$address}}
case $host in
	spare.local) expected='[spare.local]:2222' ;;
	headset) expected=my-frame ;;
	*) expected=$name ;;
esac
if [[ $key != "$expected" || -n ${CHANGED_KEY:-} ]]; then
	echo 'Host key verification failed.' >&2
	exit 255
fi
if [[ ${0##*/} == scp ]]; then
	echo scp >> "$CALLS"
	dest=$DEVICE/${2##*:}
	cp "$1" "$dest"
	if [ -n "${BREAK_TRANSFER:-}" ]; then printf altered >> "$dest"; fi
elif [[ -n $forward ]]; then
	[[ $forward == 127.0.0.1:47653 ]]
	if [[ -n ${NO_GAME:-} ]]; then echo 'channel 0: open failed: connect failed: Connection refused' >&2; exit 255; fi
	cat
elif [[ -n ${NO_DRIVER:-} && ${!#} == driver ]]; then
	echo "Connection to $name closed by remote host." >&2
	exit 255
elif [[ $2 != true ]]; then
	shift
	export HOME=$DEVICE
	exec "$@"
fi
EOF
ln bin/ssh bin/scp
cat > bin/steam <<'EOF'
#!/usr/bin/env bash
echo steam >> "$CALLS"
echo "build: $EXPECTED" > "$LOG"
[ -z "${BENCH:-}" ] || printf 'bench: start\nbench: %s\n' "$BENCH" >> "$LOG"
[ -z "${PIXELS:-}" ] || printf 'pixels: %s\nbench: done\n' "$PIXELS" >> "$LOG"
# what the game is asked for, before frame.sh takes the request away
find "$DEVICE" -name bench_at_start -exec cp {} "$DEVICE/asked" \;
EOF
cp "$ROOT/tools/fake_steamvr.sh" device/vrcmd
printf '%s\n' power.pauseCompositorOnStandby=true power.turnOffScreensTimeout=5.000000 > device/steamvr
printf '#!/usr/bin/env bash\necho pkill >> "$CALLS"\n' > bin/pkill
printf '#!/usr/bin/env bash\n[ "$1" = -x ] || { [ -n "${BUSY:-}" ] && ! grep -qx pkill "$CALLS"; }   # SteamVR always runs\n' > bin/pgrep
printf '#!/usr/bin/env bash\necho gh >> "$CALLS"\nexit 1\n' > bin/gh
chmod +x bin/* device/vrcmd

reject() {
	local message=$1
	shift
	# A game that has just ended still gets its settings given back (test_frame.sh).
	for _ in $(seq 600); do [ -e "$DEVICE/.local/state/wormhole-vr/steamvr-before" ] || break; sleep 0.1; done
	[ ! -e "$DEVICE/.local/state/wormhole-vr/steamvr-before" ] || { echo "SteamVR's settings are not given back"; exit 1; }
	: > calls
	if "$@" > rejection.log 2>&1 || ! grep -F "$message" rejection.log; then
		echo "expected rejection ($message): $*"
		cat rejection.log
		exit 1
	fi
	if grep -Ex 'steam|vrcmd|pkill' calls; then echo "disturbed the wearer"; exit 1; fi
}
# System resolver, explicit address and Avahi (with and without an SSH user).
echo last-line > "$LOG"
for host in user@office.local user@192.0.2.3 steamos@frame.local spare.local headset; do
	WH_FRAME=$host tools/frame.sh log 1 | grep -Fx last-line
	WH_FRAME=$host tools/frame.sh --mcp-transport < "$LOG" | cmp - "$LOG"
done
# The saved log ends with its own run's lines per frame, never with those of another build's run.
echo "tf 1" > "${LOG%/*}/frames_12.log"
here() { HOME=$DEVICE bash tools/frame.sh --here cat; }
[ "$(here)" = last-line ]
printf '%s\n' "every frame: frames_12.log" last-line > "$LOG"
[ "$(here)" = "$(printf '%s\n' "every frame: frames_12.log" last-line "tf 1")" ]
rm "${LOG%/*}/frames_12.log"
echo "PASS a speed check's lines per frame"
reject "cannot resolve missing.local" env WH_FRAME=missing.local tools/frame.sh --mcp-transport
reject "Host key verification failed" env -u WH_FRAME CHANGED_KEY=1 tools/frame.sh log
reject "Host key verification failed" env -u WH_FRAME CHANGED_KEY=1 tools/frame.sh --mcp-transport
reject "connect failed: Connection refused" env -u WH_FRAME NO_GAME=1 tools/frame.sh --mcp-transport
echo "PASS Frame address, host key and MCP forwarding"

# Even a clean, correctly named plain export has no local stereo evidence.
dirty=godot/build/wormhole_vr_untracked_${rev}+_steam_frame.zip
ln "$dirty" "${dirty/+_/_}"
for archive in "$zip" "$dirty" "${dirty/+_/_}" godot/build/wormhole_vr_clean_*_pc_linux.zip; do
	reject "no full stereo result" tools/frame.sh put "$archive"
	reject "no full stereo result" tools/frame.sh put --pc-linux "$archive"
	[ ! -s calls ]
done
reject "no installation verification" tools/frame.sh run
# The help names every command and flag the script takes.
help=$(tools/frame.sh --help)
taken=$(sed -n 's/^\t--here|\(.*\)|--mcp-transport) ;;$/\1/p' tools/frame.sh | tr '|' '\n')
[ "$(sort <<<"$taken" | xargs)" = "log mcp put run stop" ]
for command in $taken; do
	grep -q "^  tools/frame.sh $command " <<<"$help" || { echo "not in frame.sh's help: $command"; exit 1; }
done
for flag in --check --pc-linux --bench --angles --tour --play; do
	grep -q -- "$flag" <<<"$help" || { echo "not in frame.sh's help: $flag"; exit 1; }
done
tail -n 1 <<<"$help" | grep "^CI run and its exact artifact"
help=$(tools/export.sh --help)
for flag in --check --pc-linux --export-only; do grep -q -- "$flag" <<<"$help"; done
reject "only installed" tools/frame.sh run --pc-linux "$rev"
for selector in PART=1 UNITS=headset; do
	reject "unset PART and UNITS" env "$selector" tools/export.sh
	reject "unset PART and UNITS" env "$selector" tools/test_stereo.sh --full
done

# The exporter's --full takes neither a selector nor a driver.
reject "usage: tools/test_stereo.sh" tools/test_stereo.sh --full --radv
reject "usage: tools/test_stereo.sh" tools/test_stereo.sh --radv --full
# What draws in the tests, on a PC with a discrete AMD card and an integrated one. Never open a real
# device: vulkaninfo and Godot are stubs that note who asked for which driver, and draw nothing.
like_the_pc() {
	unset CI
	export WORMHOLE_SHELL=nix XR_RUNTIME_JSON=$PWD/openxr_monado.json VK_LOADER_LAYERS_DISABLE='~implicit~'
	export VK_ICD_FILENAMES=$PWD/lvp_icd.test.json RADV_ICD=$PWD/radeon.json DRIVERS=$PWD/drivers
	export DISPLAY=:unused WAYLAND_DISPLAY=unused VK_DRIVER_FILES=/unused
	touch "$VK_ICD_FILENAMES" "$RADV_ICD" "$XR_RUNTIME_JSON"
	: > "$DRIVERS"
}
cat > bin/vulkaninfo <<'EOF'
#!/usr/bin/env bash
set -eu
[ "$1" = --summary ] && [ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}${VK_DRIVER_FILES:-}" ] || exit 1
echo "vulkaninfo ${VK_ICD_FILENAMES##*/}" >> "$DRIVERS"
echo 'GPU0:
	deviceType = PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU
	driverID = DRIVER_ID_MESA_RADV'
[ -n "${INTEGRATED_ONLY:-}" ] || echo 'GPU1:
	deviceType = PHYSICAL_DEVICE_TYPE_DISCRETE_GPU
	driverID = DRIVER_ID_MESA_RADV'
EOF
cat > bin/fake_godot <<'EOF'
#!/usr/bin/env bash
[[ " $* " != *" --import "* ]] || exit 0
driver=${VK_DRIVER_FILES:-$VK_ICD_FILENAMES}     # as the Vulkan loader takes them
echo "godot ${driver##*/}${MESA_VK_WSI_DEBUG:+ $MESA_VK_WSI_DEBUG}$(grep -o -- ' --gpu-index [0-9]*' <<<"$*")" >> "$DRIVERS"
EOF
chmod +x bin/vulkaninfo bin/fake_godot
(
	like_the_pc
	drivers() {   # a suite, its arguments: what its runs of Godot were given, and whether the card was asked for
		: > "$DRIVERS"
		if env GODOT="$PWD/bin/fake_godot" UNITS=desktop "$@" > drivers.log 2>&1; then echo "$1 passed without a render"; fi
		sort -u "$DRIVERS"
	}
	for suite in tools/test.sh tools/test_stereo.sh; do
		names=()
		[ "$suite" != tools/test.sh ] || names=(grab)
		diff - <(drivers "$suite" "${names[@]}") <<<'godot lvp_icd.test.json' || { cat drivers.log; exit 1; }
		diff - <(drivers "$suite" --radv "${names[@]}") <<<$'godot radeon.json sw --gpu-index 1\nvulkaninfo radeon.json' \
			|| { cat drivers.log; exit 1; }
		for no_card in INTEGRATED_ONLY=1 RADV_ICD= RADV_ICD=/nonexistent; do
			: > "$DRIVERS"
			reject "needs a discrete AMD GPU" env "$no_card" GODOT="$PWD/bin/fake_godot" "$suite" --radv "${names[@]}"
			if grep godot "$DRIVERS"; then echo "$suite went on without the card it was told to take"; exit 1; fi
		done
	done
	reject Monado env XR_RUNTIME_JSON=/dev/null tools/test.sh grab
	# A driver chosen by hand in the flake's shell. The OpenXR test has no --radv.
	for suite in test test_stereo test_openxr; do
		reject "need the flake's lavapipe" env VK_ICD_FILENAMES="$RADV_ICD" GODOT="$PWD/bin/fake_godot" "tools/$suite.sh"
	done
	# Both devices use RADV. Success on the integrated one is still wrong.
	(
		ROOT=$PWD
		. tools/env.sh
		test_session --radv
		run_godot_x() { echo "Vulkan 1.4 - Using Device #0: AMD - Integrated (RADV)" > "$2"; }
		if godot_x wrong.log 10; then exit 1; fi
		grep -q 'godot_x: expected Vulkan device' wrong.log
	)
	echo "PASS only --radv takes the PC's video card"
)

# Replace only the *fixture's* expensive renders. Model partial success, interruption,
# failed exit after writing a result, and a live edit between snapshot and verdict.
cat > tools/test_stereo.sh <<'EOF'
#!/usr/bin/env bash
set -eu
test "$1" = --full
mkdir -p .wt
# Whatever the real test reads, now or after its next change, must be here: the snapshot is the whole
# tree the export was started in, with its edits, new files and deletions.
repo=${DEVICE%/device}
files() {   # a tree, a name: .wt/<name>, the mode, content and path of each file Git sees in it
	export GIT_INDEX_FILE=$PWD/.wt/index.$2
	git -C "$1" --git-dir="$repo/.git" --work-tree="$1" add -A
	git --git-dir="$repo/.git" ls-files -s > ".wt/$2"
}
files "$repo" tree
files "$PWD" snapshot
diff .wt/tree .wt/snapshot || { echo "the snapshot is not the tree it was made from"; exit 1; }
case $RESULT in
	partial) exit 0 ;;
	interrupted) kill -TERM $$ ;;
	failed) echo failed > .wt/full-stereo; exit 1 ;;
	cancel) sleep 60 ;;
	driver)
		ROOT=$PWD
		. tools/env.sh
		test_session "$1"
		echo "stereo ${VK_ICD_FILENAMES##*/}" >> "$DRIVERS"
		;;
	hold)
		touch "$DEVICE/waiting"
		for _ in $(seq 600); do
			if [ -f "$DEVICE/resume" ]; then break; fi
			sleep 0.1
		done
		files "$PWD" later
		diff .wt/snapshot .wt/later
		;;
esac
echo passed > .wt/full-stereo
EOF
# The record of a test someone ran by hand in this tree.
mkdir -p .wt
echo stale > .wt/full-stereo
for result in partial interrupted failed; do
	reject "stereo failed or interrupted" env RESULT="$result" tools/export.sh "$result"
	reject "failed or interrupted" tools/frame.sh run godot/build/wormhole_vr_${result}_*_steam_frame.zip
	reject "stereo failed or interrupted" env RESULT="$result" tools/export.sh --pc-linux "$result"
	reject "failed or interrupted" tools/frame.sh put --pc-linux godot/build/wormhole_vr_${result}_*_pc_linux.zip
	[ ! -s calls ]
done
# The inputs are the same for the same tree, and others after an edit of what only the stereo test reads.
inputs() { grep -ho '"inputs": "[0-9a-f]\{64\}"' .wt/verified/*.json | sort -u | wc -l; }
[ "$(inputs)" = 1 ]
echo '# edited' >> ref/geo.py
(
	like_the_pc
	RESULT=driver tools/export.sh driver > driver.log 2>&1 || { cat driver.log; exit 1; }
	diff - "$DRIVERS" <<<'stereo lvp_icd.test.json'
)
[ "$(inputs)" = 2 ]
echo "PASS the exporter leaves the video card alone"
# Interrupt the public command as well as the child test. Neither may leave
# a successful result, even if an earlier run of the same inputs passed.
RESULT=cancel tools/export.sh cancelled > cancel.log 2>&1 &
job=$!
for _ in $(seq 600); do
	grep -q 'full stereo pending' cancel.log && break
	kill -0 "$job" || { cat cancel.log; exit 1; }
	sleep 0.1
done
grep -q 'full stereo pending' cancel.log
kill -TERM "$job"
if wait "$job"; then echo "continued after cancellation"; exit 1; fi
reject incomplete tools/frame.sh put godot/build/wormhole_vr_cancelled_*.zip

for target in "$PWD/godot" ../../outside; do
	ln -s "$target" ref/outside
	reject "ref/outside leads out of the tree" tools/export.sh outside
	rm ref/outside
done

resource godot/tracked.tres before
echo '# local-test' > godot/tests/new_test.gd
echo '# local-test' > ref/new_reference.py
rm ref/test_crease.py
RESULT=hold tools/export.sh offline > pending.log 2>&1 &
job=$!
for _ in $(seq 600); do
	[ ! -e device/waiting ] || ! grep -q 'full stereo pending' pending.log || break
	kill -0 "$job" || { cat pending.log; exit 1; }
	sleep 0.1
done
grep -q 'full stereo pending' pending.log
resource godot/tracked.tres after
echo '# after' >> ref/geo.py
rm godot/tests/new_test.gd ref/new_reference.py
archives=(godot/build/wormhole_vr_offline_*_"$rev"+_steam_frame.zip)
[ "${#archives[@]}" = 1 ]
offline=${archives[0]}
reject incomplete tools/frame.sh put "$offline"
touch device/resume
wait "$job" || { cat pending.log; exit 1; }
ln "$offline" "${offline/+_/_}"
reject renamed tools/frame.sh put "${offline/+_/_}"
reject "not a one-eye" tools/frame.sh put --check "$offline"
cp "$offline" altered.zip
printf altered >> altered.zip
reject "no full stereo result" tools/frame.sh run altered.zip
reject "changed executable" env BREAK_TRANSFER=1 tools/frame.sh put "$offline"
# Executables that are not what was exported, each with a record of its own as if it had passed:
# only what is inside them can stop them.
mkdir spoiled
python3 - "$offline" .wt/verified spoiled <<'EOF'
import hashlib, json, re, struct, sys, zipfile
from pathlib import Path
source, records, dest = map(Path, sys.argv[1:])
sha256 = lambda path: hashlib.sha256(path.read_bytes()).hexdigest()
proof = json.loads((records / (sha256(source) + ".json")).read_text())
with zipfile.ZipFile(source) as z:
    name, = z.namelist()
    good = z.read(name)

def only(what):
    assert good.count(what) == 1, (what, good.count(what))
    return good.index(what)

def put(at, data, build=good):
    return build[:at] + data + build[at + len(data):]

def entry(file):   # in the pack's directory: length, name to whole fours, offset, size, MD5, flags
    padded = file + bytes(-len(file) % 4)
    return only(struct.pack("<I", len(padded)) + padded) + 4

length, = struct.unpack("<Q", good[-12:-4])
start = len(good) - 12 - length
label = json.dumps({k: proof[k] for k in ("commit", "variant", "inputs", "attempt")}).encode() + b"\n"
at = only(label)
other = label.replace(proof["inputs"].encode(), b"0" * 64)
md5 = entry(b"build.json") + 12 + 16
cases = {
    "end_cut": good[:-1000],
    "half": good[:len(good) // 2],
    "end_kept": good[:start + 200] + good[-12:],
    "no_pack": good[:start],
    "empty": b"",
    "version": put(start + 4, struct.pack("<I", 9)),
    "length": put(len(good) - 12, struct.pack("<Q", 1 << 63)),
    "directory": put(start + 32, struct.pack("<Q", 1 << 62)),
    "size": put(entry(b"build.json") + 12 + 8, struct.pack("<Q", (1 << 64) - 1)),
    "no_label": put(entry(b"build.json"), b"built.json"),
    "two_labels": put(entry(b"scene.json"), b"build.json"),
    "byte": put(at + label.index(proof["inputs"].encode()), b"x"),
    "forged": put(md5, hashlib.md5(other).digest(), put(at, other)),
}
for case, build in cases.items():
    archive = dest / f"{case}.zip"
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_STORED) as z:
        z.writestr(name, build)
    record = dict(proof, name=archive.name, archive=sha256(archive), executable=hashlib.sha256(build).hexdigest())
    (records / (record["archive"] + ".json")).write_text(json.dumps(record))
EOF
while read -r case message; do
	reject "$message" tools/frame.sh put "spoiled/$case.zip" < /dev/null
	[ ! -s calls ]
	rm "spoiled/$case.zip"
done <<'EOF'
end_cut no pack embedded in the executable
half no pack embedded in the executable
end_kept no pack embedded in the executable
no_pack no pack embedded in the executable
empty no pack embedded in the executable
version unknown pack format 9
length no pack embedded in the executable
directory cannot verify the build
size damaged build.json in the executable
no_label expected one build.json in the executable, found 0
two_labels expected one build.json in the executable, found 2
byte damaged build.json in the executable
forged embedded inputs or preset do not match
EOF
rmdir spoiled
[ ! -e "$EXE" ]
export EXPECTED=$rev+
# With no more than SteamOS itself has: from a PC without Nix, then on the headset itself.
mkdir stock
for name in bash env python3 git ssh scp gh getent avahi-resolve steam pkill pgrep flock sed grep cut cat tail \
		seq sleep stat sha256sum mktemp mkdir rm cp mv chmod install sync timeout dirname readlink; do
	ln -s "$(command -v $name)" "stock/$name"
done
stock() { env -u WORMHOLE_SHELL -u GODOT PATH="$PWD/stock" "$@"; }
if stock bash -c 'command -v nix || command -v godot || command -v podman || command -v docker'; then exit 1; fi
stock tools/frame.sh put "$offline"
grep -q ' local$' "$receipt"
mkdir device/before
mv "$receipt" "$EXE" device/before/
echo ID=steamos > device/os-release
: > calls
HOME=$DEVICE stock tools/frame.sh run "$offline"
HOME=$DEVICE stock tools/frame.sh run     # what is there, by its record
HOME=$DEVICE stock tools/frame.sh stop
if grep -qx scp calls; then echo "the headset connected to itself"; exit 1; fi
HOME=$DEVICE stock tools/frame.sh log 1 | grep -Fx "build: $EXPECTED"
cmp "$EXE" device/before/wormhole_vr.arm64
rm device/os-release
: > calls
env -u WH_FRAME tools/frame.sh run "$offline"  # Avahi for the transfer and the remote command
tools/frame.sh run
[ "$(grep -cx steam calls)" = 2 ]
# The pixels' watch: the request reaches the game, and only a clean flight passes.
PIXELS=clean tools/frame.sh run --bench --pixels=2 | grep -Fx 'pixels: clean'
[ "$(cat "$DEVICE/asked")" = --pixels=2 ]
if PIXELS='BAD, in 3 pictures' tools/frame.sh run --bench --pixels > flight.log; then echo "passed a flight with black pixels"; exit 1; fi
grep -Fx 'pixels: BAD, in 3 pictures' flight.log
if grep -qx gh calls; then echo "used GitHub for a local ZIP"; exit 1; fi
contents "$EXE" tracked.tres | grep -Fx "resource: tracked.tres before"
# SteamOS brings another driver: each launch and installation says so, and only then. It succeeds
# with any driver, also when the headset goes off before it can be asked.
says() {   # what the last line must say of the driver ("": nothing), the command
	local want=$1 code=0 last
	shift
	"$@" > said.log 2>&1 || code=$?
	last=$(tail -1 said.log)
	if [ $code != 0 ] || { [ -n "$want" ] && [[ $last != *"$want"* ]]; } || { [ -z "$want" ] && [[ $last == *driver* ]]; }; then
		echo "expected success and \"$want\" of the driver, not exit $code: $*"
		cat said.log
		exit 1
	fi
}
says "" tools/frame.sh run
says "could not ask the headset" env NO_DRIVER=1 tools/frame.sh run
says "could not ask the headset" env NO_DRIVER=1 tools/frame.sh put "$offline"
printf '\0Mesa 28.1.0 (git-0123456789)\0' > device/driver.so
says "another driver now, Mesa 28.1.0 (git-0123456789):" tools/frame.sh run
says "another driver now, Mesa 28.1.0 (git-0123456789):" tools/frame.sh put "$offline"
rm device/driver.so
says "another driver now, unknown:" tools/frame.sh run
printf '\0%s\0' "$known" > device/driver.so
says "" tools/frame.sh put "$offline"
echo "PASS a driver the tools do not know"
echo bench: start > "$LOG"
reject "speed check" env BUSY=1 tools/frame.sh put "$offline"
# Stopped from the menu, it is over and the app is free. As the result of --bench it is no success.
echo bench: stopped >> "$LOG"
: > calls
BUSY=1 tools/frame.sh put "$offline"
if BENCH=stopped tools/frame.sh run --bench > bench.log 2>&1; then echo "took a stopped speed check for a whole one"; exit 1; fi
grep -F "the speed check did not finish" bench.log
BENCH=done tools/frame.sh run --bench
printf 'headset: free\nheadset: The wear sensor reports the headset worn.\nrefresh: 144\n' > "$LOG"
reject "may be in use (The wear sensor" env BUSY=1 tools/frame.sh put "$offline"
reject "may be in use (The wear sensor" env BUSY=1 tools/frame.sh run
echo "headset: free" >> "$LOG"
BUSY=1 tools/frame.sh put "$offline"
printf altered >> "$EXE"
reject "changed executable" tools/frame.sh run
RESULT=ok tools/export.sh --check one_eye
tools/frame.sh put --check godot/build/wormhole_vr_one_eye_*_check_${rev}+_steam_frame.zip
grep -q ' steam_frame_check ' "$receipt"
tools/frame.sh run
echo "PASS offline local install and relaunch"

# The PC build shows its picture in the same headset, so it takes the same proof to install. It
# goes where Steam on this PC starts it, without a connection to the Frame.
pc=$PWD/pc/wormhole-vr/wormhole_vr.x86_64
put_pc() { env HOME="$PWD/pc" WH_FRAME=missing.local tools/frame.sh put --pc-linux "$@"; }
rm -f device/waiting device/resume
resource godot/tracked.tres before
echo '# local-test' > godot/tests/new_test.gd
RESULT=hold tools/export.sh --pc-linux stream > pending.log 2>&1 &
job=$!
for _ in $(seq 600); do
	[ ! -e device/waiting ] || ! grep -q 'full stereo pending' pending.log || break
	kill -0 "$job" || { cat pending.log; exit 1; }
	sleep 0.1
done
stream=$(ls godot/build/wormhole_vr_stream_*_pc_linux.zip)
reject incomplete put_pc "$stream"
touch device/resume
wait "$job" || { cat pending.log; exit 1; }
reject "not a steam_frame build" tools/frame.sh put "$stream"
reject "not a pc_linux build" put_pc "$offline"
reject "not a one-eye" put_pc --check "$stream"
[ ! -e "$pc" ]
: > calls
stock env HOME="$PWD/pc" WH_FRAME=missing.local tools/frame.sh put --pc-linux "$stream"
[ ! -s calls ]
[ -x "$pc" ]
unzip -p "$stream" wormhole_vr.x86_64 | cmp - "$pc"
RESULT=ok tools/export.sh --pc-linux --check one_eye
one_eye=$(ls godot/build/wormhole_vr_one_eye_*_pc_linux.zip)
put_pc --check "$one_eye" | grep -F "(pc_linux_check, local), full stereo passed"
says "" put_pc --check "$one_eye"     # nothing of the headset, which it does not touch
# Two at once, one caught in the middle of its copy: what Steam starts is a whole program all along.
cat > bin/install <<'EOF'
#!/usr/bin/env bash
set -eu   # -m 755 from to
rm -f "$4"
exec 3> "$4"
head -c 1000 "$3" >&3
if mkdir "$DEVICE/copying" 2>/dev/null; then
	for _ in $(seq 600); do [ ! -f "$DEVICE/resume" ] || break; sleep 0.1; done
fi
tail -c +1001 "$3" >&3
chmod "$2" "$4"
EOF
chmod +x bin/install
rm device/resume
put_pc "$stream" > pending.log 2>&1 &
job=$!
for _ in $(seq 600); do [ ! -e device/copying ] || break; sleep 0.1; done
[ -e device/copying ]
unzip -p "$one_eye" wormhole_vr.x86_64 | cmp - "$pc"
put_pc --check "$one_eye"
unzip -p "$one_eye" wormhole_vr.x86_64 | cmp - "$pc"
touch device/resume
wait "$job" || { cat pending.log; exit 1; }
unzip -p "$stream" wormhole_vr.x86_64 | cmp - "$pc"
[ "$(ls "${pc%/*}")" = "${pc##*/}" ]
rm bin/install
echo "PASS PC build for streaming"

# Two pushes of the same commit, with different attempts and both presets.
# The latest push must win for a SHA, the requested branch for a branch name.
# UNTESTED: main's run left the tests out, the merged pull request's (43) passed them. What else can be
# wrong with that proof: test_ci_proof.py.
export REV=$rev FULL=$full EXPECTED=$rev
cat > bin/gh <<'EOF'
#!/usr/bin/env python3
import base64, hashlib, json, os, sys
from pathlib import Path
from urllib.parse import parse_qs, urlsplit
assert sys.argv[1] == "api"
request = urlsplit(sys.argv[2].split("{repo}/")[1])
path, query = request.path, parse_qs(request.query)
full, short = os.environ["FULL"], os.environ["REV"]
fault = os.environ.get("FAULT", "")
if fault == "source":
    full = full[:-1] + ("0" if full[-1] != "0" else "1")
runs = [
    dict(id=45, run_attempt=2, head_branch="main",
         conclusion=fault if fault in ("failure", "cancelled") else "success"),
    dict(id=44, run_attempt=1, head_branch="fix/clean", conclusion="success"),
    dict(id=43, run_attempt=1, head_branch="fix/merged", conclusion="success"),
]
head = "d" * 40     # the pull request's
for run in runs:
    run.update(head_sha=head if run["id"] == 43 else full, event="push", path=".github/workflows/ci.yml",
               status="completed", run_started_at="2026-01-02T09:00:00Z")
if path == f"commits/{full}/pulls":
    pull = dict(number=1, merged_at="2026-01-02T09:30:00Z", merge_commit_sha=full,
                base=dict(ref="main"), head=dict(ref="fix/merged", sha=head))
    print(json.dumps([] if fault == "pushed" else [pull]))
elif path.startswith("git/commits/"):
    print(json.dumps(dict(tree=dict(sha=("e" if fault == "files" and path.endswith(head) else "f") * 40))))
elif path.startswith("commits/"):
    print(json.dumps(dict(sha=full)))
elif path.startswith("contents/"):     # tools/stereo_parts.txt, and ci.yml, asked only what it does not have
    print(json.dumps(dict(content=base64.b64encode(b"# shares\nplace0\ncheck0\n").decode())))
elif path == "actions/workflows/ci.yml/runs":
    assert query["event"] == ["push"]
    runs = [r for r in runs if [r["head_sha"]] == query["head_sha"]]
    if "branch" in query and fault != "branch":
        runs = [r for r in runs if r["head_branch"] in query["branch"]]
    print(json.dumps(dict(total_count=len(runs), workflow_runs=runs[:int(query["per_page"][0])])))
elif path.startswith("actions/artifacts/"):
    artifact = int(path.split("/")[2])
    assert artifact in (10, 11, 12, 13, 20, 21, 22, 23) and path.endswith("/zip")
    suffix = "_check" if artifact % 2 or fault == "variant" else ""
    target = "pc_linux" if artifact % 10 > 1 else "steam_frame"
    data = Path(f"godot/build/wormhole_vr_clean{suffix}_{short}_{target}.zip").read_bytes()
    sys.stdout.buffer.write(data + (b"other" if fault == "digest" else b""))
else:
    number = int(path.split("/")[2])
    run = next(r for r in runs if r["id"] == number)
    if path == f"actions/runs/{number}":
        if fault == "retry":
            run["run_attempt"] += 1
        print(json.dumps(run))
        sys.exit()
    if path == f"actions/runs/{number}/attempts/{run['run_attempt']}/jobs":
        skipped = number == 45 and "UNTESTED" in os.environ or number == 43 and fault == "skipped"
        jobs = []
        for part in (1, 2)[:1 if fault == "cut" else 2]:
            end = "skipped" if skipped else "success"
            step = dict(name=f'Run PART={part} OUT="$PWD/stereo" tools/test_stereo.sh', conclusion=end)
            jobs.append(dict(name=f"stereo {part}", conclusion=end, started_at="2026-01-02T09:00:05Z", steps=[step]))
        print(json.dumps(dict(total_count=len(jobs), jobs=jobs)))
        sys.exit()
    assert path == f"actions/runs/{number}/artifacts"
    label = run["head_branch"].replace("/", "-")
    attempt = run["run_attempt"]
    artifacts = []
    for i, (target, suffix) in enumerate((t, s) for t in ("steam_frame", "pc_linux") for s in ("", "_check")):
        actual = "_check" if fault == "variant" else suffix
        data = Path(f"godot/build/wormhole_vr_clean{actual}_{short}_{target}.zip").read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        producer = dict(id=46 if fault == "push" else number, head_sha=full)
        item = dict(id=(10 if number == 45 else 20) + i, workflow_run=producer,
                    expired=fault == "expired", digest="sha256:" + digest,
                    created_at="2026-01-02T10:00:00Z")
        def name(origin):
            return f"wormhole_vr_{label}{origin}{suffix}_{short}_{target}.zip"
        # Earlier attempts can remain listed after a partial rerun, even if
        # this attempt published nothing. Dates cannot disambiguate these files.
        if attempt > 1:
            artifacts.append(dict(item, id=1+i, name=name(f"_ci-{number}-1")))
            artifacts.append(dict(item, id=5+i, name=name("")))
            if fault == "old":
                continue
        artifacts.append(dict(item, name=name(f"_ci-{number}-{attempt}")))
    if fault == "pages":
        artifacts[:0] = [dict(name=f"logs-{i}") for i in range(100)]
    size = int(query["per_page"][0])
    start = (int(query.get("page", ["1"])[0]) - 1) * size
    print(json.dumps(dict(total_count=len(artifacts), artifacts=artifacts[start:start+size])))
EOF
reject "ended with failure" env FAULT=failure tools/frame.sh put "$rev"
reject "ended with cancelled" env FAULT=cancelled tools/frame.sh put "$rev"
reject "different CI run" env FAULT=branch tools/frame.sh put fix/clean
reject "different CI run" env FAULT=retry tools/frame.sh put "$rev"
reject "wrong artifact source" env FAULT=push tools/frame.sh put "$rev"
reject "expected one wormhole_vr_main_ci-45-2_" env FAULT=old tools/frame.sh put "$rev"
reject "expired archive" env FAULT=expired tools/frame.sh put "$rev"
reject "ZIP digest" env FAULT=digest tools/frame.sh put "$rev"
for fault in source variant; do
	reject "embedded source or preset" env FAULT="$fault" tools/frame.sh put "$rev"
done
for fault in files pushed skipped; do
	reject "$(case $fault in files) echo "has other files" ;; pushed) echo "not a merged pull request" ;; *) echo "«stereo 1» in ci-43-1 is skipped" ;; esac)" \
		env UNTESTED=1 FAULT="$fault" tools/frame.sh put "$rev"
done
reject "did not run the whole stereo test" env FAULT=cut tools/frame.sh put fix/clean
UNTESTED=1 tools/frame.sh put "$rev" 2>&1 | grep -F "ci-43-1: passed stereo"
grep -q ' steam_frame .* ci-45-2-10$' "$receipt"
FAULT=pages stock tools/frame.sh run "$rev" 2>&1 | grep -F "ci-45-2: passed stereo"
grep -q ' steam_frame .* ci-45-2-10$' "$receipt"
tools/frame.sh run --check fix/clean
grep -q ' steam_frame_check .* ci-44-1-21$' "$receipt"
reject "ended with failure" env FAULT=failure HOME="$PWD/pc" tools/frame.sh put --pc-linux "$rev"
put_pc "$rev" | grep -F "$rev (pc_linux, ci-45-2-12), full stereo passed"
unzip -p "godot/build/wormhole_vr_clean_${rev}_pc_linux.zip" wormhole_vr.x86_64 | cmp - "$pc"
put_pc --check fix/clean | grep -F "$rev (pc_linux_check, ci-44-1-23), full stereo passed"
printf '#!/usr/bin/env bash\nexit 1\n' > bin/gh
tools/frame.sh run
cp "$receipt" "$EXE.verified"
mv "$receipt" device/saved
reject "no installation verification" tools/frame.sh run
mv device/saved "$receipt"
printf edited >> "$EXE"
reject "changed executable" tools/frame.sh run
[ -z "$(find .wt -maxdepth 1 -name 'put.*' -print -quit)" ]
echo "PASS CI install and offline relaunch"
wait $run_godot || { cat "$test_dir/run_godot.log"; exit 1; }
cat "$test_dir/run_godot.log"
