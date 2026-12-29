extends SceneTree
## What is worked out for many rays at once changes nothing in the picture: the floor of a tile from its first rays
## (foveation.gdshaderinc: ZONE_FLOOR, FLOOR_PROBE), which bodies a tile's rays may meet and their ways there
## (zone_passes.gdshaderinc: ZONE_ANGLES, ZONE_TILES, ZONE_NEAR). Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/tiles_test.gd [-- seed [cases [only]]]
## Random shapes of the throat from a centimetre to a hundred metres, places in and round the curved zone, ways to look and
## bodies there, from ones as wide as the throat to ones a few pixels across, by their seed. Both eyes' pictures are
## the ones Foveation.alone draws, where every texel has its own ray to every body and to the floor.
## Last the largest picture there is (Menu's 150 % of the headset's), full of bodies: its tiles are 40 times those above, and every
## third pixel each way has the same ray as a pixel of one three times smaller, which has to show the same.

const U := preload("res://tests/util.gd")
const CASES := 200
const SIZE := 480                          # an eye's pixels across
const WAIT := 4                            # frames until a picture shows what was set
const SPECK := 0.1                         # a pixel this far off shows something else
const FLOOR := 69                          # of a picture's pixels so where no body is in the zone, at most: a tile's 64
# With bodies there so many of a picture's pixels may, and so great a share of those at its outlines: these are looked for to ZONE_SEEN
# (zone_body.gdshaderinc), a two hundredth of this picture's pixel either way, on ways worked out as nearly again, and
# where texels are coarse the first rays of a tile may miss one just inside it: by a texel or two, of up to 120 pixels.
const SPECKS := [70, 250]
const OUTLINES := [0.02, 0.04]
# And a body's surface is found to 0.01 mm (its ZONE_TOL), both ways alike: a share of a pixel for one right before the eyes
const TOLERANCE := 2.0 * 1e-5
const PIXEL := 2.0 / SIZE                  # rad, in the middle of the picture
const LARGE := 3240
const LARGE_TILES := 1 << 17               # of them looked at by rays of their own, at least: from there on their rays' places took more than 20 bits
const LARGE_SPECKS := 10                   # squares of 2 x 2 of the smaller picture's pixels that show something else, at most: a tile is 2.7 across, and an outline off by a hair one

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var case := -1
var cases := CASES
var only := -1                             # this case alone
var frames := 0
var shown: Array[Image] = []
var name := ""
var worst := [0, 0]                        # pixels that show something else, of a picture without foveation and with it
var closest := INF                         # m from the eyes to the nearest body
var worst_floor := 0                       # and of one with no body in the zone
var drawn := 0                             # cases with a body on some pixel
var small: Array[Image] = []               # the last check's smaller picture
var tiles := 0                             # and the larger one's tiles with rays of their own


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


func _size() -> float:
	return exp(rng.randf_range(log(0.01), log(100.0))) if rng.randf() < 0.5 else exp(rng.randf_range(log(0.2), log(5.0)))


func _unit4(l: float, n: Vector3) -> Vector4:
	var a := WormholeSpace._normal_to(n)
	var b := n.cross(a)
	var u := Vector3(rng.randfn(), rng.randfn(), rng.randfn())
	return Vector4(u.x, 0, 0, 0) + Vector4(0, a.x, a.y, a.z) * u.y + Vector4(0, b.x, b.y, b.z) * u.z


## A place: l from the cylinder's middle to the zone's edge and a little past it.
func _place() -> Array:
	var sp := main.space
	var l := rng.randf_range(-1.0, 1.0)
	l = signf(l) * (absf(l) * (sp.L + 0.5) if rng.randf() < 0.5 else minf(absf(l) * 3.0, sp.L))
	return [l, Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()]


