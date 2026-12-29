extends SceneTree
## A body right at the face, one eye in it: that eye sees nothing but the body, and the other sees it from outside.
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/eye_inside_test.gd
## Balls and turned cubes, in each eye, in the curved zone, across its edge and out in universes A and B, with foveation and
## without: every pixel of each eye against its ray, straight past the body's surface (in the zone, where rays bend, how
## much of the view the body takes). The eye inside sees a small green ball that is in there too, the one outside does not,
## however near: the body's near side hides it. But within the near plane's reach of that side the plane cuts it open, and then
## the eye sees the body's far side there, not what is behind the body. Then the scene's objects.

const U := preload("res://tests/util.gd")
const SIZE := 320                       # an eye's pixels across
const WAIT := 4                         # frames until a picture shows what was set
const HALF := 0.3                       # m, the largest cube at the start, or the ball's radius
const DEEP := 0.02                      # m: how far in the eye is, the other one 44 mm out
const BEFORE := [0.005, 0.012, 0.02, 0.029]   # m: how far before it the eye is that is out of it
const CUT := 0.011                      # m: the near plane (Main.NEAR, 45 deg sideways) cuts nothing from here on
const CORE := 0.02                      # m: the green ball's radius,
const CORE_IN := Vector3(0.16, 0.0, -0.2)   # and its place from the body's centre: x toward the eyes, both could see it
const TURN := 0.7                       # radians about the line through the eyes: it goes through a face's middle

var main: Main
var hmd
var cases := []                         # [name, foveation, the body, eye, m the head is out of the zone (B: negative l)]
var at := -1
var frames := 0
var bare: Array[Image] = []             # the eyes' pictures without the scene's objects


func _initialize() -> void:
	hmd = U.headset(0, 0.0, Vector2i(SIZE, SIZE))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	root.add_child(main)
	for body in ["cube", "ball"]:
		for eye in 2:
			for fov in [Menu.DEFAULT_FOVEATION, 0]:
				for side in [1.0, -1.0]:
					for out in [-0.6, 0.05, 0.6]:
						cases.append([body, fov, side, out, eye, DEEP])
			for before: float in BEFORE:
				for out in [-0.6, 0.6]:
					cases.append([body, 0, -1.0, out, eye, -before])


func _objects() -> void:
	for side in [1.0, -1.0]:
		var key := "A" if side > 0.0 else "B"
		var s: Array = main.scene["spheres_" + key][0]
		cases.append(["sphere", side, Vector3(s[0], s[1], s[2]), s[3]])
		for p: Array in main.scene.get("pillars_" + key, []).slice(0, 1):
			cases.append(["pillar", side, Vector3(p[0], p[1], 0.5 * p[3]), p[2]])
		for b: Array in main.scene.get("boxes_" + key, []).slice(0, 1):
			cases.append(["box", side, Vector3(b[0], b[1], b[2]), b[3]])


func _scene_case() -> bool:
	return cases[at].size() == 4


## The body's centre from the head's, in the room: beside eye e, which is deep in it.
static func _beside(e: int, size: float, deep: float) -> Vector3:
	return Vector3((-1.0 if e == 0 else 1.0) * (0.5 * U.IPD - deep + size), 0.0, 0.0)


func _arrange() -> void:
	var c: Array = cases[at]
	var sp := main.space
	var none := PackedVector4Array()
	var height: float = main.camera.transform.origin.y
	if _scene_case():
		main.foveation.set_level(0)
		main.renderer.set_objects(none, none)
		main.renderer.show_scene(bare.size() == 2)
		var p := sp.point_from_chart(c[1], c[2] - _beside(0, c[3], DEEP))
		main.viewer.fly_at(p[0], p[1], [Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, -1, 0)].map(
				func(v: Vector3) -> Vector4: return WormholeSpace.vector_from_chart(c[1], p[1], v)), height)
		return
	main.foveation.set_level(c[1])
	var n := Vector3(0.9, 0.3, 0.1).normalized()
	var a := WormholeSpace._normal_to(n)
	var b := n.cross(a)
	# looking at the throat
	var back := Vector4(c[2], 0.0, 0.0, 0.0)
	main.viewer.fly_at(c[2] * (sp.L + c[3]), n, [Vector4(0.0, a.x, a.y, a.z), Vector4(0.0, b.x, b.y, b.z) * c[2], back], height)
	var hp := main.viewer.head(height)
	var d := _beside(c[4], HALF, c[5])
	var g := sp.geodesic(hp[0], hp[1], WormholeSpace.combine(hp[2], d.normalized()), d.length(), hp[2])
	var centre := PackedVector4Array([sp.embed(g[0], g[1])])
	d += CORE_IN * Vector3(-signf(d.x), 1.0, 1.0)
	var k0 := sp.geodesic(hp[0], hp[1], WormholeSpace.combine(hp[2], d.normalized()), d.length(), hp[2])
	var core := PackedVector4Array([sp.embed(k0[0], k0[1])])
	var red := PackedVector4Array([Vector4(4.0, 0.0, 0.0, HALF)])
	var green := PackedVector4Array([Vector4(0.0, 4.0, 0.0, CORE)])
	if c[0] == "ball":
		main.renderer.set_objects(centre + core, red + green)
		return
	var turn := _turn()
	var axes := PackedVector4Array()
	for k in 2:
		axes.append(sp.embed_vector(g[0], g[1], WormholeSpace.combine(g[2], turn[k])).normalized())
	main.renderer.set_objects(core, green, centre, axes, red)


