extends SceneTree
## The rays by which the watch of the flight judges a picture (shaders/ray_judge.gdshaderinc), against geodesics in float64 on the CPU
## (WormholeSpace.ray): the same rays, in throats of every length, from anywhere in the curved zone and by it, to anywhere, most of them
## at a body or close by it, some after turns round the throat. Both have to say of each ray whether it goes through a body, unless it
## passes by its surface so near that float32 may say either. And where the watch says how far off a body is, in radians at the eye, a ray
## turned by half as much again at most has to meet one, some way about, and none turned by a third of it.
## And no ray is dear: of a hundred thousand, most of them next to the one that winds round the throat for ever, none is cut short for what it costs, and with any number of
## what it is told not a number, or absurd, it costs no more than those. (It followed such a one to the last of its steps, and asked for every body at each)
##   godot --path . --resolution 160x90 -s res://tests/ray_judge_test.gd [-- seed]

const U := preload("res://tests/util.gd")
const LENGTHS := [0.0, 8.0, 20.19, 80.0]    # the cylinder's, m
const VIEWS := 6                # from each throat
const RAYS := 384               # of a view
const NEAR := 4e-3              # rad: so far off a body is told of
const TURNED := 24              # rays of a view, about which others are sent: so many ways, and to so many distances each way
const ABOUT := 72
const OUT := 12
const WIDE := 100.0             # m a radian: PixelWatch.WIDE by the headset's pixel. Wider than that nothing is judged by how far off a body is
const FAR := 400.0              # m: the CPU goes no further
const LOOSE := 2e-4             # rad: a fifth of the headset's pixel
const DEAR := 8192              # rays of a view to see what they cost
const STEPS := 400              # a ray goes no more than so many; the most seen is 365, next to the one that winds for ever
const STEP_ASKS := 1000         # questions that one step may ask at most, over those a ray may
const PIXEL := 9e-4             # rad: about the headset's
# what is spoiled: rows of Truth, what one of the row's numbers becomes
const SPOILED := {"an eye": [0, 2], "a camera's axis": [2, 6], "the throat": [16, 1], "how many bodies": [17, 1], "a body": [18, 60]}
const WRONG := [NAN, INF, -INF, 1e30, -1e30]
const SHADER := """
#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 0, std430) buffer Rays { vec4 d[]; } r;     // in: the ray, far, or below nought how deep in a body it has to go; out: off, deep, whether it was followed to its end, how wide a radian is there
layout(set = 0, binding = 1, std430) buffer Costs { ivec2 of[]; } cost;    // steps, questions how far off a body
%s
void main() {
	uint i = gl_GlobalInvocationID.x;
	if (i >= uint(r.d.length())) return;
	vec4 d = r.d[i];
	bool whole = rj_follow(0, d.xyz, max(d.w, 0.0), max(-d.w, 0.0));
	cost.of[i] = ivec2(rj_pieces, rj_work);
	r.d[i] = vec4(min(rj_off.x, rj_off.y), rj_deep, whole ? 1.0 : 0.0, rj_off.x < rj_off.y ? rj_wide.x : rj_wide.y);
}
"""

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var shader: RID
var pipe: RID
var costs: Array[Vector2i] = []
var eye := []                   # of the view asked about: l, n, the camera's axes there


func _initialize() -> void:
	hmd = U.headset(0, 0.0, Vector2i(64, 64))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.show_check = false
	main.toys.enabled = false
	root.add_child(main)
	var args := OS.get_cmdline_user_args()
	rng.seed = int(args[0]) if not args.is_empty() else 77
	_run()


