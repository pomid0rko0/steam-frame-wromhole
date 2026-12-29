extends SceneTree
## What the speed check's log and result call a place is where the head was, in whichever throat:
## a lap of the tour at the menu's length and one at Bench.LONG (issue #360), run to its end with
## SteamVR's record, as tools/frame.sh run --bench --tour does. Every frame comes late, the long throat's
## later, so each step has its line of either source, and the worst places are the long throat's.
## Those lines are written once the throat is short again. The laps' flights, and those in throats of OTHERS
## after them, go all the way (issue #373). Nothing here looks at the picture.
##   godot --path . --resolution 160x90 --fixed-fps 30 -s res://tests/bench_places_test.gd

const U := preload("res://tests/util.gd")
const PERIOD := 6_944_444       # ns at 144 Hz
const OTHERS := [1.0, 20.19, WormholeSpace.LENGTH_MAX]      # m of cylinder

var main: Main
var hmd
var log := Lines.new()
var stamp := 1_000_000_000
var heads := {}                 # "step at s" of each frame timed: where the head was (_here)
var last := {}                  # per step: in its last frame
var ways := {}                  # and the head's l in each of its frames
var frames := []                # per frame on the axis: its "tf" line's l, the head's, _here's third
var record: Record


class Lines extends Logger:
	var all := PackedStringArray()

	func _log_message(message: String, _error: bool) -> void:
		for s in message.split("\n", false):
			all.append(s)


## SteamVR's record without SteamVR: each submission shown as often as its frame took refreshes.
class Record extends SteamFrames:
	var shown := []

	func _init() -> void:
		_client = {"pid": 0}

	func _send() -> void:
		_packet.clear()

	func poll(_timeout: bool) -> bool:
		if not _client.is_empty():
			var events := []
			for i in shown.size():
				events.append([i, i, shown[i], 0, 0, 0])
			accept({"first": 0, "draws": _draws, "measured": shown.size(), "starts": [], "events": events})
		return true


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(64, 72))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


## The head's l, the part of the wormhole it is in as the menu calls it, whether the throat is long, and
## its length. Right at the edge of two parts either will do.
func _here() -> Array:
	var sp := main.space
	var l: float = main.viewer.head(main.camera.transform.origin.y)[0]
	var parts := []
	for a: float in [absf(l) - 1e-3, absf(l) + 1e-3]:
		parts.append("снаружи у края" if a >= sp.L else ("на краю зоны" if a >= sp.Lc else "в горле"))
	return [l, parts, sp.Lc > 0.25 * Bench.LONG, 2.0 * sp.Lc]


func _process(delta: float) -> bool:
	var b := main.bench
	if main.warm <= Main.WARM_FOVEATION.size():
		return false
	if b.tour.is_empty():
		Journal.add_logger(log)
		b.laps = 1
		b.tour_scale = 0.04
		b.start()
		for length: float in OTHERS:
			var more := b._make_tour().filter(_flies)
			more[0].length = length
			b.tour.append_array(more)
		return false
	if b.phase == "tour":
		if record == null:
			record = Record.new()
			b.steam = record
		var here := _here()
		var refreshes := 3 if here[2] else 2
		stamp += refreshes * PERIOD
		if b.counting:
			heads["%d at %.3f" % [b.step + 1, b.tour_t]] = here
			last[b.step + 1] = here
			ways.get_or_add(b.step + 1, []).append(here[0])
			record.shown.append(refreshes)
		var s := FrameTrace.Sample.new()
		s.draw = heads.size()
		s.post_us = 1
		b.frame_timing(stamp, PERIOD, 144.0, s)
		if s.report.is_valid():
			var at: Variant = b.tour[b.step].at[0]
			if at is float and not is_inf(at):
				var tf: String = s.report.get_bound_arguments()[0]      # it goes to a file of its own
				frames.append([float(tf.get_slice(" ", 2)), here[0], here[2]])
			s.report.call(s)
	if b.running:
		return false
	Journal.stop()      # all of it is written
	OS.remove_logger(log)
	U.check("SteamVR's record is whole", record.reason == "", record.reason)
	U.check("the throat is short again", is_equal_approx(2.0 * main.space.Lc, Main.LENGTH), main.throat_text())
	_steps()
	for long: bool in [false, true]:
		var mine := frames.filter(func(f: Array) -> bool: return f[2] == long)
		var off := mine.filter(func(f: Array) -> bool: return not absf(f[0] - f[1]) < 0.006)
		U.check("tf: the l of each frame on the axis, %s throat" % ("the long" if long else "the menu's"),
				mine.size() > 200 and off.is_empty(), "%d of %d wrong: %s" % [off.size(), mine.size(), off.slice(0, 4)])
	_misses()
	_menu()
	_flights(delta)
	U.finish(self, hmd, [])
	return true


