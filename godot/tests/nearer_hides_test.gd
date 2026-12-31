extends SceneTree
## Of things out past the curved zone, seen through it, the one that light meets first hides the others, whichever stands nearer the throat by its middle, and a texel is
## the light of each by the share of the texel it shows (foveation.gdshaderinc: BODIES and RINGS). Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/nearer_hides_test.gd [-- seed [cases [only]]]
## Pairs that touch or nearly do: a ball or a cube on the floor by the scene's pillars and boxes, by another toy of another size, or on top of one; the throat at several
## heights, the eye at random in it and at its ends. Two cubes face to face, the eyes by the plane between them: to one side of it the one is before the other, and to the other side the
## other. And what hands can do, for nothing pushes a held toy out: one in another, and in a pillar or a box. Each is drawn alone and both together. A texel each of them covers whole when alone must show in the end the one whose
## light came by the shorter way (the texture's alpha has it).
## Then heaps of three and four, one behind another, face to face or in one another, each drawn alone and all together. The game may have them in any order: the renderer gives them in one
## (_nearest_first), so the bits are the same. And the passes, given them in every order there is past the renderer, find the nearest themselves: hardly a texel is another. By
## one's colour alone a texel tells how much of it each shows: never less than nothing, never more than alone, and the nearest as much as alone. And heaps of as many toys as
## there may be: no texel of a colour that shares of what is there can't make.

const U := preload("res://tests/util.gd")
const CASES := 84
const SIZE := 720                          # an eye's pixels across
const WAIT := 4                            # frames until a picture shows what was set
const SURE := 0.004                        # a way this share of it shorter is: two faces that touch are nobody's first
const OFF := 0.02                          # of a colour: more is the other's, if they differ by twice that
const FEW := 0.004                         # of the texels both cover, where a way changes faster than the texel tells
const HEAPS := 24                          # of three and of four by turns, after the pairs (_next); then PILES
const PILES := 4
const SHARE := 0.02                        # of a texel: a share off by less is not seen, and half floats have it
const TURNED := 0.05                       # of a colour: by less a texel may be another if the passes have the things in another order, but for MOST of a heap's texels and a thousandth of all:
const MOST := 0.03                         # at the ends of arcs, where two have less than a fifth of a texel each, how much of that they share is told by the one drawn last
const PURE: Array[Vector3] = [Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(0, 0, 0)]
enum {BARE, FIRST, SECOND, BOTH}

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var case := -1
var cases := CASES
var only := -1
var frames := 0
var step := BARE
var shown: Array = []                      # which toys each step shows, in the order they are given
var straight := 0                          # from this step on they are given so to the passes themselves, past the renderer's order
var rows := {}                             # each toy's in the lens list, as the renderer made them when it was alone
var name := ""
var toys := [[], []]                       # the first and the second thing, [centre, half size or radius, whether a cube, its turn]; the second may be the scene's own
var pictures: Array = []                   # each step's, an eye after another
var texels := {}                           # by kind of pair: those both cover, and of them the wrong ones
var orders := Vector2i.ZERO                # texels of two things and more in all the orders the passes were given them in: those that are another, and all
var crowd := Vector2i.ZERO                 # in heaps: texels of three things and more, and those where one is sure to be the nearest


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


## A throat of any length and height, and which universe the things are in
func _throat() -> bool:
	var sp := main.space
	sp.set_profile(Main.THROAT_RADIUS, 0.5 * exp(rng.randf_range(log(0.5), log(20.0))) + Main.FILLET, Main.FILLET)
	sp.lift = [5.0, 8.0, 12.0, 2.0][rng.randi_range(0, 3)]
	main.renderer.upload_space()
	main.renderer._lens_statics()
	main.menu.visible = false
	main.hold = true
	main.set_gravity_view(0)
	main.foveation.set_level([0, 5][rng.randi_range(0, 1)])
	return rng.randf() < 0.5               # in universe A


