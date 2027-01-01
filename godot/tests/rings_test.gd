extends SceneTree
## The bodies and the scene's objects past the throat, where their images are rings, are drawn by one ray for four texels (foveation.gdshaderinc: RINGS). Each of the four has to show
## what a ray of its own would: also where the throat's floor hides a part of them, which after a few turns round the throat is metres farther for one than for the next. There they would
## come and go, or lie over the floor. Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/rings_test.gd
## At each of AT: with a tile's every texel by itself (Foveation.Shows.SINGLES) and as the app draws it.

const U := preload("res://tests/util.gd")
const Places := preload("res://tests/curved_check.gd")
# the eyes' frusta as the headset gives them (the tangents: left, right, bottom, top)
const FRUSTA := [Vector4(-1.660493970, 1.216699600, -1.722840428, 1.175513506), Vector4(-1.208288670, 1.665984035, -1.727236032, 1.167947412)]
const UPRIGHT := Quaternion(0.0, 0.0, 0.0, 1.0)
# curved_check.gd's RECORDED and the same of two more, with the bodies there. Balls [side, chart position, radius], and the eyes that see them
static var AT: Array[Dictionary] = [
		# at the end of a throat 20 m long, its floor in the zone, as the headset had it: the floor hides them, for rays that go in towards the throat's middle
		(Places.RECORDED[0] as Dictionary).merged({"what": "the floor of a long throat", "frusta": Places.FRUSTA, "balls": Places.LINE_BALLS, "scene": true, "eyes_that_see": [0, 1], "level": 5}),
		# in a throat 38 m long, by its wall: the same for rays that go outward
		{"what": "the floor behind, in a longer one", "frusta": FRUSTA, "scene": true, "eyes_that_see": [0, 1], "level": 1,
			"length": 38.4451254, "lift": 1.7939186, "l": 7.3127027, "n": Vector3(-0.6717601, 0.7318378, -0.1146819),
			"axes": [Vector4(-0.7357826, 0.1907912, 0.2678963, 0.5919919), Vector4(-0.5535501, 0.2252429, 0.0817656, -0.7975979), Vector4(0.3901365, 0.6794136, 0.6212564, -0.0152076)],
			"head": [Vector3(0.0, 1.6, 0.0), UPRIGHT], "eyes": [[Vector3(-0.032, 1.6, 0.0), UPRIGHT], [Vector3(0.032, 1.6, 0.0), UPRIGHT]],
			"gaze": Vector3(0.1788785, 0.0212058, -0.9836426),
			"balls": [[1.0, Vector3(-2.7836034, -3.468711, -1.2503772), 0.148], [-1.0, Vector3(-3.3164005, 3.2023318, -1.3985093), 0.213], [1.0, Vector3(2.6910007, 5.226542, -0.885913), 0.338],
				[-1.0, Vector3(0.8612633, -6.180074, -0.5885411), 0.159], [1.0, Vector3(4.9595118, 2.7389777, 0.1159641), 0.285]]},
		# on the fillet at the end of an 8 m one: a ray that goes outward past the throat turns the other way than one that goes in
		# (without the scene's objects: of those the right eye has 101 pixels off there, most by rays that go in through the throat, and main had 732. That is another fault, issue #427)
		{"what": "past the throat from its end", "frusta": FRUSTA, "scene": false, "eyes_that_see": [1], "level": 5,
			"length": 8.0, "lift": 5.0, "l": 5.179287065, "n": Vector3(0.919037461, 0.012176404, -0.393982112),
			"axes": [Vector4(-0.364988744, -0.168773398, -0.814160109, -0.418858141), Vector4(-0.768559873, 0.252161741, -0.010181352, 0.587900102), Vector4(-0.525451243, -0.251595259, 0.580423534, -0.568954706)],
			"head": [Vector3(0.0, 1.6, 0.0), UPRIGHT], "eyes": [[Vector3(-0.031853043, 1.6, 0.0), UPRIGHT], [Vector3(0.031853043, 1.6, 0.0), UPRIGHT]],
			"gaze": Vector3(0.0, 0.0, -1.0), "balls": [[1.0, Vector3(-3.858176, -3.749152, 0.146522), 0.2]]}]
const SETTLE := 4                          # frames from a change to its picture
const APART := 10                          # of 255: a texel that shows an object its own ray does not is so far off and more, by up to 22
const FEW := 5                             # pixels so far off, at most: right ones have up to 2, and wrong ones 11, if only the rays that go outward are
const SEEN := 500                          # pixels the bodies and objects change at the least: there has to be something to be off

var main: Main
var hmd


func _initialize() -> void:
	hmd = U.headset(1, 0.0, Vector2i(800, 800))
	U.keep_throat(AT[0].length, AT[0].lift)
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	root.add_child(main)
	_run()


func _run() -> void:
	for i in 8:
		await process_frame
	main.menu.visible = false
	main.hold = true
	main.gaze_lost = -INF
	main.set_gravity_view(0)
	for at in AT:
		await _place(at)
	U.finish(self, hmd)


func _place(at: Dictionary) -> void:
	hmd.head = Transform3D(Basis((at.head[1] as Quaternion).normalized()), at.head[0])
	for v in 2:
		hmd.eyes[v] = hmd.head.affine_inverse() * Transform3D(Basis((at.eyes[v][1] as Quaternion).normalized()), at.eyes[v][0])
		hmd.frusta[v] = at.frusta[v]
	hmd.gaze = (at.gaze as Vector3).normalized()
	main.set_length(at.length)
	main.set_lift(at.lift)
	await process_frame
	main.viewer.l = at.l
	main.viewer.n = (at.n as Vector3).normalized()
	main.viewer.frame = WormholeSpace.orthonormalize(at.axes)
	main.gaze_dir = hmd.gaze
	main.foveation.set_level(at.level)
	var sp := main.space
	var balls := PackedVector4Array()
	var looks := PackedVector4Array()
	for b: Array in at.balls:
		var p: Vector3 = b[1]
		balls.append(sp.embed(b[0] * (p.length() - sp.Rout + sp.L), p.normalized()))
		looks.append(Vector4(Places.SHADE, 0.0, 0.0, b[2]))
	main.renderer.set_objects(balls, looks)
	main.renderer.show_scene(at.scene)
	var eyes := await _eyes()
	main.foveation.shows = Foveation.Shows.SINGLES
	var own := await _eyes()
	main.foveation.shows = Foveation.Shows.PICTURE
	main.renderer.set_objects(PackedVector4Array(), PackedVector4Array())
	main.renderer.show_scene(false)
	var bare := await _eyes()
	for i: int in at.eyes_that_see:
		var who := "%s: %%s, the %s eye" % [at.what, "left" if i == 0 else "right"]
		var seen := _off(eyes[i], bare[i])
		U.check(who % "there are bodies and objects past the throat", seen > SEEN, "%d pixels" % seen)
		var off := _off(eyes[i], own[i])
		U.check(who % "four texels of their rings by one ray are as each by its own", off <= FEW, "%d pixels off" % off)


func _eyes() -> Array[PackedByteArray]:
	for i in SETTLE:
		await process_frame
	var out: Array[PackedByteArray] = []
	for i in 2:
		var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), i)
		img.convert(Image.FORMAT_RGB8)
		out.append(img.get_data())
	return out


func _off(a: PackedByteArray, b: PackedByteArray) -> int:
	var n := 0
	for k in range(0, a.size(), 3):
		n += int(maxi(absi(a[k] - b[k]), maxi(absi(a[k + 1] - b[k + 1]), absi(a[k + 2] - b[k + 2]))) > APART)
	return n
