extends SceneTree
# not in the repository: every stray pixel of picture K: what is there, and how far off the bodies its ray passes on the CPU (float64 geodesics)
const U := preload("res://tests/util.gd")
var main: Main
var hmd
var scene: BenchPixels
var frames := 0
var ks: Array = []
var at := -1
var said := false
class Driver extends Node:
	var each: Callable
	func _process(_delta: float) -> void:
		each.call()
func _initialize() -> void:
	var size := int(OS.get_environment("SIZE"))
	hmd = U.headset(1, -12.0, Vector2i(size, size)) if OS.get_environment("HMD") == "canted" else U.headset(0, 0.0, Vector2i(size, size))
	if OS.get_environment("HMD") != "canted":
		var e: Array[Transform3D] = [Transform3D(Basis.IDENTITY, Vector3(-0.0318530425429344, 0, 0)), Transform3D(Basis.IDENTITY, Vector3(0.0318530425429344, 0, 0))]
		hmd.eyes = e
		var f: Array[Vector4] = []
		for q in [[0.695121824741364, -0.154245585203171, 0.690046846866608, -0.188840597867966], [0.695828199386597, 0.159238666296005, 0.69080251455307, -0.193178966641426]]:
			f.append(Vector4((q[1] - 1.0) / q[0], (q[1] + 1.0) / q[0], (q[3] - 1.0) / q[2], (q[3] + 1.0) / q[2]))
		hmd.frusta = f
	for p in OS.get_environment("KS").split(","):
		ks.append(p.split(":"))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)
	var d := Driver.new()
	d.each = _each
	main.add_child(d)
func _each() -> void:
	frames += 1
	if frames == 8:
		main.hold = true
		scene = BenchPixels.new()
		main.bench.pixels = scene
		scene.begin(main.bench)
		scene._begin(0)
		scene._proof = BenchPixels.PROOF.size()
	if frames < 24:
		if scene: scene.watch.step()
		return
	scene.watch.step()
	if (frames - 24) % 4 == 3:
		_tell()
	if (frames - 24) % 4 == 0:
		at += 1
		if at == ks.size():
			scene.stop()
			U.finish(self, hmd)
			return
	if at < ks.size():
		scene.show(int(ks[at][0]))