## The cube's axes in the room. The first is the line through the eyes.
static func _turn() -> Basis:
	return Basis(Vector3.RIGHT, TURN)


## Whether the ray from the eye along d meets the body, straight.
static func _meets(c: Array, eye: Vector3, d: Vector3) -> bool:
	var o := eye - _beside(c[4], HALF, c[5])
	if c[0] == "ball":
		var along := maxf(-o.dot(d) / d.length_squared(), 0.0)
		return (o + along * d).length() < HALF
	var turn := _turn()
	o = o * turn
	d = d * turn
	var first := 0.0
	var last := INF
	for k in 3:
		if absf(d[k]) < 1e-9:
			if absf(o[k]) > HALF:
				return false
			continue
		var t := [(-HALF - o[k]) / d[k], (HALF - o[k]) / d[k]]
		first = maxf(first, t.min())
		last = minf(last, t.max())
	return first < last


func _eyes() -> Array[Image]:
	var out: Array[Image] = []
	for i in 2:
		var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), i)
		img.convert(Image.FORMAT_RGB8)
		out.append(img)
	return out


func _check_body(eyes: Array[Image]) -> void:
	var c: Array = cases[at]
	var bent: bool = c[3] < 0.5             # some of the light goes through the zone
	var said := []
	var ok := true
	for i in 2:
		var by := eyes[i].get_data()
		var seen := 0
		var want := 0
		var wrong := 0
		var core := 0
		for y in SIZE:
			for x in SIZE:
				var q := 3 * (y * SIZE + x)
				var green := by[q + 1] > 90 and by[q] < 60 and by[q + 2] < 60
				var red := green or by[q] > 90 and by[q + 1] < 60 and by[q + 2] < 60
				core += int(green)
				var f: Vector4 = hmd.frusta[i]
				var d := Vector3(lerpf(f.x, f.y, (x + 0.5) / SIZE), lerpf(f.w, f.z, (y + 0.5) / SIZE), -1.0)
				var meets := _meets(c, (hmd.eyes[i] as Transform3D).origin, d)
				seen += int(red)
				want += int(meets)
				wrong += int(red != meets)
		var all := SIZE * SIZE
		# A pixel along the outline may go either way. The ball's mesh has flat faces, up to 0.6 mm inside the ball:
		# some pixels this near it
		var few := 0.005 * all if c[0] == "ball" else 0.0015 * all
		var inside: bool = i == c[4] and c[5] > 0.0
		var cut: bool = i == c[4] and c[5] < 0.0 and -c[5] < CUT
		ok = ok and (absi(seen - want) <= 0.02 * all if bent else wrong <= few) and (seen == all or not inside) and (cut or (core > 0) == inside)
		said.append("%s eye %.1f %% of the view, by its rays %.1f %%, %d pixels differ, %d of the ball in it" % [["left", "right"][i],
				100.0 * seen / all, 100.0 * want / all, wrong, core])
	U.check("%s, universe %s, the head %.2f m %s the curved zone, foveation %d, the %s eye %.0f mm %s" % [c[0], "A" if c[2] > 0.0 else "B",
			absf(c[3]), "out of" if c[3] > 0.0 else "within", c[1], ["left", "right"][c[4]], 1000.0 * absf(c[5]), "in it" if c[5] > 0.0 else "before it"],
			ok, "; ".join(said))


func _check_object(eyes: Array[Image]) -> void:
	var c: Array = cases[at]
	var share := []
	for i in 2:
		var a := eyes[i].get_data()
		var b := bare[i].get_data()
		var n := 0
		for q in range(0, a.size(), 3):
			n += int(maxi(absi(a[q] - b[q]), maxi(absi(a[q + 1] - b[q + 1]), absi(a[q + 2] - b[q + 2]))) > 3)
		share.append(100.0 * n / (SIZE * SIZE))
	U.check("the scene's %s in universe %s, the left eye in it" % [c[0], "A" if c[1] > 0.0 else "B"],
			share[0] > 99.0 and share[1] > 20.0 and share[1] < 80.0, "left eye %.1f %% of the view, right %.1f %%" % share)


func _process(_delta: float) -> bool:
	frames += 1
	if at < 0:
		if frames > 6:
			main.menu.visible = false
			main.hold = true
			_objects()
			at = 0
			frames = 0
			_arrange()
		return false
	if frames < WAIT:
		return false
	frames = 0
	var eyes := _eyes()
	if _scene_case():
		if bare.is_empty():
			bare = eyes
			_arrange()
			return false
		_check_object(eyes)
		bare = []
	else:
		_check_body(eyes)
	at += 1
	if at < cases.size():
		_arrange()
		return false
	U.finish(self, hmd)
	return true
