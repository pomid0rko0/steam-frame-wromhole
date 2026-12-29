extends SceneTree
## Which bodies the renderer draws as the curved zone's, exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/zone_test.gd [-- shots_prefix]
## The zone's bodies cost the GPU many times a flat one's, and the background (with the obstacles and
## the flat bodies seen through the throat) is painted behind them all: a flat body taken for the
## zone's makes the frame dear and shows through a pillar in front of it, and one in front of a
## zone's body that sticks out of the zone must be taken with it, or it is painted over.
## 1. Balls and cubes thrown all over the space, most by the zone's edge, each alone, in both
##    universes, on throats of LENGTHS, of random lengths and of random shapes up to LONGEST: the
##    zone's are exactly those that touch it. Each is built from its point nearest the throat's
##    centre (_beside), so whether it touches is known without working the distance out.
## 2. The demo's toys at rest, all clear of the zone, are none of them its bodies at any length.
## 3. The scene's obstacles, which are seen straight only by their meshes, all stand farther out than a body of
##    the zone sticks out of it.
## 4. Out of the throat, in each eye: a body behind an obstacle is hidden by it, and is seen with the
##    obstacle taken away; a small one in front of a big one that touches the zone hides it. From
##    outside: a body that touches the zone, sticking out of it, hides an obstacle straight behind it,
##    where the eyes look and away from there.
## 5. A body that starts to touch the zone goes over from one way of drawing to the other with no
##    jump in the picture: straight and through the lens, from outside and out of the throat. Without
##    foveation: away from the gaze it softens what the lens shows, the flat bodies too, not the zone's.
## With a prefix, saves the pictures of 4 and 5.

const U := preload("res://tests/util.gd")
const Curved := preload("res://tests/curved_check.gd")
# m: the menu's ends, the video's, both sides of 62 m (from there on half the length, about 32 m and
# up, takes float32 steps of 3.8e-6 m), issue #252's two
const LENGTHS := [0.0, 8.0, 61.99, 62.01, 79.37, 79.9, 80.0]
const UNEVEN := 79.37
const RANDOM_LENGTHS := 150
const RANDOM_SHAPES := 50
const LONGEST := 1000.0          # m: past the menu's end, which is not the renderer's
# m, the least gap to the zone's edge or depth past it: a place 5 m from the centre is float32
# numbers 5e-7 m apart, a few of them added up. On the picture 1e-5 m is nothing.
const GAP_MIN := 1e-5
const STEP := 1e-3               # m: 5's gap before and depth after, both together a third of a pixel from 2 m away
const SIZE := 0.6                # m: the biggest body's radius or half size, more than the game's
const RED := Color(1.0, 0.0, 0.0)
const BLUE := Color(0.0, 0.0, 1.0)

var main: Main
var hmd
var shots := ""
var rng := RandomNumberGenerator.new()


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	shots = a[0] if a.size() > 0 else ""
	rng.seed = 252
	hmd = U.headset(0, 0.0, Vector2i(640, 640))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	root.add_child(main)
	_run()


func _run() -> void:
	for i in 12:
		await process_frame
	main.menu.visible = false
	main.hold = true
	_at_rest()
	main.toys.enabled = false
	_split()
	_obstacles()
	for level in [0, 5]:
		main.foveation.set_level(level)
		await _behind(level)
		await _in_front(level)
		await _over_obstacle(level)
	main.foveation.set_level(0)
	await _crossing()
	U.finish(self, hmd)


