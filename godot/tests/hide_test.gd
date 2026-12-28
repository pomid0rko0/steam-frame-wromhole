extends SceneTree
## What a body right before the eyes hides is not worked out behind it (Renderer.hiders, foveation.gdshaderinc's fov_hidden),
## and none of that shows. Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/hide_test.gd [-- seed [cases [only]]]
## Balls and cubes near the head, at random places, turned at random, in random throats at random heights, some through the
## floor: both eyes' pictures are those with Foveation.hiding off.

const U := preload("res://tests/util.gd")
const CASES := 80
const SIZE := 480                          # an eye's pixels across
const WAIT := 4                            # frames until a picture shows what was set
const SPECK := 0.02                        # a pixel this far off shows something else

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var case := -1
var cases := CASES
var only := -1                             # this case alone
var frames := 0
var shown: Array[Image] = []
var name := ""
var hidden := 0.0                          # of a case's texels
var hiding := 0                            # cases with some
var most := 0.0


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


func _any() -> Vector3:
	return Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()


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
	main.foveation.set_level(rng.randi_range(1, 5))
	var l := 0.0
	var n := Vector3.ZERO
	for attempt in 1000:
		l = rng.randf_range(-1.0, 1.0)
		l = signf(l) * (absf(l) * (sp.L + 2.0) if rng.randf() < 0.5 else minf(absf(l) * 3.0, sp.L))
		n = _any()
		if sp.height(l, n) > 0.1:
			break
	var a := WormholeSpace._normal_to(n)
	var b := n.cross(a)
	var f := []
	for k in 3:
		var u := _any()
		f.append(Vector4(u.x, 0, 0, 0) + Vector4(0, a.x, a.y, a.z) * u.y + Vector4(0, b.x, b.y, b.z) * u.z)
	main.viewer.fly_at(l, n, WormholeSpace.orthonormalize(f), main.camera.transform.origin.y)
	main._face_head()
	var hp := main.viewer.head(main.camera.transform.origin.y)
	# one or two before the eyes, and one farther off
	var balls := [PackedVector4Array(), PackedVector4Array()]
	var cubes := [PackedVector4Array(), PackedVector4Array(), PackedVector4Array()]
	var near := []
	for k in rng.randi_range(2, 3):
		var size := rng.randf_range(0.04, 0.25)
		var way := size * exp(rng.randf_range(log(1.1), log(8.0))) if k > 0 else rng.randf_range(1.0, 5.0)
		var v := main.camera.transform.basis * (Vector3(0.0, 0.0, -1.0) + 0.6 * rng.randf() * _any()).normalized()
		var g := sp.geodesic(hp[0], hp[1], WormholeSpace.combine(hp[2], v), way, hp[2])
		var C := sp.embed(g[0], g[1])
		var turn := Basis(Quaternion(_any(), rng.randf_range(0.0, PI)))
		var col := Vector4(rng.randf(), rng.randf(), rng.randf(), size)
		var ball := rng.randf() < 0.4
		near.append("%s %.2f at %.2f" % ["ball" if ball else "cube", size, way])
		if ball:
			balls[0].append(C)
			balls[1].append(col)
			continue
		cubes[0].append(C)
		for j in 2:
			cubes[1].append(sp.embed_vector(g[0], g[1], WormholeSpace.combine(g[2], turn[j])).normalized())
		cubes[2].append(col)
	main.renderer.set_objects(balls[0], balls[1], cubes[0], cubes[1], cubes[2])
	name = "case %d: throat %s, lift %.3f, the head at l %.3f, foveation %d, %s" % [case, [sp.rho0, 2.0 * sp.Lc, sp.fillet], sp.lift, l,
			main.foveation.level, ", ".join(near)]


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


## The share of the texels left out: black, and the way there the sky's.
func _left_out() -> float:
	var n := 0
	var all := 0
	for i in 2:
		var t := RenderingServer.texture_2d_layer_get(main.foveation.fov_tex.get_rid(), i).get_data().to_int32_array()
		for k in range(0, t.size(), 2):
			n += int(t[k] == 0 and (t[k + 1] & 0xffff) == 0 and (t[k + 1] >> 16) > 0x7be0)
		all += t.size() / 2
	return float(n) / all


func _process(_delta: float) -> bool:
	frames += 1
	if case < 0:
		if frames > 6:
			main.foveation.readable = true
			main.foveation._n = Vector2i.ZERO      # its texture made anew
			_next()
		return false
	if frames < WAIT:
		return false
	frames = 0
	if main.foveation.hiding:
		shown = _eyes()
		hidden = _left_out()
		main.foveation.hiding = false
		return false
	var whole := _eyes()
	hidden -= _left_out()
	main.foveation.hiding = true
	hiding += int(hidden > 0.02)
	most = maxf(most, hidden)
	for i in 2:
		var m := whole[i].compute_image_metrics(shown[i], false)
		if m.max > SPECK * 255.0:
			var out := OS.get_environment("OUT")
			if out != "":
				U.save(shown[i], "%s/hide_%d_%d.png" % [out, case, i])
				U.save(whole[i], "%s/hide_%d_%d_whole.png" % [out, case, i])
			U.check("%s, eye %d" % [name, i], false, "%.0f of 255 off at most, rms %.2f" % [m.max, m.root_mean_squared])
	if only >= 0 or OS.get_environment("OUT") != "":
		print("%s: %.1f %% of the texels left out" % [name, 100.0 * hidden])
	_next()
	if case < cases:
		return false
	U.check("the pictures are those with all worked out", U.fails == 0, "%d cases" % cases)
	U.check("the bodies before the eyes hide texels", only >= 0 or hiding > cases / 4 and most > 0.3,
			"in %d cases of %d, up to %.0f %%" % [hiding, cases, 100.0 * most])
	U.finish(self, hmd)
	return true
