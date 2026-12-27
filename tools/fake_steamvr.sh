#!/usr/bin/env bash
# SteamVR's settings for the tests of frame.sh, as the Frame keeps them (read on it on 26 December
# 2026: vrcmd's answers, SteamVR's file and the journal of its last shutdowns).
#   vrcmd (this file under that name in the made-up home)   --settings-*, --set-settings-*
#   fake_steamvr.sh serve    the server. Reads the file on starting, holds what is changed in
#                            memory (steamvr, key=value lines, there while it runs) and writes the
#                            file on a change and once more at the end, without what is as usual
# Told to end, it goes on for CLOSING seconds, or till there is a file let-go (CLOSING=held), and
# answers nobody any more. With FORGETS it answers, but has written its file for the last time.
# With steamvr.deaf vrcmd changes nothing and does not say so. A key named in steamvr.slow changes
# slowly once: that takes the file away.
set -eu
home=$(cd "${0%/*}" && pwd)
[ "${1:-}" != serve ] || home=$HOME
memory=$home/steamvr
disk() {   # load | save
	[ -e "$home/.config/openvr/config/steamvr.vrsettings" ] || return 0
	python3 - "$1" "$memory" "$home/.config/openvr/config/steamvr.vrsettings" <<'EOF'
import json, os, sys
action, memory, disk = sys.argv[1:]
usual = {"power.pauseCompositorOnStandby": True, "power.turnOffScreensTimeout": 5.0, "power.other": 0.0}
with open(disk) as f:
    settings = json.load(f)
if action == "load":
    with open(memory + ".new", "w") as f:
        for key, value in usual.items():
            section, name = key.split(".")
            value = settings.get(section, {}).get(name, value)
            f.write(f"{key}={str(value).lower() if isinstance(value, bool) else format(value, '.6f')}\n")
    os.replace(memory + ".new", memory)
else:
    for line in open(memory):
        key, value = line.strip().split("=")
        section, name = key.split(".")
        settings.setdefault(section, {})[name] = json.loads(value)
        if settings[section][name] == usual.get(key):
            del settings[section][name]
        if not settings[section]:
            del settings[section]
    with open(f"{disk}.{os.getpid()}", "w") as f:
        json.dump(settings, f, indent=3)
    os.replace(f"{disk}.{os.getpid()}", disk)
EOF
}

if [ "${1:-}" = serve ]; then
	rm -f "$home/closing"
	disk load
	close() {
		if [ -n "${FORGETS:-}" ]; then disk save; touch "$memory.forgets"; else touch "$home/closing"; fi
		if [ "${CLOSING:-0}" = held ]; then until [ -e "$home/let-go" ]; do sleep 1; done; else sleep "${CLOSING:-0}"; fi
		[ -n "${FORGETS:-}" ] || disk save
		rm -f "$memory" "$home/closing"
		exit
	}
	trap close TERM
	while :; do sleep 1; done
fi

[ -z "${CALLS:-}" ] || echo vrcmd >> "$CALLS"
[ -f "$memory" ] && [ ! -e "$home/closing" ] || { echo "$*" >> "$memory.refused"; echo "VR_Init failed" >&2; exit 1; }
case $1 in
	--settings-*) grep "^$2=" "$memory" || true ;;
	--set-settings-float) value=$(printf %.6f "$3") ;;&
	--set-settings-bool) case $3 in 1) value=true ;; 0) value=false ;; *) exit 0 ;; esac ;;&
	--set-settings-*)
		if grep -qsxF "$2" "$memory.slow"; then rm "$memory.slow"; sleep 20; fi
		[ ! -e "$memory.deaf" ] || exit 0
		echo "$2=$value (was $(sed -n "s/^$2=//p" "$memory"))" >> "$memory.log"
		sed "s/^$2=.*/$2=$value/" "$memory" > "$memory.$$"
		mv "$memory.$$" "$memory"
		[ -e "$memory.forgets" ] || disk save
		;;
	--handlewakeup) ;;
	*) echo "fake vrcmd: $*" >&2; exit 2 ;;
esac
