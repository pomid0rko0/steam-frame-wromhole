extends SceneTree
## Out-of-order GPU deliveries, missed predictions and isolated CPU hitches.
##   godot --headless --xr-mode off --path . -s res://tests/frame_trace_test.gd

const U := preload("res://tests/util.gd")
const PERIOD := 6_944_444
var trace := FrameTrace.new()
var clock := 1_000_000_000
var now := 100_000
var sections := PackedFloat32Array([0.0, 0.0])
var sim := 0


func step(span := 1, elapsed := 5000, period := PERIOD) -> FrameTrace.Sample:
	now += elapsed + 1000
	clock += period * span
	sim += 1
	sections[0] = sim
	trace.begin(sim, now, 0.5, sections, clock, period, period, span)
	var s := trace.current
	s.draw = sim + 90
	s.pre_us = now + 800
	s.post_us = now + 5000
	return s


func marks(s: FrameTrace.Sample, id: int, ms: float) -> bool:
	return trace.attach(id, s.pre_us + 30, s.pre_us + 230, ms, PackedFloat32Array([0, ms])) == s


func _initialize() -> void:
	var rows: Array[FrameTrace.Sample] = []
	for i in 5:
		rows.append(step())
	var hitch := rows[-1]
	hitch.post_us += 18_000     # #160: a long draw with GPU work below budget
	var after := step(4, 23_000)
	trace.highlight()
	rows.append(after)
	for i in 2:
		rows.append(step())
	U.check("gap shows both ends and neighbours", not rows[1].show and rows[2].show
			and hitch.show and after.show and rows[7].show and rows[7].span == 0)
	U.check("a draw that finishes later can get its query first", marks(after, 61, 6.2) and marks(hitch, 58, 2.5))
	U.check("duplicate and conflicting results cannot overwrite a match",
			not marks(hitch, 58, 50.0) and not marks(hitch, 59, 70.0) and not marks(rows[3], 61, 12.0))
	U.check("an interval spanning draws has no owner",
			not trace.attach(63, rows[2].pre_us, rows[3].post_us, 2.0, []))
	var overlap := rows[2]
	var start := overlap.pre_us
	overlap.pre_us = rows[1].pre_us
	U.check("overlapping draw ranges are ambiguous", not marks(rows[1], 70, 5.0) and rows[1].rd == -1 and overlap.rd == -1)
	overlap.pre_us = start
	U.check("missing timestamps stay unknown beside a hit",
			rows[3].data().rd == null and rows[3].data().gpu_ms == null and rows[3].text().contains("gpu_ms=?"))
	var t := hitch.data()
	U.check("one step, prediction, draw and query, each with its own ID", t.sim == 5 and t.draw == 95
			and t.xr_ns == after.xr_ns - 4 * PERIOD and t.to_next == 4 and t.rd == 58
			and hitch.scripts[0] == 5 and t.parts_ms == [0.0, 2.5] and after.gpu_ms == 6.2
			and t.gpu_ms == 2.5 and t.render_ms == 0.2 and hitch.cpu().is_equal_approx(Vector4(23, 0.5, 1, 22.2)), hitch.text())
	# Every number is another one here, so a value under another's name shows.
	var own := FrameTrace.Sample.new()
	var fields := {"to_next": "span", "scripts_ms": "scripts", "parts_ms": "parts"}
	for i in FrameTrace.NAMES.size():
		var field: String = fields.get(FrameTrace.NAMES[i], FrameTrace.NAMES[i])
		own.set(field, PackedFloat32Array([i, i + 0.5]) if own.get(field) is PackedFloat32Array else true if own.get(field) is bool else i + 1)
	var told := own.data()
	var wrong := FrameTrace.NAMES.filter(func(k: String) -> bool:
		var value: Variant = own.get(fields.get(k, k))
		return told[k] != (Array(value) if value is PackedFloat32Array else value))
	U.check("every value has its own name", told.size() == FrameTrace.NAMES.size() and wrong.is_empty(), str(wrong))
	var normal := step()
	U.check("bounded tail, no carry-over to steady frames", trace.recent.size() == FrameTrace.WAIT
			and not normal.show and not marks(rows[0], 24, 4))
	var duplicate := step(0)
	step(2)
	U.check("two draws sharing a prediction have no individual gap",
			normal.repeated and duplicate.repeated and normal.span == 0 and duplicate.span == 0)
	var last := trace.current
	step(1, 5000, 11_111_111)
	U.check("the transition has no single period", last.span == 0)
	var prev := trace.current
	trace.flush()
	step()
	U.check("no interpolation or query across a pause", prev.next_us == 0 and trace.recent.size() == 1
			and not marks(prev, 89, 11.0) and trace.current.rd < 0)

	# A tour changes poses before results are available. Hold both the cost
	# and the missing query against the window where the draws occurred.
	var w := BenchReport.SampleWindow.new()
	w.frames = 2
	var a := trace.current
	a.report = Bench.log_draw.bind("test-a", w)
	var b := step()
	b.report = Bench.log_draw.bind("test-b", w)
	step()
	U.check("a late arrival still belongs to the old window", marks(a, 100, 4.25) and w.completed == 0 and trace.pending())
	trace.flush()
	U.check("lost results never lower average cost", not trace.pending() and w.completed == 2 and w.measured == 1 and w.gpu == 4.25 and w.gpu_max == 4.25)
	if OS.get_cmdline_user_args().has("timing"):
		_cost()
	U.finish(self)


## Optional recording microbenchmark on one thread. Use batches because
## the clock itself resolves only microseconds. Excludes GPU queries and I/O.
func _cost() -> void:
	var scripts := PackedFloat32Array([0.1, 0.02, 0.31, 0.01, 0.1, 0.04])
	var gpu := PackedFloat32Array([0.1, 0.6, 0.2, 1.0, 1.5])
	var zone := {"tail": 0.7}
	var n := 10000
	var record: Array[float] = []
	var format: Array[float] = []
	for batch in 10:
		var start := Time.get_ticks_usec()
		for i in range(batch * n, (batch + 1) * n):
			var us := i * 6944
			var prev := trace.begin(i, us, 0.58, scripts, i * PERIOD, PERIOD, PERIOD, 1)
			trace.current.pre_us = us + 1000
			trace.current.draw = i
			trace.current.post_us = us + 3000
			if prev:
				prev.cpu()
			if i >= 3:
				trace.attach(i - 3, us - 3 * 6944 + 1100, us - 3 * 6944 + 1400, 3.4, gpu, zone)
		var stop := Time.get_ticks_usec()
		var s := trace.recent[-4]
		for i in n:
			s.text()
		var end := Time.get_ticks_usec()
		if batch > 0:  # discard warm-up
			record.append(float(stop - start) / n)
			format.append(float(end - stop) / n)
	record.sort()
	format.sort()
	print("FrameTrace, median of 9 batches of %d, us/step: record %.3f, format %.3f" % [n, record[4], format[4]])
