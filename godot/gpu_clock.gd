class_name GpuClock
extends RefCounted
## Holds the headset's GPU at its top clock while the speed check compares (Bench). Left alone, the
## governor gives a light frame just the clock that fills its share of a refresh: at 72 Hz every
## light variant takes the same 2 ms, whatever it draws, and a different 2 ms the next time.
## SteamOS sets the clock without root (steamosctl), but the setting outlives whoever set it. So a
## process of its own holds it, and puts back what it found there as soon as its input ends: when
## the comparison lets go, or with the app, however that ends.
## What is set only the kernel says, in the limits it keeps the clock between: the same twice is a
## clock fixed by hand. Asked for it, the Frame's steamosctl 26.4 says "auto" at any level, and gives
## the clock of the moment for the one set.

const CTL := "/usr/bin/steamosctl"
# $1: steamosctl, $2: the GPU's devfreq directory. Bound every call: SteamOS may not answer.
const HOLD := """
mhz() { read -r hz < "$gpu/$1_freq"; echo $((hz / 1000000)); }
put() { timeout -k 1 3 "$ctl" "set-$1" "$2" >/dev/null 2>&1; }
back() {
	trap '' TERM HUP INT PIPE
	if [ "$min" = "$max" ]; then put manual-gpu-clock "$min"; else put gpu-performance-level auto; fi
}
ctl=$1 gpu=$2
min=$(mhz min) max=$(mhz max) top=0
for hz in $(cat "$gpu/available_frequencies"); do [ "$hz" -le "$top" ] || top=$hz; done
top=$((top / 1000000))
if [ "$min" = 0 ] || [ "$top" = 0 ]; then echo "not held, the kernel shows no limits"; exit
elif [ "$min" = "$max" ]; then was="fixed at $min MHz"
elif [ "$max" = "$top" ]; then was=auto
else echo "not held, SteamOS keeps the GPU under $max MHz"; exit     # its power saving: no way to put that back
fi
trap 'back; exit' TERM HUP INT
put gpu-performance-level manual
put manual-gpu-clock "$top"
if [ "$(mhz min) $(mhz max)" = "$top $top" ]; then
	echo "held at $top MHz, was $was"
else
	echo "not held, SteamOS refused"
fi
read -r _
back
"""

var ctl := CTL
var _pipe := {}


## gpu: the GPU's devfreq directory (FrameRate.gpu_clock), "" if the kernel shows none.
func hold(gpu: String) -> void:
	if gpu != "" and FileAccess.file_exists(ctl):
		_pipe = OS.execute_with_pipe("/usr/bin/env", ["LD_PRELOAD=", "sh", "-c", HOLD, "sh", ctl, gpu], false)


func let_go() -> void:
	_pipe.clear()       # closes its input


## What came of hold, for the log: takes the commands a moment.
func answer() -> String:
	if _pipe.is_empty():
		return "not held, no steamosctl here"
	var out: FileAccess = _pipe.stdio
	var n := out.get_length()
	return out.get_buffer(n).get_string_from_utf8().strip_edges() if n else "no answer from SteamOS yet"
