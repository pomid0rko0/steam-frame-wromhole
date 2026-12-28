extends SceneTree
## What the tiles of 8 x 8 texels save of the floor's search in the curved zone changes nothing in the picture
## (foveation.gdshaderinc: ZONE_FLOOR leaves out the rays clear of the floor, FLOOR_PROBE takes a whole tile from its first
## rays). Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/floor_tiles_test.gd [-- seed [cases [only]]]
## Random shapes of the throat, heights of its centre, places in and round the curved zone and ways to look, by their
## seed. Both eyes' pictures are the ones Foveation.alone draws, where every texel's ray looks for the floor itself.

const U := preload("res://tests/util.gd")
const CASES := 60
const SIZE := 480                          # an eye's pixels across
const WAIT := 4                            # frames until a picture shows what was set
const SPECK := 0.1                         # a pixel this far off shows something else
const SPECKS := 3e-4                       # of a picture's pixels so, at most: a tile's 64

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var case := -1
var cases := CASES
var only := -1                             # this case alone
var frames := 0
var shown: Array[Image] = []
var name := ""
var worst := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	rng.seed = int(args[0]) if not args.is_empty() else 1
	if args.size() > 1:
		cases = int(args[1])
	if args.size() > 2:
		only = int(args[2])
	hmd = U.headset(0, 0.0, Vector2i(SIZE, SIZE))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	root.add_child(main)


func _unit4(n: Vector3) -> Vector4:
	var a := WormholeSpace._normal_to(n)
	var b := n.cross(a)
	var u := Vector3(rng.randfn(), rng.randfn(), rng.randfn())
	return Vector4(u.x, 0, 0, 0) + Vector4(0, a.x, a.y, a.z) * u.y + Vector4(0, b.x, b.y, b.z) * u.z


func _arrange() -> void:
	var sp := main.space
	# half of them the app's own throat, at any length the menu gives
	var radius := Main.THROAT_RADIUS
	var fillet := Main.FILLET
	if rng.randf() < 0.5:
		radius = exp(rng.randf_range(log(0.5), log(8.0)))
		fillet = exp(rng.randf_range(log(0.2), log(8.0)))
	var length := exp(rng.randf_range(log(0.5), log(WormholeSpace.LENGTH_MAX))) if rng.randf() < 0.8 else 0.0
	sp.set_profile(radius, 0.5 * length + fillet, fillet)
	sp.lift = rng.randf_range(-1.0, 1.0) * sp.Rout
	main.renderer.upload_space()
	main.menu.visible = false
	main.hold = true
	main.set_gravity_view(rng.randi_range(0, 1))
	main.foveation.set_level(1 if rng.randf() < 0.3 else 5)
	var l := 0.0
	var n := Vector3.ZERO
	for attempt in 1000:
		l = rng.randf_range(-1.0, 1.0)
		l = signf(l) * (absf(l) * (sp.L + 2.0) if rng.randf() < 0.5 else minf(absf(l) * 3.0, sp.L))
		n = Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		if sp.height(l, n) > 0.1:
			break
	var f := WormholeSpace.orthonormalize([_unit4(n), _unit4(n), _unit4(n)])
	main.viewer.fly_at(l, n, f, main.camera.transform.origin.y)
	main._face_head()
	name = "case %d: throat %s, lift %.3f, the head at l %.3f, foveation %d" % [case, [sp.rho0, 2.0 * sp.Lc, sp.fillet], sp.lift, l,
			main.foveation.level]


func _next() -> void:
	frames = 0
	case += 1
	while case < cases:
		_arrange()
		if only < 0 or case == only:
			return
		case += 1


func _eyes() -> Array[Image]:
	var out: Array[Image] = []
	for i in 2:
		var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), i)
		img.convert(Image.FORMAT_RGB8)
		out.append(img)
	return out


func _process(_delta: float) -> bool:
	frames += 1
	if case < 0:
		if frames > 6:
			_next()
		return false
	if frames < WAIT:
		return false
	frames = 0
	if not main.foveation.alone:
		shown = _eyes()
		main.foveation.alone = true
		return false
	var whole := _eyes()
	main.foveation.alone = false
	for i in 2:
		var m := whole[i].compute_image_metrics(shown[i], false)
		var specks := 0
		if m.max > SPECK * 255.0:
			var a := whole[i].get_data()
			var b := shown[i].get_data()
			for k in range(0, a.size(), 3):
				specks += int(maxi(absi(a[k] - b[k]), maxi(absi(a[k + 1] - b[k + 1]), absi(a[k + 2] - b[k + 2]))) > SPECK * 255.0)
		if specks > SPECKS * SIZE * SIZE:
			var out := OS.get_environment("OUT")
			if out != "":
				U.save(shown[i], "%s/floor_tiles_%d_%d.png" % [out, case, i])
				U.save(whole[i], "%s/floor_tiles_%d_%d_alone.png" % [out, case, i])
			U.check("%s, eye %d" % [name, i], false, "%d pixels show something else, rms %.2f of 255" % [specks, m.root_mean_squared])
		worst = maxi(worst, specks)
	_next()
	if case < cases:
		return false
	U.check("the pictures are those of a ray a texel", true, "%d cases, at most %d pixels off" % [cases, worst])
	U.finish(self, hmd)
	return true