func _run() -> void:
	for i in 8:
		await process_frame
	main.hold = true
	var judge := RayJudge.new()
	judge.watch(main)
	var rd := RenderingServer.get_rendering_device()
	var code := func(file: String) -> String: return (load("res://shaders/%s.gdshaderinc" % file) as ShaderInclude).code
	var src := RDShaderSource.new()
	src.source_compute = SHADER % (code.call("layout") + "\n" + code.call("ray_judge"))
	var spirv := rd.shader_compile_spirv_from_source(src)
	U.check("it compiles", spirv.compile_error_compute == "", spirv.compile_error_compute)
	shader = rd.shader_create_from_spirv(spirv)
	pipe = rd.compute_pipeline_create(shader)
	for length: float in LENGTHS:
		main.set_length(length)
		var n := {"through": 0, "past": 0, "by a hair": 0, "not followed": 0, "far on": 0, "wrong": 0, "measured": 0, "measured wrong": 0}
		var worst := ""
		for view in VIEWS:
			var sp := main.space
			main.place_head(rng.randf_range(-sp.L - 1.0, sp.L + 1.0), Vector3.RIGHT, Main.ON_AXIS, rng.randf_range(-180.0, 180.0), rng.randf_range(-60.0, 60.0))
			var head := main.camera.transform
			var hp := main.viewer.head(head.origin.y)
			var bodies := _bodies()
			judge.expect(hp, head.origin, bodies)
			await process_frame
			await process_frame
			# the left eye as it was drawn
			var told := rd.buffer_get_data(judge.truth, 0, 16 * 8).to_vector4_array()
			eye = [told[0].x, Vector3(told[0].y, told[0].z, told[0].w), [told[2], told[3], told[4]]]
			var rays := PackedVector4Array()
			for i in RAYS:
				rays.append(_ray(judge))
			var got := _follow(judge, rays)
			for i in RAYS:
				var d := Vector3(rays[i].x, rays[i].y, rays[i].z)
				var cpu := _cpu(judge, d)          # [m inside (below nought) or off the nearest, how far on]
				var gpu := got[i]
				var through: bool = cpu[0] < 0.0
				if (gpu.x == 0.0) == through:
					n["through" if through else "past"] += 1
				elif gpu.z == 0.0 and not through:
					n["not followed"] += 1
				elif absf(cpu[0]) < LOOSE * maxf(cpu[1], 1.0):
					n["by a hair"] += 1
				elif not through and cpu[2] or through and gpu.z == 0.0:
					n["far on"] += 1        # the CPU stopped before it, or the GPU
				else:
					n["wrong"] += 1
					if worst == "":
						worst = "view %d ray %d %s from l %.3f: the CPU %s, the GPU %s" % [view, i, d, eye[0], cpu, gpu]
			# the rays about some of those that pass by one
			var some := range(RAYS).filter(func(i: int) -> bool: return got[i].x > 5e-5 and got[i].x < 0.6 * NEAR and got[i].z != 0.0 and got[i].w < WIDE).slice(0, TURNED)
			var about := PackedVector4Array()
			for i: int in some:
				var d := Vector3(rays[i].x, rays[i].y, rays[i].z)
				var a := d.cross(Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT).normalized()
				for j in ABOUT * OUT:
					var to := (d + a.rotated(d, TAU * (j % ABOUT) / ABOUT) * got[i].x * 1.5 * (j / ABOUT + 1.0) / OUT).normalized()
					about.append(Vector4(to.x, to.y, to.z, 0.0))
			var met := _follow(judge, about) if not some.is_empty() else PackedVector4Array()
			for k in some.size():
				n.measured += 1
				var nearest := INF          # of what is said
				for j in ABOUT * OUT:
					if met[k * ABOUT * OUT + j].x == 0.0:
						nearest = minf(nearest, 1.5 * (j / ABOUT + 1.0) / OUT)
				if nearest <= 0.34 or nearest == INF:
					n["measured wrong"] += 1
					if worst == "":
						worst = "view %d ray %d: %.6f rad off, the nearest found at %.2f of that" % [view, some[k], got[some[k]].x, nearest]
		U.check("cylinder %.2f m: the same bodies on the same rays" % length, n.wrong == 0 and n.through > 120 and n["by a hair"] < 0.01 * RAYS * VIEWS, "%s %s" % [n, worst])
		U.check("cylinder %.2f m: as far off as it says" % length, n["measured wrong"] <= 0.02 * n.measured and n.measured > 3 * VIEWS, "%d of %d; %s" % [n["measured wrong"], n.measured, worst])
		await _dear(judge, length)
	rd.free_rid(shader)
	judge.stop()
	U.finish(self, hmd)


