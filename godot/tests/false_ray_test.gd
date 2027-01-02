extends SceneTree
## One ray that hits what is not there (FalseRay) is found by the watch of the flight, wherever it is: in pictures of the flight, a texel of
## foveation's texture at random, sharp or coarse, or a pixel is given a body's colour. The CPU (WormholeSpace.ray, float64) says whether the ray of
## that place passes a body, if only behind something; where it passes none by FREE, the watch has to tell of that very place, and of
## nothing else in the picture; and it tells of none without it. So is a pixel by the very edge of a body in the zone, wherever the eyes look.
## The lenses hide a part of each picture, as the headset's do (Util.lens_mask): of a texel that is all under it nobody is told, for nobody sees it.
## Then the numbers by which the pixels find the bodies in the zone are spoiled by zone_black_test.gd's Spoil, and rays hit and miss by themselves: where that puts
## a body's colour well away from the bodies of the whole picture, on a ray that passes none by the CPU's count either (one may be there behind the
## floor), the watch has to tell of it.
##   godot --path . --resolution 160x90 -s res://tests/false_ray_test.gd [-- seed]

const U := preload("res://tests/util.gd")
const Black := preload("res://tests/zone_black_test.gd")
# what is spoiled, as in zone_black_test.gd's KINDS, by numbers that might be true: by those no way ever has (1e30, no number) the bodies lose pieces, and nothing is where none is
const KINDS := {"ways elsewhere": ["_near_ways", 7, 3.0, null], "their lengths below nought": ["_near_ways", 7, null, -1.0], "what the pixels read elsewhere": ["_ways", 11, 3.0, null]}
const SPOILED := 4153           # of the pictures one in so many is drawn with each kind of damage
const AWAY := 4                 # pixels: well away
const SIZE := 512
const EACH := 5                 # false rays in a picture: two texels, two pixels, and a pixel by a body's edge
const BY := Vector2(1.0, 3.0)   # so far off it, in pixels
const TRIES := 60               # an eye
const LENS := 1.05              # m a metre ahead: what the lenses show, all but a quarter of the picture hidden
const EVERY := 1597             # of the flight's pictures one in so many: some 24
const FREE := 0.01              # rad: some five of this picture's pixels
const FAR := 3000.0             # m: the CPU goes no further. By 300 it took a pixel for free whose ray came by a cube after 395, where a pixel is metres wide and the watch says nothing of it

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
var n := {"free": [0, 0, 0], "found": [0, 0, 0], "at a body, or not sure to be judged": 0, "under the lenses": 0, "told of there": 0}      # by FalseRay's kind, by a body's edge last
var bad := []
var clean := 0
var asked := {}                 # id -> [picture, eye, pixel, how far off a body, FalseRay's kind, whether it is by a body's edge, the picture as it is, Foveation.fovea]