## A body [centre, E1, E2] (R^4; a ball's axes are any) in universe side whose point nearest the
## throat's centre is in direction d (R^4's xyz), gap past the zone's edge (negative: that deep in
## the zone, less than size). A cube's is on a face, an edge or a corner (corners: how many of its
## axes point toward the centre), and it is nearest because the way from it to the centre is made of
## the outward normals of the faces it is on.
func _beside(side: float, cube: bool, size: float, d: Vector3, gap: float, corners: int) -> Array:
	var sp := main.space
	var p := (sp.Rout + gap) * d
	if not cube:
		return _placed(side, p + size * d) + [Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0)]
	var toward := Vector3.ZERO
	var at := Vector3.ZERO
	var order := [0, 1, 2]
	for i in 3:
		var j := rng.randi_range(i, 2)
		var k: int = order[j]
		order[j] = order[i]
		var s := -1.0 if rng.randf() < 0.5 else 1.0
		if i < corners:
			toward[k] = s * rng.randf_range(0.1, 1.0)
			at[k] = s * size
		else:
			at[k] = rng.randf_range(-size, size)
	toward = toward.normalized()
	var spin := Basis(Quaternion(toward, -d)) * Basis(toward, rng.randf_range(0.0, TAU))
	return _placed(side, p - spin * at) + [Vector4(spin.x.x, spin.x.y, spin.x.z, 0.0), Vector4(spin.y.x, spin.y.y, spin.y.z, 0.0)]


## The game's way to the renderer's centre: a place (l, n) embedded (Toys.draw).
func _placed(side: float, x: Vector3) -> Array:
	var sp := main.space
	return [sp.embed(side * (x.length() - sp.Rout + sp.L), x.normalized())]


func _direction() -> Vector3:
	return Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()


## 1.
func _split() -> void:
	var sp := main.space
	var app := [sp.rho0, sp.h, sp.fillet]
	var shapes := []             # throat radius, cylinder's length, fillet
	for length: float in LENGTHS:
		shapes.append([app[0], length, app[2]])
	for i in RANDOM_LENGTHS:
		shapes.append([app[0], _uniform(0.0, WormholeSpace.LENGTH_MAX), app[2]])
	for i in RANDOM_SHAPES:
		shapes.append([_uniform(0.5, 6.0), _uniform(0.0, LONGEST), _uniform(0.2, 3.0)])
	# by kind: how many touch and how many do not, the wrongly left out and the wrongly taken
	var n := [Vector2i.ZERO, Vector2i.ZERO]
	var lost := [[], []]
	var extra := [[], []]
	for shape: Array in shapes:
		sp.set_profile(shape[0], 0.5 * shape[1] + shape[2], shape[2])
		for i in 32:
			var kind := i % 2
			var b := _anywhere(kind)
			_draw([[b.slice(0, 4)], []] if kind == 0 else [[], [b.slice(0, 4)]])
			n[kind] += Vector2i(int(b[4]), int(not b[4]))
			var taken: bool = main.renderer.zone_count[kind] == 1
			if taken != b[4]:
				(extra if taken else lost)[kind].append("throat %.2f x %.4f x %.2f m, %s" % (shape + [b[5]]))
	sp.set_profile(app[0], app[1], app[2])
	for k in 2:
		var name: String = ["balls", "cubes"][k]
		U.check("%s that touch the zone are drawn as its bodies" % name, lost[k].is_empty() and n[k].x > 1000,
				"%d of %d lost %s" % [lost[k].size(), n[k].x, lost[k].slice(0, 3)])
		U.check("%s clear of the zone are not" % name, extra[k].is_empty() and n[k].y > 1000,
				"%d of %d taken %s" % [extra[k].size(), n[k].y, extra[k].slice(0, 3)])


## In double precision, as the menu's slider: randf_range rounds to float32, and half of such a length
## has a float32 of its own again.
func _uniform(from: float, to: float) -> float:
	return from + (to - from) * (rng.randi() / 4294967296.0)


## A ball or a cube (kind): [centre, E1, E2, size, whether it touches the zone, what it is].
func _anywhere(kind: int) -> Array:
	var sp := main.space
	var size := rng.randf_range(0.05, SIZE)
	var side := -1.0 if rng.randf() < 0.5 else 1.0
	var b: Array
	var gap := 0.0
	var what := rng.randi_range(0, 9)
	if what == 0:                  # anywhere in the zone
		var l := rng.randf_range(-sp.L, sp.L)
		var n := _direction()
		var e := Curved._normal_to(n)
		b = [sp.embed(l, n), sp.embed_vector(l, n, Vector4(0.0, e.x, e.y, e.z)).normalized(), sp.embed_vector(l, n, Vector4(1.0, 0.0, 0.0, 0.0)).normalized()]
		gap = -INF
	else:
		gap = rng.randf_range(0.0, 20.0) if what == 1 else GAP_MIN * pow(size / GAP_MIN, rng.randf())
		if what > 5:
			gap = -gap
		b = _beside(side, kind == 1, size, _direction(), gap, rng.randi_range(1, 3))
	return b + [size, gap < 0.0, "world %s, size %.2f, gap %.6f m" % ["A" if side > 0.0 else "B", size, gap]]


