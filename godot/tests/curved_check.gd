extends SceneTree
## Stereo where light is bent by the wormhole, where there is no Godot geometry to compare with: the
## simulated headset (util.gd's case 1: canted eyes, asymmetric frusta, a turned and displaced
## head) stands or flies at a place of PLACES with red balls and green cubes round the head and at
## fixed places of the space (WORLD: in the throat, on its far side, in universe B, behind the
## mouth: seen through the lens and in the zone, every image), and each eye's picture is saved with
## what tools/compare/curved.py needs to trace that eye's rays itself, independently of the shaders:
## the head as the renderer got it, each eye's pose and frustum, the bodies. The scene's static
## objects are hidden: the traced rays don't know them, and a reddish one would count as a ball.
## With fov, foveation (foveation.gd, the menu's default level) draws the background and what is
## seen through the lens, and a ball crosses the edge of the zone's disc in the picture from the start
## (EDGE_BALL): drawn by its mesh outside the disc and by the filtered texture inside it, it must not
## part there. tools/compare/curved.py then works out the same texels (the json's fovea).
## With eye, fov as the headset's own eyes see it (EYE), for tools/compare/shares.py: a texel away from the gaze is as wide there,
## and a ring as thin beside it, as on the headset. The head turns by TURN between PICTURES pictures. The floor and the sky are of
## one colour (BACK).
##   godot --path . -s res://tests/curved_check.gd -- out_prefix place [fov|eye]
## Writes out_prefix_app_left.png, _right.png and out_prefix.json, with eye out_prefix_K_app_left.png.. for picture K.

