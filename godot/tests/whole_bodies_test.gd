extends SceneTree
## A body out past the curved zone is whole wherever it is seen from: no holes inside its outline, no dots outside, and a hair's step changes its picture by a hair
## (lens.gdshaderinc: lens_chords, lens_window; foveation.gdshaderinc: BODIES and RINGS). Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/whole_bodies_test.gd [-- seed [cases [only]]]
## What of a texel a body covers is told by roots and by signs that turn, and those lose their digits where rays run along its faces. So each kind of body is seen from the plane of a face or
## of a pillar's end, from an axis of it, from an edge's way on (these exactly, and a hair off), and from anywhere; by the eyes in the zone on its side, and through the throat, where it
## is that plane, axis or edge that the throat's centre lies in and all the rays round it with it. One eye is right there, and the other an eye's breadth off.
## How much of a texel is covered, against the texels next to it. ref/test_lens.py has the same formulas against rays, a texel at a time.

const U := preload("res://tests/util.gd")
const KINDS := ["ball", "box", "cube", "pillar"]           # lens.gdshaderinc's
const PLACES := ["anywhere", "in a face's plane", "on an axis", "on an edge's way"]
const CASES := 96                          # each kind from each place, by turns from its own side and through the throat (_next), without foveation and with it
const SIZE := 720                          # an eye's pixels across
const WAIT := 4                            # frames until a picture shows what was set
const HAIR := 0.00005                      # metres: a step by which no texel changes much, if it is not told by last digits
const OFF := 0.35                          # of a texel: less by so much than on either side is a hole, and other by so much a jump
const DOT := 0.5                           # of a texel: more by so much than all round it is a dot (an arc a texel wide has up to 0.4 more there than next to it)
const FEW := 2                             # texels a picture: two images of a body that nearly touch leave a gap like a hole
enum {BARE, THERE, BY}

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var seed_ := 1                             # with it and its number a case is always the same
var case := -1
var cases := CASES
var only := -1
var frames := 0
var step := BARE
var name := ""
var kind := 0
var rows: Array = []                       # the body there and a hair by, as the lens list has it
var in_a := true
var pictures: Array = []                   # each step's, an eye after another
var shown := {}                            # by kind and place: texels the body covers, those off, and by how much at most


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	seed_ = int(args[0]) if not args.is_empty() else 1
	if args.size() > 1:
		cases = int(args[1])
	if args.size() > 2:
		only = int(args[2])
	hmd = U.headset(0, 0.0, Vector2i(SIZE, SIZE))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	root.add_child(main)


func _some() -> Vector3:
	return Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()


func _arrange() -> void:
	var sp := main.space
	rng.seed = hash([seed_, case])
	sp.set_profile(Main.THROAT_RADIUS, 0.5 * exp(rng.randf_range(log(0.5), log(20.0))) + Main.FILLET, Main.FILLET)
	sp.lift = 14.0
	main.renderer.upload_space()
	main.menu.visible = false
	main.hold = true
	main.set_gravity_view(0)
	main.renderer.show_scene(false)
	kind = case % 4
	var place := (case / 4) % 4
	var through := (case / 16) % 2 == 1
	in_a = rng.randf() < 0.5
	main.foveation.set_level(5 if (case / 32) % 2 == 1 else 0)
	var size: Vector3 = [Vector3(rng.randf_range(0.15, 0.6), 0.0, 0.0), Vector3(0.75, 0.75, 0.75), Vector3.ONE * rng.randf_range(0.15, 0.35), Vector3(0.45, 0.0, 2.0)][kind]
	var ext := Vector3(size.x, size.x, size.x) if kind == 0 else Vector3(size.x, size.x, size.z)
	var side := 1.0 if in_a else -1.0
	var hair := 0.0 if rng.randf() < 0.5 else pow(10.0, rng.randf_range(-6.0, -3.0))
	for attempt in 1000:
		var axes := Basis.IDENTITY if rng.randf() < 0.5 else Basis(_some(), rng.randf_range(0.0, PI))
		var k := rng.randi_range(0, 2)
		# where all the rays seem to come from: the eye, or the throat's centre; the way out from there to the body
		var n := _some()
		if place > 1:
			n = (axes[k] * (1.0 if rng.randf() < 0.5 else -1.0) + 0.1 * _some()).normalized()
		var l := side * rng.randf_range(sp.L - 1.2, sp.L + 0.3)
		var from := sp.r(l) * n
		if through:
			l = -side * rng.randf_range(0.0, sp.L + 1.0)
			from = Vector3.ZERO
		var way := (n + 0.25 * _some()).normalized()
		var off := Vector3.ZERO
		if place == 1:
			off[k] = ext[k] * (1.0 if rng.randf() < 0.5 else -1.0)
			way = (way - way.dot(axes[k]) * axes[k]).normalized()
			if through:
				n = (n - n.dot(axes[k]) * axes[k]).normalized()
		elif place > 1:
			way = axes[k] * signf(n.dot(axes[k]))
			if place == 3:
				var round_ := rng.randf_range(0.0, TAU)
				for j in 2:
					var q := (k + 1 + j) % 3
					off[q] = ext[q] * (1.0 if rng.randf() < 0.5 else -1.0)
					if k == 2 and kind in [0, 3]:
						off[q] = ext[q] * (cos(round_) if j == 0 else sin(round_))
		var c := from + axes * (off + hair * _some()) + way * (rng.randf_range(0.5, 5.0) + (sp.Rout + ext.length() if through else 0.0))
		if c.length() < sp.Rout + ext.length() + 0.05 or sp.height(l, n) < 0.3 or c.z + sp.lift < ext.length() + 0.1:
			continue
		var there := PackedVector4Array([Vector4(c.x, c.y, c.z, kind), _row(axes.x, size.x), _row(axes.y, size.y), Vector4(1.0, 0.0, 0.0, size.z)])
		var by := there.duplicate()
		var step_ := HAIR * _some()
		by[0] += Vector4(step_.x, step_.y, step_.z, 0.0)
		rows = [PackedVector4Array(), there, by]
		_look(l, n)
		name = "case %d, a %s %s, %s: throat %.1f m long, the head at l %.2f, a hair of %.6f m, foveation %d" % [case, KINDS[kind], PLACES[place],
				"through the throat" if through else "from its side", 2.0 * sp.Lc, l, hair, main.foveation.level]
		return
	assert(false)