func _arrange() -> void:
	var sp := main.space
	# a third of them the app's own throat, at any length
	var own := rng.randf() < 0.33
	var radius := Main.THROAT_RADIUS if own else _size()
	var length := _size() if rng.randf() < 0.8 else 0.0
	var fillet := Main.FILLET if own else _size()
	sp.set_profile(radius, 0.5 * length + fillet, fillet)
	sp.lift = rng.randf_range(-3.0, 4.0) if rng.randf() < 0.5 else rng.randf_range(-1.0, 1.0) * sp.Rout
	main.renderer.upload_space()
	main.menu.visible = false
	main.hold = true
	main.foveation.outlines = false        # both by the texel: the outlines by the pixel are zone_test's
	main.set_gravity_view(rng.randi_range(0, 1))
	main.foveation.set_level([0, 1, 5, 5, 5][rng.randi_range(0, 4)])
	var at := _place()
	var f := WormholeSpace.orthonormalize([_unit4(at[0], at[1]), _unit4(at[0], at[1]), _unit4(at[0], at[1])])
	main.viewer.fly_at(at[0], at[1], f, main.camera.transform.origin.y)
	main._face_head()
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	var cpos := PackedVector4Array()
	var axes := PackedVector4Array()
	var ccol := PackedVector4Array()
	for i in rng.randi_range(1, 6) if rng.randf() < 0.75 else 0:
		# half of them near the eyes, along some way from there
		var p := _place()
		if i % 2 == 0:
			var g: Array = sp.geodesic(at[0], at[1], _unit4(at[0], at[1]).normalized(), rng.randf_range(0.1, 3.0), [])
			p = [g[0], g[1]]
		var size := exp(rng.randf_range(log(0.01), log(0.6)))
		var c := Vector4(rng.randf(), rng.randf(), rng.randf(), size)
		if rng.randf() < 0.5:
			pos.append(sp.embed(p[0], p[1]))
			col.append(c)
			continue
		var e1 := sp.embed_vector(p[0], p[1], _unit4(p[0], p[1])).normalized()
		var e2 := sp.embed_vector(p[0], p[1], _unit4(p[0], p[1]))
		cpos.append(sp.embed(p[0], p[1]))
		axes.append_array([e1, (e2 - e2.dot(e1) * e1).normalized()])
		ccol.append(c)
	main.renderer.set_objects(pos, col, cpos, axes, ccol)
	closest = INF
	var head := sp.embed(at[0], at[1])
	for i in pos.size():
		closest = minf(closest, absf((pos[i] - head).length() - col[i].w))
	for i in cpos.size():
		closest = minf(closest, maxf((cpos[i] - head).length() - sqrt(3.0) * ccol[i].w, 0.05))
	closest = maxf(closest, 0.05)
	name = "case %d: throat %s, lift %.3f, the head at l %.3f, bodies in the zone %s, foveation %d" % [case, [sp.rho0, 2.0 * sp.Lc, sp.fillet], sp.lift, at[0],
			main.renderer.zone_count, main.foveation.level]
	drawn += int(main.renderer.zone_count != Vector2i.ZERO)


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


## How many pixels of a picture show something else than the next one across or down.
func _outlines(img: Image) -> int:
	var a := img.get_data()
	var n := 0
	for y in SIZE - 1:
		for x in SIZE - 1:
			var k := 3 * (y * SIZE + x)
			var d := 0
			for to: int in [k + 3, k + 3 * SIZE]:
				d = maxi(d, maxi(absi(a[k] - a[to]), maxi(absi(a[k + 1] - a[to + 1]), absi(a[k + 2] - a[to + 2]))))
			n += int(d > SPECK * 255.0)
	return n


## The app's throat from its middle, and bodies of all colours close round the head.
func _surround() -> void:
	var sp := main.space
	sp.set_profile(Main.THROAT_RADIUS, 0.5 * Main.LENGTH + Main.FILLET, Main.FILLET)
	sp.lift = 1000.0                       # the floor's lines, thinner than a pixel, are drawn as wide as one
	main.renderer.upload_space()
	main.set_gravity_view(0)
	main.foveation.set_level(0)
	var n := Vector3(0.6, 0.0, -0.8)
	var f := WormholeSpace.orthonormalize([Vector4(0, 0, 1, 0), Vector4(0, 0.8, 0, 0.6), Vector4(1, 0, 0, 0)])
	main.viewer.fly_at(0.0, n, f, main.camera.transform.origin.y)
	main._face_head()
	var hp := main.viewer.head(main.camera.transform.origin.y)
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	for i in Renderer.BODY_SLOTS - 6:
		var a := i * PI * (3.0 - sqrt(5.0))
		var out := 0.75 * sqrt((i + 0.5) / (Renderer.BODY_SLOTS - 6))
		var to: Vector4 = out * cos(a) * hp[2][0] + out * sin(a) * hp[2][1] - sqrt(1.0 - out * out) * hp[2][2]
		var g: Array = sp.geodesic(hp[0], hp[1], to, 0.9, [])
		pos.append(sp.embed(g[0], g[1]))
		col.append(Vector4(i % 2, i / 2 % 2, i / 4 % 2, 0.3))
	main.renderer.set_objects(pos, col, PackedVector4Array(), PackedVector4Array(), PackedVector4Array())


