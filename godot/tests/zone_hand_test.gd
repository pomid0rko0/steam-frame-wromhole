extends SceneTree
## A cube or a ball at hand in the curved zone, and one far round the throat, with pixels as fine as the headset's: none of it is missing, and its outline is where it
## should be. Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/zone_hand_test.gd [-- seed [cases [only]]]
## The pictures are pieces of the headset's, as many pixels to a radian: at the coarser ones of the other tests a seam a hundredth of a pixel wide between the cells
## of a body's picture (zone_cell.gdshaderinc) shows once in thousands of pictures, here in every tenth. What a pixel should show the processor says, by the pixel's
## ray in float64 (WormholeSpace.ray) and the body itself.

const U := preload("res://tests/util.gd")
const SIZE := 720
const PIXEL := 7.5e-4                      # rad: the headset's
const CASES := 60
const HAND := 40                           # so many of them at hand. The others where the cylinder meets a fillet, by rays that went round up to TURNS times: a ball there
const TURNS := 12.0                        # had slits a pixel wide, in the game's throat at every length (two pieces of the way meet there, and each said the ray was on the other)
const LENGTHS := [8.0, 80.0]               # m, of the cylinder: the game's, and the menu's longest
const OFF := 0.5                           # pixels: an outline further off is drawn into another pixel
const FAR := 200.0                         # m of a ray that are followed, but for those round the throat: they are to the body and some metres on
const ASKED := 24                          # of an outline's pixels so many are asked about, to either side of it

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var first := 1                             # the seed: a case is made of it and its number
var k := -1
var cases := CASES
var only := -1
var frames := 0
var name := ""
var reach := 0.0                           # m to a body far round the throat, along the way the picture looks
var body := []                             # its centre, its three axes (a ball: none), its radius or half its side
var holes := 0
var asked := 0
var worst := 0.0                           # pixels
var where := []


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	first = int(args[0]) if not args.is_empty() else 1
	if args.size() > 1:
		cases = int(args[1])
	if args.size() > 2:
		only = int(args[2])
	hmd = U.headset(0, 0.0, Vector2i(SIZE, SIZE))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	root.add_child(main)


func _turned() -> Basis:
	return Basis(Quaternion(Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized(), rng.randf() * TAU))