## What rays cost from some heads, as the watch asks for them: of a pixel that shows a body and of one that shows none. Then the same with what they are told spoiled.
func _dear(judge: RayJudge, length: float) -> void:
	var rd := RenderingServer.get_rendering_device()
	var most := Vector2i.ZERO
	var spoiled := {}
	for view in 4:
		var sp := main.space
		main.place_head(rng.randf_range(-sp.L - 1.0, sp.L + 1.0), Vector3.RIGHT, Main.ON_AXIS, rng.randf_range(-180.0, 180.0), rng.randf_range(-60.0, 60.0))
		judge.expect(main.viewer.head(main.camera.transform.origin.y), main.camera.transform.origin, _bodies())
		await process_frame
		await process_frame
		var truth := rd.buffer_get_data(judge.truth).to_vector4_array()
		eye = [truth[0].x, Vector3(truth[0].y, truth[0].z, truth[0].w), [truth[2], truth[3], truth[4]]]
		var rays := PackedVector4Array()
		for i in DEAR:
			var d := _ray(judge) if i % 4 == 0 else _winding()
			rays.append(Vector4(d.x, d.y, d.z, 0.5 * PIXEL * [1.0, 30.0, -1.0][i % 3]))
		var _got := _follow(judge, rays)
		for c in costs:
			most = Vector2i(maxi(most.x, c.x), maxi(most.y, c.y))
		for what: String in SPOILED:
			for wrong: float in WRONG:
				var bad := truth.duplicate()
				var row: int = SPOILED[what][0] + rng.randi() % int(SPOILED[what][1])
				bad[row][rng.randi() % 4 if what != "how many bodies" else 0] = wrong
				rd.buffer_update(judge.truth, 0, 16 * bad.size(), bad.to_byte_array())
				_got = _follow(judge, rays.slice(0, DEAR / 4))
				for c in costs:
					var was: Vector2i = spoiled.get_or_add(what, Vector2i.ZERO)
					spoiled[what] = Vector2i(maxi(was.x, c.x), maxi(was.y, c.y))
	var cap := int((load("res://shaders/ray_judge.gdshaderinc") as ShaderInclude).code.get_slice("RJ_WORK = ", 1).get_slice(";", 0))
	U.check("cylinder %.2f m: no ray is cut short for what it costs" % length, most.x > 100 and most.x <= STEPS and most.y > 500 and most.y < cap, "steps, questions: %s, of %d, %d" % [most, STEPS, cap])
	U.check("cylinder %.2f m: nor is one dear that is told what is no number" % length, spoiled.values().all(func(c: Vector2i) -> bool: return c.x <= STEPS and c.y <= cap + STEP_ASKS), str(spoiled))


## Next to the ray that winds round the throat for ever, from a tenth of a radian off it to a ten millionth
func _winding() -> Vector4:
	var sp := main.space
	var out := Vector3((eye[2][0] as Vector4).x, (eye[2][1] as Vector4).x, (eye[2][2] as Vector4).x)     # l's direction, by the camera's axes
	var off := asin(minf(sp.rho0 / sp.r(absf(eye[0])), 1.0)) + rng.randfn() * pow(10.0, rng.randf_range(-7.0, -1.0))
	var a := out.cross(Vector3.UP if absf(out.y) < 0.9 else Vector3.RIGHT).normalized()
	var d := cos(off) * out * (1.0 if rng.randf() < 0.5 else -1.0) + sin(off) * a.rotated(out, rng.randf_range(0.0, TAU))
	return Vector4(d.x, d.y, d.z, 0.0)


## The rays (and how far off a body matters) as the GPU follows them: [off, deep, whether to the end]. And into costs what each took: steps, questions how far off a body.
func _follow(judge: RayJudge, rays: PackedVector4Array) -> PackedVector4Array:
	var rd := RenderingServer.get_rendering_device()
	var bytes := rays.to_byte_array()
	var buffer := rd.storage_buffer_create(bytes.size(), bytes)
	var none := PackedByteArray()
	none.resize(8 * rays.size())
	var cost := rd.storage_buffer_create(none.size(), none)
	var us: Array[RDUniform] = []
	for x: Array in [[0, buffer], [1, cost], [5, judge.truth]]:
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = x[0]
		u.add_id(x[1])
		us.append(u)
	var given := rd.uniform_set_create(us, shader, 0)
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, pipe)
	rd.compute_list_bind_uniform_set(cl, given, 0)
	rd.compute_list_dispatch(cl, ceili(rays.size() / 64.0), 1, 1)
	rd.compute_list_end()
	var got := rd.buffer_get_data(buffer).to_vector4_array()
	var of := rd.buffer_get_data(cost).to_int32_array()
	costs.assign(range(rays.size()).map(func(i: int) -> Vector2i: return Vector2i(of[2 * i], of[2 * i + 1])))
	for r: RID in [given, cost, buffer]:
		rd.free_rid(r)
	return got