func _each() -> void:
	frames += 1
	if landed:
		return
	if spoil:
		_spoiled()
		return
	if frames == 8:
		var mask := U.lens_mask()
		main.camera.add_child(mask)
		U.lenses_hide(main, mask, LENS)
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
			flight.watch.learn = frames >= 18 and frames < 21
		return
	k += 1
	if asked.has(k - 1):
		asked[k - 1].append(main.foveation.fovea.duplicate())     # as it was drawn
	pixel = (main.renderer.frustum(0).y - main.renderer.frustum(0).x) / SIZE
	var pictures := BenchPixels.ROUNDS.size() * roundi(BenchPixels.ROUND / BenchPixels.DT) / EVERY
	if k < pictures * (EACH + 1):
		var which := k % (EACH + 1)
		if which == 1:
			whole = _drawn()        # the picture as it is, drawn just now
		flight.show(k / (EACH + 1) * EVERY)
		pose = main._head_pose
		flight.watch.id = k
		flight.astray.none()
		if which > 0:
			var v := rng.randi() % 2
			var by := which == EACH
			var at := Vector2(rng.randf(), rng.randf()) * SIZE
			if by:
				at = _by_a_body(v)
				if at == Vector2.INF:
					v = 1 - v
					at = _by_a_body(v)
			if at != Vector2.INF:
				var kind := FalseRay.TEXEL if which < 3 else FalseRay.PIXEL
				flight.astray.put(kind, v, at)
				var off := _off(v, at, BY.x * pixel if by else FREE)
				asked[k] = [k / (EACH + 1) * EVERY, v, at, off[0] if off[2] < PixelWatch.WIDE else 0.0, kind, by, whole[v]]
			else:
				flight.watch.id = -1000
		return
	flight.astray.none()
	flight.watch.id = -1000
	if k < pictures * (EACH + 1) + 12:
		return
	for i in pictures * (EACH + 1):
		if i % (EACH + 1) > 0 and not asked.has(i):
			continue                # no such pixel in that picture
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
		if a[3] < FREE and not a[5]:
			n["at a body, or not sure to be judged"] += 1
			continue
		if a[4] == FalseRay.TEXEL:
			var seen := _seen(a)
			if seen != Seen.YES:
				n["under the lenses"] += int(seen == Seen.NO)
				n["told of there"] += int(seen == Seen.NO and stray[0] + stray[1] > 0)
				continue
		var of: int = a[4] + int(a[5])
		n.free[of] += 1
		if _there(c, a) and stray[1 - a[1]] + c[PixelWatch.HOLE_L] + c[PixelWatch.HOLE_R] == 0 and (a[4] == FalseRay.TEXEL or stray[a[1]] == 1):
			n.found[of] += 1
		else:
			bad.append("picture %d, eye %d, %s at %s, %.4f rad off a body; not judged %s, %d pixels told of: %s %s" % [a[0], a[1], ["texel", "pixel"][a[4]], a[2], a[3], c.slice(PixelWatch.LOOSE_L, PixelWatch.LOOSE_L + 2), c[PixelWatch.TOLD],
					BenchPixels._told(c, false), BenchPixels._told(c, true)])
	U.check("nothing is told of a picture as it is", clean == pictures, "%d of %d" % [clean, pictures])
	for of in 3:
		U.check("one %s that hits what is not there is found" % ["texel", "pixel", "pixel by a body's edge"][of], n.found[of] == n.free[of] and n.free[of] >= pictures / 2,
				"%s; %s" % [n, "; ".join(bad.slice(0, 6))])
	U.check("of a texel under the lenses nothing is told", n["told of there"] == 0 and n["under the lenses"] >= 4, str(n))
	spoil = Black.Spoil.new(main.foveation)
	main.foveation.worked_out = spoil.run


## How wide a texel is at a pixel, in pixels.
func _texel(a: Array, on: Vector2) -> float:
	var fovea: PackedFloat32Array = a[7].slice(4 * a[1], 4 * a[1] + 4)
	return Vector2(1.0, fovea[3] * maxf(on.distance_to(Vector2(fovea[0], fovea[1])) - fovea[2], 0.0)).length()


enum Seen {NO, PART, YES}


## Whether the lenses show the texel of the false ray: they do the very pixel it was asked for; or nothing within two texels of there.
func _seen(a: Array) -> Seen:
	var img: Image = a[6]
	var at := Vector2i(a[2])
	if img.get_pixelv(at) != Color.BLACK:
		return Seen.YES
	var far := ceili(2.0 * _texel(a, a[2]))
	for y in range(maxi(at.y - far, 0), mini(at.y + far + 1, SIZE)):
		for x in range(maxi(at.x - far, 0), mini(at.x + far + 1, SIZE)):
			if img.get_pixel(x, y) != Color.BLACK:
				return Seen.PART
	return Seen.NO


## Whether the watch tells of one where the false one was put: the pixel itself, or a texel no farther than it is wide.
func _there(c: PackedInt32Array, a: Array) -> bool:
	for t: Array in BenchPixels._tells(c):
		var on: Vector2 = t[2]
		if on == (a[2] as Vector2).floor() + 0.5 * Vector2.ONE if a[4] == FalseRay.PIXEL else (t[0] as String).ends_with("texel") and on.distance_to(a[2]) <= 1.5 * _texel(a, on):
			return true
	return false