func _arrange() -> void:
	var a := _throat()
	var sp := main.space
	var kind: String = ["by the scene's", "by the scene's", "in the scene's", "by a toy", "on a toy", "face to face", "one in another"][case % 7]
	var s := rng.randf_range(0.12, 0.3)
	var cube := rng.randf() < 0.5
	var spot := Vector2.from_angle(rng.randf_range(0.0, TAU)) * rng.randf_range(sp.Rout + 1.0, sp.Rout + 3.0)
	# the first between the second and the throat, or behind it, and to a side
	var turn := rng.randf_range(-0.8, 0.8) + PI * float(rng.randi_range(0, 1))
	var out := spot.normalized().rotated(turn)
	toys = [[], []]
	if kind in ["face to face", "one in another"]:
		_near_the_eyes(a, kind)
		return
	if kind.ends_with("the scene's"):
		# (the chart of B is mirrored: Renderer._lens_statics)
		var p: Array = main.renderer.scene["pillars_A" if a else "boxes_B"][rng.randi_range(0, 3)]
		spot = Vector2(p[0] if a else -p[0], p[1])
		out = spot.normalized().rotated(turn)
		var wide: float = p[2] if a else p[3] / maxf(absf(out.x), absf(out.y))
		if kind == "in the scene's":
			toys[0] = _thing(spot + out * wide * rng.randf_range(0.3, 1.1), rng.randf_range(0.0, 0.8), s, cube)
		else:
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
	_look_from((1.0 if a else -1.0) * rng.randf_range(-sp.L - 1.0, sp.L), a, Vector3(toys[0][0].x, toys[0][0].y, toys[0][0].z).normalized(), kind)
	shown = [[], [0], [1], [0, 1]]
	straight = shown.size()
	_show()


## A pair past the zone's edge and the eyes in the zone, a step from it: two of the game's cubes face to face, the eyes within a hand's breadth of the plane between them, or a toy
## that a hand holds in another
func _near_the_eyes(a: bool, kind: String) -> void:
	var sp := main.space
	var to := Vector3.RIGHT.rotated(Vector3(0.0, 0.0, 1.0), rng.randf_range(0.0, TAU))
	var side := Vector3(-to.y, to.x, 0.0)
	var mid := to * (sp.Rout + rng.randf_range(0.6, 1.5))
	var w := sp.h * (1.0 if a else -1.0)
	var s := 0.15
	toys = []
	for i in 2:
		var c := mid + (2.0 * i - 1.0) * (s + 0.00025) * side
		toys.append([Vector4(c.x, c.y, c.z, w), s, true, atan2(to.y, to.x)])
	if kind == "one in another":
		var c := mid + s * rng.randf_range(0.3, 1.5) * Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		toys[0] = [Vector4(c.x, c.y, c.z, w), rng.randf_range(0.1, 0.15), rng.randf() < 0.5, rng.randf_range(0.0, TAU)]
		toys[1] = [Vector4(mid.x, mid.y, mid.z, w), s, true, rng.randf_range(0.0, TAU)]
	_look_from((1.0 if a else -1.0) * rng.randf_range(sp.L - 0.8, sp.L), a, to, kind, 0.015 if kind == "face to face" else 0.1)
	shown = [[], [0], [1], [0, 1]]
	straight = shown.size()
	_show()


## The eye at l, in the throat or past an end, looking along it to what is that way (to) in universe A or B, off that way by about so much (off); from the other side of it
## its images are rings
func _look_from(l: float, a: bool, to: Vector3, kind: String, off := 0.2) -> void:
	var sp := main.space
	var n := to
	for attempt in 100:
		n = (to + off * Vector3(rng.randfn(), rng.randfn(), rng.randfn())).normalized()
		if sp.height(l, n) > 0.1:
			break
	var right := n.cross(Vector3(0.0, 0.0, 1.0)).normalized()
	var up := right.cross(n)
	var aim := Vector4(1.0 if a else -1.0, 0.0, 0.0, 0.0)
	main.viewer.fly_at(l, n, [Vector4(0.0, right.x, right.y, right.z) * aim.x, Vector4(0.0, up.x, up.y, up.z), -aim], main.camera.transform.origin.y)
	name = "case %d, %s: throat %.1f m long, its centre at %.1f m, the head at l %.2f, foveation %d" % [case, kind, 2.0 * sp.Lc, sp.lift, l, main.foveation.level]
	step = BARE
	pictures = []
	# past the picture's edge the texture has texels nobody reads and the background leaves as they are: only those it draws are judged
	RenderingServer.call_on_render_thread(func() -> void:
		RenderingServer.get_rendering_device().texture_clear(main.foveation._tex, Color(0.0, 0.0, 0.0, -1.0), 0, 1, 0, 2))


