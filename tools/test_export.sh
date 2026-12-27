#!/usr/bin/env bash
# Real Frame exports, discarded here. No game, headset, network or changes to the caller's index.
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

cd "$test_dir"
git init -q
git -C "$ROOT" archive HEAD godot .gitignore | tar -xf -
mkdir tools
cp "$ROOT"/tools/{*.sh,*.py,*.gd,stereo_parts.txt} tools/
cp -r "$ROOT/tools/compare" tools/
resource() {
	printf '[gd_resource type="Resource" format=3]\n\n[resource]\nresource_name = "%s"\n' "$2" > "$1"
}
resource godot/tracked.tres original
git add .gitignore godot tools
git -c user.name=Codex -c user.email=codex@openai.com -c commit.gpgSign=false commit -qm fixture
rev=$(git rev-parse --short HEAD)
full=$(git rev-parse HEAD)

# Read the actual embedded pack, with no files from the game on the search path.
mkdir inspect
echo 'config_version=5' > inspect/project.godot
"$GODOT" --headless --path inspect --import >/dev/null
paths=(tracked.tres renamed.tres "new file.tres" build/ignored.tres tests/excluded.tres scratch/excluded.tres)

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
	tools/export.sh "${flags[@]}" "$1" &
	wait $!
	zip=godot/build/wormhole_vr_$1${check}_${expected}_steam_frame.zip
	unzip -oq "$zip" "$file"
	printf '%s\n' "build: $expected $source" "${@:3}" > expected
	"$GODOT" --headless --path inspect -s "$ROOT/tools/read_build.gd" -- "$PWD/$file" "${paths[@]}" \
		| grep -E '^(build|resource): ' > actual
	diff -u expected actual
	[ "$1" != excluded ] || grep -qx stale godot/build.json
	mv "$zip" "$test_dir/godot/build/"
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
known=$(sed -n 's/^FRAME_DRIVER="\(.*\)"$/\1/p' tools/setup.sh)
[ -n "$known" ]
printf '\0libdrm\0%s\0ELF\0' "$known" > device/driver.so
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
EOF
printf '#!/usr/bin/env bash\necho vrcmd >> "$CALLS"\n' > device/vrcmd
printf '#!/usr/bin/env bash\necho pkill >> "$CALLS"\n' > bin/pkill
printf '#!/usr/bin/env bash\n[ -n "${BUSY:-}" ]\n' > bin/pgrep
printf '#!/usr/bin/env bash\necho gh >> "$CALLS"\nexit 1\n' > bin/gh
chmod +x bin/* device/vrcmd

reject() {
	local message=$1
	shift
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
reject "cannot resolve missing.local" env WH_FRAME=missing.local tools/frame.sh --mcp-transport
reject "Host key verification failed" env -u WH_FRAME CHANGED_KEY=1 tools/frame.sh log
reject "Host key verification failed" env -u WH_FRAME CHANGED_KEY=1 tools/frame.sh --mcp-transport
reject "connect failed: Connection refused" env -u WH_FRAME NO_GAME=1 tools/frame.sh --mcp-transport
echo "PASS Frame address, host key and MCP forwarding"

# Even a clean, correctly named plain export has no local stereo evidence.
dirty=godot/build/wormhole_vr_untracked_${rev}+_steam_frame.zip
ln "$dirty" "${dirty/+_/_}"
for archive in "$zip" "$dirty" "${dirty/+_/_}"; do
	reject "no full stereo result" tools/frame.sh put "$archive"
	[ ! -s calls ]
done
reject "no installation verification" tools/frame.sh run
tools/frame.sh --help | grep -F -- "--verify"
tools/export.sh --help | grep -F -- "--verify"
reject "requires a Frame build" tools/export.sh --verify --pc-linux
for selector in PART=1 UNITS=headset; do
	reject "unset PART and UNITS" env "$selector" tools/export.sh --verify
	reject "unset PART and UNITS" env "$selector" tools/test_stereo.sh --full
done

# The exporter's --full has exactly the same automatic choice as an
# ordinary run, but accepts neither a selector nor an extra driver option.
for driver in --radv --lavapipe; do
	reject "usage: tools/test_stereo.sh" tools/test_stereo.sh --full "$driver"
	reject "usage: tools/test_stereo.sh" tools/test_stereo.sh "$driver" --full
done
# Exercise the PC path even on a CPU-only CI worker. Never open a real device.
(
	unset CI
	export WORMHOLE_SHELL=nix XR_RUNTIME_JSON=$PWD/openxr_monado.json VK_LOADER_LAYERS_DISABLE='~implicit~'
	export VK_ICD_FILENAMES=$PWD/lvp_icd.test.json RADV_ICD=$PWD/radeon.json
	touch "$VK_ICD_FILENAMES" "$RADV_ICD" "$XR_RUNTIME_JSON"
	export DISPLAY=:unused WAYLAND_DISPLAY=unused VK_DRIVER_FILES=/unused
	cat > bin/vulkaninfo <<'EOF'
#!/usr/bin/env bash
set -eu
[ "$1" = --summary ] && [ "$VK_ICD_FILENAMES" = "$RADV_ICD" ] || exit 1
[ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}${VK_DRIVER_FILES:-}" ] || exit 1
echo 'GPU0:
	deviceType = PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU
	driverID = DRIVER_ID_MESA_RADV'
[ -n "${INTEGRATED_ONLY:-}" ] || echo 'GPU1:
	deviceType = PHYSICAL_DEVICE_TYPE_DISCRETE_GPU
	driverID = DRIVER_ID_MESA_RADV'
EOF
	chmod +x bin/vulkaninfo
	check_device() (
		test_session "$1" || exit 2
		if [ "$2" = cpu ]; then
			[[ -z $radv_gpu && $VK_ICD_FILENAMES == */lvp_icd.test.json ]]
		else
			[[ $radv_gpu == 1 && $VK_ICD_FILENAMES == "$RADV_ICD" && $MESA_VK_WSI_DEBUG == sw ]]
		fi
	)
	check_device "" gpu
	check_device --full gpu
	check_device --radv gpu
	check_device --lavapipe cpu
	CI=true check_device --full cpu
	BUSY=1 check_device "" cpu
	INTEGRATED_ONLY=1 check_device "" cpu
	RADV_ICD=/nonexistent check_device --full cpu
	if INTEGRATED_ONLY=1 check_device --radv cpu > rejection.log 2>&1; then exit 1; fi
	grep -q -- '--radv needs' rejection.log
	if XR_RUNTIME_JSON=/dev/null check_device "" cpu > rejection.log 2>&1; then exit 1; fi
	grep -q 'Monado' rejection.log
	# Both devices use RADV. Success on the integrated one is still wrong.
	(
		test_session --full
		run_godot_x() { echo "Vulkan 1.4 - Using Device #0: AMD - Integrated (RADV)" > "$1"; }
		if godot_x wrong.log 10; then exit 1; fi
		grep -q 'godot_x: expected Vulkan device' wrong.log
	)
	echo 'PASS automatic and explicit Vulkan selection'
)

