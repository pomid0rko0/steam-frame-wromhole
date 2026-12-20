extends SceneTree
## Run the count-only shaders through both eyes. Two independent histograms must account for
## every attempt. A kind absent from the next view must leave no counters behind. Check the
## cylinder dispatch, a distant cube obscured by a ball, a cube at the end of the cylinder
## and a view from outside it.
##   godot --path . --resolution 256x144 -s res://tests/bench_copies_test.gd

const U := preload("res://tests/util.gd")
var main: Main
var hmd
var frames := 0
var seen: Array[int] = []
var unoccluded := PackedInt32Array()


func _initialize() -> void:
	var request := FileAccess.open(Bench.ASKED, FileAccess.WRITE)
	request.store_string("--copies")
	request.close()
	hmd = U.headset(0, 0.0, Vector2i(640, 640))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


func _check(p: Dictionary, data: PackedInt32Array) -> void:
	for kind in 2:
		var general := data[7 + 4 * kind]
		var cylinder := data[15 + 4 * kind]
		U.check("disjoint quad lists", general + cylinder <= 16 * data[3])
		U.check("dispatch sizes", data[4 + 4 * kind] == ceili(general / 16.0) and data[12 + 4 * kind] == ceili(cylinder / 16.0))
		var start := Foveation.TAIL_ARGS + kind * Foveation.COPY_STRIDE
		var row := data.slice(start, start + Foveation.COPY_STRIDE)
		var present: bool = p.cube != 0 if kind == 1 else p.balls != 0
		if not present:
			U.check("absent kind cleared", row.count(0) == row.size() and general + cylinder == 0)
			continue
		var crosses: bool = p.l > main.space.Lc or (kind == 1 and p.has("along"))
		if crosses:
			U.check("through a fillet", general > 0 and cylinder == 0)
		elif p.group == "aligned":
			# Four overlapping ranges don't fit in pick_img. Both lists must be used.
			U.check("overflow uses the general search", general > 0 and cylinder > 0)
		else:
			U.check("inside the cylinder", general == 0 and cylinder > 0)
		# The same distant cube seen on its own and behind a ball. Its angular
		# coverage stays the same, but fewer copies should need testing.
		if kind == 1 and p.group == "polar" and not crosses:
			unoccluded = row
		elif kind == 1 and p.group == "rings":
			U.check("same cube ranges", not unoccluded.is_empty() and row[0] == unoccluded[0] and row[7] == unoccluded[7])
			U.check("reject hidden copies", not unoccluded.is_empty() and row[1] < unoccluded[1])
		var turns := 0
		var texels := 0
		var attempts := 0
		for i in range(8, 16):
			turns += row[i]
		for i in range(16, row.size()):
			texels += row[i]
			attempts += row[i] * (i - 16)
		U.check("both eyes have images", row[4] > 0 and row[5] > 0 and row[4] + row[5] <= row[2])
		U.check("no overflow in this view", row[3] < 31 and row[6] == 0)
		U.check("attempts by turn and texel", turns > 0 and turns == row[1] and attempts == turns)
		U.check("active texels", row[2] <= texels and texels == row[7] and texels <= row[0] and texels <= 4 * (general + cylinder))


func _process(_delta: float) -> bool:
	frames += 1
	var b := main.bench
	if frames == 4:
		b.start_if_asked()
		b.quit_after = false
		U.check("startup count mode", main.foveation.count_copies and b.angles != null and not FileAccess.file_exists(Bench.ASKED))
		var a := b.angles
		a.plan.clear()
		a._add("aligned", 78, 5, 0, true, 12, 0)
		a._add("polar", 90, 0, a.FAR, false, 0, 0)
		a._add("polar", 90, 0, a.FAR, true, 0, 0)
		a._add("yaw", 78, 0, 0)
		a._add("rings", 90, 3, a.FAR, true, 0, 0)
		a._add("polar", 78, 3, a.FAR, true, 0, 0)
		a.plan[-1].along = a.POINT + main.space.Lc - 0.1
		a._add("polar", 70, 0, a.FAR, true, 0, 0)
		a.plan[-1].l = main.space.Lc + 0.2
	elif frames > 4 and b.running and not b.angles.copies.is_empty():
		seen.append(b.angles.step)
		_check(b.angles.plan[b.angles.step], b.angles.copies)
	elif frames > 4 and not b.running:
		U.check("only steps with a tail", seen == [0, 2, 4, 5, 6], str(seen))
		U.finish(self, hmd)
		return true
	if Time.get_ticks_msec() > 90000:
		U.check("finished", false)
		U.finish(self, hmd)
		return true
	return false
