extends SceneTree
## The gravity view's field lines (Renderer.line_chunks: what is drawn) at any height and length of the
## throat: no picture, exit status 1 on any failure:
##   godot --path . --headless --xr-mode off -s res://tests/lines_test.gd
## The throat's centre goes from 15 m over the floor to 15 m under it and its cylinder from none to 80 m.
## 1. Every line is there, with its arrows, wherever the throat stands. All start at one height, the same over the floor and
##    over the throat's centre, whichever is higher: they stand over whoever is on the floor and over the
##    throat. They end on the floor or at the point in the throat's middle without gravity. All the way they
##    keep to the field, their strips' two edges lie across it and their arrows point down it.
## 2. From one height or length to the next nothing comes or goes at once: what is higher over the floor
##    and further under the lines' top than the throat moved is there before and after.
## Near the heights where the floor meets the zone, the throat and the centre, also a menu's step (LiftRow) apart.
## The lines against an independent solution of the field, and their picture: tools/compare/field.py, view.py.

const U := preload("res://tests/util.gd")
const THROAT := [3.0, 5.0, 1.0]         # main.gd's
const OWNERS := 2.5227                  # m: the length and the height that issue #401 was seen at
const LOWERED := -5.64
const TOP := 6.0                        # m over the floor and over the centre: 11 m over the floor at the app's start
const LINES := 15                       # in each universe, a metre apart
const ASIDE := 0.001                    # m off the field: a line is 60 times as wide
const TURNED := 0.01                    # rad an arrow off it, and
const TILTED := 0.2                     # a cosine: a strip's edges, drawn flat between points 0.2 m apart (both as tools/compare/field.py's)
const EXACT := 1e-4                     # m a line's top and end may be off: single precision and the search for the floor
const NEAR := 0.02                      # m a line may be aside of the one before, besides what the throat moved


func _initialize() -> void:
	var heights := range(30, -31, -1).map(func(k: int) -> float: return 0.5 * k)
	for cyl: float in [0.0, OWNERS, 80.0]:
		_sweep("the centre from 15 m over the floor to 15 m under it, the cylinder %.1f m" % cyl,
				heights.map(func(lift: float) -> Vector2: return Vector2(lift, cyl)))
	var steps := []
	for at: float in [4.0, 3.0, 0.0, -3.0, -4.0, -6.0]:
		steps.append_array([Vector2(at + 0.01, 8.0), Vector2(at - 0.01, 8.0)])
	_sweep("where the floor meets the zone, the throat and its centre", steps, 2)
	for lift: float in [5.0, -2.0, LOWERED]:
		_sweep("the cylinder from none to 80 m, the centre at %.2f m" % lift,
				range(0, 81, 2).map(func(cyl: int) -> Vector2: return Vector2(lift, cyl)))
	_sweep("far over the floor and under it", [Vector2(70.0, 8.0), Vector2(40.0, 8.0), Vector2(-40.0, 8.0)], 1)
	U.finish(self)


