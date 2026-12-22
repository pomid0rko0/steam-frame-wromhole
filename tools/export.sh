#!/usr/bin/env bash
# The headset's build: Godot exports the Steam Frame preset into godot/build/wormhole_vr.arm64
# (where the tools run: tools/box.sh), then it goes where the headset takes it from:
#   on the Frame itself: ~/wormhole-vr/wormhole_vr.arm64, the Steam library's entry, at once
#     (a running build keeps its old file); the owner starts it from the library
#   elsewhere (a cloud session): godot/build/wormhole_vr_<label>_<commit>_steam_frame.zip with the
#     one .arm64, to attach to the chat (the commit keeps each build's name its own)
# The PC's builds, which run on a PC with SteamVR and stream to the headset, always go into a zip:
# godot/build/wormhole_vr_<label>_<commit>_pc_linux.zip with wormhole_vr.x86_64.
# main.gd logs the commit in the pack's build.json. A trailing "+" means the preset's inputs
# differ from that commit (export_inputs.py), so its stereo result does not cover this build.
#   tools/export.sh [--check] [--pc-linux] [label]   (label: the branch's name by default)
# --check: the build for the one-eye check, with the stereo check scene on (its own export preset,
# whose feature "check" main.show_check reads; "_check" after the label).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/repo.sh"
if [ "${1:-}" = --godot ]; then   # preset, file, private directory, short and full revision
	. "$ROOT/tools/env.sh"
	[ -x "$GODOT" ] || { echo "no Godot: run tools/setup.sh"; exit 2; }
	work=$4
	# the flake's export templates, in the store: Godot takes them only from its user data
	if [ -n "${GODOT_TEMPLATES:-}" ]; then
		export XDG_DATA_HOME=$work/data
		mkdir -p "$XDG_DATA_HOME/godot"
		ln -s "$GODOT_TEMPLATES" "$XDG_DATA_HOME/godot/export_templates"
	fi
	python3 "$ROOT/tools/export_inputs.py" "$GODOT" "$2" "$work" "$5" "$6"
	exec "$GODOT" --headless --path "$work/godot" --export-release "$2" "$work/$3"
fi
CHECK=""
TARGET=steam_frame
while [ $# -gt 0 ]; do
	case $1 in
		--check) CHECK=1 ;;
		--pc-linux) TARGET=pc_linux ;;
		*) break ;;
	esac
	shift
done
case $TARGET in   # the preset's name and machine, the file it makes
	steam_frame) NAME="Steam Frame"; MACHINE="Linux arm64"; FILE=wormhole_vr.arm64 ;;
	pc_linux) NAME="PC, streamed to the headset"; MACHINE="Linux x86_64"; FILE=wormhole_vr.x86_64 ;;
esac
PRESET="$NAME${CHECK:+, the one-eye check} ($MACHINE)"
# Keep the copy, the marker and the binary together until packaging: concurrent exports
# and edits can't change which files go with this label. The Frame's container sees .wt/.
mkdir -p "$ROOT/.wt" "$ROOT/godot/build"
work=$(mktemp -d "$ROOT/.wt/export.XXXXXX")
trap 'rm -rf "$work"' EXIT
BUILD=$work/$FILE
rev=$(git -C "$ROOT" rev-parse --verify HEAD)
short=$(git -C "$ROOT" rev-parse --short "$rev")
git -C "$ROOT" archive --format=zip --output="$work/head.zip" "$rev:godot"
# the label: the branch checked out, else the task's (its worktree, .wt/<branch>, is detached)
LABEL=${1:-$(git -C "$ROOT" symbolic-ref --short -q HEAD || true)}
case $ROOT in "$REPO"/.wt/*) [ -n "$LABEL" ] || LABEL=${ROOT#"$REPO"/.wt/} ;; esac
[ -n "$LABEL" ] || LABEL=$short
LABEL=$(tr '/' '-' <<<"$LABEL")${CHECK:+_check}
log=$work/export.log
if ! "$ROOT/tools/box.sh" "$ROOT/tools/export.sh" --godot "$PRESET" "$FILE" "$work" "$short" "$rev" > "$log" 2>&1 ||
	[ ! -s "$BUILD" ] || grep -qE "SCRIPT ERROR|SHADER ERROR|^ERROR" "$log"; then
	grep -E "ERROR" -A3 "$log" || tail -20 "$log"
	echo "the export failed"
	exit 1
fi
COMMIT=$(cat "$work/commit")
if [ $TARGET = steam_frame ] && grep -qsx 'ID=steamos' /etc/os-release; then
	DEST=$HOME/wormhole-vr
	mkdir -p "$DEST"
	cp "$BUILD" "$DEST/wormhole_vr.arm64.new"
	chmod +x "$DEST/wormhole_vr.arm64.new"
	mv -f "$DEST/wormhole_vr.arm64.new" "$DEST/wormhole_vr.arm64"
	echo "$DEST/wormhole_vr.arm64${CHECK:+ (the one-eye check)}: start it from the Steam library"
	grep -aqs "$DEST/wormhole_vr.arm64" "$HOME"/.local/share/Steam/userdata/*/config/shortcuts.vdf \
		|| echo "not in the Steam library yet: steamos-add-to-steam $DEST/wormhole_vr.arm64 adds it (once)"
else
	zip=$ROOT/godot/build/wormhole_vr_${LABEL}_${COMMIT}_$TARGET.zip
	(cd "$work" && python3 -c 'import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as z: z.write(sys.argv[2])' archive.zip "$FILE")
	mv -f "$work/archive.zip" "$zip"
	echo "$zip: attach it to the chat"
fi
mv -f "$BUILD" "$ROOT/godot/build/$FILE"
