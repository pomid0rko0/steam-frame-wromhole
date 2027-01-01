extends SceneTree
# not in the repository: pictures KS of BenchPixels' flight ("a:b:step" or "a,b,c"), SIZE px an eye; WAY 0/1; SAVE=dir: PNG of each
const U := preload("res://tests/util.gd")
var main: Main
var hmd
var scene: BenchPixels
var ks: Array = []
var frames := 0
var at := 0
var quiet := 0
var t0 := 0
var lowest := INF
var red := {}      # round -> [pictures tried, with the body, of them small, in the zone, gazed at]

class Driver extends Node:
	var each: Callable
	func _process(_delta: float) -> void:
		each.call()

func _initialize() -> void:
	var size := int(OS.get_environment("SIZE")) if OS.has_environment("SIZE") else 256
	for part in OS.get_environment("KS").split(","):
		var p := part.split(":")
		if p.size() == 1:
			ks.append(int(p[0]))
		else:
			ks.append_array(range(int(p[0]), int(p[1]), int(p[2])))
	ks.sort()
	# every PARTS-th of them, from PART: each machine has pictures of every round
	if OS.has_environment("PARTS"):
		ks = range(int(OS.get_environment("PART")), ks.size(), int(OS.get_environment("PARTS"))).map(func(i: int) -> int: return ks[i])
	# or one after another, the CHUNK-th of CHUNKS: with the changes of round between them as they were
	if OS.has_environment("CHUNKS"):
		var c := int(OS.get_environment("CHUNK"))
		var n := int(OS.get_environment("CHUNKS"))
		ks = ks.slice(ks.size() * c / n, ks.size() * (c + 1) / n)
	if OS.get_environment("ODD") == "1":        # the red body's only
		ks = ks.filter(func(k: int) -> bool: return k % 2 == 1 and fposmod(k / 72.0, 48.0) >= 40.0)
	if OS.get_environment("HMD") == "frame":        # the Steam Frame's own eyes (.wt/reports/340/one_eye_set.gd)
		hmd = U.headset(0, 0.0, Vector2i(size, size))
		var e: Array[Transform3D] = [Transform3D(Basis.IDENTITY, Vector3(-0.0318530425429344, 0, 0)), Transform3D(Basis.IDENTITY, Vector3(0.0318530425429344, 0, 0))]
		hmd.eyes = e
		var f: Array[Vector4] = []
		for q in [[0.695121824741364, -0.154245585203171, 0.690046846866608, -0.188840597867966], [0.695828199386597, 0.159238666296005, 0.69080251455307, -0.193178966641426]]:
			f.append(Vector4((q[1] - 1.0) / q[0], (q[1] + 1.0) / q[0], (q[3] - 1.0) / q[2], (q[3] + 1.0) / q[2]))
		hmd.frusta = f
	else:
		hmd = U.headset(1, -12.0, Vector2i(size, size))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)
	var d := Driver.new()
	d.each = _each
	main.add_child(d)