## bodies: [balls, cubes], each [centre, E1, E2, size] and its colour, if not red.
func _draw(bodies: Array) -> void:
	var paint := func(b: Array) -> Vector4:
		var c: Color = b[4] if b.size() > 4 else RED
		return Vector4(c.r, c.g, c.b, b[3])
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	var cpos := PackedVector4Array()
	var axes := PackedVector4Array()
	var ccol := PackedVector4Array()
	for b: Array in bodies[0]:
		pos.append(b[0])
		col.append(paint.call(b))
	for b: Array in bodies[1]:
		cpos.append(b[0])
		axes.append_array([b[1], b[2]])
		ccol.append(paint.call(b))
	main.renderer.set_objects(pos, col, cpos, axes, ccol)


## 2.
func _at_rest() -> void:
	main.toys.demo = false
	main.toys.spawn()
	for length: float in LENGTHS:
		main.set_length(length)
		main.draw_toys()
		U.check("throat %.2f m: no toy at rest is the zone's" % length,
				main.renderer.toy_count >= Toys.BALLS_A.size() + Toys.CUBES_A.size() + 2 and main.renderer.zone_count == Vector2i.ZERO,
				"%d bodies, balls and cubes in the zone %s" % [main.renderer.toy_count, main.renderer.zone_count])
	main.set_length(Main.LENGTH)


## 3. The scene's obstacles stand farther out than a body sticks out of the zone.
func _obstacles() -> void:
	var sp := main.space
	var nearest := INF
	var centre := Vector3(0.0, 0.0, sp.lift)
	for key: String in main.scene:
		for o: Variant in main.scene[key] if main.scene[key] is Array else []:
			if key.begins_with("pillars"):
				var on := Vector2(o[0], o[1])
				nearest = minf(nearest, Vector2(maxf(on.length() - o[2], 0.0), maxf(sp.lift - o[3], 0.0)).length())
			else:
				nearest = minf(nearest, Vector3(o[0], o[1], o[2]).distance_to(centre) - o[3] * (sqrt(3.0) if key.begins_with("boxes") else 1.0))
	U.check("no obstacle can stand before what of a body is out of the zone", nearest > sp.Rout + 2.0 * sqrt(3.0) * SIZE,
			"the nearest %.2f m from the throat's centre, the zone %.2f m" % [nearest, sp.Rout])


## Flying with the head at (l, n), looking along the direction of growing (way 1) or falling l, up up.
func _look(l: float, n: Vector3, way: float) -> void:
	var up := (Vector3(0, 0, 1) - n.z * n).normalized()
	var right := up.cross(-way * n)
	main.viewer.fly_at(l, n, [Vector4(0.0, right.x, right.y, right.z), Vector4(0.0, up.x, up.y, up.z),
			Vector4(-way, 0.0, 0.0, 0.0)], main.camera.transform.origin.y)


func _eyes(name: String) -> Array:
	for i in 3:
		await process_frame
	if shots != "":
		U.save_eyes(main, shots + "_" + name, "app")
	var out := []
	for eye in 2:
		var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), eye)
		img.convert(Image.FORMAT_RGB8)
		out.append(img)
	return out


static func _red(c: Color) -> bool:
	return c.r - maxf(c.g, c.b) > 0.25


