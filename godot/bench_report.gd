class_name BenchReport
extends RefCounted
## Conditions of one phase and the tour's OpenXR predictions (rate_meter.gd).
## SteamFrames counts SteamVR's own presentations separately using the same
## display slots. A prediction alone cannot establish what was presented.

var requested: int
var timed_out := false
var incomplete := false
var _rate := 0
var modes: Array[Vector3i] = []    # measured Hz, width and height rendered per eye
var clocks := Vector2i.ZERO        # MHz: the GPU's lowest and highest clock; 0: not watched, or not shown
var steps: Array[Tally] = []
var total := Tally.new()
var window := SampleWindow.new()


func _init(hz: int) -> void:
	requested = hz


## Sample the measured frames, not the setting before the run or the rate at
## the finish. Keep a change even if the original mode later comes back.
func observe(hz: float, eye: Vector2i) -> void:
	# The Frame's modes are whole Hz. Use the same half-Hz boundary as the switch.
	_rate = roundi(hz)
	if _rate <= 0 or eye.x <= 0 or eye.y <= 0:
		incomplete = true
		return
	var mode := Vector3i(_rate, eye.x, eye.y)
	if not modes.has(mode):
		modes.append(mode)


func observe_clock(mhz: int) -> void:
	if mhz > 0:
		clocks = Vector2i(mini(clocks.x, mhz) if clocks.x else mhz, maxi(clocks.y, mhz))


func measured_target() -> bool:
	return not timed_out and not incomplete and modes.size() == 1 \
			and modes[0] == Vector3i(requested, Menu.FRAME_EYE, Menu.FRAME_EYE)


func conditions(menu: bool) -> String:
	var seen := PackedStringArray()
	for m in modes:
		seen.append(("%d Гц, %d×%d на глаз" if menu else "%d Hz, %dx%d per eye") % [m.x, m.y, m.z])
	if modes.is_empty():
		seen.append("режим неизвестен" if menu else "unknown display mode")
	if clocks.y > 0 and clocks.x == clocks.y:
		seen.append(("видеокарта %d МГц" if menu else "GPU at %d MHz") % clocks.x)
	elif clocks.y > 0:
		# a light variant ran at the lower clocks: its time is the governor's, not the frame's
		seen.append(("видеокарта %d–%d МГц, лёгкие варианты завышены" if menu
				else "GPU clock %d..%d MHz not steady, light variants read dearer") % [clocks.x, clocks.y])
	if timed_out:
		seen.append("истекло время переключения" if menu else "rate switch timed out")
	if incomplete and not modes.is_empty():
		seen.append("неполные данные" if menu else "incomplete timing")
	if not measured_target():
		seen.append(("режим %d Гц при %d×%d не проверен" if menu else "target %d Hz at %dx%d unverified")
				% [requested, Menu.FRAME_EYE, Menu.FRAME_EYE])
	return " · ".join(seen) if menu else ", ".join(seen)


func start_step(recover: bool) -> void:
	steps.append(Tally.new())
	if recover:
		total.interrupt()


func missing() -> void:
	incomplete = true
	total.interrupt()
	steps.back().interrupt()


func frame(span: int, time: float, pose: Array) -> void:
	if _rate <= 0 or span <= 0:
		missing()
		return
	total.frame(span, _rate, steps.size(), time, pose)
	steps.back().frame(span, _rate, steps.size(), time, pose)
	window.frames += 1
	window.refreshes += span


func end_window() -> void:
	if window.frames == 0:
		missing()
	window = SampleWindow.new()


## Keep the log's fixed GPU windows independent from the search for hitches.
class SampleWindow:
	var elapsed := 0.0
	var frames := 0
	var refreshes := 0
	var gpu := 0.0
	var gpu_max := 0.0
	var measured := 0
	var completed := 0
	var label := ""

	# A draw keeps its original window until the queries return. A lost
	# query counts against coverage, never as a zero-cost frame.
	func complete(ms: float) -> void:
		completed += 1
		if ms >= 0:
			gpu += ms
			gpu_max = maxf(gpu_max, ms)
			measured += 1
		report()

	func report() -> void:
		if label != "" and completed == frames:
			var cost := "%.2f ms avg %.2f max" % [gpu / measured, gpu_max] if measured else "unknown"
			Journal.line("%s: %d frames of %d refreshes, gpu %s (%d measured)" % [label, frames, refreshes, cost, measured])


class Miss:
	var slot_ns: int
	var step: int
	var time: float
	var pose: Array

	func _init(i: int, n: int, t: float, p: Array) -> void:
		slot_ns = i
		step = n
		time = t
		pose = p     # the same pose as the tf line, replaced on the next frame


## Per step and over the tour. At half rate each frame misses one refresh:
## a long run of late frames, but never two empty refreshes in a row.
class Tally:
	var frames := 0
	var refreshes := 0
	var gap := 0
	var gap_at: Miss
	var longest := 0
	var longest_at: Miss
	var peak := 0
	var peak_at: Miss
	var peak_end: Miss
	var _run := 0
	var _start: Miss
	var _gap := 0
	var _first: Miss
	var _seconds := 0.0
	var _recent: Array[Miss] = []

	func interrupt() -> void:
		_run = 0
		_gap = 0
		_recent.clear()

	func frame(span: int, hz: int, step: int, time: float, pose: Array) -> void:
		if span > 1:
			repeat_slots(span - 1, hz, step, time, pose)
		fresh(hz)

	func fresh(hz: int) -> void:
		_seconds += 1.0 / hz
		frames += 1
		refreshes += 1
		if _gap == 0:
			_run = 0
		_gap = 0

	func repeat_slots(n: int, hz: int, step: int, time: float, pose: Array) -> void:
		# Only a miss can increase the peak. Time each slot at its own rate,
		# even across a log line, adjacent sweeps or a rate change. Round
		# the accumulated time, not each period: at 144 Hz, 144 periods of
		# 6944444 ns fall 64 ns short of a second and would admit a 145th slot.
		for i in n:
			var m := Miss.new(roundi(_seconds * 1e9), step, time, pose)
			_seconds += 1.0 / hz
			refreshes += 1
			if _gap == 0:
				_first = m
				if _run == 0:
					_start = m
				_run += 1
				if _run > longest:
					longest = _run
					longest_at = _start
			_gap += 1
			if _gap > gap:
				gap = _gap
				gap_at = _first
			while not _recent.is_empty() and _recent[0].slot_ns <= m.slot_ns - 1_000_000_000:
				_recent.pop_front()
			_recent.append(m)
			if _recent.size() > peak:
				peak = _recent.size()
				peak_at = _recent[0]
				peak_end = m

	func counts(menu: bool) -> String:
		if refreshes == 0:
			return "нет данных о кадрах" if menu else "no frame timing"
		var missed := refreshes - frames
		if menu:
			return "пропусков %d из %d" % [missed, refreshes]
		return "%d of %d refreshes without a new frame (%.3f%%)" % [missed, refreshes, 100.0 * missed / refreshes]