# least distance of the ray to each body, m, and how far along
func _ray(v: int, px: Vector2) -> Array:
	var sp := main.space
	var xr := XRServer.primary_interface
	var head := main.camera.transform
	var hp: Array = main._head_pose
	var view := xr.get_transform_for_view(v, Transform3D.IDENTITY)
	var off := view.origin - head.origin
	var T := WormholeSpace.combine(hp[2], off)
	var eye := sp.geodesic(hp[0], hp[1], T.normalized(), T.length(), hp[2])
	var wide := main.renderer.frustum(v)
	var s := Vector2(main.xr_view.size)
	var to := Vector3(lerpf(wide.x, wide.y, px.x / s.x), lerpf(wide.w, wide.z, px.y / s.y), -1.0).normalized()
	var W := WormholeSpace.combine(eye[2], view.basis * to).normalized()
	var told := RenderingServer.get_rendering_device().buffer_get_data(scene.judge.truth, 0, 16 * 16).to_vector4_array()
	var clip := 2.0 * px / s - Vector2.ONE
	var c := clip.x * told[8 + 3 * v] + clip.y * told[9 + 3 * v] + told[10 + 3 * v]
	var dd := Vector3(c.x, c.y, c.z).normalized()
	var W2 := (dd.x * told[2 + 3 * v] + dd.y * told[3 + 3 * v] + dd.z * told[4 + 3 * v]).normalized()
	if (W2 - W).length() > 1e-4 and not said:
		said = true
		print("  the eye here ", eye[0], eye[1], " told ", told[v], "; the ray here ", W, " told ", W2, " to ", to, " ", dd, " basis ", view.basis, " head ", head.basis)
	W = W2
	eye = [told[v].x, Vector3(told[v].y, told[v].z, told[v].w), []]
	print("  RAY px %s eye l %.6f off w %.9f radial %.9f" % [px, told[v].x, W2.x, Vector3(W2.y, W2.z, W2.w).dot(Vector3(told[v].y, told[v].z, told[v].w))])
	var ray := sp.ray(eye[0], eye[1], W, 1500.0, false, 1e-6)
	var out := []
	for b: Array in scene.judge._bodies:
		var best := [INF, 0.0, INF]
		for i in ray[0].size() - 1:
			var p: Vector4 = ray[0][i]
			var way: Vector4 = ray[0][i + 1] - p
			var C: Vector4 = b[0]
			var t := clampf((C - p).dot(way) / maxf(way.length_squared(), 1e-12), 0.0, 1.0)
			var along: float = lerpf(ray[1][i], ray[1][i + 1], t)
			if ((p + t * way).distance_to(C) - 1.8 * b[3]) / along > best[0]: continue
			var half: float = 1.9 * b[3] / maxf(way.length(), 1e-6)
			var lo := clampf(t - half, 0.0, 1.0)
			var hi := clampf(t + half, 0.0, 1.0)
			var dist := func(u: float) -> float:
				var x: Vector4 = p + u * way - C
				if b[2].is_empty():
					return x.length() - b[3]
				return b[2].map(func(E: Vector4) -> float: return absf(x.dot(E)) - b[3]).max()
			# (convex along a straight piece)
			for _j in 60:
				var u0 := lerpf(lo, hi, 1.0 / 3.0)
				var u1 := lerpf(lo, hi, 2.0 / 3.0)
				if dist.call(u0) < dist.call(u1): hi = u1
				else: lo = u0
			var d: float = dist.call(0.5 * (lo + hi))
			var far := lerpf(ray[1][i], ray[1][i + 1], 0.5 * (lo + hi))
			if d / far < best[0]:
				best = [d / far, far, d]
		out.append(best)
	return out
func _tell() -> void:
	var v := int(ks[at][1])
	var img: Image = RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), v)
	img.convert(Image.FORMAT_RGB8)
	var p := Vector2i(int(ks[at][2]), int(ks[at][3]))
	print("CASE ", ks[at], " fovea ", main.foveation.fovea.slice(4 * v, 4 * v + 4), " bodies ", scene.judge._bodies.map(func(b: Array) -> String: return "%s l%.2f s%.2f" % ["ball" if b[2].is_empty() else "cube", b[1], b[3]]))
	print("  colours ", range(-2, 3).map(func(j: int) -> Array: return range(-2, 3).map(func(i: int) -> String:
			var c := img.get_pixelv((p + Vector2i(i, j)).clamp(Vector2i.ZERO, img.get_size() - Vector2i.ONE))
			return "%d %d %d" % [c.r8, c.g8, c.b8])))
	var all := {}
	for d: Vector2 in [Vector2.ZERO, Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		all[d] = _ray(v, Vector2(p) + Vector2(0.5, 0.5) + d)
	var line := []
	for i in all[Vector2.ZERO].size():
		var here: Array = all[Vector2.ZERO][i]
		var most := 0.0
		for d: Vector2 in all:
			most = maxf(most, absf(all[d][i][2] - here[2]))
		line.append([here[2] / maxf(most, 1e-9), "body %d: %.1f px off (%.6f m, %.1f m on, %.6f m a pixel)" % [i, here[2] / maxf(most, 1e-9), here[2], here[1], most]])
	line.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	print("  CPU ", line.slice(0, 4).map(func(x: Array) -> String: return x[1]))
	var crop := img.get_region(Rect2i(p - Vector2i(60, 60), Vector2i(121, 121)).intersection(Rect2i(Vector2i.ZERO, img.get_size())))
	crop.resize(crop.get_width() * 4, crop.get_height() * 4, Image.INTERPOLATE_NEAREST)
	crop.save_png("%s/case_%s.png" % [OS.get_environment("SAVE"), "_".join(ks[at])])
