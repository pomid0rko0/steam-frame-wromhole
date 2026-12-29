extends SceneTree
## Drive the real tour with synthetic OpenXR predictions. The GPU and poses
## are exercised in openxr_smoke.gd. Here the exact misses are known.
##   godot --headless --xr-mode off --path . -s res://tests/bench_tour_test.gd

const U := preload("res://tests/util.gd")
const EYE := Vector2i(2160, 2160)
const PERIOD := 6_944_444    # ns at 144 Hz

var b := Probe.new()
var stamp := 1_000_000_000


class Probe extends Bench:
	var summary := ""

	func _headset() -> bool:
		return true

	func _put(where: Variant, yaw: float, pitch: float, roll := 0.0, _height := HEAD) -> void:
		pose = [where, yaw, pitch, roll, ""]

	func _put_place(_place: Array) -> void:
		pass

	func _show(_text: String) -> void:
		pass

	func _finish(line: String, _whole := true) -> void:
		summary = line
		running = false
		counting = false


class Rate extends FrameRate:
	var borrowed := []

	func borrow(r: float) -> void:
		borrowed.append(r)

	func at(hz: float) -> void:
		rate = hz
		meter.period = roundi(1e9 / hz)


class WaitingReader extends SteamFrames:
	var ready := false

	func poll(timeout: bool) -> bool:
		return ready or timeout


func _start(recoveries := [false], hz := 144, waiting := false) -> void:
	b.tour.clear()
	for recover: bool in recoveries:
		b.tour.append(b._st(Bench.UNDER_B, Bench.UNDER_B, 180.0, 0.0, 30.0, 1.0, "B", recover))
	b.main.xr_view.size = EYE
	b.main.rate.at(hz)
	stamp += roundi(1e9 / hz)
	b.frame_timing(stamp, roundi(1e9 / hz), hz)
	b.summary = ""
	b.running = true
	b._rate(Bench.TOUR_RATE, "recorder")
	if b.phase == "recorder" and not waiting:
		b._process(0.0)


func _tick(refreshes: int, delta: float, period := PERIOD, hz := 144) -> void:
	stamp += refreshes * roundi(1e9 / hz)
	b.frame_timing(stamp, period, hz)
	b._process(delta)


