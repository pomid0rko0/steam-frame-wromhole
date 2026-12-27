#!/usr/bin/env bash
# The tests' own check: a run that did not check what it should must fail, and no run may leave files
# in /tmp or processes behind. Everything runs on a private copy of the project, broken on purpose:
# a test that ends before its verdict, one without a check, an error line, compute shaders that do
# not compile, stereo renders without a verdict beside perfect pictures, a run stopped halfway.
# (The rules for one Godot run, one by one: tools/test_run_godot.py. That the tail's test notices a
# more expensive tail: godot/tests/tail_cost_test.gd, its last check.)
# Always on software Vulkan: broken shaders are no load for the video card that also draws a PC's desktop.
#   tools/test_faults.sh        (exit status 0 only if every check passes)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
[ -x "$GODOT" ] || { echo "no Godot: run tools/setup.sh"; exit 2; }
# Others use a PC's /tmp at the same time, so there take a private one. CI's container has its own
# and may not mount.
private=(unshare --map-current-user --keep-caps --mount)
if [ -z "${PRIVATE_TMP:-}" ] && "${private[@]}" mount -t tmpfs tmpfs /tmp 2>/dev/null; then
	PRIVATE_TMP=1 exec "${private[@]}" sh -c \
		'mount -t tmpfs -o mode=1777 tmpfs /tmp && exec "$@"' sh "$0"
fi
test_tmp || exit 2
copy=$TEST_TMP/copy
mkdir "$copy"
cd "$ROOT"
git ls-files -coz --exclude-standard godot tools ref .gitignore flake.nix flake.lock \
	| xargs -0 ls -d 2>/dev/null | tar -cT - | tar -xC "$copy"
import_scripts || exit 2
cp -r godot/.godot "$copy/godot/"
cd "$copy"
git init -q      # a repository of its own: its runs' folders are in its own .wt/.out
tests=godot/tests
failed=0
check() {   # name, condition (bash)
	if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; sed 's/^/    /' out; failed=1; fi
}
listing() { find /tmp -mindepth 1 2>/dev/null | sort; }
mkdir -p -m 1777 /tmp/.X11-unix     # where every X server puts its socket: the first makes it for all
listing > before
clean() {
	{ listing | comm -13 before -; ls -d .wt/.out/tmp.* 2>/dev/null; running; } > left
	sed 's/^/left: /' left >> out
	check "$1 leaves nothing in /tmp, no temporary folder and no process" '[ ! -s left ]'
}
running() {   # what the copy's runs started, also services started for them: each has their TMPDIR
	grep -lsF "TMPDIR=$copy/" /proc/[0-9]*/environ
}
fixture() {   # name, flags, body of _process
	printf '%s\n' "extends SceneTree" "##   godot --path . $2 -s res://tests/$1_test.gd" \
		'const U := preload("res://tests/util.gd")' "func _process(_delta: float) -> bool:" "$3" > "$tests/$1_test.gd"
}
off="--headless --xr-mode off"
fixture sound "$off" $'\tU.check("a check", true)\n\tU.finish(self)\n\treturn true'
fixture early "$off" $'\tU.check("a check", true)\n\tquit(0)\n\treturn true'
fixture idle "$off" $'\tU.finish(self)\n\treturn true'
fixture error "$off" $'\tU.check("a check", true)\n\tpush_error("something broke")\n\tU.finish(self)\n\treturn true'
fixture nan "$off" $'\tU.check("a worst error", U.worst(U.worst(0.0, NAN), 0.1) < 1.0)\n\tU.finish(self)\n\treturn true'
fixture stuck "$off" $'\tU.check("a check", true)\n\tfor i in 64:\n\t\tWorkerThreadPool.add_task(OS.delay_msec.bind(20))\n\tU.finish(self)\n\treturn true'
fixture leak "--resolution 160x90" $'\tU.check("a check", true)\n\tRenderingServer.get_rendering_device().storage_buffer_create(64)\n\tU.finish(self)\n\treturn true'
fixture hang "--resolution 160x90" $'\treturn false'

EXIT_GRACE=5 tools/test.sh --lavapipe sound early idle error nan stuck leak > out 2>&1
code=$?
check "a sound test passes" 'grep -q "^PASS sound (" out'
check "a test that exits with 0 before its verdict fails" \
	'[ $code = 1 ] && grep -A3 "^FAIL early" out | grep -q "without a verdict"'
check "a test that made no check fails" 'grep -A3 "^FAIL idle" out | grep -q "without a check"'
check "a test with an error line fails" 'grep -A3 "^FAIL error" out | grep -q "ERROR: something broke"'
check "a result that is no number fails" 'grep -A3 "^FAIL nan" out | grep -q "FAIL a worst error"'
check "a process that never ends after its verdict fails" 'grep -A4 "^FAIL stuck" out | grep -q "still in Godot.s exit"'
check "a resource left on the video card fails" 'grep -A5 "^FAIL leak" out | grep -q "1 RID of type .StorageBuffer. was leaked"'
clean "a failed run"

