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

# Even a successful CI result for the commit must not authorize the modified zip.
mkdir bin unpack
export PATH="$PWD/bin:$PATH" WH_FRAME=frame.invalid TMPDIR=$PWD/unpack
for tool in ssh scp gh; do
	printf '#!/usr/bin/env bash\necho %s >> calls\n' "$tool" > "bin/$tool"
	chmod +x "bin/$tool"
done
echo "awk '!/^#/ {print ++n, \"completed success\"}' tools/stereo_parts.txt" >> bin/gh
tools/frame.sh put "$zip"
grep -qx scp calls
dirty=godot/build/wormhole_vr_untracked_${rev}+_steam_frame.zip
ln "$dirty" "${dirty/+_/_}"
for archive in "$dirty" "${dirty/+_/_}"; do
	: > calls
	if tools/frame.sh put "$archive"; then echo "accepted $archive"; exit 1; fi
	if grep -Ex 'gh|scp' calls; then echo "used CI or copied $archive"; exit 1; fi
done
[ -z "$(ls -A unpack)" ]
echo "PASS installation"
