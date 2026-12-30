extends SceneTree
## Run the count-only shaders through both eyes. Two independent histograms must account for
## every attempt. A kind absent from the next view must leave no counters behind. Check the
## cylinder dispatch, balls obscuring one another and a distant cube, a cube at the end of
## the cylinder and a view from outside it. Repeat the occluder to put the cube's mask in the
## scratch texture. The mesh draw commands must switch programs together
## for the two eyes, including when the only body at the join is a cube.
##   godot --path . --resolution 256x144 -s res://tests/bench_copies_test.gd

const U := preload("res://tests/util.gd")
var main: Main
var hmd
var frames := 0
var seen: Array[int] = []
var draws := {}
var unoccluded := PackedInt32Array()
var together := PackedInt32Array()
var separate := Vector3i.ZERO       # ranges, attempts, texels won


func _initialize() -> void:
	var request := FileAccess.open(Bench.ASKED, FileAccess.WRITE)
	request.store_string("--copies")
	request.close()
	hmd = U.headset(0, 0.0, Vector2i(640, 640))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


# Count the instances in the indirect commands on the render thread. Request
# them before the copies, so both readings belong to the same settled pose.
func _read_meshes(step: int, commands: Array[RID]) -> void:
	var rd := RenderingServer.get_rendering_device()
	var n := Vector2i.ZERO
	for k in commands.size():
		n[int(k >= Renderer.ZONE_LODS.size())] += rd.buffer_get_data(commands[k], 4, 4).decode_u32(0)
	_save_meshes.call_deferred(step, n)


func _save_meshes(step: int, n: Vector2i) -> void:
	draws[step] = n


## The rows of 256 groups of a list's dispatch (foveation.gdshaderinc's LIST_ROW), sixteen quads a group
func _groups(data: PackedInt32Array, at: int) -> int:
	return data[at + 1] if data[at] == 256 and data[at + 2] == 1 else -1


func _check(p: Dictionary, data: PackedInt32Array) -> void:
	var n: Vector2i = draws.get(seen.back(), Vector2i.ZERO)
	var route := int(p.l < main.space.Lc and not p.has("along"))
	U.check("one mesh program for both views", n[route] > 0 and n[1 - route] == 0, str([seen.back(), n]))
	for kind in 2:
		var cylinder := data[7 + 4 * kind]
		var general := data[15 + 4 * kind]
		U.check("a quad once in a list", maxi(general, cylinder) <= 16 * data[3])
		U.check("dispatch sizes", _groups(data, 4 + 4 * kind) == ceili(cylinder / 4096.0) and _groups(data, 12 + 4 * kind) == ceili(general / 4096.0))
		var start := Foveation.TAIL_ARGS + kind * Foveation.COPY_STRIDE
		var row := data.slice(start, start + Foveation.COPY_STRIDE)
		var present: bool = p.cube != 0 if kind == 1 else p.balls != 0
		if not present:
			U.check("absent kind cleared", row.count(0) == row.size() and general + cylinder == 0)
			continue
		# Only a body reaching a fillet needs the search there, wherever the eye is and
		# however many others the ray passes.
		var crosses: bool = kind == 1 and p.has("along")
		if crosses:
			U.check("onto a fillet", general > 0 and cylinder == 0)
		elif p.has("span"):
			# The same two hands and three balls as in the stack, split so each of
			# the three distant balls is seen without the other two.
			separate += Vector3i(row[0], row[1], row[2])
		elif p.group == "stack" and kind == 0:
			U.check("any number of balls stays on the cylinder", general == 0 and cylinder > 0)
		elif p.group == "aligned":
			together = row
			U.check("five balls stay on the cylinder", general == 0 and cylinder > 0)
		else:
			U.check("inside the cylinder", general == 0 and cylinder > 0)
		# The same distant cube seen on its own and behind a ball. Its angular
		# coverage stays the same, but fewer copies should need testing.
		if kind == 1 and p.group == "polar" and not crosses and p.l < main.space.Lc:
			unoccluded = row
		elif kind == 1 and p.group in ["rings", "stack"]:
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
		U.check("both eyes have images", row[4] > 0 and row[5] > 0 and row[4] + row[5] <= row[2], str(row.slice(0, 8)))
		U.check("no overflow in this view", row[3] < 31 and row[6] == 0)
		U.check("attempts by turn and texel", turns > 0 and turns == row[1] and attempts == turns, str(row))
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
		for span in [Vector2i(0, 3), Vector2i(3, 4), Vector2i(4, 5)]:
			a._add("aligned", 78, 5, 0, true, 12, 0)
			a.plan[-1].span = span
		# Six copies of the same distant ball after the hands, then the cube.
		a._add("stack", 90, 8, a.FAR, true, 0, 0)
	elif frames > 4 and b.running and b.angles.step >= 0 and b.angles.copy_frame == 0:
		var a := b.angles
		var p := a.plan[a.step]
		if p.has("span"):
			a.bodies.balls = a.bodies.balls.slice(p.span.x, p.span.y)
			p.balls = a.bodies.balls.size()
		elif p.group == "stack":
			while a.bodies.balls.size() < p.balls:
				a.bodies.balls.append(a.bodies.balls[2])
	elif frames > 4 and b.running and b.angles.copy_frame == 2:
		RenderingServer.call_on_render_thread(_read_meshes.bind(b.angles.step, main.renderer.zone_sections._cmds))
	elif frames > 4 and b.running and not b.angles.copies.is_empty():
		seen.append(b.angles.step)
		_check(b.angles.plan[b.angles.step], b.angles.copies)
	elif frames > 4 and not b.running:
		U.check("only steps with a tail", seen == [0, 2, 4, 5, 6, 7, 8, 9, 10], str(seen))
		U.check("same ball ranges", not together.is_empty() and together[0] == separate.x)
		U.check("balls overlap", not together.is_empty() and together[2] < separate.z)
		U.check("skip hidden ball copies", not together.is_empty() and together[1] < separate.y)
		U.finish(self, hmd)
		return true
	if Time.get_ticks_msec() > 90000:
		U.check("finished", false)
		U.finish(self, hmd)
		return true
	return false
