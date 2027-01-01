extends SceneTree
## Which pixels may show a body in the curved zone (zone_passes.gdshaderinc: ZONE_CELLS) changes nothing in the picture. Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/tiles_test.gd [-- seed [cases [only]]]
## Random shapes of the throat from a centimetre to a hundred metres, places in and round the curved zone, ways to look and
## bodies there, from ones as wide as the throat to ones a few pixels across, by their seed. Both eyes' pictures are
## the ones of Foveation.Shows.CELLS, where every pixel is asked about each body that rays of its angle come near. (The floor's own tiles: floor_tiles_test.gd.)

const U := preload("res://tests/util.gd")
const CASES := 200
const SIZE := 480                          # an eye's pixels across
const WAIT := 4                            # frames until a picture shows what was set
const SPECK := 0.1                         # a pixel this far off what the other picture has there and next to that shows something else
const SPECKS := 16                         # of a picture's pixels so at most: where a throat winds the light, each of a few pixels has images finer than it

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
var worst_floor := 0                       # and of one with no body in the zone
var counts: Array[Vector2i] = []           # (_count) as shown, and alone
var drawn := 0                             # cases with a body of the zone on some pixels (_bodies)
var most := Vector2i.ZERO                  # cells and stretches at once
var unknown := 0                           # cases with no room for the cells of the picture alone draws: that is none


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
	# (without a cylinder half of them with a crease, where the two bends meet before they are along it)
	sp.set_profile(radius, 0.5 * length + fillet * (rng.randf_range(0.2, 1.0) if length == 0.0 and rng.randf() < 0.5 else 1.0), fillet)
	# the head over the floor, as the app keeps it (Viewer.HEAD_MIN)
	var at := []
	while at.is_empty() or sp.height(at[0], at[1]) <= 0.1:
		sp.lift = rng.randf_range(-3.0, 4.0) if rng.randf() < 0.5 else rng.randf_range(-1.0, 1.0) * sp.Rout
		at = _place()
	main.renderer.upload_space()
	main.menu.visible = false
	main.hold = true
	main.set_gravity_view(rng.randi_range(0, 1))
	main.foveation.set_level([0, 1, 5, 5, 5][rng.randi_range(0, 4)])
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
		# (a ball twice as wide as the throat where it is has all of the sphere there within it: nothing wider fits there)
		var size := minf(exp(rng.randf_range(log(0.01), log(0.6))), 1.15 * sp.r(p[0]))
		var c := Vector4(rng.randf_range(0.5, 1.0), 0.0, rng.randf_range(0.5, 1.0), size)       # (nothing else has no green: _bodies)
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
	name = "case %d: throat %s, lift %.3f, the head at l %.3f, bodies in the zone %s, foveation %d" % [case, [sp.rho0, 2.0 * (sp.h - sp.fillet), sp.fillet], sp.lift, at[0],
			main.renderer.zone_count, main.foveation.level]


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


## How many pixels show a body.
static func _bodies(img: Image) -> int:
	var a := img.get_data()
	var n := 0
	for k in range(0, a.size(), 3):
		n += int(a[k + 1] < 0.4 * mini(a[k], a[k + 2]))
	return n


## Whether pixel k / 3 of a is off all that b has there and next to it: a line a part of a pixel aside is not.
static func _other(a: PackedByteArray, b: PackedByteArray, k: int) -> bool:
	for y in [-3 * SIZE, 0, 3 * SIZE]:
		for x in [-3, 0, 3]:
			var n: int = k + y + x
			if n >= 0 and n + 2 < b.size() and maxi(absi(a[k] - b[n]), maxi(absi(a[k + 1] - b[n + 1]), absi(a[k + 2] - b[n + 2]))) <= SPECK * 255.0:
				return false
	return true


## How many cells and stretches the bodies of the picture just shown had.
func _count() -> void:
	var rd := RenderingServer.get_rendering_device()
	var f := main.foveation
	var halves := rd.buffer_get_data(f._cells_n, 0, 8).to_int32_array()
	counts.append(Vector2i(maxi(halves[0], halves[1]), rd.buffer_get_data(f._nears, 0, 16).to_int32_array()[3]))


func _process(_delta: float) -> bool:
	frames += 1
	if case < 0:
		if frames > 6:
			_next()
		return false
	if frames < WAIT:
		return false
	frames = 0
	RenderingServer.call_on_render_thread(_count)
	RenderingServer.force_sync()
	if main.foveation.shows == Foveation.Shows.PICTURE:
		shown = _eyes()
		main.foveation.shows = Foveation.Shows.CELLS
		return false
	var whole := _eyes()
	main.foveation.shows = Foveation.Shows.PICTURE
	most = most.max(counts[0])
	if counts[0].x > int(Foveation.LAYOUT.CELL_ROOM) / 2 or counts[0].y > int(Foveation.LAYOUT.WAY_ROOM):
		print("no room: ", name, " ", counts, " the throat there ", main.space.r(main.viewer.l))
	var known := counts[1].x <= int(Foveation.LAYOUT.CELL_ROOM) / 2
	unknown += int(not known)
	for i in 2 if known else 0:
		var m := whole[i].compute_image_metrics(shown[i], false)
		var specks := 0
		if m.max > SPECK * 255.0:
			var a := whole[i].get_data()
			var b := shown[i].get_data()
			for k in range(0, a.size(), 3):
				if maxi(absi(a[k] - b[k]), maxi(absi(a[k + 1] - b[k + 1]), absi(a[k + 2] - b[k + 2]))) > SPECK * 255.0:
					specks += int(_other(a, b, k) and _other(b, a, k))
		var coarse := int(main.foveation.level > 0)
		var empty := main.renderer.zone_count == Vector2i.ZERO
		if specks > SPECKS:
			var out := OS.get_environment("OUT")
			if out != "":
				U.save(shown[i], "%s/tiles_%d_%d.png" % [out, case, i])
				U.save(whole[i], "%s/tiles_%d_%d_alone.png" % [out, case, i])
			U.check("%s, eye %d" % [name, i], false, "%d pixels show something else, rms %.2f of 255; cells and stretches %s" % [specks, m.root_mean_squared, counts])
		if empty:
			worst_floor = maxi(worst_floor, specks)
		else:
			worst[coarse] = maxi(worst[coarse], specks)
	drawn += int(main.renderer.zone_count != Vector2i.ZERO and _bodies(shown[0]) + _bodies(shown[1]) > 20)
	counts.clear()
	_next()
	if case < cases:
		return false
	U.check("the pictures are those of a ray a texel", true, "%d cases, %d with bodies in the zone: at most %d pixels off without foveation, %d with it, %d where there were none" % [cases, drawn, worst[0], worst[1], worst_floor])
	U.check("there were bodies to see", drawn > cases / 4, "%d cases" % drawn)
	U.check("and room for all that alone draws", unknown <= cases / 50, "but in %d cases" % unknown)
	U.check("there was room for all their cells and stretches", most.x <= int(Foveation.LAYOUT.CELL_ROOM) / 2 and most.y <= int(Foveation.LAYOUT.WAY_ROOM), str(most))
	U.finish(self, hmd)
	return true