func _each() -> void:
	frames += 1
	if frames < 8:
		return
	if frames == 8:
		main.hold = true
		scene = BenchPixels.new()
		main.bench.pixels = scene
		scene.begin(main.bench)
		scene._begin(int(OS.get_environment("WAY")))
		scene._proof = BenchPixels.PROOF.size()
		main.set_lift(5.0)
		var was := scene.watch.report
		scene.watch.report = func(n: PackedInt32Array) -> void:
			if n[PixelWatch.ID] >= 0: print("DENSE rays ", n[PixelWatch.ID], " picked ", n[PixelWatch.PICKED], " followed ", n[PixelWatch.FOLLOWED])
			if n[PixelWatch.ID] >= 0 and n[PixelWatch.STRAY_L] + n[PixelWatch.STRAY_R] + n[PixelWatch.HOLE_L] + n[PixelWatch.HOLE_R] > 0:
				print("DENSE bad ", n[PixelWatch.ID], " ", scene._said(n), " ", scene._told(n, false), " | ", scene._told(n, true))
			was.call(n)
	scene.watch.step()
	if frames < 24:
		scene.watch.id = -1000
		pass
		return
	if t0 == 0: t0 = Time.get_ticks_msec()
	if at > 0 and OS.has_environment("SAVE") and quiet == 0:
		for e in 2:
			var img: Image = RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), e)
			img.convert(Image.FORMAT_RGB8)
			img.save_png("%s/%d_%s.png" % [OS.get_environment("SAVE"), ks[at - 1], "lr"[e]])
	if at < ks.size():
		# COSTS: each picture stands nine times running: three as it is, three with no watch, three with neither the watch nor the bodies
		var how: int = floori(at % 9 / 3.0) if OS.has_environment("COSTS") else 0
		print("DENSE pace ", ks[at], " ", Time.get_ticks_msec() - t0, " ", how)
		scene.watch.enabled = how == 0
		scene.show(ks[at])
		if how == 2:
			scene.bodies = {"balls": [], "cubes": []}
			scene._draw(scene.bodies)
		var hp: Array = main._head_pose
		lowest = minf(lowest, main.space.height(hp[0], hp[1]))
		if OS.has_environment("SAVE"):
			print("DENSE marks ", ks[at], " ", Array(scene.watch.marks), " red in zone ", scene._red_in_zone, " gaze ", scene._gaze, " red ", (scene.bodies.balls + scene.bodies.cubes).filter(func(b: Array) -> bool: return b[-1].y == 0.0 and b[-1].z == 0.0))
		if fposmod(ks[at] / 72.0, 48.0) >= 40.0 and ks[at] % 2 == 1:
			var r: Array = red.get_or_add(int(ks[at] / 72.0 / 48.0), [0, 0, 0, 0])
			var m := scene.watch.marks
			r[0] += 1
			r[1] += int(not m.is_empty())
			r[2] += int(not m.is_empty() and m[1] == PixelWatch.NO_MARK)
			r[3] += int(not m.is_empty() and scene._red_in_zone)
		scene._flight.drawn += 1
		at += 1
		return
	quiet += 1
	pass
	scene.watch.id = -1000
	if quiet > 60 or (scene._awaited.is_empty() or OS.has_environment("COSTS")) and quiet > 3:
		var f := scene._flight
		var all := func(r: Array) -> Array: return [0, 1].map(func(v: int) -> int: return r.reduce(func(n: int, x: Array) -> int: return n + x[v], 0))
		print("DENSE drawn %d, watched %d; black %d, undrawn %d; body %s, stray %s in %d, loose %s, far %s; inside %s, hole %s in %d; red %s unseen %s in %d; eyes %.4f; %.1f s; not judged %s" % [f.drawn, f.watched,
				f.black_px, f.undrawn_px, all.call(f.body), f.stray, f.stray_frames, f.loose, f.far, all.call(f.inside), f.hole, f.hole_frames, f.marks, f.unseen, f.unseen_frames, f.apart,
				(Time.get_ticks_msec() - t0) / 1000.0, scene._awaited.keys()])
		print("DENSE of ", ks.size(), " asked for, the last ", ks[-1])
		print("DENSE inside by round ", f.inside, " body ", f.body)
		print("DENSE red, by round [tried, with the body, small, in the zone]: ", red)
		scene.stop()
		U.finish(self, hmd)

# the GPU's ms between the stamps of the watch's passes and the game's, of the last frame that has them
func _stamps() -> void:
	var rd := RenderingServer.get_rendering_device()
	var line := []
	var was := 0
	for i in rd.get_captured_timestamps_count():
		var now := rd.get_captured_timestamp_gpu_time(i)
		if was > 0 and now - was > 5000000: line.append("%d ms to %s" % [(now - was) / 1000000, rd.get_captured_timestamp_name(i)])
		was = now
	print("DENSE stamps ", ", ".join(line))