## 4: from the throat 2 m short of its mouth, straight along the radius through an obstacle of the
## scene. Every ray of the picture's middle comes out near that radius, and the body is on it, well
## within the obstacle's outline. Its rings, by rays that went round the throat, are farther out.
func _behind(level: int) -> void:
	main.set_length(UNEVEN)
	var sp := main.space
	var pillar: Array = main.scene.pillars_A[0]
	var sphere: Array = main.scene.spheres_B[2]
	for at in [[1.0, "a pillar of A", Vector3(pillar[0], pillar[1], 0.75 * pillar[3]), 1.5, 0.2],
			[-1.0, "a sphere of B", Vector3(sphere[0], sphere[1], sphere[2]), 5.5, 0.5]]:
		var side: float = at[0]
		var obstacle: Array = sp.point_from_chart(side, at[2])
		var n: Vector3 = obstacle[1]
		_look(side * (sp.L - 2.0), n, side)
		for kind in 2:
			var name := "foveation %d, %s behind %s" % [level, ["a ball", "a cube"][kind], at[1]]
			var bodies := [[], []]
			var axes := [Vector4(-n.y, n.x, 0.0, 0.0).normalized(), Vector4(0.0, 0.0, 1.0, 0.0)]
			bodies[kind].append([sp.embed(obstacle[0] + side * at[3], n), axes[0], axes[1], at[4]])
			var seen := []
			for obstacles in [true, false]:
				main.renderer.show_scene(obstacles)
				_draw(bodies)
				var pair := await _eyes("behind_%d_%s_%d_%s" % [level, "A" if side > 0.0 else "B", kind, "hidden" if obstacles else "open"])
				seen.append(pair.map(_middle))
			main.renderer.show_scene(true)
			U.check("%s: hidden by it" % name, seen[0] == [0, 0], "%s pixels, left and right" % [seen[0]])
			U.check("%s: seen without it" % name, seen[1].min() > 20, "%s pixels" % [seen[1]])


## 4: a body on the zone's edge, seen from outside past the zone, with a pillar straight behind it.
func _over_obstacle(level: int) -> void:
	main.set_length(Main.LENGTH)
	var sp := main.space
	var centre := Vector3(0.0, 0.0, sp.lift)
	var pillar: Array = main.scene.pillars_A[0]
	var far := Vector3(pillar[0], pillar[1], 0.75 * pillar[3])
	# the line from the pillar touches a ball round the throat 0.3 m past the zone, and the body is where it does
	var out := sp.Rout + 0.3
	var to := (far - centre).normalized()
	var side := Vector3(0.0, 0.0, 1.0).cross(to).normalized()
	var c := out / (far - centre).length()
	var at := centre + out * (c * to + sqrt(1.0 - c * c) * side)
	var back := (at - far).normalized()
	var eye := at + 2.0 * back
	var right := Vector3(0.0, 0.0, 1.0).cross(back).normalized()
	var place := sp.point_from_chart(1.0, eye)
	main.viewer.fly_at(place[0], place[1], [right, back.cross(right), back].map(func(v: Vector3) -> Vector4:
		return WormholeSpace.vector_from_chart(1.0, place[1], v)), main.camera.transform.origin.y)
	for aside in [false, true] if level > 0 else [false]:
		hmd.gaze = Vector3(0.7, 0.0, -0.7) if aside else Vector3.ZERO
		for kind in 2:
			var bodies := [[], []]
			var p := sp.point_from_chart(1.0, at)
			bodies[kind].append([sp.embed(p[0], p[1]), Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0), 0.4])
			var seen := []
			for obstacles in [true, false]:
				main.renderer.show_scene(obstacles)
				_draw(bodies)
				var pair := await _eyes("over_%d_%d_%d_%s" % [level, int(aside), kind, "both" if obstacles else "alone"])
				seen.append(pair.map(_middle))
			main.renderer.show_scene(true)
			var name := "foveation %d%s, %s on the zone's edge before a pillar" % [level, ", the eyes elsewhere" if aside else "", ["a ball", "a cube"][kind]]
			U.check("%s: one of the zone's" % name, main.renderer.zone_count.x + main.renderer.zone_count.y == 1)
			U.check("%s: hides it" % name, seen[0].min() > 3000 and seen[0] == seen[1], "%s pixels, without the pillar %s" % [seen[0], seen[1]])
	hmd.gaze = Vector3.ZERO