## The lines at each of throats (the centre's height, the cylinder's length), and what changes from each to
## the next, in runs of so many (0: all of them one run).
func _sweep(what: String, throats: Array, run := 0) -> void:
	var before: WormholeSpace
	var had := {}
	var fewest := INF
	var off := 0.0
	var under := 0.0
	var wild := 0
	var heads := Vector3i.ZERO           # arrows: drawn, and the fewest and the most that the lines' lengths ask for
	var compared := false
	var end := 0.0
	var aside := 0.0
	var turned := 0.0
	var tilted := 0.0
	var gone := -INF
	var worst := ""
	for k in throats.size():
		var sp := WormholeSpace.new(THROAT[0], THROAT[1], THROAT[2], throats[k].x)
		sp.set_length(throats[k].y)
		var top := maxf(sp.lift, 0.0) + TOP
		var chunks := Renderer.line_chunks(sp)
		var lines := _lines(sp, chunks)
		var ways := _ways(sp, chunks)
		for x: float in chunks["in"] + chunks.data:
			wild += 0 if is_finite(x) else 1
		heads.x += ways[2]
		turned = U.worst(turned, ways[0])
		tilted = U.worst(tilted, ways[1])
		fewest = minf(fewest, lines.size())
		for key: Vector2i in lines:
			var pts: PackedVector2Array = lines[key]
			off = U.worst(off, absf(_height(sp, pts[0]) - top))
			# (on the floor or at the place without gravity itself: deep in a long throat there is next to none anywhere)
			end = U.worst(end, minf(absf(_height(sp, pts[-1])), Vector2(pts[-1].x, sp.r(pts[-1].x) * sin(pts[-1].y)).length()))
			# (r² f')' = 2 f makes r² f' sin² a constant along a field line. Its signed root is the line's offset
			# from the axis far from the throat, and grows by |∇φ| / √f' a metre across the line.
			var rr := Vector2(key.y, top - sp.lift).length()
			var offset := key.y * sqrt(1.0 - 2.0 * sp.grav_beta / (rr * rr * rr))
			var length := 0.0
			for i in range(1, pts.size()):
				length += _flat(sp, pts[i - 1], pts[i]).length()
			heads.y += roundi(length / Renderer.ARROW_GAP - 0.01)
			heads.z += roundi(length / Renderer.ARROW_GAP + 0.01)
			for p in pts:
				under = U.worst(under, -_height(sp, p))
				var root := sqrt(absf(sp.gravity_f(p.x)[1]))
				var grows := sp.potential_grad(p.x, _n(p)).length()
				aside = U.worst(aside, absf(sp.r(p.x) * root * sin(p.y) - offset) * root / grows if grows > 0.0 else absf(sin(p.y)))
		if before != null and (run == 0 or k % run > 0):
			compared = true
			var moved := maxf(absf(sp.lift - before.lift), absf(sp.Lc - before.Lc))
			for q: Array in [[before, had, sp, lines], [sp, lines, before, had]]:
				var more := _missing(q[0], q[1], q[2], q[3], moved) - moved
				if more > gone:
					gone = more
					worst = ", worst between the centre at %.2f m, %.1f m long and %.2f m, %.1f m" % [q[0].lift, 2.0 * q[0].Lc, q[2].lift, 2.0 * q[2].Lc]
		before = sp
		had = lines
	U.check(what + ": every line is there, from one height over the floor and the throat to the floor or the point without gravity",
			fewest == 2 * LINES and off < EXACT and under < EXACT and end < EXACT and wild == 0,
			"%d lines at least, tops within %.5f m, ends within %.5f, %d numbers not finite" % [fewest, off, end, wild])
	U.check(what + ": an arrow every metre of them", heads.x >= heads.y and heads.x <= heads.z and heads.x > 0, "%d, must be %d to %d" % [heads.x, heads.y, heads.z])
	U.check(what + ": along the field", aside < ASIDE and turned < TURNED and tilted < TILTED,
			"%.4f m aside at most, an arrow %.4f rad, a strip's edges %.3f from straight across" % [aside, turned, tilted])
	if compared:
		U.check(what + ": nothing comes or goes at once", gone < NEAR, "%.4f m further aside than the throat moved, at most%s" % [gone, worst])


## The drawn lines: {(universe, m across at the top): their middles, (l, angle from straight up), top to bottom}.
func _lines(sp: WormholeSpace, chunks: Dictionary) -> Dictionary:
	var v: PackedFloat32Array = chunks["in"]
	var out := {}
	var pts := PackedVector2Array()
	for c: int in chunks.n:
		for i in Renderer.LINE_STEPS + 1:
			var a := 4 * (c * Renderer.LINE_CV + 2 * i)
			var p := Vector2(0.5 * (v[a] + v[a + 4]), 0.5 * (atan2(v[a + 1], v[a + 2]) + atan2(v[a + 5], v[a + 6])))
			if i == 0 and (pts.is_empty() or pts[-1].distance_to(p) > 1e-4):
				_keep(sp, out, pts)
				pts = PackedVector2Array()
			if pts.is_empty() or pts[-1].distance_to(p) > 1e-7:       # (a short chunk repeats its last)
				pts.append(p)
	_keep(sp, out, pts)
	return out


