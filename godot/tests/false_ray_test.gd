extends SceneTree
## One ray that hits what is not there (FalseRay) is found by the watch of the flight, wherever it is: in pictures of the flight, a texel of
## foveation's texture at random, sharp or coarse, is given a body's colour. The CPU (WormholeSpace.ray, float64) says whether the ray of
## that place passes a body, if only behind something; where it passes none by FREE, the watch has to tell of that texel, and of
## nothing else in the picture; and it tells of none without it.
## Then the numbers by which the rays find the bodies are spoiled as in zone_black_test.gd, and rays hit and miss by themselves: where that puts
## a body's colour well away from the bodies of the whole picture, on a ray that passes none by the CPU's count either (one may be there behind the
## floor), the watch has to tell of it.
##   godot --path . --resolution 160x90 -s res://tests/false_ray_test.gd [-- seed]

const U := preload("res://tests/util.gd")
const Black := preload("res://tests/zone_black_test.gd")
const KINDS := ["ways absurd", "their lengths absurd", "their lengths below nought"]      # of zone_black_test.gd's: rays miss by the others
const SPOILED := 2801           # of the pictures one in so many is drawn with each kind of damage, without foveation: a texel is a pixel, or two pictures are hard to compare
const AWAY := 4                 # pixels: well away
const SIZE := 512
const EACH := 3                 # false rays in a picture
const EVERY := 797              # of the flight's pictures one in so many: some 45
const FREE := 0.01              # rad: some five of this picture's pixels
const FAR := 300.0              # m: the CPU goes no further

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var flight: BenchPixels
var told := {}                  # picture -> [stray pixels left, right, holes, what is told]


func _initialize() -> void:
	hmd = U.headset(1, -12.0, Vector2i(SIZE, SIZE))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)
	var args := OS.get_cmdline_user_args()
	rng.seed = int(args[0]) if not args.is_empty() else 74
	var d := Driver.new()       # after main's own work of the frame
	d.each = _each
	main.add_child(d)


class Driver extends Node:
	var each: Callable
	func _process(_delta: float) -> void:
		each.call()


var frames := 0
var k := -1
var n := {"free": 0, "found": 0, "at a body": 0}
var bad := []
var clean := 0
var asked := {}                 # id -> [picture, eye, pixel]


func _each() -> void:
	frames += 1
	if landed:
		return
	if spoil:
		_spoiled()
		return
	if frames == 8:
		main.hold = true
		flight = BenchPixels.new()
		main.bench.pixels = flight
		flight.begin(main.bench)
		flight._begin(PixelWatch.WHOLE)
		flight._proof = BenchPixels.PROOF.size()
		flight.watch.report = func(c: PackedInt32Array) -> void: told[c[PixelWatch.ID]] = c
	if frames < 24:
		if flight:
			flight.watch.step()
			flight.watch.id = -1000
		return
	k += 1
	var pictures := BenchPixels.ROUNDS.size() * roundi(BenchPixels.ROUND / BenchPixels.DT) / EVERY
	if k < pictures * (EACH + 1):
		flight.show(k / (EACH + 1) * EVERY)
		pose = main._head_pose
		flight.watch.id = k
		flight.astray.eye = -1
		if k % (EACH + 1) > 0:
			var v := k % 2
			var at := Vector2(rng.randf(), rng.randf()) * SIZE
			flight.astray.eye = v
			flight.astray.at = at
			asked[k] = [k / (EACH + 1) * EVERY, v, at, _off(v, at)]
		return
	flight.astray.eye = -1
	flight.watch.id = -1000
	if k < pictures * (EACH + 1) + 12:
		return
	for i in pictures * (EACH + 1):
		var c: PackedInt32Array = told.get(i, PackedInt32Array())
		if c.is_empty():
			bad.append("picture %d was not judged" % i)
			continue
		var stray := c.slice(PixelWatch.STRAY_L, PixelWatch.STRAY_L + 2)
		if not asked.has(i):
			if stray[0] + stray[1] + c[PixelWatch.HOLE_L] + c[PixelWatch.HOLE_R] > 0:
				bad.append("picture %d: %s %s" % [i / (EACH + 1) * EVERY, BenchPixels._told(c, false), BenchPixels._told(c, true)])
			else:
				clean += 1
			continue
		var a: Array = asked[i]
		if a[3] < FREE:
			n["at a body"] += 1
			continue
		n.free += 1
		if stray[1 - a[1]] > 0:
			bad.append("picture %d: one in eye %d is seen in the other: %s" % [a[0], a[1], BenchPixels._told(c, false)])
		if stray[a[1]] > 0:
			n.found += 1
		else:
			bad.append("picture %d, eye %d, pixel %s, %.4f rad off a body: unseen" % [a[0], a[1], a[2], a[3]])
	U.check("nothing is told of a picture as it is", clean == pictures, "%d of %d" % [clean, pictures])
	U.check("one ray that hits what is not there is found", n.found >= 0.99 * n.free and n.free > pictures, "%s; %s" % [n, "; ".join(bad.slice(0, 6))])
	spoil = Black.Spoil.new(main.foveation)
	main.foveation.worked_out = spoil.run
	main.foveation.set_level(0)


var spoil: Black.Spoil
var at_ := -1                   # of the spoiled pictures
var whole := []                 # the picture as it is, both eyes
var damaged := []               # [the frame's id, eye, kind, a pixel of a body's colour where none is]
var landing := 0                # frames for the last counts to come
var landed := false
var pose := []                  # the head's in the picture asked about: main works its own out again before the next