## 4: from just inside the zone's edge, looking out and nearly along it, at a hand's ball before the
## middle of a big body that touches the zone while the ball is clear of it. On the video's throat:
## where all were taken for the zone's (issue #252), they were in order.
func _in_front(level: int) -> void:
	main.set_length(Main.LENGTH)
	main.renderer.show_scene(false)
	var sp := main.space
	for side in [1.0, -1.0]:
		var world := "A" if side > 0.0 else "B"
		_look(side * (sp.L - 0.1), Vector3(1, 0, 0), side)
		main.viewer.turn(deg_to_rad(68.0))
		for i in 2:
			await process_frame
		# where the head looks: straight from the edge on
		var fwd := sp.embed_vector(main._head_pose[0], main._head_pose[1], -main._head_pose[2][2])
		var d := Vector3(fwd.x, fwd.y, fwd.z).normalized()
		var eye := Vector3(sp.r(sp.L - 0.1), 0.0, 0.0)
		for kind in 2:
			var bodies := [[], []]
			var ball := _placed(side, eye + 0.35 * d) + [Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0), Hands.RADIUS, BLUE]
			var far := eye + 0.75 * d
			var turn := Basis.looking_at(d, Vector3.UP)
			bodies[0].append(ball)
			_draw(bodies)
			var name := "foveation %d, a hand's ball before %s that touches the zone, %s" % [level, ["a ball", "a cube"][kind], world]
			U.check("%s: itself clear of it" % name, main.renderer.zone_count == Vector2i.ZERO)
			var alone := (await _eyes("front_%d_%s_%d_alone" % [level, world, kind])).map(_middle.bind(BLUE))
			bodies[kind].append(_placed(side, far) + [Vector4(turn.x.x, turn.x.y, turn.x.z, 0.0), Vector4(turn.y.x, turn.y.y, turn.y.z, 0.0), [0.35, 0.3][kind]])
			_draw(bodies)
			var both := await _eyes("front_%d_%s_%d_both" % [level, world, kind])
			var blue := both.map(_middle.bind(BLUE))
			var red := both.map(_middle)
			# a ball's outline is some 4 pixels for each of its radius: within one of them
			var ok: bool = alone.min() > 200 and red.min() > 200
			for eye_i in 2:
				ok = ok and absi(blue[eye_i] - alone[eye_i]) < 4.0 * sqrt(alone[eye_i])
			U.check("%s: seen before it as without it" % name, ok, "%s pixels, alone %s, the other %s" % [blue, alone, red])
			# and past it, as far out of the zone, hidden by it
			bodies[0][0] = _placed(side, eye + 1.9 * d) + [Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0), Hands.RADIUS, BLUE]
			_draw(bodies)
			var past := (await _eyes("front_%d_%s_%d_past" % [level, world, kind])).map(_middle.bind(BLUE))
			U.check("%s: hidden past it" % name, main.renderer.zone_count.x + main.renderer.zone_count.y == 1 and past.max() == 0, "%s pixels" % [past])
	main.renderer.show_scene(true)


## The pixels of that colour (red, blue) in the picture's middle.
func _middle(img: Image, colour := RED) -> int:
	var count := 0
	var c := img.get_size() / 2
	for y in range(c.y - 40, c.y + 40):
		for x in range(c.x - 40, c.x + 40):
			var c2 := img.get_pixel(x, y)
			count += int(_red(c2) if colour == RED else c2.b - maxf(c2.r, c2.g) > 0.25)
	return count