func _count_tiles() -> void:
	tiles = RenderingServer.get_rendering_device().buffer_get_data(main.foveation._tiles, Foveation.ZONE_AXES, Foveation.ZONE_HEADS).to_int32_array()[11]


func _large() -> bool:
	if frames == 1:
		_surround()
		hmd.size = Vector2i.ONE * LARGE / 3 if small.is_empty() else Vector2i.ONE * LARGE
		main.foveation.resize()
	if frames < WAIT:
		return false
	frames = 0
	if small.is_empty():
		small = _eyes()
		return false
	RenderingServer.call_on_render_thread(_count_tiles)
	RenderingServer.force_sync()
	var eyes := _eyes()
	U.check("the largest picture has so many tiles with bodies", tiles > LARGE_TILES and eyes[0].get_width() == LARGE, "%d of a picture %d across" % [tiles, eyes[0].get_width()])
	for i in 2:
		eyes[i].resize(LARGE / 3, LARGE / 3, Image.INTERPOLATE_NEAREST)
		var a := eyes[i].get_data()
		var b := small[i].get_data()
		var off := {}
		for k in range(0, a.size(), 3):
			if maxi(absi(a[k] - b[k]), maxi(absi(a[k + 1] - b[k + 1]), absi(a[k + 2] - b[k + 2]))) > SPECK * 255.0:
				off[k / 3] = true
		var row := eyes[i].get_width()
		var squares := off.keys().filter(func(k: int) -> bool: return off.has(k + 1) and off.has(k + row) and off.has(k + row + 1)).size()
		if OS.get_environment("OUT") != "":
			U.save(eyes[i], "%s/tiles_large_%d.png" % [OS.get_environment("OUT"), i])
			U.save(small[i], "%s/tiles_large_%d_small.png" % [OS.get_environment("OUT"), i])
		U.check("and shows the same as a smaller one, eye %d" % i, squares <= LARGE_SPECKS, "%d pixels something else, %d of them by four" % [off.size(), squares])
	U.finish(self, hmd)
	return true


func _process(_delta: float) -> bool:
	frames += 1
	if case >= cases:
		return _large()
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
		var coarse := int(main.foveation.level > 0)
		var empty := main.renderer.zone_count == Vector2i.ZERO
		if specks > FLOOR and (empty or specks > SPECKS[coarse] and specks > (OUTLINES[coarse] + TOLERANCE / (closest * PIXEL)) * _outlines(whole[i])):
			var out := OS.get_environment("OUT")
			if out != "":
				U.save(shown[i], "%s/tiles_%d_%d.png" % [out, case, i])
				U.save(whole[i], "%s/tiles_%d_%d_alone.png" % [out, case, i])
			U.check("%s, eye %d" % [name, i], false, "%d pixels show something else, rms %.2f of 255" % [specks, m.root_mean_squared])
		if empty:
			worst_floor = maxi(worst_floor, specks)
		else:
			worst[coarse] = maxi(worst[coarse], specks)
	_next()
	if case < cases:
		return false
	U.check("the pictures are those of a ray a texel", true, "%d cases, %d with bodies in the zone: at most %d pixels off without foveation, %d with it, %d where there were none" % [cases, drawn, worst[0], worst[1], worst_floor])
	U.check("there were bodies to see", drawn > cases / 2)
	return false