## By turns a picture as it is and with each kind of damage; looked at three frames on, when it is in the texture. Which numbers are spoiled hangs on the
## order the GPU came to them in, other each frame: so what is told has to be of the very frame looked at.
func _spoiled() -> void:
	var kinds: Array = [[]] + KINDS.map(func(name: String) -> Array: return Black.KINDS[name])
	if landing > 0:
		landing -= 1
		if landing == 0:
			_verdict()
		return
	at_ += 1
	const WAIT := 3
	var i := at_ / WAIT
	if at_ % WAIT == 0:
		if i > 0:
			_compare((i - 1) % kinds.size() - 1)
		if i / kinds.size() * SPOILED >= BenchPixels.ROUNDS.size() * roundi(BenchPixels.ROUND / BenchPixels.DT):
			landing = 12
			flight.watch.id = -1000
			return
	flight.show(i / kinds.size() * SPOILED)
	pose = main._head_pose
	main.foveation.set_level(0)
	spoil.kind = kinds[i % kinds.size()]
	spoil.seed_ = i
	flight.watch.id = 5000 + at_


func _compare(kind: int) -> void:
	var now := []
	for e in 2:
		var img: Image = RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), e)
		img.convert(Image.FORMAT_RGB8)
		now.append(img)
	if kind < 0:
		whole = now
		return
	for e in 2:
		var new_ := _new_bodies(whole[e], now[e])
		# some of them, from all over
		for i in range(0, new_.size(), maxi(new_.size() / 8, 1)):
			if _off(e, new_[i]) >= FREE:
				damaged.append([5000 + at_ - 1, e, KINDS[kind], new_[i]])
				break


func _verdict() -> void:
	for name: String in KINDS:
		var all := damaged.filter(func(d: Array) -> bool: return d[2] == name)
		var unseen := all.filter(func(d: Array) -> bool: return not told.has(d[0]) or told[d[0]][PixelWatch.STRAY_L + d[1]] == 0)
		U.check("%s: rays hit what is not there, and it is told of" % name, unseen.is_empty(), "%d of %d eyes' pictures; unseen %s" % [all.size() - unseen.size(), all.size(), unseen])
	U.check("rays did hit what is not there", damaged.size() > 5, "in %d eyes' pictures" % damaged.size())
	main.foveation.worked_out = Callable()
	spoil.free_shaders()
	flight.stop()
	landed = true
	for i in 12:
		await process_frame         # counts still on their way have someone to come to
	U.finish(self, hmd)


## The pixels of a body's colour in b with none in a within AWAY of them.
func _new_bodies(a: Image, b: Image) -> PackedVector2Array:
	var blue := func(img: Image) -> PackedByteArray:
		var px := img.get_data()
		var out := PackedByteArray()
		out.resize(px.size() / 3)
		for i in out.size():
			out[i] = int(px[3 * i + 2] > 10 and px[3 * i + 2] > 5 * maxi(px[3 * i], px[3 * i + 1]) or px[3 * i] > 10 and px[3 * i] > 5 * maxi(px[3 * i + 1], px[3 * i + 2]))
		return out
	var was: PackedByteArray = blue.call(a)
	var is_: PackedByteArray = blue.call(b)
	var out := PackedVector2Array()
	for i in is_.size():
		if is_[i] == 0 or was[i] == 1:
			continue
		var x := i % SIZE
		var y := i / SIZE
		var near := false
		for v in range(maxi(y - AWAY, 0), mini(y + AWAY + 1, SIZE)):
			for u in range(maxi(x - AWAY, 0), mini(x + AWAY + 1, SIZE)):
				near = near or was[v * SIZE + u] == 1
		if not near:
			out.append(Vector2(x + 0.5, y + 0.5))
	return out


## How far off a pixel's ray the nearest body is, rad at least: metres by how far on they are, or by how fast rays about it part there.
func _off(v: int, px: Vector2) -> float:
	var sp := main.space
	var hp: Array = pose
	var view := XRServer.primary_interface.get_transform_for_view(v, Transform3D.IDENTITY)
	var eye := BenchPixels._from_head(sp, hp, hp[2], view.origin - main.camera.transform.origin)
	var wide := main.renderer.frustum(v)
	var to := func(p: Vector2) -> Vector3: return Vector3(lerpf(wide.x, wide.y, p.x / SIZE), lerpf(wide.w, wide.z, p.y / SIZE), -1.0).normalized()
	var d: Vector3 = to.call(px)
	var least := INF
	# the ray and some about it: free of bodies only if all are
	var a := d.cross(Vector3.UP).normalized()
	for j in 9:
		var e := d if j == 0 else (d + a.rotated(d, TAU * j / 8.0) * FREE).normalized()
		var ray := sp.ray(eye[0], eye[1], WormholeSpace.combine(hp[2], view.basis * e).normalized(), FAR, false, 1e-3)
		for b: Array in flight.judge._bodies:
			var reach: float = b[3] * (1.0 if b[2].is_empty() else 1.7320508)
			for i in ray[0].size() - 1:
				var p: Vector4 = ray[0][i]
				var way: Vector4 = ray[0][i + 1] - p
				var t := clampf((b[0] - p).dot(way) / maxf(way.length_squared(), 1e-12), 0.0, 1.0)
				var s: float = lerpf(ray[1][i], ray[1][i + 1], t)
				least = minf(least, ((p + t * way).distance_to(b[0]) - reach) / maxf(s, 0.1) if j == 0 else (0.0 if (p + t * way).distance_to(b[0]) < reach else INF))
	return maxf(least, 0.0)
