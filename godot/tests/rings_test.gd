extends SceneTree
## The bodies and the scene's objects past the throat, where their images are rings, are drawn by one ray for four texels (foveation.gdshaderinc: RINGS). Each of the four has to show
## what a ray of its own would: also where the throat's floor hides a part of them, which after a few turns round the throat is metres farther for one than for the next. There they would
## come and go, or lie over the floor. Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/rings_test.gd
## At the end of a throat 20 m long, its floor in the zone, as the headset had it (tests/curved_check.gd's RECORDED): with a tile's every texel by itself
## (Foveation.Shows.SINGLES) and as the app draws it.

const U := preload("res://tests/util.gd")
const Places := preload("res://tests/curved_check.gd")
const SETTLE := 4                          # frames from a change to its picture
const APART := 10                          # of 255: a texel that shows an object its own ray does not is so far off and more, by up to 22
const FEW := 10                            # pixels so far off, at most: right ones have none, and with one way out for all four the right eye has 124
const SEEN := 500                          # pixels the bodies and objects change at the least: there has to be something to be off

var main: Main
var hmd


func _initialize() -> void:
	var at: Dictionary = Places.RECORDED[0]
	hmd = U.headset(1, 0.0, Vector2i(800, 800))
	hmd.head = Transform3D(Basis((at.head[1] as Quaternion).normalized()), at.head[0])
	for v in 2:
		hmd.eyes[v] = hmd.head.affine_inverse() * Transform3D(Basis((at.eyes[v][1] as Quaternion).normalized()), at.eyes[v][0])
		hmd.frusta[v] = Places.FRUSTA[v]
	hmd.gaze = (at.gaze as Vector3).normalized()
	U.keep_throat(at.length, at.lift)
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	root.add_child(main)
	_run(at)


func _run(at: Dictionary) -> void:
	for i in 8:
		await process_frame
	main.menu.visible = false
	main.hold = true
	main.viewer.l = at.l
	main.viewer.n = (at.n as Vector3).normalized()
	main.viewer.frame = WormholeSpace.orthonormalize(at.axes)
	main.gaze_dir = hmd.gaze
	main.gaze_lost = -INF
	main.foveation.set_level(Menu.DEFAULT_FOVEATION)
	main.set_gravity_view(0)
	var sp := main.space
	var balls := PackedVector4Array()
	var looks := PackedVector4Array()
	for b: Array in Places.LINE_BALLS:
		var p: Vector3 = b[1]
		balls.append(sp.embed(b[0] * (p.length() - sp.Rout + sp.L), p.normalized()))
		looks.append(Vector4(Places.SHADE, 0.0, 0.0, b[2]))
	main.renderer.set_objects(balls, looks)
	var eyes := await _eyes()
	main.foveation.shows = Foveation.Shows.SINGLES
	var own := await _eyes()
	main.foveation.shows = Foveation.Shows.PICTURE
	main.renderer.set_objects(PackedVector4Array(), PackedVector4Array())
	main.renderer.show_scene(false)
	var bare := await _eyes()
	for i in 2:
		var who := "the left eye" if i == 0 else "the right eye"
		var seen := _off(eyes[i], bare[i])
		U.check("there are bodies and objects past the throat, " + who, seen > SEEN, "%d pixels" % seen)
		var off := _off(eyes[i], own[i])
		U.check("four texels of their rings by one ray are as each by its own, " + who, off <= FEW, "%d pixels off" % off)
	U.finish(self, hmd)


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
