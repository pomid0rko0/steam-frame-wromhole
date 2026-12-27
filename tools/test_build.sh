#!/usr/bin/env bash
# Runs exported builds before anyone puts them in the headset. The other tests run the project's
# files: what the export leaves out, and whether it starts on its kind of machine at all, only the
# exported build shows. Without a headset, on software Vulkan, in an ordinary Linux (flake.nix), as
# outside one NixOS has no loader where the program looks for it.
#   tools/test_build.sh ZIP...     each has to start here (a Frame build on arm64, a PC build on
#                                  x86_64), name this checkout's commit (main.gd) and draw 300 frames
#                                  without an error line, leaving nothing on the video card
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/env.sh"
[ $# -gt 0 ] || { echo "usage: tools/test_build.sh ZIP..." >&2; exit 2; }
test_session --lavapipe
commit=$(git -C "$ROOT" rev-parse --short HEAD)
for zip; do
	run=$(mktemp -d "$TEST_TMP/build.XXXXXX")
	unzip -q "$zip" -d "$run"
	exe=("$run"/*)
	[ "${#exe[@]}" = 1 ] || { echo "$zip: expected one program"; exit 1; }
	fail() { echo "FAIL $zip: $1"; tail -20 "$run/log"; exit 1; }
	XDG_DATA_HOME=$run/data timeout 300 xvfb-run -a -s "-screen 0 1280x720x24" \
		ordinary-linux "${exe[0]}" --audio-driver Dummy --xr-mode off --quit-after 300 > "$run/log" 2>&1 || fail "exit status $?"
	grep -Fxq "build: $commit" "$run/log" || fail "not a clean build of $commit"
	grep -Eq "^Vulkan .*Using Device $test_device" "$run/log" || fail "drew nothing with Vulkan"
	# also a compute shader that did not compile, or what is left on the video card (run_godot.py)
	if grep -A3 -E "ERROR:|RIDs? of type .* leaked" "$run/log"; then fail "errors"; fi
	echo "PASS $(uname -m) $(basename "$zip"): $(grep '^Vulkan ' "$run/log" | head -1)"
done