var spoil: Black.Spoil
var at_ := -1                   # of the spoiled pictures
var whole := []                 # the picture as it is, both eyes
var damaged := []               # [the frame's id, eye, kind, a pixel of a body's colour where none is]
var landing := 0                # frames for the last counts to come
var landed := false
var pixel := 0.0                # rad: a pixel's width in the middle
var pose := []                  # the head's in the picture asked about: main works its own out again before the next


## By turns a picture as it is and with each kind of damage; looked at three frames on, when it is in the texture. Which numbers are spoiled hangs on the
## order the GPU came to them in, other each frame: so what is told has to be of the very frame looked at.
func _spoiled() -> void:
	var kinds: Array = [[]] + KINDS.values()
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
	spoil.kind = kinds[i % kinds.size()]
	spoil.seed_ = i
	flight.watch.id = 5000 + at_


func _compare(kind: int) -> void:
	var now := _drawn()
	if kind < 0:
		whole = now
		return
	for e in 2:
		var new_ := _new_bodies(whole[e], now[e])
		# some of them, from all over
		for i in range(0, new_.size(), maxi(new_.size() / 24, 1)):
			var off := _off(e, new_[i])
			if off[0] >= FREE and off[3] < PixelWatch.WIDE:
				damaged.append([5000 + at_ - 1, e, KINDS.keys()[kind], new_[i]])
				break


func _verdict() -> void:
	for name: String in KINDS:
		var all := damaged.filter(func(d: Array) -> bool: return d[2] == name)
		var unseen := all.filter(func(d: Array) -> bool: return not told.has(d[0]) or told[d[0]][PixelWatch.STRAY_L + d[1]] == 0)
		U.check("%s: rays hit what is not there, and it is told of" % name, not all.is_empty() and unseen.is_empty(), "%d of %d eyes' pictures; unseen %s" % [all.size() - unseen.size(), all.size(), unseen])
	U.check("rays did hit what is not there", damaged.size() > 15, "in %d eyes' pictures" % damaged.size())
	main.foveation.worked_out = Callable()
	spoil.free_shaders()
	flight.stop()
	landed = true
	for i in 12:
		await process_frame         # counts still on their way have someone to come to
	U.finish(self, hmd)


## The last picture drawn, both eyes.
func _drawn() -> Array:
	return range(2).map(func(e: int) -> Image:
			var img: Image = RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), e)
			img.convert(Image.FORMAT_RGB8)
			return img)


## 1 for each pixel of a body's colour.
static func _coloured(img: Image) -> PackedByteArray:
	var px := img.get_data()
	var out := PackedByteArray()
	out.resize(px.size() / 3)
	for i in out.size():
		out[i] = int(px[3 * i + 2] > 10 and px[3 * i + 2] > 5 * maxi(px[3 * i], px[3 * i + 1]) or px[3 * i] > 10 and px[3 * i] > 5 * maxi(px[3 * i + 1], px[3 * i + 2]))
	return out


## A pixel of eye v that is BY off a body in the zone, by the CPU's count, and far from all others; INF: none found.
func _by_a_body(v: int) -> Vector2:
	var there := _coloured(whole[v])
	var some := []
	for i in there.size():
		var x := i % SIZE
		var y := i / SIZE
		if there[i] == 0 and x > 1 and x < SIZE - 2 and y > 1 and y < SIZE - 2 and there[i - 1] + there[i + 1] + there[i - SIZE] + there[i + SIZE] == 0 \
				and there[i - 2] + there[i + 2] + there[i - 2 * SIZE] + there[i + 2 * SIZE] > 0:
			some.append(Vector2(x + 0.5, y + 0.5))
	for _i in mini(TRIES, some.size()):
		var at: Vector2 = some[rng.randi() % some.size()]
		var off := _off(v, at, BY.x * pixel)
		if off[0] >= BY.x * pixel and off[0] <= BY.y * pixel and off[1] > 2.0 * FREE and off[2] < PixelWatch.WIDE:
			return at
	return Vector2.INF