## Many toys of one kind (cube) or both, none in another, in a heap longer away from the throat than wide: one hides another
func _heap(many: int, kind: String, cube := -1) -> void:
	var a := _throat()
	var sp := main.space
	var way := Vector2.from_angle(TAU * rng.randf())
	var to := Vector3(way.x, way.y, rng.randf_range(-0.3, 0.3)).normalized()
	var side := to.cross(Vector3(0.0, 0.0, 1.0)).normalized()
	var mid := to * rng.randf_range(sp.Rout + 2.0, sp.Rout + 4.0)
	toys = []
	while toys.size() < many:
		var is_cube := rng.randf() < 0.5 if cube < 0 else cube == 1
		var s := rng.randf_range(0.12, 0.35)
		var reach := s * (sqrt(3.0) if is_cube else 1.0)
		var c := mid + 1.2 * rng.randfn() * to + 0.25 * rng.randfn() * side + 0.25 * rng.randfn() * side.cross(to)
		if c.length() < sp.Rout + reach + 0.1 or c.z + sp.lift < reach or toys.any(func(t: Array) -> bool:
				return Vector3(t[0].x, t[0].y, t[0].z).distance_to(c) < 1.02 * (reach + t[1] * (sqrt(3.0) if t[2] else 1.0))):
			mid += 0.01 * to
			continue
		toys.append([Vector4(c.x, c.y, c.z, sp.h * (1.0 if a else -1.0)), s, is_cube, rng.randf_range(0.0, TAU)])
	_look_from((1.0 if a else -1.0) * (rng.randf_range(-sp.L - 1.0, sp.L) if rng.randf() < 0.5 else rng.randf_range(sp.L - 1.5, sp.L)), a, to, kind)
	_show_all()


## Four of the game's cubes face to face, two before and two behind, or three toys in one another, before the eyes as _near_the_eyes' pairs
func _block(kind: String) -> void:
	var a := _throat()
	_near_the_eyes(a, "face to face")
	var way := Vector2(cos(toys[0][3]), sin(toys[0][3]))
	var many := 4 if kind.begins_with("a block") else 3
	for i in range(2, many):
		var t: Array = toys[i - 2].duplicate()
		t[0] += 0.3005 * Vector4(way.x, way.y, 0.0, 0.0)
		toys.append(t)
	if many == 3:
		for t: Array in toys:
			t[0] += 0.12 * Vector4(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1), 0.0)
			t[2] = rng.randf() < 0.5
			t[3] = rng.randf_range(0.0, TAU)
	name = name.replace("face to face", kind)
	_show_all()


## Each alone and all together in every order there is, or of many in two
func _show_all() -> void:
	var many := toys.size()
	if many <= PURE.size():
		shown = [[]]
		for i in many:
			shown.append([i])
		shown.append_array([range(many), range(many - 1, -1, -1)])
		straight = shown.size()
		shown.append_array(_orders(range(many)))
	else:
		shown = [[], range(many), range(many - 1, -1, -1)]
		straight = shown.size()
	_show()


## Every order of some
func _orders(of: Array) -> Array:
	if of.is_empty():
		return [[]]
	var out := []
	for one: int in of:
		for rest: Array in _orders(of.filter(func(i: int) -> bool: return i != one)):
			out.append([one] + rest)
	return out


func _show() -> void:
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	var cpos := PackedVector4Array()
	var axes := PackedVector4Array()
	var ccol := PackedVector4Array()
	for i: int in shown[step]:
		var t: Array = toys[i]
		if t.is_empty():
			continue
		var pure := PURE[i % PURE.size()]
		var look := Vector4(pure.x, pure.y, pure.z, t[1])
		if case < cases:
			look = Vector4(1.0, 0.1, 0.1, t[1]) if i == 0 else Vector4(0.1, 0.1, 1.0, t[1])
		if t[2]:
			cpos.append(t[0])
			axes.append_array([Vector4(cos(t[3]), sin(t[3]), 0.0, 0.0), Vector4(-sin(t[3]), cos(t[3]), 0.0, 0.0)])
			ccol.append(look)
		else:
			pos.append(t[0])
			col.append(look)
	main.renderer.set_objects(pos, col, cpos, axes, ccol)
	main.renderer.show_scene(case < cases and toys[1].is_empty() and step in [SECOND, BOTH])
	var its: PackedVector4Array = main.renderer._lens_toys[0] + main.renderer._lens_toys[1]
	if shown[step].size() == 1 and not its.is_empty():
		rows[shown[step][0]] = its
	if step >= straight:
		var all := PackedVector4Array()
		for i: int in shown[step]:
			all.append_array(rows[i])
		main.renderer.give_lens(all, Vector2(shown[step].size(), 0) if not main.renderer._lens_toys[0].is_empty() else Vector2(0, shown[step].size()))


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
				if bare[k + 3] < 0.0 or one[k + 3] == bare[k + 3] or two[k + 3] == bare[k + 3]:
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