## The steps that stay at a place on the axis: their lines of each source, and those by the second.
func _steps() -> void:
	var b := main.bench
	for line: String in ["tour: OpenXR step", "steam: step", "tour: step"]:
		var told := {}
		var re := RegEx.create_from_string("^%s (\\d+), on the axis at l (-?[\\d.]+) m, " % line)
		for s in log.all:
			var m := re.search(s)
			if m:
				told[int(m.get_string(1))] = float(m.get_string(2))
		for long: bool in [false, true]:
			var n := 0
			var wrong := []
			for i in b.tour.size():
				var at: Array = b.tour[i].at
				if at[0] is not float or is_inf(at[0]) or at[0] != at[1] or last[i + 1][2] != long:
					continue
				n += 1
				if not absf(told.get(i + 1, NAN) - last[i + 1][0]) < 0.051:
					wrong.append("step %d at l %.1f m, called %.1f" % [i + 1, last[i + 1][0], told.get(i + 1, NAN)])
			U.check("%s: the place of each step, %s throat" % [line, "the long" if long else "the menu's"],
					n > 50 and wrong.is_empty(), "%d of %d wrong: %s" % [wrong.size(), n, ", ".join(wrong.slice(0, 4))])


## Every miss the log places: the steps' peaks, and the whole tour's in the last lines.
func _misses() -> void:
	var re := RegEx.create_from_string("step (\\d+ at [\\d.]+) s, on the axis at l (-?[\\d.]+) m")
	for line: String in ["tour: OpenXR step", "steam: step", "steam: done", "tour: done"]:
		var n := 0
		var far := 0
		var wrong := []
		for s in log.all:
			if not s.begins_with(line):
				continue
			for m in re.search_all(s):
				var l: float = heads[m.get_string(1)][0]
				n += 1
				far += int(absf(l) > 0.25 * Bench.LONG)
				if not absf(float(m.get_string(2)) - l) < 0.051:
					wrong.append("%s: the head at %.1f m" % [m.get_string(), l])
		U.check(line + ": the place of each miss", far > 0 and wrong.is_empty(),
				"%d of %d wrong, %d far down the long throat: %s" % [wrong.size(), n, far, ", ".join(wrong.slice(0, 4))])


## The menu's words for them.
func _menu() -> void:
	var b := main.bench
	var n := 0
	var wrong := []
	for r in b.report.steps:
		var said := b._location(r.peak_at, true)
		if "в полёте" not in said:
			continue
		n += 1
		var here: Array = heads["%d at %.3f" % [r.peak_at.step, r.peak_at.time]]
		if not here[1].any(func(part: String) -> bool: return part in said) or (here[0] < -1e-3) != ("мир B" in said):
			wrong.append("%s: the head at %.1f m" % [said, here[0]])
	U.check("the menu's words for each step's worst place", n > 100 and wrong.is_empty(),
			"%d of %d wrong: %s" % [wrong.size(), n, ", ".join(wrong.slice(0, 4))])


## A step from one place on the axis to another.
static func _flies(s: Bench.Step) -> bool:
	return s.at[0] is float and s.at[0] != s.at[1]


## The flights, frames dt apart: from where each starts to where it ends, as far from the mouths as in the
## video's throat, no two frames in a row are further from each other than play flies.
func _flights(dt: float) -> void:
	var b := main.bench
	for length: float in [Main.LENGTH, Bench.LONG] + OTHERS:
		var n := 0
		var wrong := []
		for i in b.tour.size():
			if not _flies(b.tour[i]) or not is_equal_approx(last[i + 1][3], length):
				continue
			n += 1
			var ends: Array = b.tour[i].at.map(func(p: float) -> float: return p + signf(p) * 0.5 * (length - Main.LENGTH))
			var from: float = ends[0]
			for l: float in ways[i + 1] + [ends[1]]:
				if not absf(l - from) < Main.FLY_SPEED * dt / b.tour_scale + 0.01:
					wrong.append("step %d from l %.1f to %.1f m" % [i + 1, from, l])
				from = l
		U.check("each flight passes all of a throat of %.2f m" % length, n == 4 and wrong.is_empty(),
				"%d flights, leaps: %s" % [n, ", ".join(wrong)])