# Replace only the *fixture's* expensive renders. Model partial success, interruption,
# failed exit after writing a result, and a live edit between snapshot and verdict.
cat > tools/test_stereo.sh <<'EOF'
#!/usr/bin/env bash
set -eu
test "$1" = --full
test -s tools/run_godot.py
mkdir -p .wt
case $RESULT in
	partial) exit 0 ;;
	interrupted) kill -TERM $$ ;;
	failed) echo failed > .wt/full-stereo; exit 1 ;;
	cancel) sleep 60 ;;
	hold)
		touch "$DEVICE/waiting"
		for _ in $(seq 600); do
			if [ -f "$DEVICE/resume" ]; then break; fi
			sleep 0.1
		done
		grep -q before godot/tracked.tres
		grep -q local-test godot/tests/new_test.gd
		;;
esac
echo passed > .wt/full-stereo
EOF
for result in partial interrupted failed; do
	reject "stereo failed or interrupted" env RESULT="$result" tools/export.sh --verify "$result"
	reject "failed or interrupted" tools/frame.sh run godot/build/wormhole_vr_${result}_*.zip
	[ ! -s calls ]
done
# Interrupt the public command as well as the child test. Neither may leave
# a successful result, even if an earlier run of the same inputs passed.
RESULT=cancel tools/export.sh --verify cancelled > cancel.log 2>&1 &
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

