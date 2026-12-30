extends SceneTree
## Of two things out past the curved zone, seen through it, the one that light meets first hides the other, whichever stands nearer the throat by its middle
## (foveation.gdshaderinc: BODIES and RINGS). Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/nearer_hides_test.gd [-- seed [cases [only]]]
## Pairs that touch or nearly do: a ball or a cube on the floor by the scene's pillars and boxes, by another toy of another size, or on top of one; the throat at several
## heights, the eye at random in it and at its ends. Each is drawn alone and both together. A texel each of them covers whole when alone must show in the end the one whose
## light came by the shorter way (the texture's alpha has it).

const U := preload("res://tests/util.gd")
const CASES := 48
const SIZE := 720                          # an eye's pixels across
const WAIT := 4                            # frames until a picture shows what was set
const SURE := 0.004                        # a way this share of it shorter is: two faces that touch are nobody's first
const OFF := 0.02                          # of a colour: more is the other's, if they differ by twice that
const FEW := 0.004                         # of the texels both cover, where a way changes faster than the texel tells
enum {BARE, FIRST, SECOND, BOTH}

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var case := -1
var cases := CASES
var only := -1
var frames := 0
var step := BARE
var name := ""
var toys := [[], []]                       # the first and the second thing, [centre, half size or radius, whether a cube, its turn]; the second may be the scene's own
var pictures: Array = []                   # each step's, an eye after another
var texels := {}                           # by kind of pair: those both cover, and of them the wrong ones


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


## A thing of half size s (a cube) or that radius on the floor, or on top of another: its centre over the floor at (x, y)
func _thing(at: Vector2, up: float, s: float, cube: bool) -> Array:
	return [Vector3(at.x, at.y, up + s), s, cube, rng.randf_range(0.0, TAU)]


func _arrange() -> void:
	var sp := main.space
	sp.set_profile(Main.THROAT_RADIUS, 0.5 * exp(rng.randf_range(log(0.5), log(20.0))) + Main.FILLET, Main.FILLET)
	sp.lift = [5.0, 8.0, 12.0, 2.0][rng.randi_range(0, 3)]
	main.renderer.upload_space()
	main.renderer._lens_statics()
	main.menu.visible = false
	main.hold = true
	main.set_gravity_view(0)
	main.foveation.set_level([0, 5][rng.randi_range(0, 1)])
	var a := rng.randf() < 0.5             # in universe A
	var kind: String = ["by the scene's", "by the scene's", "by a toy", "on a toy"][rng.randi_range(0, 3)]
	var s := rng.randf_range(0.12, 0.3)
	var cube := rng.randf() < 0.5
	var spot := Vector2.from_angle(rng.randf_range(0.0, TAU)) * rng.randf_range(sp.Rout + 1.0, sp.Rout + 3.0)
	# the first between the second and the throat, or behind it, and to a side
	var turn := rng.randf_range(-0.8, 0.8) + PI * float(rng.randi_range(0, 1))
	var out := spot.normalized().rotated(turn)
	toys = [[], []]
	if kind == "by the scene's":
		# (the chart of B is mirrored: Renderer._lens_statics)
		var p: Array = main.renderer.scene["pillars_A" if a else "boxes_B"][rng.randi_range(0, 3)]
		spot = Vector2(p[0] if a else -p[0], p[1])
		out = spot.normalized().rotated(turn)
		var wide: float = p[2] if a else p[3] / maxf(absf(out.x), absf(out.y))
		toys[0] = _thing(spot + out * (wide + (1.4143 if cube else 1.0) * s + rng.randf_range(0.0, 0.1)), 0.0, s, cube)
	else:
		var s2 := rng.randf_range(0.15, 0.6)
		toys[1] = _thing(spot, 0.0, s2, kind == "on a toy" or rng.randf() < 0.5)
		if kind == "by a toy":
			toys[0] = _thing(spot + out * ((1.4143 if toys[1][2] else 1.0) * s2 + (1.4143 if cube else 1.0) * s + rng.randf_range(0.0, 0.05)), 0.0, s, cube)
		else:
			toys[0] = _thing(spot, 2.0 * s2, s, cube)
	var w := sp.h * (1.0 if a else -1.0)
	for t: Array in toys:
		if not t.is_empty():
			t[0] = Vector4(t[0].x, t[0].y, t[0].z - sp.lift, w)
	# the eye in the throat or past an end, looking to the pair along the throat; from the other side of it their images are rings
	var l := (1.0 if a else -1.0) * rng.randf_range(-sp.L - 1.0, sp.L)
	var to := Vector3(toys[0][0].x, toys[0][0].y, toys[0][0].z).normalized()
	var n := to
	for attempt in 100:
		n = (to + 0.2 * Vector3(rng.randfn(), rng.randfn(), rng.randfn())).normalized()
		if sp.height(l, n) > 0.1:
			break
	var right := n.cross(Vector3(0.0, 0.0, 1.0)).normalized()
	var up := right.cross(n)
	var aim := Vector4(1.0 if a else -1.0, 0.0, 0.0, 0.0)
	main.viewer.fly_at(l, n, [Vector4(0.0, right.x, right.y, right.z) * aim.x, Vector4(0.0, up.x, up.y, up.z), -aim], main.camera.transform.origin.y)
	name = "case %d, %s: throat %.1f m long, its centre at %.1f m, the head at l %.2f, foveation %d" % [case, kind, 2.0 * sp.Lc, sp.lift, l, main.foveation.level]
	step = BARE
	pictures = []
	_show()