## A heap's: how much of it each texel shows of each, by its colour in it. The things are of one colour each, of no light in another; the last of four is black.
func _judge_heap() -> void:
	var n := main.foveation._n
	var many := toys.size()
	var off := {}                          # what is wrong, by how many texels and by how much at most
	var turned := 0
	var both := 0                          # texels of two things and more
	var tell := func(what: String, by: float) -> void:
		var all: Vector2 = off.get(what, Vector2.ZERO)
		off[what] = Vector2(all.x + 1.0, maxf(all.y, by))
	for eye in 2:
		var p: Array = pictures.map(func(q: Array) -> PackedFloat32Array: return q[eye])
		var bare: PackedFloat32Array = p[0]
		var end: PackedFloat32Array = p[many + 1]
		for i in range(straight, p.size()):
			var other: PackedFloat32Array = p[i]
			for k in range(0, end.size(), 4):
				if bare[k + 3] >= 0.0 and maxf(absf(end[k] - other[k]), maxf(absf(end[k + 1] - other[k + 1]), absf(end[k + 2] - other[k + 2]))) > TURNED:
					turned += 1
		for i in range(many + 2, straight):
			if p[i] != end:
				var other: PackedFloat32Array = p[i]
				for k in end.size():
					if end[k] != other[k] and bare[k | 3] >= 0.0:
						tell.call("another in another order", absf(end[k] - other[k]))
		for y in n.y:
			var row := 4 * y * n.x
			var here := range(many).filter(func(i: int) -> bool: return p[i + 1].slice(row, row + 4 * n.x) != bare.slice(row, row + 4 * n.x))
			if here.is_empty():
				continue
			for x in n.x:
				var k := row + 4 * x
				if bare[k + 3] < 0.0:
					continue
				var bg := Vector3(bare[k], bare[k + 1], bare[k + 2])
				var c := Vector3(end[k], end[k + 1], end[k + 2])
				# of each alone: how much of the texel it is (in a channel it has no light in), and its light
				var much := Vector4.ZERO
				var light := Vector3.ONE
				var seen := 0
				var first := -1
				var way := INF
				var next := INF
				var sure := true
				var sun := false        # there is one behind: it is not of the background, and of it is hidden another share than of the texel
				for i: int in here:
					var one: PackedFloat32Array = p[i + 1]
					if one[k] == bg.x and one[k + 1] == bg.y and one[k + 2] == bg.z:
						continue
					var by := (i + 1) % 3
					var too := (i + 2) % 3
					much[i] = 1.0 - (one[k + by] + one[k + too]) / (bg[by] + bg[too])
					sun = sun or absf(one[k + by] / bg[by] - one[k + too] / bg[too]) > 0.25 * SHARE
					if i < 3 and much[i] > 0.0:
						light[i] = maxf((one[k + i] - (1.0 - much[i]) * bg[i]) / much[i], 1e-3)
					seen += 1
					sure = sure and much[i] > 0.5 + SHARE
					if one[k + 3] < way:
						next = way
						way = one[k + 3]
						first = i
					else:
						next = minf(next, one[k + 3])
				if seen == 0 or sun:
					continue
				crowd.x += int(seen > 2)
				both += int(seen > 1)
				# All shares together, s, tell each one's: (c - bg (1 - s)) / light, and what is left is the black one's. Between which s each is one, and they are off by the least
				var at := (c - bg) / light
				var by_s := bg / light
				var lo := 0.0
				var hi := 1.0
				var miss := 0.0
				for q in 4:
					var from := at[q] if q < 3 else -at.x - at.y - at.z
					var per := by_s[q] if q < 3 else 1.0 - by_s.x - by_s.y - by_s.z
					if absf(per) < 1e-3:
						miss = maxf(miss, maxf(-from, from - much[q]))
						continue
					var ends := Vector2((-SHARE - from) / per, (much[q] + SHARE - from) / per)
					lo = maxf(lo, minf(ends.x, ends.y))
					hi = minf(hi, maxf(ends.x, ends.y))
				if lo > hi or miss > SHARE or minf(c.x, minf(c.y, c.z)) < 0.0:
					tell.call("no shares make its colour", maxf(-minf(c.x, minf(c.y, c.z)), 0.0))
				elif seen > 1 and sure and way < next * (1.0 - SURE):
					crowd.y += 1
					# (of four not all shares are told: the most it may be)
					var per := by_s[first] if first < 3 else 1.0 - by_s.x - by_s.y - by_s.z
					var its := (at[first] if first < 3 else -at.x - at.y - at.z) + maxf(per * lo, per * hi)
					if its < much[first] - 2.0 * SHARE:
						tell.call("the nearest shows less than alone", much[first] - its)
	if turned > 2 + MOST * both * (shown.size() - straight):
		off["another when the passes have them in another order"] = Vector2(turned, both)
	orders += Vector2i(turned, both * (shown.size() - straight))
	var few: Vector2 = off.get("the nearest shows less than alone", Vector2.ZERO)
	if few.x <= 2.0 + FEW * crowd.y:
		off.erase("the nearest shows less than alone")
	if not off.is_empty():
		U.check(name, false, "texels, and by how much at most: %s" % off)