## 5: the same body STEP clear of the zone and STEP deep in it. No pixel may be the body's in one
## picture with none of its neighbours the body's in the other: the outlines agree within a pixel.
func _crossing() -> void:
	main.set_length(UNEVEN)
	main.renderer.show_scene(false)
	var sp := main.space
	for side in [1.0, -1.0]:
		var world := "A" if side > 0.0 else "B"
		for at in [["outside", sp.L + 5.0, -side, Vector3(0.45, 0.88, 0.15)],
				["out of the throat", sp.L - 2.0, side, Vector3(0.95, 0.25, 0.15)]]:
			_look(side * at[1], Vector3(1, 0, 0), at[2])
			for kind in 2:
				var d: Vector3 = at[3].normalized()
				var pictures := []
				var zone := []
				var seed := rng.seed
				for gap in [STEP, -STEP]:
					rng.seed = 7         # the same cube, turned the same way
					var bodies := [[], []]
					var b := _beside(side, kind == 1, 0.3, d, gap, 2)
					b.append(0.3)
					bodies[kind].append(b)
					_draw(bodies)
					zone.append(main.renderer.zone_count[kind])
					pictures.append(await _eyes("crossing_%s_%s_%d_%s" % [world, "out" if at[1] > sp.L else "in", kind, "clear" if gap > 0.0 else "touch"]))
				rng.seed = seed
				var name := "%s of %s seen from %s" % [["a ball", "a cube"][kind], world, at[0]]
				U.check("%s: drawn as flat clear of the zone, as the zone's touching it" % name, zone == [0, 1], str(zone))
				for eye in 2:
					var a := _outline(pictures[0][eye], pictures[1][eye])
					U.check("%s: no jump, eye %d" % [name, eye], a.x == 0 and a.y > 200, "%d of %d pixels off" % [a.x, a.y])
					var c := _shades(pictures[0][eye], pictures[1][eye])
					U.check("%s: lit the same, eye %d" % [name, eye], c.x <= (0.01 if kind == 1 else 0.0) * c.y and c.y > 200, "%d of %d pixels another colour" % [c.x, c.y])
	main.renderer.show_scene(true)
	main.set_length(Main.LENGTH)


## Of the pixels well within the body in both pictures how many are of another colour in the second, and how many there are: by more than two of 255 darker or lighter
## than any of the first's next to it, in one of the channels. (A pixel that a cube's edge goes through may be of either face: a hundredth of all may.)
static func _shades(a: Image, b: Image) -> Vector2i:
	var size := a.get_size()
	var out := Vector2i.ZERO
	for y in range(1, size.y - 1):
		for x in range(1, size.x - 1):
			if not _red(b.get_pixel(x, y)):
				continue
			var least := Color(1.0, 1.0, 1.0)
			var most := Color(0.0, 0.0, 0.0)
			var within := true
			for k in 9:
				var c := a.get_pixel(x + k % 3 - 1, y + k / 3 - 1)
				within = within and _red(c)
				least = Color(minf(least.r, c.r), minf(least.g, c.g), minf(least.b, c.b))
				most = Color(maxf(most.r, c.r), maxf(most.g, c.g), maxf(most.b, c.b))
			if not within:
				continue
			var c := b.get_pixel(x, y)
			out.y += 1
			out.x += int(maxf(maxf(maxf(least.r - c.r, c.r - most.r), maxf(least.g - c.g, c.g - most.g)), maxf(least.b - c.b, c.b - most.b)) > 2.5 / 255.0)
	return out


## The body's pixels of either picture with none of it round them in the other, and of both: those at
## the corner of a square of four of them. A far ring thinner than a pixel is dots of single ones,
## not the same in both.
static func _outline(a: Image, b: Image) -> Vector2i:
	var size := a.get_size()
	var masks := []
	for img: Image in [a, b]:
		var m := PackedByteArray()
		m.resize(size.x * size.y)
		for y in size.y:
			for x in size.x:
				m[y * size.x + x] = int(_red(img.get_pixel(x, y)))
		masks.append(m)
	var out := Vector2i.ZERO
	for k in 2:
		var mine: PackedByteArray = masks[k]
		var other: PackedByteArray = masks[1 - k]
		for y in range(1, size.y - 1):
			for x in range(1, size.x - 1):
				var i := y * size.x + x
				if (mine[i] & mine[i + 1] & mine[i + size.x] & mine[i + size.x + 1]) == 0:
					continue
				out.y += 1
				var near := 0
				for dy in [-size.x, 0, size.x]:
					near += other[i + dy - 1] + other[i + dy] + other[i + dy + 1]
				out.x += int(near == 0)
	return out
