#!/usr/bin/env bash
# tools/export.sh [--check] [--pc-linux] [label]   (default label: branch)
# Makes a ZIP at once and tests stereo on the same inputs meanwhile. Only after the full
# test has passed does tools/frame.sh put take this file (README).
# --check uses the one-eye preset. --pc-linux builds for streaming from the PC.
# --export-only leaves the test out: CI has run it on other machines. frame.sh refuses such a ZIP.
set -euo pipefail
case ${1:-} in --help|-h) sed -n '/^set /q; s/^# //p' "$0"; exit 0 ;; esac   # all of the above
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
MODE=verify
TARGET=steam_frame
while [ $# -gt 0 ]; do
	case $1 in
		--check) CHECK=1 ;;
		--export-only) MODE=zip ;;
		--pc-linux) TARGET=pc_linux ;;
		--*) echo "unknown flag: $1" >&2; exit 2 ;;
		*) break ;;
	esac
	shift
done
[ $# -le 1 ] || { echo "expected one label" >&2; exit 2; }
[ "$MODE" != verify ] || [ -z "${PART:-}${UNITS:-}" ] || { echo "full stereo required: unset PART and UNITS" >&2; exit 2; }
case $TARGET in
	steam_frame) NAME="Steam Frame"; MACHINE="Linux arm64"; FILE=wormhole_vr.arm64 ;;
	pc_linux) NAME="PC, streamed to the headset"; MACHINE="Linux x86_64"; FILE=wormhole_vr.x86_64 ;;
esac
PRESET="$NAME${CHECK:+, the one-eye check} ($MACHINE)"
mkdir -p "$ROOT/.wt" "$ROOT/godot/build"
work=$(mktemp -d "$ROOT/.wt/export.XXXXXXXXXXXX")
trap 'rm -rf "$work"' EXIT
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
