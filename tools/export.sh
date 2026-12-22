#!/usr/bin/env bash
# tools/export.sh [--verify] [--check] [--pc-linux] [label]   (default label: branch)
# --verify makes a Frame ZIP immediately, then records this file's eligibility for
# frame.sh only after a full local stereo test on the same inputs (README).
# --check uses the one-eye preset. --pc-linux builds for streaming from the PC.
# On SteamOS only, a plain Frame export goes straight into the owner's library.
set -euo pipefail
case ${1:-} in --help|-h) sed -n '2,6s/^# //p' "$0"; exit 0 ;; esac
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/repo.sh"
if [ "${1:-}" = --godot ]; then
	shift
	. "$ROOT/tools/env.sh"
	[ -x "$GODOT" ] || { echo "no Godot: run tools/setup.sh"; exit 2; }
	# The flake's export templates are in the store. Godot looks in its user data.
	if [ -n "${GODOT_TEMPLATES:-}" ]; then
		export XDG_DATA_HOME=$1/data
		mkdir -p "$XDG_DATA_HOME/godot"
		ln -s "$GODOT_TEMPLATES" "$XDG_DATA_HOME/godot/export_templates"
	fi
	exec python3 "$ROOT/tools/export_inputs.py" "$GODOT" "$@"
fi
CHECK=""
MODE=zip
TARGET=steam_frame
while [ $# -gt 0 ]; do
	case $1 in
		--check) CHECK=1 ;;
		--verify) MODE=verify ;;
		--pc-linux) TARGET=pc_linux ;;
		--*) echo "unknown flag: $1" >&2; exit 2 ;;
		*) break ;;
	esac
	shift
done
[ $# -le 1 ] || { echo "expected one label" >&2; exit 2; }
if [ "$MODE" = verify ]; then
	[ "$TARGET" = steam_frame ] || { echo "--verify requires a Frame build" >&2; exit 2; }
	[ -z "${PART:-}${UNITS:-}" ] || { echo "--verify requires full stereo: unset PART and UNITS" >&2; exit 2; }
elif [ "$TARGET" = steam_frame ] && grep -qsx 'ID=steamos' /etc/os-release; then
	MODE=library
fi
case $TARGET in
	steam_frame) NAME="Steam Frame"; MACHINE="Linux arm64"; FILE=wormhole_vr.arm64 ;;
	pc_linux) NAME="PC, streamed to the headset"; MACHINE="Linux x86_64"; FILE=wormhole_vr.x86_64 ;;
esac
PRESET="$NAME${CHECK:+, the one-eye check} ($MACHINE)"
mkdir -p "$ROOT/.wt" "$ROOT/godot/build"
work=$(mktemp -d "$ROOT/.wt/export.XXXXXXXXXXXX")
trap 'rm -rf "$work"' EXIT
BUILD=$work/$FILE
rev=$(git -C "$ROOT" rev-parse --verify HEAD)
short=$(git -C "$ROOT" rev-parse --short "$rev")
git -C "$ROOT" archive --format=zip --output="$work/head.zip" "$rev:godot"
LABEL=${1:-$(git -C "$ROOT" symbolic-ref --short -q HEAD || true)}
case $ROOT in "$REPO"/.wt/*) [ -n "$LABEL" ] || LABEL=${ROOT#"$REPO"/.wt/} ;; esac
[ -n "$LABEL" ] || LABEL=$short
LABEL=$(tr '/' '-' <<<"$LABEL")
"$ROOT/tools/box.sh" "$ROOT/tools/export.sh" --godot "$work" "$PRESET" "$FILE" "$short" "$rev" \
	"$TARGET" "${CHECK:+_check}" "$LABEL" "$MODE" "$REPO/.wt/verified" &
task=$!
# Bash defers signal traps while waiting on a foreground process. Forward them
# explicitly so cancelling the command also stops verification in box.sh.
cancel() {
	kill -TERM "$task" 2>/dev/null || true
	wait "$task" || true
	exit "$1"
}
trap 'cancel 130' INT
trap 'cancel 143' TERM
trap 'cancel 129' HUP
wait "$task"
trap - INT TERM HUP
if [ "$MODE" = library ]; then
	# Serialize the owner's direct export with frame.sh's install and launch.
	DEST=$HOME/wormhole-vr
	mkdir -p "$DEST"
	exec 8>"$DEST/.install.lock"
	flock 8
	cp "$BUILD" "$DEST/$FILE.new"
	chmod +x "$DEST/$FILE.new"
	rm -f "$HOME/.local/state/wormhole-vr/installed"
	mv -f "$DEST/$FILE.new" "$DEST/$FILE"
	echo "$DEST/$FILE${CHECK:+ (the one-eye check)}: manual launch only, stereo not verified"
	grep -aqs "$DEST/$FILE" "$HOME"/.local/share/Steam/userdata/*/config/shortcuts.vdf \
		|| echo "not in the Steam library yet: steamos-add-to-steam $DEST/$FILE adds it (once)"
fi
mv -f "$BUILD" "$ROOT/godot/build/$FILE"