func _bodies() -> Dictionary:
	var sp := main.space
	var out := {"balls": [], "cubes": []}
	for i in 10:
		var l := rng.randf_range(-sp.L - 2.0, sp.L + 2.0)
		var n := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		var size: float = [0.04, 0.15, 0.3, 0.4][rng.randi() % 4]
		if i % 2 == 0:
			out.balls.append([sp.embed(l, n), Vector4(0.0, 0.0, 1.0, size)])
		else:
			var a := BenchPixels._across(n)
			out.cubes.append(BenchPixels._cube_turned(sp, l, n, a, n.cross(a), Basis.from_euler(Vector3(rng.randf(), rng.randf(), rng.randf()) * TAU), Color.BLUE, size))
	return out


## At a body or just past it, by up to three turns round the throat; or anywhere, or within a few degrees of square to the throat's axis: those turn
## round it again and again.
func _ray(judge: RayJudge) -> Vector4:
	var d := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
	var kind := rng.randf()
	if kind < 0.6:
		var b: Array = judge._bodies[rng.randi() % judge._bodies.size()]
		var at := main.space.point_of(b[0])
		var way := main.space.sight(eye[0], eye[1], at[0], at[1], rng.randf_range(0.0, 3.0 * TAU))
		var W: Vector4 = way[0]
		d = (Vector3(W.dot(eye[2][0]), W.dot(eye[2][1]), W.dot(eye[2][2])) + d * rng.randf() * 1.6 * b[3] / maxf(way[1], 0.1)).normalized()
	elif kind < 0.8:
		var along := Vector3((eye[2][0] as Vector4).x, (eye[2][1] as Vector4).x, (eye[2][2] as Vector4).x)     # l's direction, by the camera's axes
		d = (d - d.dot(along) * along).normalized() + rng.randf_range(-0.3, 0.3) * along
	d = d.normalized()
	return Vector4(d.x, d.y, d.z, NEAR)


func _cpu(judge: RayJudge, d: Vector3) -> Array:
	var sp := main.space
	var W := WormholeSpace.combine(eye[2], d).normalized()
	var ray := sp.ray(eye[0], eye[1], W, FAR, false, 1e-5)
	var best := [INF, 0.0, ray[1].back() >= FAR - 1.0 and absf(sp.point_of(ray[0].back())[0]) < sp.L, 0]
	for b: Array in judge._bodies:
		var C: Vector4 = b[0]
		var reach: float = b[3] * (1.0 if b[2].is_empty() else 1.7320508)
		var next := 0
		while next < ray[0].size() - 1:
			var i := next
			var p: Vector4 = ray[0][i]
			# (and one that comes no nearer than the nearest so far says nothing new)
			next = U.piece_to(ray[1], i, p.distance_to(C) - reach - best[0])
			var way: Vector4 = ray[0][i + 1] - p
			var len2 := way.length_squared()
			var t := clampf((C - p).dot(way) / maxf(len2, 1e-12), 0.0, 1.0)
			var near := (p + t * way).distance_to(C)
			if near - reach > best[0]:
				continue
			var s: float = lerpf(ray[1][i], ray[1][i + 1], t)
			if b[2].is_empty():
				if near - b[3] < best[0]:
					best[0] = near - b[3]
					best[1] = s
					best[3] = judge._bodies.find(b)
				continue
			# along the piece the most of a cube's four is convex
			var half := 1.2 * reach / maxf(sqrt(len2), 1e-6)
			var lo := clampf(t - half, 0.0, 1.0)
			var hi := clampf(t + half, 0.0, 1.0)
			var out_of := func(u: float) -> float:
				var x: Vector4 = p + u * way - C
				var far := -INF
				for E: Vector4 in b[2]:
					far = maxf(far, absf(x.dot(E)) - b[3])
				return far
			for _j in 40:
				var u0 := lerpf(lo, hi, 1.0 / 3.0)
				var u1 := lerpf(lo, hi, 2.0 / 3.0)
				if out_of.call(u0) < out_of.call(u1):
					hi = u1
				else:
					lo = u0
			var least: float = out_of.call(0.5 * (lo + hi))
			if least < best[0]:
				best[0] = least
				best[1] = lerpf(ray[1][i], ray[1][i + 1], 0.5 * (lo + hi))
				best[3] = judge._bodies.find(b)
	return best