resource godot/tracked.tres before
echo '# local-test' > godot/tests/new_test.gd
RESULT=hold tools/export.sh --verify offline > pending.log 2>&1 &
job=$!
for _ in $(seq 600); do
	[ ! -e device/waiting ] || ! grep -q 'full stereo pending' pending.log || break
	kill -0 "$job" || { cat pending.log; exit 1; }
	sleep 0.1
done
grep -q 'full stereo pending' pending.log
resource godot/tracked.tres after
rm godot/tests/new_test.gd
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
[ ! -e "$EXE" ]
export EXPECTED=$rev+
: > calls
env -u WH_FRAME tools/frame.sh run "$offline"  # Avahi for the transfer and the remote command
tools/frame.sh run
[ "$(grep -cx steam calls)" = 2 ]
if grep -qx gh calls; then echo "used GitHub for a local ZIP"; exit 1; fi
"$GODOT" --headless --path inspect -s "$ROOT/tools/read_build.gd" -- "$EXE" tracked.tres | grep -Fx "resource: tracked.tres before"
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
printf altered >> "$EXE"
reject "changed executable" tools/frame.sh run
RESULT=ok tools/export.sh --verify --check one_eye
tools/frame.sh put --check godot/build/wormhole_vr_one_eye_*_check_${rev}+_steam_frame.zip
grep -q ' steam_frame_check ' "$receipt"
tools/frame.sh run
echo "PASS offline local install and relaunch"

# Two pushes of the same commit, with different attempts and both presets.
# The latest push must win for a SHA, the requested branch for a branch name.
export REV=$rev FULL=$full EXPECTED=$rev
cat > bin/gh <<'EOF'
#!/usr/bin/env python3
import hashlib, json, os, sys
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
]
for run in runs:
    run.update(head_sha=full, event="push", path=".github/workflows/ci.yml", status="completed")
if path.startswith("commits/"):
    print(json.dumps(dict(sha=full)))
elif path == "actions/workflows/ci.yml/runs":
    assert query["event"] == ["push"] and query["head_sha"] == [full]
    if "branch" in query and fault != "branch":
        runs = [r for r in runs if r["head_branch"] in query["branch"]]
    print(json.dumps(dict(total_count=len(runs), workflow_runs=runs[:int(query["per_page"][0])])))
elif path.startswith("actions/artifacts/"):
    artifact = int(path.split("/")[2])
    assert artifact in (10, 11, 20, 21) and path.endswith("/zip")
    suffix = "_check" if artifact % 2 or fault == "variant" else ""
    data = Path(f"godot/build/wormhole_vr_clean{suffix}_{short}_steam_frame.zip").read_bytes()
    sys.stdout.buffer.write(data + (b"other" if fault == "digest" else b""))
else:
    number = int(path.split("/")[2])
    run = next(r for r in runs if r["id"] == number)
    if path == f"actions/runs/{number}":
        if fault == "retry":
            run["run_attempt"] += 1
        print(json.dumps(run))
        sys.exit()
    assert path == f"actions/runs/{number}/artifacts"
    label = run["head_branch"].replace("/", "-")
    attempt = run["run_attempt"]
    artifacts = []
    for i, suffix in enumerate(("", "_check")):
        actual = "_check" if fault == "variant" else suffix
        data = Path(f"godot/build/wormhole_vr_clean{actual}_{short}_steam_frame.zip").read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        producer = dict(id=46 if fault == "push" else number, head_sha=full)
        item = dict(id=(10 if number == 45 else 20) + i, workflow_run=producer,
                    expired=fault == "expired", digest="sha256:" + digest,
                    created_at="2026-01-02T10:00:00Z")
        def name(origin):
            return f"wormhole_vr_{label}{origin}{suffix}_{short}_steam_frame.zip"
        # Earlier attempts can remain listed after a partial rerun, even if
        # this attempt published nothing. Dates cannot disambiguate these files.
        if attempt > 1:
            artifacts.append(dict(item, id=1+i, name=name(f"_ci-{number}-1")))
            artifacts.append(dict(item, id=3+i, name=name("")))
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
FAULT=pages tools/frame.sh run "$rev"
grep -q ' steam_frame .* ci-45-2-10$' "$receipt"
tools/frame.sh run --check fix/clean
grep -q ' steam_frame_check .* ci-44-1-21$' "$receipt"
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
