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
# With the app dead nobody reads what this says, so PIPE is ignored: it would kill this before the
# clock is back. The lock is for a check started right after another: until that one's clock is back,
# the kernel shows ours, which would pass for one fixed by hand.
const HOLD := """
mhz() { read -r hz < "$gpu/$1_freq"; echo $((hz / 1000000)); }
limits() { echo "$(mhz min)..$(mhz max)"; }
say() { echo "$1" >&2; }
put() { timeout -k 1 3 "$ctl" "set-$1" "$2" >/dev/null 2>&1 9<&-; }
back() {
	trap '' TERM HUP INT
	for try in 1 2 3 4 5; do
		if [ "$min" = "$max" ]; then put manual-gpu-clock "$min"; else put gpu-performance-level auto; fi
		if [ "$(limits)" = "$min..$max" ]; then say "given back, $min..$max MHz"; return; fi
		sleep 1
	done
	say "NOT given back, SteamOS keeps $(limits) MHz, it was $min..$max"
}
trap '' PIPE
ctl=$1 gpu=$2
exec 9< "$gpu"
flock -w 40 9 || { say "not held, the last check has it still"; exit; }
min=$(mhz min) max=$(mhz max) top=0
for hz in $(cat "$gpu/available_frequencies"); do [ "$hz" -le "$top" ] || top=$hz; done
top=$((top / 1000000))
if [ "$min" = 0 ] || [ "$top" = 0 ]; then say "not held, the kernel shows no limits"; exit
elif [ "$min" = "$max" ]; then was="fixed at $min MHz"
elif [ "$max" = "$top" ]; then was=auto
else say "not held, SteamOS keeps the GPU under $max MHz"; exit     # its power saving: no way to put that back
fi
trap 'back; exit' TERM HUP INT
put gpu-performance-level manual
put manual-gpu-clock "$top"
if [ "$(limits)" = "$top..$top" ]; then
	say "held at $top MHz, was $was"
else
	say "not held, SteamOS refused"
fi
read -r _
back
"""

var ctl := CTL
var _pipe := {}


## gpu: the GPU's devfreq directory (FrameRate.gpu_clock), "" if the kernel shows none.
func hold(gpu: String) -> void:
	_pipe.clear()
	if gpu != "" and FileAccess.file_exists(ctl):
		# Steam preloads its overlay into everything it starts: the loader's complaints would come
		# where answer reads what the script says
		OS.unset_environment("LD_PRELOAD")
		_pipe = OS.execute_with_pipe("sh", ["-c", HOLD, "sh", ctl, gpu], false)


func let_go() -> void:
	_pipe.erase("stdio")       # closes its input


## What came of hold, for the log: takes the commands a moment.
func answer() -> String:
	if _pipe.is_empty():
		return "not held, no steamosctl here"
	var said := _read()
	return said if said != "" else "no answer from SteamOS yet"


## What came of let_go, for the log: once, some moments later, "" till then.
func outcome() -> String:
	if _pipe.is_empty() or _pipe.has("stdio") or OS.is_process_running(_pipe.pid):
		return ""
	var said := _read()
	_pipe.clear()
	return said


func _read() -> String:
	var out: FileAccess = _pipe.stderr
	var n := out.get_length()
	return out.get_buffer(n).get_string_from_utf8().strip_edges().replace("\n", "; ") if n else ""