func _row(v: Vector3, w: float) -> Vector4:
	return Vector4(v.x, v.y, v.z, w)


## The head turned about to where the body is, so that one of the eyes is at l, n
func _look(l: float, n: Vector3) -> void:
	var a := 1.0 if in_a else -1.0
	var right := n.cross(Vector3(0.0, 0.0, 1.0) if absf(n.z) < 0.9 else Vector3(1.0, 0.0, 0.0)).normalized()
	var up := right.cross(n)
	var r := main.space.r(l)
	var head := (n + (0.5 * U.IPD / r) * right * (1.0 if case % 2 == 0 else -1.0)).normalized()
	right = (right - right.dot(head) * head).normalized()
	up = right.cross(head)
	main.viewer.fly_at(l, head, [Vector4(0.0, right.x, right.y, right.z) * a, Vector4(0.0, up.x, up.y, up.z), Vector4(-a, 0.0, 0.0, 0.0)], main.camera.transform.origin.y)
	step = BARE
	pictures = []
	# past the picture's edge the texture has texels nobody reads and the background leaves as they are: only those it draws are judged
	RenderingServer.call_on_render_thread(func() -> void:
		RenderingServer.get_rendering_device().texture_clear(main.foveation._tex, Color(0.0, 0.0, 0.0, -1.0), 0, 1, 0, 2))
	_show()


func _show() -> void:
	main.renderer.set_objects(PackedVector4Array(), PackedVector4Array())
	main.renderer.give_lens(rows[step].duplicate(), Vector2(1.0, 0.0) if in_a and step > BARE else Vector2(0.0, 1.0) if step > BARE else Vector2.ZERO)


## How much of each texel the body covers (it has no green light and no blue), a border of nothing round them
func _covered(bare: PackedFloat32Array, with: PackedFloat32Array, n: Vector2i) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n.x * n.y)
	for y in range(1, n.y - 1):
		var row := 4 * y * n.x
		if bare.slice(row, row + 4 * n.x) == with.slice(row, row + 4 * n.x):
			continue
		for x in range(1, n.x - 1):
			var k := row + 4 * x
			if bare[k + 3] >= 0.0 and with[k + 1] != bare[k + 1]:
				out[y * n.x + x] = 1.0 - (with[k + 1] + with[k + 2]) / (bare[k + 1] + bare[k + 2])
	return out


func _judge() -> void:
	var n := main.foveation._n
	var off := {}
	var many := 0
	for eye in 2:
		var bare: PackedFloat32Array = pictures[BARE][eye]
		var there := _covered(bare, pictures[THERE][eye], n)
		var by := _covered(bare, pictures[BY][eye], n)
		var nothing := PackedFloat32Array()
		nothing.resize(n.x)
		for y in range(1, n.y - 1):
			var row := y * n.x
			if there.slice(row, row + n.x) == nothing and by.slice(row, row + n.x) == nothing:
				continue
			for x in range(1, n.x - 1):
				var k := row + x
				var its := there[k]
				if its == 0.0 and by[k] == 0.0 and there[k - 1] == 0.0 and there[k + 1] == 0.0:
					continue
				# (all of them drawn: past the picture's edge none is)
				if [0, 1, -1, n.x, -n.x, n.x + 1, -n.x - 1, n.x - 1, 1 - n.x].any(func(o: int) -> bool: return bare[4 * (k + o) + 3] < 0.0):
					continue
				many += int(its > 0.0)
				var holes := 0
				var dots := 0
				for o: int in [1, n.x, n.x + 1, n.x - 1]:
					holes += int(its < minf(there[k - o], there[k + o]) - OFF)
					dots += int(its > maxf(there[k - o], there[k + o]) + DOT)
				var what := "holes" if holes > 2 else "dots" if dots > 3 else "jumps" if absf(its - by[k]) > OFF else ""
				if what != "":
					off[what] = off.get(what, 0) + 1
	var key := "%s %s" % [KINDS[kind], PLACES[(case / 4) % 4]]
	var wrong := 0
	for what: String in off:
		wrong += off[what]
	shown[key] = shown.get(key, Vector2i.ZERO) + Vector2i(many, wrong)
	if wrong > 2 * FEW:
		U.check(name, false, "of %d texels of it: %s" % [many, off])


func _next() -> bool:
	case += 1
	if only >= 0 and case <= only:
		case = only
	if case < cases and (only < 0 or case == only):
		_arrange()
		return false
	if cases == CASES and only < 0:
		U.check("each kind was seen from each place", shown.size() == 16 and shown.values().all(func(v: Vector2i) -> bool: return v.x > 2000), str(shown))
	U.check("bodies are whole", true, "%d cases, their texels and those off: %s" % [cases, shown])
	U.finish(self, hmd)
	return true


func _process(_delta: float) -> bool:
	frames += 1
	if case < 0:
		return frames > 6 and _next()
	if frames < WAIT:
		return false
	frames = 0
	pictures.append(U.lens_texels(main))
	if step < BY:
		step += 1
		_show()
		return false
	_judge()
	return _next()
