class_name FrameTrace
extends RefCounted
## A step is known in _process, its draw at frame_post_draw, the wait up to
## the next step one iteration later. Viewport queries can return much later.
## Retain only a short tail here. Scene history can keep the same records.

const RateMeter := preload("res://rate_meter.gd")
const WAIT := 8       # steps to allow for late queries, not an assumed queue depth
const SIDE := 2       # neighbours on either side of the two ends of a prediction gap
var recent: Array[Sample] = []
var current: Sample
var _after := 0



## What Sample.values gives, for the client and the files. Any thread may do it.
const NAMES := ["sim", "draw", "pre_us", "post_us", "script_ms", "scripts_ms", "next_us", "ahead_ms", "xr_ns", "paced_ns", "period_ns", "to_next",
	"repeated", "rd", "render_ms", "gpu_ms", "parts_ms"]
static func named(values: Array) -> Dictionary:
	var out := {}
	for i in NAMES.size():
		out[NAMES[i]] = Array(values[i]) if values[i] is PackedFloat32Array else values[i]
	return out


class Sample:
	var sim: int
	var us: int
	var script_ms: float
	var scripts: PackedFloat32Array
	var xr_ns: int
	var paced_ns: int
	var period_ns: int
	var span := 0                # refreshes to the NEXT prediction, 0 if unknown
	var repeated := false
	var draw := -1
	var pre_us := 0
	var post_us := 0
	var next_us := 0
	var ahead_ms := 0.0          # of the wait: the toys' physics for the next step (Main._drawn)
	var rd := -1
	var render_ms: float
	var gpu_ms: float
	var parts: PackedFloat32Array
	var show := false
	var zone: Dictionary
	var report: Callable    # optional benchmark output once per measured draw

	func cpu() -> Vector4:
		if post_us <= 0 or next_us < post_us:
			return Vector4.ZERO
		return Vector4((post_us - us) / 1000.0, script_ms, (next_us - post_us) / 1000.0,
				(post_us - pre_us) / 1000.0)

	func data() -> Dictionary:
		return FrameTrace.named(values())

	## In the order of NAMES.
	func values() -> Array:
		# A live query can reach the record before the next prediction
		# or GPU results. Never carry the previous frame's values forward.
		return [sim, draw if post_us else null, pre_us if post_us else null, post_us if post_us else null,
			script_ms, scripts, next_us if next_us else null, ahead_ms if post_us else null,
			xr_ns if xr_ns else null, paced_ns if paced_ns else null, period_ns if period_ns else null, span if span else null,
			repeated, rd if rd >= 0 else null, render_ms if rd >= 0 else null, gpu_ms if rd >= 0 else null, parts]

	func _ms(values: PackedFloat32Array) -> String:
		var numbers := PackedStringArray()
		for value in values:
			numbers.append("%.3f" % value)
		return "[" + ",".join(numbers) + "]"

	func text() -> String:
		var timing := "sim=%d us=%d " % [sim, us]
		timing += "draw=%d post_us=%d" % [draw, post_us] if post_us else "draw=? post_us=?"
		timing += " xr_ns=%d paced_ns=%d period_ns=%d" % [xr_ns, paced_ns, period_ns] if xr_ns > 0 else " xr_ns=?"
		timing += " to_next=" + (str(span) if span else "?")
		if repeated:
			timing += " repeated_prediction"
		timing += " script_ms=%.3f" % script_ms
		if post_us:
			timing += " to_post_ms=%.3f draw_ms=%.3f" % [(post_us - us) / 1000.0, (post_us - pre_us) / 1000.0]
			if next_us:
				timing += " wait_ms=%.3f ahead_ms=%.3f" % [(next_us - post_us) / 1000.0, ahead_ms]
		if rd >= 0:
			timing += " rd=%d render_ms=%.3f gpu_ms=%.3f parts_ms=%s" % [rd, render_ms, gpu_ms, _ms(parts)]
		else:
			timing += " rd=? render_ms=? gpu_ms=?"
		return timing + " scripts_ms=" + _ms(scripts)

	func publish() -> void:
		if report.is_valid():
			report.call(self)
			report = Callable()
		elif show:
			Journal.line("refresh: timing ", text())


func begin(sim: int, us: int, script_ms: float, scripts: PackedFloat32Array,
		xr_ns: int, paced_ns: int, period_ns: int, span: int) -> Sample:
	var prev := current
	current = Sample.new()
	current.sim = sim
	current.us = us
	current.script_ms = script_ms
	current.scripts = scripts.duplicate()
	current.xr_ns = xr_ns
	current.paced_ns = paced_ns
	current.period_ns = period_ns
	current.show = _after > 0
	_after = maxi(0, _after - 1)
	if prev:
		prev.next_us = us
		if xr_ns > 0 and prev.xr_ns == xr_ns:
			prev.repeated = true
			current.repeated = true
		if prev.xr_ns > 0 and not prev.repeated and xr_ns > prev.xr_ns and RateMeter.same_mode(prev.period_ns, period_ns):
			prev.span = span
	recent.append(current)
	if recent.size() > WAIT:
		recent.pop_front().publish()
	return prev


func previous() -> Sample:
	return recent[-2] if recent.size() >= 2 else null


func pending() -> bool:
	for s in recent:
		if s.report.is_valid():
			return true
	return false


func highlight() -> void:
	for i in range(maxi(0, recent.size() - SIDE - 2), recent.size()):
		recent[i].show = true
	_after = SIDE


func flush() -> void:
	for s in recent:
		s.publish()
	recent.clear()
	current = null
	_after = 0


## Godot records both clock readings for each viewport marker. Its CPU
## ticks are on the same timeline as frame_pre_draw and frame_post_draw.
## Match both ends of a query to one complete draw, never the nearest one.
func attach(id: int, begin_us: int, end_us: int, gpu_ms: float, parts: PackedFloat32Array, zone := {}) -> Sample:
	if id < 0 or begin_us <= 0 or end_us < begin_us or gpu_ms < 0:
		return null
	var match_draw: Sample
	for s in recent:
		if s.rd == id:
			return null
		if s.pre_us > 0 and s.pre_us <= begin_us and end_us <= s.post_us:
			if match_draw or s.rd >= 0:
				return null
			match_draw = s
	if not match_draw:
		return null
	match_draw.rd = id
	match_draw.render_ms = (end_us - begin_us) / 1000.0
	match_draw.gpu_ms = gpu_ms
	match_draw.parts = parts
	match_draw.zone = zone
	return match_draw
