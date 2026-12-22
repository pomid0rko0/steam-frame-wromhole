#!/usr/bin/env bash
# Real Frame exports, discarded here. No game, headset, network or changes to the caller's index.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
test_dir=$(mktemp -d "$OUTS/test-export.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT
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
build() {   # case, suffix, expected resources (path and resource_name)
	local expected=$rev$2 file=wormhole_vr.arm64 source=$full
	[ -z "$2" ] || source=-
	tools/export.sh "${flags[@]}" "$1"
	zip=godot/build/wormhole_vr_$1${check}_${expected}_steam_frame.zip
	unzip -oq "$zip" "$file"
	printf '%s\n' "build: $expected $source" "${@:3}" > expected
	"$GODOT" --headless --path inspect -s "$ROOT/tools/read_build.gd" -- "$PWD/$file" "${paths[@]}" \
		| grep -E '^(build|resource): ' > actual
	diff -u expected actual
	echo "PASS $1$check"
}

original="resource: tracked.tres original"
new="resource: new file.tres new"
for check in "" _check; do
	flags=()
	[ -z "$check" ] || flags+=(--check)
	resource "godot/new file.tres" new
	build untracked + "$original" "$new"
	git add "godot/new file.tres"
	build staged + "$original" "$new"
	git restore --staged "godot/new file.tres"
	rm "godot/new file.tres"
	build clean "" "$original"
	resource godot/tracked.tres changed
	build modified + "resource: tracked.tres changed"
	git restore godot/tracked.tres
	mv godot/tracked.tres godot/renamed.tres
	build renamed + "resource: renamed.tres original"
	rm godot/renamed.tres
	build deleted +
	git restore godot/tracked.tres
	resource godot/build/ignored.tres ignored
	build ignored + "$original" "resource: build/ignored.tres ignored"
	rm godot/build/ignored.tres
	resource godot/tests/excluded.tres excluded
	mkdir -p godot/scratch godot/.godot
	touch godot/scratch/.gdignore
	resource godot/scratch/excluded.tres excluded
	echo cached > godot/.godot/cache
	echo notes > godot/notes.txt
	echo stale > godot/build.json
	build excluded "" "$original"
	grep -qx stale godot/build.json
	rm godot/tests/excluded.tres godot/notes.txt godot/build.json godot/scratch/{.gdignore,excluded.tres}
done

# Run the real installer on both ends of a fake SSH connection. Only this fixture's
# copy of the script sees a fake vrcmd. No external commands reach a device or GitHub.
mkdir bin device
export PATH="$PWD/bin:$PATH" WH_FRAME=frame.invalid DEVICE=$PWD/device CALLS=$PWD/calls
export EXE=$DEVICE/wormhole-vr/wormhole_vr.arm64
receipt=$DEVICE/.local/state/wormhole-vr/installed
export LOG="$DEVICE/.local/share/godot/app_userdata/Wormhole VR/logs/godot.log"
sed -i 's|VRCMD=/opt/steamvr/bin/linuxarm64/vrcmd|VRCMD=$DEVICE/vrcmd|' tools/frame.sh
grep -q 'VRCMD=$DEVICE/vrcmd' tools/frame.sh
mkdir -p "${LOG%/*}" "$DEVICE/.local/share/Steam/userdata/1/config"
printf '\002appid\000\001\000\000\000"%s"' "$EXE" > "$DEVICE/.local/share/Steam/userdata/1/config/shortcuts.vdf"
cat > bin/ssh <<'EOF'
#!/usr/bin/env bash
[ "${!#}" != true ] || exit 0
while [ "$1" != bash ]; do shift; done
export HOME=$DEVICE
exec "$@"
EOF
cat > bin/scp <<'EOF'
#!/usr/bin/env bash
set -eu
echo scp >> "$CALLS"
dest=${!#}
dest=$DEVICE/${dest##*:}
cp "${*: -2:1}" "$dest"
if [ -n "${BREAK_TRANSFER:-}" ]; then printf altered >> "$dest"; fi
EOF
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

# Replace only the *fixture's* expensive renders. Model partial success, interruption,
# failed exit after writing a result, and a live edit between snapshot and verdict.
cat > tools/test_stereo.sh <<'EOF'
#!/usr/bin/env bash
set -eu
test "$1" = --full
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
tools/frame.sh run "$offline"
tools/frame.sh run
[ "$(grep -cx steam calls)" = 2 ]
if grep -qx gh calls; then echo "used GitHub for a local ZIP"; exit 1; fi
"$GODOT" --headless --path inspect -s "$ROOT/tools/read_build.gd" -- "$EXE" tracked.tres | grep -Fx "resource: tracked.tres before"
echo bench: start > "$LOG"
reject "speed check" env BUSY=1 tools/frame.sh put "$offline"
printf altered >> "$EXE"
reject "changed executable" tools/frame.sh run
RESULT=ok tools/export.sh --verify --check one_eye
tools/frame.sh put --check godot/build/wormhole_vr_one_eye_*_check_${rev}+_steam_frame.zip
grep -q ' steam_frame_check ' "$receipt"
tools/frame.sh run
echo "PASS offline local install and relaunch"

# The same commit has both presets. The fake API distinguishes its run, attempt
# and artifact from a different push, failed workflow or changed download.
export REV=$rev FULL=$full EXPECTED=$rev
cat > bin/gh <<'EOF'
#!/usr/bin/env python3
import hashlib, json, os, sys
from pathlib import Path
assert sys.argv[1] == "api"
path = sys.argv[2].split("{repo}/")[1]
full, short = os.environ["FULL"], os.environ["REV"]
fault = os.environ.get("FAULT", "")
run = dict(id=45, run_attempt=2, head_sha=full, head_branch="clean", event="push",
           path=".github/workflows/ci.yml", run_started_at="2026-01-02T00:00:00Z",
           status="completed", conclusion=fault if fault in ("failure", "cancelled") else "success")
if path.startswith("commits/"):
    print(json.dumps(dict(sha=full)))
elif path.startswith("actions/workflows/ci.yml/runs?"):
    print(json.dumps(dict(workflow_runs=[run])))
elif path == "actions/runs/45":
    if fault == "retry":
        run["run_attempt"] += 1
    print(json.dumps(run))
else:
    artifacts = []
    for i, suffix in enumerate(("", "_check")):
        name = f"wormhole_vr_clean{suffix}_{short}_steam_frame.zip"
        data = (Path("godot/build") / name).read_bytes()
        if path == f"actions/artifacts/{10+i}/zip":
            sys.stdout.buffer.write(data + (b"other" if fault == "digest" else b""))
            sys.exit()
        artifacts.append(dict(id=10+i, name=name, digest="sha256:" + hashlib.sha256(data).hexdigest(),
                              created_at="2026-01-01T10:00:00Z" if fault == "old" else "2026-01-02T10:00:00Z",
                              expired=False, workflow_run=dict(id=46 if fault == "push" else 45, head_sha=full)))
    assert path == "actions/runs/45/artifacts?per_page=100"
    print(json.dumps(dict(artifacts=artifacts)))
EOF
reject "ended with failure" env FAULT=failure tools/frame.sh put "$rev"
reject "ended with cancelled" env FAULT=cancelled tools/frame.sh put "$rev"
reject "different CI run" env FAULT=retry tools/frame.sh put "$rev"
reject "wrong artifact source" env FAULT=push tools/frame.sh put "$rev"
reject "predates" env FAULT=old tools/frame.sh put "$rev"
reject "ZIP digest" env FAULT=digest tools/frame.sh put "$rev"
tools/frame.sh run "$rev"
grep -q ' steam_frame .* ci-45-2-10$' "$receipt"
tools/frame.sh run --check clean
grep -q ' steam_frame_check .* ci-45-2-11$' "$receipt"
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
