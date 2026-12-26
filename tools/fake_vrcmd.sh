#!/usr/bin/env bash
# SteamVR's vrcmd for the tests of frame.sh, as the Frame's behaves (read on it: SteamVR of
# 26 November 2026). The settings are the key=value lines of the file steamvr beside it. A key it
# does not have gives no output and exit status 0. Without that file SteamVR does not run. With
# steamvr.deaf it takes no change and does not say so. A key named in steamvr.slow changes slowly
# once: that takes the file away.
set -eu
state=${0%/*}/steamvr
[ -z "${CALLS:-}" ] || echo vrcmd >> "$CALLS"
[ -f "$state" ] || { echo "VR_Init failed" >&2; exit 1; }
case $1 in
	--settings-*) grep "^$2=" "$state" || true ;;
	--set-settings-float) value=$(printf %.6f "$3") ;;&
	--set-settings-bool) case $3 in 1) value=true ;; 0) value=false ;; *) exit 0 ;; esac ;;&
	--set-settings-*)
		if grep -qsxF "$2" "$state.slow"; then rm "$state.slow"; sleep 20; fi
		[ ! -e "$state.deaf" ] || exit 0
		echo "$2=$value (was $(sed -n "s/^$2=//p" "$state"))" >> "$state.log"
		sed "s/^$2=.*/$2=$value/" "$state" > "$state.$$"
		mv "$state.$$" "$state"
		;;
	--handlewakeup) ;;
	*) echo "fake vrcmd: $*" >&2; exit 2 ;;
esac