## The pixels of a body's colour in b with none in a within AWAY of them.
func _new_bodies(a: Image, b: Image) -> PackedVector2Array:
	var was := _coloured(a)
	var is_ := _coloured(b)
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


## How far off a pixel's ray the nearest body is, rad at least: metres by how far on they are, or by how fast rays about it part there. (Round the throat's
## narrowest place they part so fast that a body's whole image is thinner than a pixel: a ray that shows it there is no false one)
## about: rad, how far about it the others are. Then the same of the bodies out of the zone; and how wide the pixel is, m, at the
## most: where it passes a body by 2 FREE, and anywhere on its way through the zone. Only one narrower than PixelWatch.WIDE is sure to be judged.
func _off(v: int, px: Vector2, about := FREE) -> Array:
	var sp := main.space
	var hp: Array = pose
	var view := XRServer.primary_interface.get_transform_for_view(v, Transform3D.IDENTITY)
	var eye := BenchPixels._from_head(sp, hp, hp[2], view.origin - main.camera.transform.origin)
	var wide := main.renderer.frustum(v)
	var to := func(p: Vector2) -> Vector3: return Vector3(lerpf(wide.x, wide.y, p.x / SIZE), lerpf(wide.w, wide.z, p.y / SIZE), -1.0).normalized()
	var d: Vector3 = to.call(px)
	# the ray and some about it: free of bodies only if all are
	var a := d.cross(Vector3.UP).normalized()
	var rays := range(9).map(func(j: int) -> Array:
			var e := d if j == 0 else (d + a.rotated(d, TAU * j / 8.0) * about).normalized()
			return sp.ray(eye[0], eye[1], WormholeSpace.combine(hp[2], view.basis * e).normalized(), FAR, false, 1e-3))
	var part := PackedFloat32Array()        # at each of the ray's points, m a radian
	part.resize(rays[0][0].size())
	for ray: Array in rays.slice(1):
		var at := 0
		for i in part.size():
			var s: float = rays[0][1][i]
			while at < ray[1].size() - 2 and ray[1][at + 1] < s:
				at += 1
			var there: Vector4 = (ray[0][at] as Vector4).lerp(ray[0][at + 1], clampf(inverse_lerp(ray[1][at], ray[1][at + 1], s), 0.0, 1.0))
			part[i] = maxf(part[i], there.distance_to(rays[0][0][i]) / about)
	var wide_ := 0.0
	for i in part.size():
		if absf(sp.point_of(rays[0][0][i])[0]) < sp.L:
			wide_ = maxf(wide_, part[i] * pixel)
	var least := [INF, INF, 0.0, wide_]
	for j in rays.size():
		var ray: Array = rays[j]
		for b: Array in flight.judge._bodies:
			var reach: float = b[3] * (1.0 if b[2].is_empty() else 1.7320508)
			var near := INF
			var next := 0
			while next < ray[0].size() - 1:
				var i := next
				var p: Vector4 = ray[0][i]
				# (of the rays about it only whether they go through one)
				next = i + 1 if j == 0 else U.piece_to(ray[1], i, p.distance_to(b[0]) - reach)
				var way: Vector4 = ray[0][i + 1] - p
				var t := clampf((b[0] - p).dot(way) / maxf(way.length_squared(), 1e-12), 0.0, 1.0)
				var past := (p + t * way).distance_to(b[0]) - reach
				if j > 0:
					if past < 0.0:
						near = 0.0
						break
					continue
				var rate := lerpf(part[i], part[i + 1], t)
				var off := past / maxf(maxf(lerpf(ray[1][i], ray[1][i + 1], t), rate), 0.1)
				near = minf(near, off)
				if off < 2.0 * FREE:
					least[2] = maxf(least[2], rate * pixel)
			for k in 2 if absf(b[1]) - reach > sp.L else 1:
				least[k] = minf(least[k], maxf(near, 0.0))
	return least