func _initialize() -> void:
	b.main = Main.new()
	b.main.toys.enabled = false
	var rate := Rate.new()
	b.main.rate = rate
	b.main.rate.target = root
	b.main.xr_view = SubViewport.new()
	b.main.foveation = Foveation.new()

	# The first history can be shorter than the startup of the reader.
	for timeout in [false, true]:
		_start([false], 144, true)
		var client := WaitingReader.new()
		b.steam = client
		_tick(6, Bench.TOUR_RECOVER + 0.5)
		U.check("a slow recorder never eats the beginning of the first step",
				b.phase == "recorder" and not b.counting and b.report.steps.is_empty())
		client.ready = not timeout
		b._process(Bench.RATE_WAIT if timeout else 0.1)
		_tick(1, 1.0)
		U.check("start or timeout keeps the wait outside both results", b.report.measured_target()
				and b.summary.contains("пропусков 0 из 1") and b.summary.contains("показ неизвестен"), b.summary)

	# Real callbacks: close the last window with GPU data still outstanding.
	_start()
	var tr := b.main.rate.trace
	var window := b.report.window
	tr.begin(9, 1000, 0.4, [], stamp, PERIOD, PERIOD, 0)
	tr.current.draw = 16
	tr.current.pre_us = 1800
	tr.current.post_us = 4100
	stamp += PERIOD * 2
	var prior := tr.begin(10, 14000, 0.3, [], stamp, PERIOD, PERIOD, 2)
	b.frame_timing(stamp, PERIOD, 144, prior)
	b._process(1.0)
	U.check("last submission still in flight", b.running and not b.counting and tr.pending()
			and window.refreshes == 2 and window.completed == 0)
	tr.attach(42, 2150, 2550, 1.25, [1.25])
	for i in FrameTrace.WAIT:
		tr.begin(11 + i, 21000 + i * 6944, 0.5, [], stamp + (i + 1) * PERIOD, PERIOD, PERIOD, 1)
		b._process(0.01)
	U.check("the final step waits for its own query and counts it once", not b.running and not tr.pending()
			and window.measured == 1 and window.gpu_max == 1.25 and b.report.total.refreshes == 2)
	tr.flush()

	# One submission shown twice followed by one never presented.
	# Every OpenXR prediction is exactly one refresh after its predecessor.
	_start()
	b.tour[0].secs = 2.0
	var recorded := SteamFrames.new()
	for i in 288:
		recorded._places.append([i == 0, 144, 1, b.tour_t, b.pose, i])
		_tick(1, 1.0 / 144.0 if i < 287 else 2.0 - b.phase_t)
	recorded._draws = 288
	recorded.accept({"first": 1000, "draws": 288, "measured": 288, "starts": [[0, 1000]],
			"events": [[86, 1086, 2, 0, 1, 0], [87, 1087, 0, 0, 0, 0]]})
	b.steam = recorded
	var result := b._tour_summary()
	U.check("one repeat and one unseen submission cannot disappear behind perfect predictions",
			result.contains("без нового кадра 1 из 288") and result.contains("кадров не показано 1")
			and result.contains("оценке OpenXR · пропусков 0 из 288") and result.contains("шаге 1")
			and recorded.steps[1].gap == 1 and recorded.tally.peak_at.time == recorded.tally.gap_at.time
			and is_equal_approx(recorded.tally.gap_at.time, 86 / 144.0), result)

	# One miss at 144 Hz is below the live indicator's tolerance.
	for misses in [0, 1]:
		_start()
		var count: int = 144 - misses
		for i in count:
			var span := 2 if i == 30 and misses == 1 else 1
			_tick(span, span / 144.0 if i + 1 < count else 1.0 - b.phase_t)
		U.check("exact count including a single miss", b.report.measured_target()
				and b.summary.contains("144 Гц, 2160×2160 на глаз") and b.summary.contains("пропусков %d из 144" % misses)
				and b.summary.contains("шаге 1") == (misses == 1), b.summary)
		if misses == 1:
			var w := b.report.total.peak_at
			U.check("pose at the miss, not at the end of the sweep", w and is_equal_approx(w.pose[1], 142.5)
					and b.summary.contains("мир B") and b.report.total.gap == 1 and b.report.total.longest == 1)

	_start([false, false, true])
	_tick(1, 0.5)
	_tick(2, 0.5, 2 * PERIOD)    # half pacing at the end of step 1
	_tick(2, 0.5, 2 * PERIOD)    # still late on the first frame of step 2
	b.frame_timing(stamp, PERIOD, 144)    # duplicate prediction
	_tick(5, 0.5)
	_tick(7, Bench.TOUR_RECOVER)          # unmeasured
	_tick(2, 0.5)
	_tick(1, 0.5)
	var all := b.report.total
	U.check("adjacent steps count the boundary once, recovery excluded", all.frames == 6 and all.refreshes == 13
			and b.report.steps.size() == 3 and b.report.measured_target(), b.summary)
	U.check("empty refreshes and runs of late frames are different", all.gap == 4 and all.longest == 3
			and all.peak == 6 and all.peak_at.step == 1 and all.peak_end.step == 2
			and all.longest_at.time == 0.5 and all.gap_at.time == 1.5 and b.summary.contains("Пропусков подряд — 4")
			and b.summary.contains("кадров подряд — 3") and b.summary.contains("конец на шаге 2"))

	_start()
	b.tour[0].secs = 1.1
	for i in 34:
		_tick(2, 1.0 / 64.0, 2 * PERIOD)
	_tick(1, 0.5)
	_tick(2, 0.1)
	all = b.report.total
	U.check("one short tail does not displace many earlier misses", all.gap == 1 and all.longest == 34
			and all.peak == 35 and all.peak_at.time == 0.0, b.summary)

	# One burst of eight across a log boundary beats a later one of five.
	# In a separate place the single largest gap spans six refreshes.
	var r := BenchReport.new(144)
	r.observe(144.0, EYE)
	for i in 5:
		if i in [0, 3, 4]:
			r.start_step(i == 4)
		var before: int = [136, 0, 0, 66, 0][i]
		var delayed: int = [4, 4, 0, 5, 1][i]
		var slots := 0
		while slots < 144:
			var late := slots >= before and slots < before + 2 * delayed
			var span := (7 if i == 4 else 2) if late else 1
			r.frame(span, i + slots / 144.0, [float(i), 0.0, 0.0, 0.0, ""])
			slots += span
		r.end_window()
	all = r.total
	U.check("a burst split by the log wins, and the longest gap keeps its own location",
			all.peak == 8 and all.peak_at.pose[0] == 0.0 and all.peak_end.pose[0] == 1.0
			and all.longest == 8 and all.longest_at.step == 1 and all.gap == 6 and all.gap_at.step == 3
			and r.steps[1].peak == 5 and b._delays(all, true).contains("шаг 3"))
	# The clock is part of a comparison's conditions: only a steady one compares light frames.
	r = BenchReport.new(72)
	r.observe(72.0, EYE)
	U.check("no clock shown, none claimed", r.conditions(true) == "72 Гц, 2160×2160 на глаз", r.conditions(true))
	for mhz in [903, 0, 903]:
		r.observe_clock(mhz)
	U.check("a steady clock is named", r.conditions(true) == "72 Гц, 2160×2160 на глаз · видеокарта 903 МГц"
			and r.conditions(false) == "72 Hz, 2160x2160 per eye, GPU at 903 MHz", r.conditions(false))
	r.observe_clock(629)
	r.observe_clock(770)
	U.check("one segment at another clock and the light variants are not to be trusted",
			r.conditions(true).ends_with("видеокарта 629–903 МГц, лёгкие варианты завышены")
			and r.conditions(false).contains("629..903 MHz not steady"), r.conditions(true))
	# Each miss one second apart falls outside the other one's window,
	# even at rates whose period is not a whole number of nanoseconds.
	for hz in [72, 90, 144]:
		r = BenchReport.new(hz)
		r.start_step(false)
		r.observe(hz, EYE)
		r.frame(2, 0.0, [])
		for i in hz - 2:
			r.frame(1, 0.0, [])
		r.frame(2, 1.0, [])
		U.check("exactly one second apart at %d Hz" % hz, r.total.peak == 1)
	# A mixed-mode run is unverified but the peak still measures one second.
	r = BenchReport.new(144)
	r.start_step(false)
	r.observe(144, EYE)
	r.frame(2, 0.0, [])
	r.observe(72, EYE)
	r.frame(2, 0.1, [])
	for i in 72:
		r.frame(1, 0.0, [])
	r.observe(144, EYE)
	r.frame(2, 1.1, [])
	U.check("do not mix up 144 refreshes and a second after a switch",
			not r.measured_target() and r.total.peak == 2 and r.total.peak_at.time == 0.0)
	_start()
	b._process(1.0)
	U.check("no predictions cannot pass as zero missed", not b.report.measured_target() and b.summary.contains("нет данных")
			and not b.summary.contains("пропусков 0"), b.summary)

	_start()
	_tick(2, 0.25)
	b.frame_timing(0, 0, 0.0)
	_tick(20, 0.25)
	_tick(2, 0.5)
	U.check("a break in timing interrupts the run and does not invent misses", not b.report.measured_target()
			and b.report.total.longest == 1 and b.summary.contains("пропусков 2 из 4") and b.summary.contains("неполные данные"), b.summary)

	_start([false], 72)
	b._process(Bench.RATE_WAIT)
	b._process(0.0)
	_tick(1, 1.0, 13_888_889, 72)
	U.check("switch timeout keeps diagnostic counts without confirming 144 Hz", b.report.timed_out
			and not b.report.measured_target() and b.summary.contains("72 Гц, 2160×2160") and b.summary.contains("не проверен")
			and b.summary.contains("пропусков 0 из 1"), b.summary)

	_start([false], 72)
	b._process(0.5 * Bench.RATE_WAIT)
	# A measured switch comes with the new prediction before _process
	# starts the tour. Only the next full interval belongs to the tour.
	stamp += PERIOD
	b.frame_timing(stamp, PERIOD, 144)
	rate.at(144.0)
	b._process(0.1)
	b._process(0.0)
	_tick(1, 1.0)
	U.check("the wait at 72 Hz stays outside a successful tour", b.report.measured_target()
			and b.report.total.refreshes == 1 and not b.summary.contains("72 Гц"), b.summary)

	_start()
	b.main.xr_view.size = Vector2i(2160, 2159)
	_tick(1, 1.0)
	U.check("the right rate alone is not the target", not b.report.measured_target()
			and b.summary.contains("144 Гц, 2160×2159") and b.summary.contains("не проверен"), b.summary)

	_start()
	_tick(1, 0.25)
	b.main.xr_view.size = Vector2i(2160, 2000)
	_tick(1, 0.25)
	b.main.xr_view.size = EYE
	_tick(1, 0.25, 11_111_111, 90)
	_tick(1, 0.25)
	U.check("return to target does not hide a different eye size or rate", not b.report.measured_target()
			and b.summary.contains("144 Гц, 2160×2000") and b.summary.contains("90 Гц, 2160×2160")
			and b.report.incomplete and b.report.total.frames == 2 and b.summary.contains("не проверен"), b.summary)

	# Stopped while it compares and started again at once: the display is still at 72 Hz, but SteamVR has
	# been asked for the wearer's rate already and is about to follow.
	rate.at(Bench.RATE)
	rate.requested = 144.0
	rate.borrowed.clear()
	b.running = true
	b._rate(Bench.RATE, "recorder")
	b._process(1.0)
	var waited := b.phase
	rate.requested = 0.0
	rate.meter.period = PERIOD      # followed: rate says so once the second is over
	b._process(0.5)
	U.check("the wearer's rate still on its way back: the comparison does not begin", [waited, b.phase] == ["settling", "settling"]
			and rate.borrowed.is_empty(), "%s, %s" % [waited, b.phase])
	rate.at(144.0)
	b._process(0.5)
	U.check("... then asks for its own", b.phase == "rate" and rate.borrowed == [Bench.RATE], "%s, %s" % [b.phase, rate.borrowed])
	rate.at(Bench.RATE)
	b._process(0.5)
	U.check("... and begins there", b.phase == "recorder" and not b.report.timed_out, b.phase)
	b._finish("")

	b.main.space.set_length(Bench.LONG)
	var parts := [6.2, 5.0, 2.5].map(func(p: float) -> String: return b._part(b._axis_l(p)))
	U.check("the reported location follows the long throat's actual edge",
			parts == ["снаружи у края", "на краю зоны", "в горле"], str(parts))

	b.main.xr_view.free()
	b.main.rate.free()
	b.main.free()
	b.free()
	U.finish(self)