func _show() -> void:
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	var cpos := PackedVector4Array()
	var axes := PackedVector4Array()
	var ccol := PackedVector4Array()
	for i in 2:
		var t: Array = toys[i]
		if t.is_empty() or step == BARE or step == [SECOND, FIRST][i]:
			continue
		var look := Vector4(1.0, 0.1, 0.1, t[1]) if i == 0 else Vector4(0.1, 0.1, 1.0, t[1])
		if t[2]:
			cpos.append(t[0])
			axes.append_array([Vector4(cos(t[3]), sin(t[3]), 0.0, 0.0), Vector4(-sin(t[3]), cos(t[3]), 0.0, 0.0)])
			ccol.append(look)
		else:
			pos.append(t[0])
			col.append(look)
	main.renderer.set_objects(pos, col, cpos, axes, ccol)
	main.renderer.show_scene(toys[1].is_empty() and step in [SECOND, BOTH])


## Each eye's texels (Foveation._tex), four floats each, the way last
func _texels() -> Array[PackedFloat32Array]:
	var fov := main.foveation
	var out: Array[PackedFloat32Array] = []
	for i in 2:
		var img := Image.create_from_data(fov._n.x, fov._n.y, false, Image.FORMAT_RGBAH, RenderingServer.get_rendering_device().texture_get_data(fov._tex, i))
		img.convert(Image.FORMAT_RGBAF)
		out.append(img.get_data().to_float32_array())
	return out


func _judge() -> void:
	var n := main.foveation._n
	var kind := name.get_slice(", ", 1).get_slice(":", 0)
	var both := 0
	var wrong := 0
	for eye in 2:
		var p: Array = pictures.map(func(q: Array) -> PackedFloat32Array: return q[eye])
		var bare: PackedFloat32Array = p[BARE]
		var one: PackedFloat32Array = p[FIRST]
		var two: PackedFloat32Array = p[SECOND]
		var end: PackedFloat32Array = p[BOTH]
		var near := [-4, 4, -4 * n.x, 4 * n.x]
		for y in range(1, n.y - 1):
			for x in range(1, n.x - 1):
				var k := 4 * (y * n.x + x)
				if one[k + 3] == bare[k + 3] or two[k + 3] == bare[k + 3]:
					continue
				# (covered whole: so are the four next to it)
				var whole := true
				for by: int in near:
					whole = whole and one[k + by + 3] != bare[k + by + 3] and two[k + by + 3] != bare[k + by + 3]
				if not whole or absf(one[k + 3] - two[k + 3]) < SURE * one[k + 3]:
					continue
				var first: PackedFloat32Array = one if one[k + 3] < two[k + 3] else two
				var other: PackedFloat32Array = two if one[k + 3] < two[k + 3] else one
				var off := 0.0
				var apart := 0.0
				for c in 3:
					off = maxf(off, absf(end[k + c] - first[k + c]))
					apart = maxf(apart, absf(other[k + c] - first[k + c]))
				if apart > 2.0 * OFF:
					both += 1
					wrong += int(off > OFF)
	if both > 0:
		var all: Vector2i = texels.get(kind, Vector2i.ZERO)
		texels[kind] = all + Vector2i(both, wrong)
		if wrong > 2 + FEW * both:
			U.check(name, false, "%d of %d texels that both cover show the farther one" % [wrong, both])


func _next() -> bool:
	case += 1
	while case < cases:
		_arrange()
		if only < 0 or case == only:
			return false
		case += 1
	if cases == CASES and only < 0:
		U.check("each kind of pair was seen, one before the other", texels.size() == 3 and texels.values().all(func(v: Vector2i) -> bool: return v.x > 500), "texels both cover, wrong ones: %s" % texels)
	U.check("the nearer one hides the other", true, "%d cases, texels both cover and the wrong ones: %s" % [cases, texels])
	U.finish(self, hmd)
	return true


func _process(_delta: float) -> bool:
	frames += 1
	if case < 0:
		return frames > 6 and _next()
	if frames < WAIT:
		return false
	frames = 0
	pictures.append(_texels())
	if step < BOTH:
		step += 1
		_show()
		return false
	_judge()
	return _next()
