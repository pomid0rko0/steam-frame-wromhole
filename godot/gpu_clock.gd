class_name GpuClock
extends RefCounted
## Holds the headset's GPU at its top clock while the speed check compares (Bench). Left alone, the
## governor gives a light frame just the clock that fills its share of a refresh: at 72 Hz every
## light variant takes the same 2 ms, whatever it draws, and a different 2 ms the next time.
## SteamOS sets the clock without root (steamosctl), but the setting outlives whoever set it. So a
## process of its own holds it, and puts back what it found there as soon as its input ends: when
## the comparison lets go, or with the app, however that ends.

const CTL := "/usr/bin/steamosctl"
# $1: steamosctl. It answers "GPU performance level: auto". Bound every call: SteamOS may not answer.
const HOLD := """
get() { v=$(timeout -k 1 3 "$ctl" "get-$1" 2>/dev/null) || v=; echo "${v##*: }"; }
put() { timeout -k 1 3 "$ctl" "set-$1" "$2" >/dev/null 2>&1; }
back() {
	trap '' TERM HUP INT PIPE
	[ "$own" != manual ] || put manual-gpu-clock "$mhz"
	put gpu-performance-level "$own"
}
ctl=$1
own=$(get gpu-performance-level) mhz=$(get manual-gpu-clock) top=$(get manual-gpu-clock-max)
[ -n "$own" ] && [ -n "$top" ] || { echo "not held, SteamOS does not offer it"; exit; }
trap 'back; exit' TERM HUP INT
if put gpu-performance-level manual && put manual-gpu-clock "$top"; then
	echo "held at $top MHz, was $own"
else
	echo "not held, SteamOS refused"
fi
read -r _
back
"""

var ctl := CTL
var _pipe := {}


func hold() -> void:
	if FileAccess.file_exists(ctl):
		_pipe = OS.execute_with_pipe("/usr/bin/env", ["LD_PRELOAD=", "sh", "-c", HOLD, "sh", ctl], false)


func let_go() -> void:
	_pipe.clear()       # closes its input


## What came of hold, for the log: takes the commands a moment.
func answer() -> String:
	if _pipe.is_empty():
		return "not held, no steamosctl here"
	var out: FileAccess = _pipe.stdio
	var n := out.get_length()
	return out.get_buffer(n).get_string_from_utf8().strip_edges() if n else "no answer from SteamOS yet"