## A pile's: its light is of no colour or more of one than all light there may be, and of the background there is what they leave
func _judge_pile() -> void:
	var wrong := 0
	var turned := 0
	var least := 0.0
	for eye in 2:
		var bare: PackedFloat32Array = pictures[0][eye]
		var end: PackedFloat32Array = pictures[1][eye]
		var back: PackedFloat32Array = pictures[2][eye]
		for k in range(0, end.size(), 4):
			if bare[k + 3] < 0.0:
				continue
			turned += int(end[k] != back[k] or end[k + 1] != back[k + 1] or end[k + 2] != back[k + 2] or end[k + 3] != back[k + 3])
			if end[k] == bare[k] and end[k + 1] == bare[k + 1] and end[k + 2] == bare[k + 2]:
				continue
			crowd.x += 1
			# (the least s that leaves no share below nothing, and the least each may be then, at the brightest light)
			var s := 0.0
			for c in 3:
				s = maxf(s, 1.0 - end[k + c] / bare[k + c])
				least = minf(least, end[k + c])
			var light := end[k] + end[k + 1] + end[k + 2]
			wrong += int(s > 1.0 + SHARE or light > 1.0 + SHARE and light - (bare[k] + bare[k + 1] + bare[k + 2]) * (1.0 - s) > s + SHARE)
	if wrong > 0 or turned > 0 or least < 0.0:
		U.check(name, false, "%d texels of a colour no shares make, the least light %.3f; %d others in another order" % [wrong, least, turned])


func _next() -> bool:
	case += 1
	while case < cases + HEAPS + PILES:
		if case < cases:
			_arrange()
		elif case < cases + HEAPS:
			var i := (case - cases) % 6
			if i < 4:
				_heap(3 + i % 2, "a heap of %s" % ["three balls", "four balls", "three cubes", "four cubes"][i], int(i > 1))
			else:
				_block(["a block of four cubes", "three in one another"][i - 4])
		else:
			_heap(Renderer.BODY_SLOTS, "a heap of all toys")
		if only < 0 or case == only:
			return false
		case += 1
	if cases == CASES and only < 0:
		U.check("each kind of pair was seen, one before the other", texels.size() == 6 and texels.values().all(func(v: Vector2i) -> bool: return v.x > 300), "texels both cover, wrong ones: %s" % texels)
	if only < 0:
		U.check("heaps have texels of three things, and of a sure nearest one", crowd.x > 2000 and crowd.y > 1000, str(crowd))
		U.check("the passes find the nearest in any order", orders.y > 1e6 and orders.x < 0.25 * FEW * orders.y, "%d texels of %d are another" % [orders.x, orders.y])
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
	pictures.append(U.lens_texels(main))
	if step < shown.size() - 1:
		step += 1
		_show()
		return false
	if case < cases:
		_judge()
	elif case < cases + HEAPS:
		_judge_heap()
	else:
		_judge_pile()
	return _next()