func _arrange() -> void:
	var sp := main.space
	rng.seed = hash([first, k])
	main.menu.visible = false
	main.hold = true
	main.renderer.show_scene(false)
	main.foveation.set_level(Menu.DEFAULT_FOVEATION)
	var at_hand := k < HAND
	main.set_length(LENGTHS[0] if at_hand else LENGTHS[k % 2])
	# the head anywhere in the zone, and the floor is under all of that: nothing hides the body
	var l := rng.randf_range(-1.0, 1.0) * (sp.L if at_hand else minf(sp.L - sp.fillet, 6.0))
	var n := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
	var a := WormholeSpace._normal_to(n)
	var b := n.cross(a)
	var turn := _turned()
	var axes := []
	for v: Vector3 in [turn.x, turn.y, turn.z]:
		axes.append(Vector4(v.x, v.y * a.x + v.z * b.x, v.y * a.y + v.z * b.y, v.y * a.z + v.z * b.z))
	main.viewer.fly_at(l, n, axes, main.camera.transform.origin.y)
	main._face_head()
	# the body, from a face's width before the eyes to an arm's length, and the picture on some of its outline
	var ball := k % 4 == 3
	var size := rng.randf_range(0.08, 0.2)
	var dist := size * sqrt(3.0) + 0.05 + 0.8 * pow(rng.randf(), 2.0)
	var way := Vector3(rng.randf_range(-0.6, 0.6), rng.randf_range(-0.6, 0.6), -1.0).normalized()
	var g := sp.geodesic(l, n, WormholeSpace.combine(axes, way), dist, axes)
	if not at_hand:
		# (along the cylinder a way is a straight line on it unrolled)
		size = rng.randf_range(0.15, 0.35)
		var to_l := signf(rng.randf() - 0.5) * (sp.L - sp.fillet * 0.5 * PI + rng.randf_range(-0.5, 0.5) * size)
		var round_ := rng.randf_range(0.5, TURNS) * TAU
		dist = Vector2(to_l - l, round_ * sp.rho0).length()
		var along := (to_l - l) / dist
		# (the axes of the head: which of its directions goes along the throat, and one across)
		var up_l := Vector3(axes[0].x, axes[1].x, axes[2].x)
		var across := up_l.cross(Vector3(rng.randfn(), rng.randfn(), rng.randfn())).normalized()
		way = along * up_l + sqrt(1.0 - along * along) * across
		var turn_to := Basis.looking_at(way, up_l)
		axes = [WormholeSpace.combine(axes, turn_to.x), WormholeSpace.combine(axes, turn_to.y), WormholeSpace.combine(axes, turn_to.z)]
		main.viewer.fly_at(l, n, axes, main.camera.transform.origin.y)
		main._face_head()
		way = Vector3(0.0, 0.0, -1.0)
		reach = dist
		g = sp.geodesic(l, n, WormholeSpace.combine(axes, way), dist, axes)
	turn = _turned()
	var C := sp.embed(g[0], g[1])
	var e1 := sp.embed_vector(g[0], g[1], WormholeSpace.combine(g[2], turn.x)).normalized()
	var e2 := sp.embed_vector(g[0], g[1], WormholeSpace.combine(g[2], turn.y))
	e2 = (e2 - e2.dot(e1) * e1).normalized()
	var e3 := sp.embed_vector(g[0], g[1], WormholeSpace.combine(g[2], turn.z))
	e3 = (e3 - e3.dot(e1) * e1 - e3.dot(e2) * e2).normalized()
	body = [C, [] if ball else [e1, e2, e3], size]
	var col := PackedVector4Array([Vector4(0.9, 0.0, 0.9, size)])
	if ball:
		main.renderer.set_objects(PackedVector4Array([C]), col)
	else:
		main.renderer.set_objects(PackedVector4Array(), PackedVector4Array(), PackedVector4Array([C]), PackedVector4Array([e1, e2]), col)
	var at := Vector2(way.x, way.y) / -way.z + (Vector2.from_angle(rng.randf() * TAU) * 0.8 * size / dist if at_hand else Vector2.ZERO)
	var half := 0.5 * SIZE * PIXEL
	var f := Vector4(at.x - half, at.x + half, at.y - half, at.y + half)
	hmd.frusta = [f, f] as Array[Vector4]
	name = "case %d: the head at l %.3f, a %s of %.3f m at %.2f m, the cylinder %.0f m long" % [k, l, "ball" if ball else "cube", size, dist, 2.0 * (sp.L - sp.fillet * 0.5 * PI)]


func _next() -> void:
	frames = 0
	k += 1
	while k < cases:
		_arrange()
		# (one that is all out of the zone, seen from in it, is in the floor's texture, as coarse as that)
		if (only < 0 or k == only) and main.renderer.zone_count != Vector2i.ZERO:
			return
		k += 1


## How far off the body the ray of a pixel of eye v passes (below nought: so deep in it), in pixels as wide as they are there. NAN: it is still in the throat
## that far on, and may come to it at any turn after that.
func _off(v: int, at: Vector2) -> float:
	var sp := main.space
	var f: Vector4 = hmd.frusta[v]
	var to := Vector3(lerpf(f.x, f.y, at.x / SIZE), lerpf(f.w, f.z, at.y / SIZE), -1.0).normalized()
	var head := main._head_pose
	var eye: Transform3D = hmd.eyes[v]
	var off := WormholeSpace.combine(head[2], eye.origin)
	var g := sp.geodesic(head[0], head[1], off.normalized(), off.length(), head[2])
	var ray := sp.ray(g[0], g[1], WormholeSpace.combine(g[2], eye.basis * to).normalized(), FAR if k < HAND else 1.05 * reach + 5.0, false, 1e-6)
	var end: Vector4 = ray[0][-1]
	var inside := absf(end.w) < sp.h - 1e-6 or Vector3(end.x, end.y, end.z).length() < sp.Rout
	var best := INF
	for i in ray[0].size() - 1:
		var p: Vector4 = ray[0][i] - body[0]
		var on: Vector4 = ray[0][i + 1] - ray[0][i]
		var t := clampf(-p.dot(on) / maxf(on.length_squared(), 1e-12), 0.0, 1.0)
		var reach: float = 1.8 * body[2]
		var pixel: float = lerpf(ray[1][i], ray[1][i + 1], t) * PIXEL
		if ((p + t * on).length() - reach) / pixel > best:
			continue
		# (along a straight piece how far it is off the body has one lowest point)
		var half := 1.1 * reach / maxf(on.length(), 1e-6)
		var lo := clampf(t - half, 0.0, 1.0)
		var hi := clampf(t + half, 0.0, 1.0)
		for step in 50:
			var u0 := lerpf(lo, hi, 0.382)
			var u1 := lerpf(lo, hi, 0.618)
			if _apart(p + u0 * on) < _apart(p + u1 * on):
				hi = u1
			else:
				lo = u0
		t = 0.5 * (lo + hi)
		best = minf(best, _apart(p + t * on) / (maxf(lerpf(ray[1][i], ray[1][i + 1], t), 0.01) * PIXEL))
	return NAN if inside and best > 0.0 else best


