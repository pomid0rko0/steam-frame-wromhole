extends SceneTree
## What the tiles of 8 x 8 texels save changes nothing in the picture (foveation.gdshaderinc: ZONE_TILES leaves out
## the bodies a tile's rays can't meet, ZONE_PROBE and FLOOR_PROBE a whole tile by its first rays, or take all its
## texels from them). Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/tiles_test.gd [-- seed [cases [only]]]
## Random shapes of the throat from the menu's whole range, places in and round the curved zone, ways to look and
## bodies there, from ones as wide as the throat to ones a few pixels across, by their seed. Both eyes' pictures are
## the ones Foveation.alone draws, where every texel has its own ray to every body, to the floor and to every image
## of the field lines.

const U := preload("res://tests/util.gd")
const CASES := 200
const SIZE := 480                          # an eye's pixels across
const WAIT := 4                            # frames until a picture shows what was set
const SPECK := 0.1                         # a pixel this far off shows something else
# Shares of a picture's pixels so, at most. A tile's 64 are 3e-4 of it. Through the pixels' own grid only float32's noise
# in a line's place is left; where texels are coarse, also the outlines just inside a tile that its first rays miss.
const SPECKS := [3e-4, 4e-3]
# And with the field lines: four texels take a line's place from one ray and how that changes round it (FieldLines),
# which is a straight line next to the photon sphere no longer. In a throat narrower than an arrow is wide the many images of
# the axis's line each cover a part of every texel, and what they add up to is a noise.
const SPECKS_LINES := [4e-3, 1.2e-2]
const SPECKS_NARROW := [4e-3, 7e-2]

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var case := -1
var cases := CASES
var only := -1                             # this case alone
var frames := 0
var shown: Array[Image] = []
var name := ""
var worst := [0, 0, 0, 0]                  # pixels that show something else, of a picture without foveation and with it, then those with field lines
var drawn := 0                             # cases with a body on some pixel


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
	return exp(rng.randf_range(log(Menu.SIZE_MIN), log(Menu.SIZE_MAX))) if rng.randf() < 0.5 else exp(rng.randf_range(log(0.2), log(5.0)))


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
	main.set_shape(_size(), _size() if rng.randf() < 0.8 else 0.0, _size(), rng.randf_range(-3.0, 4.0))
	main.menu.visible = false
	main.hold = true
	main.set_gravity_view(rng.randi_range(0, 2))
	main.foveation.set_level(0 if rng.randf() < 0.2 else 5)
	var at := _place()
	var f := WormholeSpace.orthonormalize([_unit4(at[0], at[1]), _unit4(at[0], at[1]), _unit4(at[0], at[1])])
	main.viewer.fly_at(at[0], at[1], f, main.camera.transform.origin.y)
	main._face_head()
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	var cpos := PackedVector4Array()
	var axes := PackedVector4Array()
	var ccol := PackedVector4Array()
	for i in rng.randi_range(1, 6):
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
	name = "case %d: %s, the head at l %.3f, bodies in the zone %s, foveation %d" % [case, sp.sizes(), at[0],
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


func _specks() -> Array:
	if main.renderer.gravity_view < 2:
		return SPECKS
	return SPECKS_NARROW if main.space.rho0 < 0.25 * FieldLines.unit(main.space) else SPECKS_LINES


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
		if specks > _specks()[int(main.foveation.level > 0)] * SIZE * SIZE:
			var out := OS.get_environment("OUT")
			if out != "":
				U.save(shown[i], "%s/tiles_%d_%d.png" % [out, case, i])
				U.save(whole[i], "%s/tiles_%d_%d_alone.png" % [out, case, i])
			U.check("%s, eye %d" % [name, i], false, "%d pixels show something else, rms %.2f of 255" % [specks, m.root_mean_squared])
		var coarse := int(main.foveation.level > 0) + 2 * int(main.renderer.gravity_view == 2)
		worst[coarse] = maxi(worst[coarse], specks)
	_next()
	if case < cases:
		return false
	U.check("the pictures are those of a ray a texel", true, "%d cases, %d with bodies in the zone: at most %d pixels off without foveation, %d with it, and with field lines %d and %d" % ([cases, drawn] + worst))
	U.check("there were bodies to see", drawn > cases / 2)
	U.finish(self, hmd)
	return true