func _keep(sp: WormholeSpace, out: Dictionary, pts: PackedVector2Array) -> void:
	if not pts.is_empty():
		out[Vector2i(int(signf(pts[0].x)), roundi(sp.r(pts[0].x) * sin(pts[0].y)))] = pts


## How far any arrow of the lines points off the field, rad, the most of a cosine between the field and the way from
## one edge of a strip to the other, and how many arrows there are.
func _ways(sp: WormholeSpace, chunks: Dictionary) -> Array:
	var v: PackedFloat32Array = chunks["in"]
	var turned := 0.0
	var tilted := 0.0
	var arrows := 0
	for c: int in chunks.n:
		var at := []
		for k in Renderer.LINE_CV:
			var a := 4 * (c * Renderer.LINE_CV + k)
			at.append(Vector2(v[a], atan2(v[a + 1], v[a + 2])))
		for i in Renderer.LINE_STEPS + 1:
			var way := _down(sp, 0.5 * (at[2 * i] + at[2 * i + 1]))
			tilted = U.worst(tilted, absf(_flat(sp, at[2 * i], at[2 * i + 1]).normalized().dot(way)))
		for i in Renderer.LINE_ARROWS:
			var tip: Vector2 = at[2 * (Renderer.LINE_STEPS + 1) + 3 * i]
			var base: Vector2 = 0.5 * (at[2 * (Renderer.LINE_STEPS + 1) + 3 * i + 1] + at[2 * (Renderer.LINE_STEPS + 1) + 3 * i + 2])
			if tip != base:            # (else none here)
				arrows += 1
				turned = U.worst(turned, absf(_flat(sp, base, tip).angle_to(_down(sp, 0.5 * (tip + base)))))
	return [turned, tilted, arrows]


## Which way the field points at p, along l and round the centre: a unit vector, or none where there is no gravity.
func _down(sp: WormholeSpace, p: Vector2) -> Vector2:
	var up := sp.potential_grad(p.x, _n(p))
	return -Vector2(up.x, up.z * cos(p.y) - up.w * sin(p.y)).normalized()


## From u to w, m along l and round the centre, as flat as the space is between them.
func _flat(sp: WormholeSpace, u: Vector2, w: Vector2) -> Vector2:
	return (w - u) * Vector2(1.0, sp.r(0.5 * (u.x + w.x)))


## How far the lines `there` of the throat b are from what `here` has of the throat a, m, but for what is so near the floor
## or the lines' top that the move alone may take it.
func _missing(a: WormholeSpace, here: Dictionary, b: WormholeSpace, there: Dictionary, moved: float) -> float:
	var far := 0.0
	var top := maxf(b.lift, 0.0) + TOP - moved
	for key: Vector2i in here:
		var pts: PackedVector2Array = there.get(key, PackedVector2Array())
		var j := 1
		for p: Vector2 in here[key]:
			# the same place of the space, whose cylinder may have another length: its height there
			var q := Vector2(b.carried_l(p.x, a.Lc), p.y)
			if minf(_height(a, p), _height(b, q)) < moved + NEAR or _height(b, q) > top:
				continue
			# both go down the field: the nearest piece is never before the last one's
			var near := INF
			while j < pts.size():
				var d := _aside(b, q, pts[j - 1], pts[j])
				if d > near:
					break
				near = d
				j += 1
			j = maxi(j - 1, 1)
			far = maxf(far, near)
	return far


## How far q is from the piece of a line between u and w, all (l, angle), as flat as the space is at q.
func _aside(sp: WormholeSpace, q: Vector2, u: Vector2, w: Vector2) -> float:
	var flat := Vector2(1.0, sp.r(q.x))
	return Geometry2D.get_closest_point_to_segment(q * flat, u * flat, w * flat).distance_to(q * flat)


func _n(p: Vector2) -> Vector3:
	return Vector3(0.0, sin(p.y), cos(p.y))


func _height(sp: WormholeSpace, p: Vector2) -> float:
	return sp.height(p.x, _n(p))