func _apart(p: Vector4) -> float:
	if body[1].is_empty():
		return p.length() - body[2]
	return maxf(absf(p.dot(body[1][0])), maxf(absf(p.dot(body[1][1])), absf(p.dot(body[1][2])))) - body[2]


func _judge(v: int) -> void:
	var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), v)
	img.convert(Image.FORMAT_RGB8)
	var a := img.get_data()
	# the body alone has no green
	var on := PackedByteArray()
	on.resize(SIZE * SIZE)
	for i in SIZE * SIZE:
		on[i] = int(a[3 * i + 1] * 5 < a[3 * i + 2] * 2)
	var edge: Array[int] = []
	var slits: Array[int] = []
	for y in range(2, SIZE - 2):
		for i in range(y * SIZE + 2, y * SIZE + SIZE - 2):
			var by := on[i - 1] + on[i + 1] + on[i - SIZE] + on[i + SIZE]
			if on[i]:
				if by < 4:
					edge.append(i)
			elif by > 0:
				edge.append(i)
				# (It is there to two sides of it: what was missing was a slit, a pixel wide and some long. Far round the throat a slit was finer than a pixel, one of it in some, and
				# between the images of two turns are gaps as wide as those at hand, by the thousand: so there it is to be all round)
				if by == 4 or k < HAND and (on[i - 1] and on[i + 1] or on[i - SIZE] and on[i + SIZE]):
					slits.append(i)
	for i in slits:
		if _off(v, Vector2(i % SIZE + 0.5, i / SIZE + 0.5)) < -OFF:
			holes += 1
			where.append("%s, eye %d, pixel (%d, %d): the body is missing" % [name, v, i % SIZE, i / SIZE])
	# (of images some pixels wide: those of far turns are finer, and there from one pixel to the next a ray goes round the throat by turns more)
	edge = edge.filter(func(i: int) -> bool:
		var near := 0
		for y in range(-2, 3):
			for x in range(-2, 3):
				near += on[i + y * SIZE + x]
		return near >= 9)
	# (far round the throat a pixel's ray takes the processor a second)
	for j in mini(ASKED, edge.size()) if k < HAND else 0:
		var i := edge[rng.randi() % edge.size()]
		var off := _off(v, Vector2(i % SIZE + 0.5, i / SIZE + 0.5)) * (1.0 if on[i] else -1.0)
		if is_nan(off):
			continue
		asked += 1
		worst = maxf(worst, off)
		if off > OFF:
			where.append("%s, eye %d, pixel (%d, %d): its outline is %.2f pixels too far %s" % [name, v, i % SIZE, i / SIZE, off, "out" if on[i] else "in"])


func _process(_delta: float) -> bool:
	frames += 1
	if k < 0:
		if main.renderer._warm == 0 and frames > 6:
			_next()
		return false
	if frames < 4:
		return false
	for v in 2:
		_judge(v)
	_next()
	if k < cases:
		return false
	U.check("no hole in a body at hand", holes == 0, "%d in %d pictures" % [holes, 2 * cases])
	U.check("its outline is where its rays meet it", worst <= OFF, "%d pixels next to it asked, off by %.2f of a pixel at most" % [asked, worst])
	U.check("there was enough of it", asked > 25 * mini(cases, HAND), "%d" % asked)
	for w: String in where.slice(0, int(OS.get_environment("SAY")) if OS.get_environment("SAY") else 12):
		print("    ", w)
	U.finish(self, hmd)
	return true