# The game reports these with push_error and goes on without them.
for shader in foveation zone_sections; do echo "broken" >> godot/shaders/$shader.gdshaderinc; done
tools/test.sh --lavapipe walking_xr > out 2>&1
check "compute shaders that do not compile fail the test" \
	'grep -q "^FAIL walking_xr" out && grep -q "ERROR: foveation (eyes)" out && grep -q "ERROR: zone_sections (ball)" out'
cp "$ROOT"/godot/shaders/{foveation,zone_sections}.gdshaderinc godot/shaders/

# Renders without a verdict, although their pictures are right.
sed -i 's/^\tprint("FAILURES: ", fails)$/\tpass/' $tests/util.gd
! cmp -s "$ROOT/$tests/util.gd" $tests/util.gd || { echo "FAIL to break util.gd"; exit 1; }
OUT=$copy/pictures UNITS="desktop check0" tools/test_stereo.sh --lavapipe > out 2>&1
code=$?
check "stereo renders without a verdict fail the suite, although every picture is right" \
	'[ $code = 1 ] && [ "$(grep -c "without a verdict" out)" = 3 ] && [ "$(grep -c "^    PASS$" out)" = 8 ]'
cp "$ROOT/$tests/util.gd" $tests/
clean "a failed stereo run"
python3 tools/compare/test_comparisons.py pictures > out 2>&1
code=$?
check "the stereo comparisons see spoilt pictures ($(grep -c "^PASS" out) cases)" '[ $code = 0 ]'

stopped() {   # name, condition (bash) that shows it is under way, exit status, command...: SIGTERM halfway
	local name=$1 begun=$2 status=$3 run code i
	shift 3
	"$@" > out 2>&1 &
	run=$!
	for ((i = 0; i < 1200; i++)); do
		eval "$begun" 2>/dev/null && break
		sleep 0.1
	done
	check "$name is under way" "$begun"
	kill -TERM $run
	wait $run
	code=$?
	check "$name says it was stopped" "[ $code = $status ]"
	clean "$name, stopped halfway,"
}
rm -rf .wt/.out/tests.*
stopped "a test run" 'grep -qs "^Vulkan .*Using Device" .wt/.out/tests.*/hang.log' 143 tools/test.sh --lavapipe hang
# a render, and beside it a long check of its own in Python
stopped "a stereo run" 'grep -qs "test_curved.py" $(running | sed "s/environ$/cmdline/") /dev/null' 143 \
	env UNITS="check0 spoiled" tools/test_stereo.sh --lavapipe
# ref/'s checks are Python's unittest, which takes most exceptions for the failure of one test
cat > ref/stopped.py <<'PY'
import tempfile, time, unittest
import in_box
class Checks(unittest.TestCase):
    def test_1(self):
        with tempfile.TemporaryDirectory():
            print("the first", flush=True)
            time.sleep(60)
    def test_2(self):
        print("the second", flush=True)
unittest.main()
PY
mkdir unit
stopped "a check in ref/" 'grep -q "the first" out' 130 env TMPDIR="$copy/unit" python3 ref/stopped.py
check "it leaves no folder and does not go on to the next test" '[ -z "$(ls -A unit)" ] && ! grep -q "the second" out'

# Each entry into the flake's shell, by hand or by a tool.
if [ -f /etc/NIXOS ]; then
	mkdir nix
	env -u WORMHOLE_SHELL TMPDIR="$copy/nix" nix develop --option warn-dirty false "path:$copy" --command true > out 2>&1
	code=$?
	check "entering the flake leaves no folder" '[ $code = 0 ] && [ -z "$(ls -A nix)" ]'
fi
# A check CI never runs, or one whose failure does not reach the check a merge requires.
python3 - "$ROOT" > out 2>&1 <<'PY'
import re, sys
from pathlib import Path
root = Path(sys.argv[1])
jobs = dict(re.findall(r"^  ([\w-]+):\n((?:    .*\n|\n|  +#.*\n)+)",
                       (root / ".github/workflows/ci.yml").read_text().split("\njobs:\n")[1], re.M))
needs = {name: re.findall(r"[\w-]+", " ".join(re.findall(r"^    needs: (.*)$", job, re.M))) for name, job in jobs.items()}
reached, todo = set(), ["all"]
while todo:
    name = todo.pop()
    if name not in reached:
        reached.add(name)
        todo += needs[name]
print("jobs a merge does not wait for:", sorted(set(jobs) - reached))
parts = [int(n) for job in jobs.values() for n in re.findall(r"PART=(\d+)", job)]
parts += [int(n) for job in jobs.values() if "PART=${{ matrix.part }}" in job
          for n in re.search(r"part: \[(.*)\]", job)[1].split(",")]
lines = sum(not line.startswith("#") for line in (root / "tools/stereo_parts.txt").read_text().splitlines())
print("stereo parts CI runs:", sorted(parts), "of", lines)
sys.exit(set(jobs) != reached or sorted(parts) != list(range(1, lines + 1)))
PY
code=$?
check "CI runs every part of the stereo test, and a merge waits for every job" '[ $code = 0 ]'
if [ $failed = 0 ]; then echo "ALL PASS"; else echo "FAILED"; fi
exit $failed