const U := preload("res://tests/util.gd")
# [the feet's place on universe A's floor (chart x, y), the direction they face (chart x, y),
# flights from there (main.viewer: off the floor, then each a geodesic along the head's x right, y
# up, -z ahead, the room's axes carried along), a turn of the room to the right after, in degrees,
# the head's pitch in degrees (util.gd's headset), and the throat's cylinder's length if not the
# video's, then height, throat radius and bend radius if changed]:
# standing at the start looking up at the mouth; level with the throat's
# centre 9 m out; at the curved zone's edge; in A's fillet; in the throat looking along it and
# sideways; out in universe B looking back at the mouth; far off, a control; under the mouth looking
# up into it; on a long throat (the bodies of the space carried with it, as stretching
# it carries them: _carried_l), where a body's later images are many pixels wide: in it
# sideways, at the start; on one of MID, in A's
# fillet looking in; and on one with no cylinder (h = R), in the
# throat looking along it into B, the flight shorter by what the cylinder was. Then through the cut
# from A and inside,
# over the buried centre, on a fillet, at each tangency and right at zero.
# Vary the profile itself: tangency by a wider bend, the floor through
# a wide cylinder, above a narrow one, and on a large mouth; at a throat hardly wider than the balls in
# it, and in one as wide as the scene.
const LONG := 80.0
const MID := 40.0
const PLACES := [[Vector2(10.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 15.0],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0)], 0.0, 0.0],
		[Vector2(9.0, 0.3), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -4.6)], 0.0, -5.0],
		[Vector2(9.0, 0.3), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -5.6)], 0.0, -5.0],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -9.0)], 0.0, -10.0],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -9.0)], 90.0, -10.0],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -21.0)], 180.0, 0.0],
		[Vector2(24.0, 9.0), Vector2(1.0, 0.3), [], 0.0, -10.0],
		[Vector2(0.6, 0.4), Vector2(-1.0, 0.0), [], 0.0, 75.0],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -21.0)], 90.0, -10.0, LONG],
		[Vector2(10.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 15.0, LONG],
		[Vector2(9.0, 0.3), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -5.6)], 0.0, -5.0, MID],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -6.0)], 0.0, -10.0, 0.0],
		[Vector2(10.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 0.0, Main.LENGTH, 1.0],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 0.3, 0.0), Vector3(0.0, 0.0, -9.0)], 0.0, -10.0, Main.LENGTH, 1.0],
		[Vector2(8.0, 1.0), Vector2(-1.0, 0.0), [], 0.0, -5.0, Main.LENGTH, -2.0],
		[Vector2(7.0, 0.5), Vector2(-1.0, 0.0), [], 0.0, 10.0, Main.LENGTH, 3.5],
		[Vector2(8.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 0.0, Main.LENGTH, 3.0],
		[Vector2(6.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, -20.0, Main.LENGTH, -3.0],
		[Vector2(8.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 10.0, Main.LENGTH, 4.0],
		[Vector2(6.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, -20.0, Main.LENGTH, -4.0],
		[Vector2(3.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, -25.0, Main.LENGTH, 0.0],
		[Vector2(10.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 12.0, Main.LENGTH, Main.LIFT, 3.0, 2.0],
		[Vector2(6.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, -12.0, Main.LENGTH, 2.0, 4.0, 0.5],
		[Vector2(7.0, 0.5), Vector2(-1.0, 0.0), [], 0.0, -15.0, Main.LENGTH, -2.0, 1.5, 3.5],
		[Vector2(14.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 5.0, Main.LENGTH, 4.5, 6.5, 3.5],
		[Vector2(1.3, 0.4), Vector2(-1.0, 0.0), [], 0.0, -30.0, 4.0, 0.7, 0.8, 0.3],
		[Vector2(14.0, 1.0), Vector2(-1.0, 0.0), [], 0.0, -5.0, 20.0, 3.0, 12.0, 8.0]]
# the head's l at each: on what side of the curved zone and the throat its picture is taken
const HEAD_L := [12.166, 10.571, 5.982, 4.959, 1.616, 1.616, -8.580, 27.441, 5.144, 27.466, 48.166, 20.959, 0.473,
		11.583, 1.383, 10.360, 8.868, 9.710, 9.071, 9.952, 9.710, 4.000, 12.736, 6.306, 12.340, 13.816, 2.949, 16.127]
# bodies in the head's coordinates (x right, y up, -z forward): balls [place, radius], cubes
# [place, half size, turn (euler)]; one ball and one cube near the eyes
const BALLS := [[Vector3(0.0, -0.1, -0.45), 0.12], [Vector3(-0.7, 0.2, -1.6), 0.25], [Vector3(0.9, -0.6, -2.2), 0.3]]
const CUBES := [[Vector3(0.35, 0.15, -0.6), 0.1, Vector3(0.4, 0.6, 0.1)], [Vector3(-0.4, -0.5, -2.6), 0.28, Vector3(-0.2, 0.9, 0.3)]]
# bodies at points (l, n) of the space: balls [l, n, radius], cubes [l, n, half size, a turn about
# n's tangent plane]: on the throat's far side from the start, in it near its top, in B's fillet,
# out in B through the throat from the start, out in A behind the mouth
const WORLD_BALLS := [[0.3, Vector3(-1.0, 0.05, 0.1), 0.4], [1.5, Vector3(0.1, -0.2, 1.0), 0.3],
		[-9.0, Vector3(1.0, 0.25, -0.35), 0.45]]
# with fov: out in A behind the mouth across the edge of the zone's disc in the picture from the
# start (part of it seen straight, part through the lens); its images near the photon sphere, thin
# rings, are left to the places without
const EDGE_BALL := [11.62, Vector3(-6.64, 7.2, 2.26), 1.2]
const WORLD_CUBES := [[-3.0, Vector3(0.3, 1.0, 0.2), 0.3, 0.5], [7.5, Vector3(-1.0, 0.35, 0.15), 0.4, 0.3]]
# and on the line through the head and the throat's centre, where a body's images close into rings:
# [m toward the centre from the head (l less), radius or half size, a turn about that line]
const AXIS_BALL := [1.1, 0.1, 0.0]
const AXIS_CUBE := [0.7, 0.12, 0.4]
# and next to one eye's line through the throat's centre (its axis: there the space's curve takes a
# cube's edge back round the axis, and a section cuts it twice), and with a corner on it (as issue
# #147's: a section of two parts, the mesh's axis turned off the corner): [the eye (0 left, 1 right),
# m toward the centre from the eye, half size, the cube's edge across the axis (0) or its corner (1)
# toward it, how far from the axis (negative: the axis through the cube)].
const NEAR_AXIS_CUBES := [[0, 1.7, 0.2, 0, 0.003], [1, 2.4, 0.15, 1, -0.003], [0, 2.6, 0.2, 1, 0.0]]

# with eye: a Steam Frame's picture (its log: 2160 pixels and 110 degrees across, 59.9 degrees down to 49.6 up), and
# degrees between two pictures: about two thirds of a pixel in its middle, under two at its edge
const EYE := 2160
const EYE_FRUSTUM := Vector4(-1.45, 1.45, -1.725, 1.175)
const TURN := 0.05
const PICTURES := 2
# and the only colour behind the bodies and the sun, so that a pixel tells how much of it they cover. The rays of one texel
# beside the photon sphere end all over both universes: on the worlds' own colours nothing tells a lost ring there from
# another piece of the floor. It is the sky beside B's sun, darker than beside A's: the sun stands out as much as it ever does
const BACK := Vector3(0.33, 0.45, 0.94)

var main: Main
var hmd
var picture := 0
var frames := 0
var place: Array
var _look: ShaderInclude        # _plain's, held: else main would load the file's own


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	place = PLACES[int(args[1])]
	hmd = U.headset(1, place[4], Vector2i(640, 640))
	if _eye():
		_plain()
	main = load("res://main.tscn").instantiate() as Main
	if place.size() > 7:
		main.space.set_profile(place[7], 0.5 * place[5] + place[8], place[8])
	main.xr_name = "FakeHMD"
	main.show_check = false
	main.toys.enabled = false            # this test draws its own
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	if frames == 3:
		main.menu.visible = false
		main.renderer.show_scene(false)
		if place.size() > 5:
			main.set_length(place[5])
		if place.size() > 6:
			main.set_lift(place[6])
		main.place(Vector3(place[0].x, place[0].y, 0.0), Vector3(place[1].x, place[1].y, 0.0))
		var v: Viewer = main.viewer
		var fwd := main._head_forward_xz()
		for d: Vector3 in place[2]:
			v.take_off()
			v.move(WormholeSpace.combine(v.frame, Vector3(-d.x * fwd.y - d.z * fwd.x, d.y, d.x * fwd.x - d.z * fwd.y)))
		v.turn(deg_to_rad(place[3]))
		if not place[2].is_empty():
			var hp := v.head(hmd.head.origin.y)
			print("flying: the head at l %.2f, %.2f m over the floor" % [hp[0], main.space.height(hp[0], hp[1])])
		main.hold = true
		var at: float = v.head(hmd.head.origin.y)[0]
		var want: float = HEAD_L[int(OS.get_cmdline_user_args()[1])]
		U.check("the head at its place", absf(at - want) < 0.01, "l %.3f, expected %.3f" % [at, want])
	if frames == 5:
		_bodies()
	if frames == 6 and _eye():
		hmd.size = Vector2i(EYE, EYE)
		hmd.frusta = [EYE_FRUSTUM, EYE_FRUSTUM] as Array[Vector4]
	if frames == 6 and _fov():
		# after main's first frames, which set each kind of foveation in turn
		main.foveation.set_level(Menu.DEFAULT_FOVEATION)
		print("foveation ", main.foveation.level)
	if frames == 14:
		U.check("foveation as asked", (main.foveation.level > 0) == _fov() and main.foveation.fovea.size() == 8,
				"level %d" % main.foveation.level)
	# (a picture shows the head of the frame before)
	if frames >= 14 and (frames - 14) % 3 == 0:
		var prefix: String = OS.get_cmdline_user_args()[0] + ("_%d" % picture if _eye() else "")
		U.save_eyes(main, prefix, "app")
		_dump(prefix + ".json")
		picture += 1
		if picture < PICTURES and _eye():
			hmd.head.basis = hmd.head.basis * Basis(Vector3.UP, deg_to_rad(TURN))
			hmd._publish()
			return false
		print("saved place ", place)
		U.finish(self, hmd)
		return true
	return false


## The worlds without anything but the sun, white on BACK: every shader takes their colours from these two.
func _plain() -> void:
	_look = load("res://shaders/look.gdshaderinc")
	var code := _look.code
	for f: String in ["vec3 look_sky(", "vec3 look_ground("]:
		U.check(f + " there to replace", code.count(f) == 1)
		code = code.replace(f, f.replace("(", "_own("))
	_look.code = code + """
const vec3 LOOK_BACK = vec3(%f, %f, %f);
vec3 look_sky(vec3 d, float side) {
	float cs = dot(d, side > 0.0 ? LOOK_SUN_A : LOOK_SUN_B);
	return mix(LOOK_BACK, vec3(1.0), smoothstep(LOOK_SUN_COS - 0.00004, LOOK_SUN_COS + 0.00004, cs));
}
vec3 look_ground(vec4 a, vec4 dx, vec4 dy, float px, float ab, float way) {
	return LOOK_BACK;
}
""" % [BACK.x, BACK.y, BACK.z]


## The bodies at their places round the head: walk from the head along the play-space offset,
## carrying the play-space axes (the head as main has it now).
func _bodies() -> void:
	var sp: WormholeSpace = main.space
	var hp: Array = main._head_pose
	var head: Transform3D = hmd.head
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	var cpos := PackedVector4Array()
	var axes := PackedVector4Array()
	var ccol := PackedVector4Array()
	for b: Array in BALLS:
		var g := _walk(sp, hp, head.basis * b[0])
		pos.append(sp.embed(g[0], g[1]))
		col.append(Vector4(4.0, 0.0, 0.0, b[1]))    # saturated: shading and the rim stay red
	for c: Array in CUBES:
		var turn: Basis = head.basis * Basis.from_euler(c[2])
		var g := _walk(sp, hp, head.basis * c[0])
		cpos.append(sp.embed(g[0], g[1]))
		for ax in [turn.x, turn.y]:
			var A: Vector4 = ax.x * g[2][0] + ax.y * g[2][1] + ax.z * g[2][2]
			axes.append(sp.embed_vector(g[0], g[1], A).normalized())
		ccol.append(Vector4(0.0, 4.0, 0.0, c[1]))
	# on the axis, a little off it (the line still through them)
	var hl: float = hp[0]
	var hn: Vector3 = hp[1]
	var side := signf(hl)
	var off := _normal_to(hn) * 0.02
	var ab := sp.embed(hl - side * AXIS_BALL[0], (hn + off).normalized())
	pos.append(ab)
	col.append(Vector4(4.0, 0.0, 0.0, AXIS_BALL[1]))
	var al: float = hl - side * AXIS_CUBE[0]
	var an := (hn - off).normalized()
	var ae1 := _normal_to(an)
	var ae2 := an.cross(ae1)
	var aa: float = AXIS_CUBE[2]
	axes.append(sp.embed_vector(al, an, Vector4(0.0, cos(aa) * ae1.x + sin(aa) * ae2.x, cos(aa) * ae1.y + sin(aa) * ae2.y, cos(aa) * ae1.z + sin(aa) * ae2.z)).normalized())
	axes.append(sp.embed_vector(al, an, Vector4(0.6, 0.8 * (-sin(aa) * ae1.x + cos(aa) * ae2.x), 0.8 * (-sin(aa) * ae1.y + cos(aa) * ae2.y), 0.8 * (-sin(aa) * ae1.z + cos(aa) * ae2.z))).normalized())
	cpos.append(sp.embed(al, an))
	ccol.append(Vector4(0.0, 4.0, 0.0, AXIS_CUBE[1]))
	for c: Array in NEAR_AXIS_CUBES:
		_near_axis_cube(sp, hp, head, c, cpos, axes, ccol)
	# the space's bodies stand where they would on the video's throat stretched to this one
	var lc0 := 0.5 * main.LENGTH
	for b: Array in WORLD_BALLS + ([EDGE_BALL] if _fov() else []):
		pos.append(sp.embed(_carried_l(sp, b[0], lc0), (b[1] as Vector3).normalized()))
		col.append(Vector4(4.0, 0.0, 0.0, b[2]))
	for c: Array in WORLD_CUBES:
		var n: Vector3 = (c[1] as Vector3).normalized()
		var cl := _carried_l(sp, c[0], lc0)
		var C := sp.embed(cl, n)
		var e1 := _normal_to(n)
		var e2 := n.cross(e1)
		var a: float = c[3]
		for ax in [cos(a) * e1 + sin(a) * e2, -sin(a) * e1 + cos(a) * e2]:
			axes.append(sp.embed_vector(cl, n, Vector4(0.0, ax.x, ax.y, ax.z)).normalized())
		cpos.append(C)
		ccol.append(Vector4(0.0, 4.0, 0.0, c[2]))
	main.toys.enabled = false
	main.renderer.set_objects(pos, col, cpos, axes, ccol)
	U.check("all bodies in the ray reference were submitted", main.renderer.bodies.size() == pos.size() + cpos.size())
	_objects = [pos, col, cpos, axes, ccol]


var _objects := []


static func _fov() -> bool:
	return OS.get_cmdline_user_args().has("fov") or _eye()


static func _eye() -> bool:
	return OS.get_cmdline_user_args().has("eye")


## A cube next to eye c[0]'s axis (NEAR_AXIS_CUBES): its centre c[1] toward the throat's centre from
## the eye, moved off the axis so that its edge across the axis (c[3] 0: the edge along the first
## axis, the other two at 45 degrees to the axis) or its corner (1: the body diagonal across it)
## is c[4] from it.
func _near_axis_cube(sp: WormholeSpace, hp: Array, head: Transform3D, c: Array, cpos: PackedVector4Array,
		axes: PackedVector4Array, ccol: PackedVector4Array) -> void:
	var eye := _walk(sp, hp, head.basis * (hmd.eyes[c[0]] as Transform3D).origin)
	var el: float = eye[0]
	var en: Vector3 = eye[1]
	var side := signf(el)
	var half: float = c[2]
	var al: float = el - side * float(c[1])
	var reach: float = half * (sqrt(2.0) if c[3] == 0 else sqrt(3.0))
	var e1 := _normal_to(en)
	var nc := (en * cos((reach + c[4]) / sp.r(al)) + e1 * sin((reach + c[4]) / sp.r(al))).normalized()
	# at the centre: along l, away from the axis, across both
	var a := (e1 - e1.dot(nc) * nc).normalized()
	var b := nc.cross(a)
	var L := Vector4(1.0, 0.0, 0.0, 0.0)
	var A := Vector4(0.0, a.x, a.y, a.z)
	var B := Vector4(0.0, b.x, b.y, b.z)
	var ax: Array
	if c[3] == 0:
		ax = [B, (L + A) / sqrt(2.0)]           # the edge along B at -half (both others): toward -A
	else:
		# three axes whose sum is along A: the corner at -half (all three) toward -A
		ax = []
		for k in 2:
			var ph := TAU * k / 3.0
			ax.append(A / sqrt(3.0) + sqrt(2.0 / 3.0) * (cos(ph) * L + sin(ph) * B))
	for x: Vector4 in ax:
		axes.append(sp.embed_vector(al, nc, x).normalized())
	cpos.append(sp.embed(al, nc))
	ccol.append(Vector4(0.0, 4.0, 0.0, half))


static func _normal_to(n: Vector3) -> Vector3:
	return (Vector3(0.0, 0.0, 1.0) if absf(n.z) < 0.9 else Vector3(1.0, 0.0, 0.0)).cross(n).normalized()


static func _walk(sp: WormholeSpace, hp: Array, d: Vector3) -> Array:
	var f: Array = hp[2]
	var T: Vector4 = d.x * f[0] + d.y * f[1] + d.z * f[2]
	return sp.geodesic(hp[0], hp[1], T / T.length(), T.length(), f)


func _dump(path: String) -> void:
	var hp: Array = main._head_pose
	var f: Array = hp[2]
	var eyes := []
	for v in 2:
		var t: Transform3D = hmd.head * hmd.eyes[v]
		eyes.append({"basis": [_v3(t.basis.x), _v3(t.basis.y), _v3(t.basis.z)], "origin": _v3(t.origin),
				"frustum": [hmd.frusta[v].x, hmd.frusta[v].y, hmd.frusta[v].z, hmd.frusta[v].w]})
	var sp: WormholeSpace = main.space
	var d := {"profile": [sp.rho0, sp.h, sp.fillet], "lift": sp.lift, "size": [hmd.size.x, hmd.size.y],
		"head": {"l": hp[0], "n": _v3(hp[1]), "frame": [_v4(f[0]), _v4(f[1]), _v4(f[2])],
			"pos": _v3(main.camera.transform.origin)},
		"eyes": eyes, "balls": [], "cubes": [],
		"fovea": Array(main.foveation.fovea) if main.foveation.level > 0 else []}
	if _eye():
		d.back = _v3(BACK)
	for i in _objects[0].size():
		d.balls.append({"c": _v4(_objects[0][i]), "r": _objects[1][i].w})
	for i in _objects[2].size():
		d.cubes.append({"c": _v4(_objects[2][i]), "e1": _v4(_objects[3][2 * i]), "e2": _v4(_objects[3][2 * i + 1]),
				"half": _objects[4][i].w})
	var fa := FileAccess.open(path, FileAccess.WRITE)
	fa.store_string(JSON.stringify(d, "\t"))


static func _v3(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func _v4(v: Vector4) -> Array:
	return [v.x, v.y, v.z, v.w]


## Where a place at l of a throat with a cylinder 2 lc0 long is on this one's: at the same share of the
## cylinder, as far from its mouth.
static func _carried_l(sp: WormholeSpace, l: float, lc0: float) -> float:
	return l * sp.Lc / lc0 if absf(l) < lc0 else signf(l) * (absf(l) - lc0 + sp.Lc)
