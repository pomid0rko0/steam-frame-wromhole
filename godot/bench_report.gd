class_name BenchReport
extends RefCounted
## Conditions of one benchmark phase. Only the tour counts missed refreshes.
## Its intervals come from OpenXR's predictions (rate_meter.gd). They tell us
## nothing about which images the compositor actually put on screen.

var requested: int
var timed_out := false
var incomplete := false
var modes: Array[Vector3i] = []    # measured Hz, width and height rendered per eye
var steps: Array[Tally] = []
var total := Tally.new()
var window := SampleWindow.new()


func _init(hz: int) -> void:
	requested = hz


## Sample the measured frames, not the setting before the run or the rate at
## the finish. Keep a change even if the original mode later comes back.
func observe(hz: float, eye: Vector2i) -> void:
	if hz <= 0.0 or eye.x <= 0 or eye.y <= 0:
		incomplete = true
		return
	# The Frame's modes are whole Hz. Use the same half-Hz boundary as the switch.
	var mode := Vector3i(roundi(hz), eye.x, eye.y)
	if not modes.has(mode):
		modes.append(mode)


func measured_target() -> bool:
	return not timed_out and not incomplete and modes.size() == 1 \
			and modes[0] == Vector3i(requested, Menu.FRAME_EYE, Menu.FRAME_EYE)


func conditions(menu: bool) -> String:
	var seen := PackedStringArray()
	for m in modes:
		seen.append(("%d Гц, %d×%d на глаз" if menu else "%d Hz, %dx%d per eye") % [m.x, m.y, m.z])
	if modes.is_empty():
		seen.append("режим неизвестен" if menu else "unknown display mode")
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
		total.run = 0     # unmeasured recovery separates two runs of late frames


func missing() -> void:
	incomplete = true
	total.run = 0
	steps.back().run = 0


func frame(span: int, gpu_ms: float, time: float, pose: Array) -> void:
	total.frame(span, time)
	steps.back().frame(span, time)
	window.frames += 1
	window.refreshes += span
	window.gpu += gpu_ms
	window.gpu_max = maxf(window.gpu_max, gpu_ms)
	if span - 1 > window.gap:
		window.gap = span - 1
		window.step = steps.size()
		window.time = time
		window.pose = pose     # the same pose as the tf line, replaced on the next frame


func end_window() -> void:
	if window.frames == 0:
		missing()
	steps.back().consider(window)
	total.consider(window)
	window = SampleWindow.new()


## Close at the first frame past a second or the end of the step. Locate the largest gap
## in this window at its actual sample, not the pose at the end of the second.
class SampleWindow:
	var elapsed := 0.0
	var frames := 0
	var refreshes := 0
	var gpu := 0.0
	var gpu_max := 0.0
	var gap := 0
	var step := 0
	var time := 0.0
	var pose: Array

	func missed() -> int:
		return refreshes - frames


## Per step and over the tour. At half rate each frame misses one refresh:
## a long run of late frames, but never two empty refreshes in a row.
class Tally:
	var frames := 0
	var refreshes := 0
	var gap := 0
	var gap_at := 0.0
	var run := 0
	var run_start := 0.0
	var longest := 0
	var longest_at := 0.0
	var worst: SampleWindow

	func frame(span: int, time: float) -> void:
		frames += 1
		refreshes += span
		if span == 1:
			run = 0
			return
		if span - 1 > gap:
			gap = span - 1
			gap_at = time
		if run == 0:
			run_start = time
		run += 1
		if run > longest:
			longest = run
			longest_at = run_start

	func consider(w: SampleWindow) -> void:
		# A short tail with one miss must not outrank a second with many.
		if w.missed() > 0 and (not worst or w.missed() > worst.missed() \
				or (w.missed() == worst.missed() and w.gap > worst.gap)):
			worst = w

	func counts(menu: bool) -> String:
		if refreshes == 0:
			return "нет данных о кадрах" if menu else "no frame timing"
		var missed := refreshes - frames
		if menu:
			var text := "пропусков %d из %d" % [missed, refreshes]
			if missed > 1:
				text += " · максимум пропусков подряд — %d, опоздавших кадров подряд — %d" % [gap, longest]
			return text
		var text := "%d of %d refreshes without a new frame (%.3f%%)" % [missed, refreshes, 100.0 * missed / refreshes]
		if missed > 0:
			text += ", max consecutive misses %d at %.3f s, max consecutive late frames %d from %.3f s" \
					% [gap, gap_at, longest, longest_at]
		return text
