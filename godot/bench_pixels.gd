class_name BenchPixels
extends RefCounted
## tools/frame.sh run --bench --pixels[=laps]: a flight at the throat and through it with nobody in the
## headset, every picture of both eyes watched (PixelWatch): for pixels nothing in the scene can have, for a body's colour
## where no body is, and for bodies that are not there.
## The flashes of issue #77 were such colours. They lasted a frame and how often they come depends on the GPU, so no still picture
## and no other machine can show that they are gone.
##
## The flight is what #77 was seen in: at the mouth, in the throat and before it, with both hands' balls and a
## cube turning before the eyes, while other balls and cubes come into the curved zone and leave it, all on
## different frames. Each round takes other places, and the rounds of a lap take turns with the length of the throat, the
## foveation, the gravity view and the throat's height over the floor (ROUNDS). A round ends with pictures that have nothing to do with
## one another, by turns: bodies with a corner, an edge, the surface or the centre next to an eye's line to the throat's centre
## (_by_the_axis), where a body's images close into rings; and one red body, near or far, before both eyes with nothing in between (_one_red).
##
## All bodies are blue but that one, in the first flight and the second: PixelWatch knows a body's pixel by its colour, and it is the only change
## to what the game draws. What its rays say is held against rays of the watch's own (RayJudge). Where the floor or a thing of the scene may
## rightly be before a body the watch can't say that it is missing; the red one has to show wherever it is, out in a flat universe too.
##
## A picture depends on its number alone (_scene), not on the clock nor on how the headset lies, so a bad one can be drawn
## again: number k is the flight at k * DT whatever the rate it was drawn at. The laps are flown twice, watched
## each way PixelWatch has. Clean is said of a flight with every picture drawn and judged; one that was not is named.
##
## Before each the watch learns the area the lenses never show, which is black on purpose, and has to
## prove itself on this GPU (PROOF): see a patch whose colour is not a number, a picture without its floor, one ray that hits what is not
## there (FalseRay), in the left eye or the right, foveation's texel, sharp or coarse, or a pixel's own, the balls gone or the cubes, the red body gone.
## Log lines: "pixels: ...", a bad picture as PNG in base64.

const WAYS := ["one pass", "split pass"]    # by PixelWatch.WHOLE, SPLIT
const DT := 1.0 / 72.0          # s of the flight a picture
const ROUND := 48.0             # s of the flight
const APART := 40.0             # s of a round flown, before the pictures by the axis and of the red body
const AXIS_BALLS := 4
const AXIS_CUBES := 10
const RED_POINT := 0.5          # of the red body's size: so far from its middle it is looked for, inside a cube too
const RED_PX := 6.0             # and at least so far from its edge in the picture (pixels), or RED_TEXELS of foveation's there: the edge is
								# blurred. Of a small one only the middle is that far
const RED_TEXELS := 1.5
const RED_FAR := 16.0           # m
const RED_TRIES := 200          # places tried for one that both eyes see whole
const RED_OTHERS := 5           # bodies about it, at most
# a lap, by turns: the cylinder's length (m), foveation's level (-1: the menu's default), the gravity view, the centre over the
# floor (m): at LOW the floor runs through the throat, hides bodies of the zone, and is drawn by other programs
const LOW := 1.5
const ROUNDS := [[8.0, -1, 0, Main.LIFT], [20.19, -1, 0, Main.LIFT], [80.0, -1, 0, Main.LIFT], [8.0, 0, 0, Main.LIFT], [0.0, -1, 0, Main.LIFT],
		[8.0, -1, 0, Main.LIFT], [80.0, 0, 0, Main.LIFT], [8.0, -1, 2, Main.LIFT], [20.19, -1, 0, LOW], [8.0, 0, 0, LOW], [8.0, -1, 1, LOW]]
const PROOF := ["clean", "hidden area", "not a number", "undrawn", "a false ray", "bodies gone", "red body gone"]
enum { CLEAN, HIDDEN, NAN_PATCH, UNDRAWN, FALSE_RAY, GONE, RED_GONE }
const GROUPS := {FALSE_RAY: ["left, a sharp texel", "right, a sharp texel", "left, a coarse texel", "right, a coarse texel", "left, a pixel", "right, a pixel"],
		GONE: ["balls", "cubes"]}  # its frames' by turns
const TURNS := 6                # at most
const PROOF_L := 5.0            # m: the head in the fillet
const FALSE_OFF := 0.05         # rad: so far from every body that ray passes, at least
const HIDDEN_MOST := 0.35       # of an eye's picture: more is not the lenses' corners
const PROOF_FRAMES := 24
const SETTLE := 12              # frames of each not judged: pipelines being made, reads of the one before
const PATIENCE := 240           # frames the last reads may take
const PICTURES := 12            # of the bad ones, in the log
const LINES := 200
const NAN_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled;
uniform float below = -1.0;
void fragment() { ALBEDO = vec3(sqrt(below)); }
"""

var bodies := {"balls": [], "cubes": []}    # what Bench.extras draws
var laps := 1
var stride := 1                 # the flight's pictures drawn: every one, or every stride-th (tests)
var settle := SETTLE            # the PC's readbacks are fewer frames behind (tests)
var proof_frames := PROOF_FRAMES
var watch := PixelWatch.new()
var judge := RayJudge.new()
var astray := FalseRay.new()
var done := false
var failed := ""                # why the watch can't be trusted, "" if it can
var flights: Array[Flight] = [] # what each way saw

var _bench: Bench
var _flight: Flight             # the one now
var _proof := 0                 # PROOF's part, PROOF.size() once flying
var _frame := 0                 # in this part
var _waiting := 0
var _patch: MeshInstance3D
var _red_in_zone := false       # in the picture being made
var _pictures := 0
var _lines := 0
var _round := -1
var _gaze := Vector3.FORWARD    # of the picture: where foveation is told the eyes look
var _lens_mask: Array[PackedVector2Array] = []    # what the lenses hide of the left eye's picture and of the right's: triangles of points a metre ahead of the head
var _awaited := {}              # pictures drawn and not judged yet: number -> [what was drawn, _red_in_zone]


class Flight:
	var way: int
	var seen := []                  # [black left, right, undrawn left, right] of PROOF's parts, the most in a picture
	var proof := {}                 # [PROOF's part, its turn] -> PixelWatch's counts, over its pictures
	var proof_pictures := {}        # PROOF's part -> [left, right]
	var started := 0
	var seconds := 0.0
	var drawn := 0
	var watched := 0
	var black_frames := 0
	var undrawn_frames := 0
	var black_px := 0
	var undrawn_px := 0
	var body := []                  # pixels of a body's colour asked, by ROUNDS' round: [left, right]
	var stray := [0, 0]             # of them, with no body near their ray
	var stray_frames := 0
	var loose := [0, 0]             # of them, not judged: their rays wind round the throat so long that a pixel is as wide there as the bodies
	var far := [0.0, 0.0]           # how far off a body in the zone the farthest of the others is, and off one out of it, pixels
	var inside := []                # pixels asked, by round, that have to show a body
	var hole := [0, 0]              # of them, those that don't
	var hole_frames := 0
	var worst := [0.0, 0.0]         # how far off a body the farthest of the stray pixels told of is, and how deep in one the deepest hole, pixels
	var rays := [0, 0, 0]           # pixels to ask for what their rays pass, those asked, and the most of a picture asked
	var longest := 0.0              # GPU ms, the watch's longest pass
	var work := 0.0                 # and the most work of one, a core's clocks (PixelWatch.clocks)
	var apart := 0.0                # m: Godot's eyes, one from the other, off the headset's
	var marks := [0, 0, 0, 0]       # points where the red body has to be seen: out in a flat universe by the left eye, by the right, in the zone likewise
	var unseen := [0, 0, 0, 0]      # of them, without it
	var unseen_frames := 0

	func bad() -> int:
		return black_frames + undrawn_frames + stray_frames + hole_frames + unseen_frames + int(apart > RayJudge.EYES)


func begin(b: Bench) -> void:
	_bench = b
	var main := b.main
	main.toys.world.balls.clear()
	main.toys.world.cubes.clear()
	main.menu.visible = false       # its panel is dark, and it follows the head
	watch.report = _report
	watch.picture = _picture
	watch.judge = judge
	judge.watch(main)
	astray.watch(main.camera, main.foveation)
	_patch = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(0.04, 0.04)
	_patch.mesh = quad
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = NAN_SHADER
	mat.render_priority = 120
	_patch.material_override = mat
	_patch.position = Vector3(0.0, 0.0, -1.0)
	_patch.visible = false
	main.camera.add_child(_patch)
	Journal.line("pixels: start, %d rounds each way" % (laps * ROUNDS.size()))


## Of each way's flight.
func pictures() -> int:
	return ceili(laps * ROUNDS.size() * roundi(ROUND / DT) / float(stride))


func _begin(way: int) -> void:
	_flight = Flight.new()
	_flight.way = way
	for i in PROOF.size():
		_flight.seen.append([0, 0, 0, 0])
	for i in ROUNDS.size():
		_flight.body.append([0, 0])
		_flight.inside.append([0, 0])
	flights.append(_flight)
	_proof = 0
	_frame = 0
	_round = -1
	_awaited.clear()
	var main := _bench.main
	main.set_length(ROUNDS[0][0])
	main.set_lift(ROUNDS[0][3])
	main.set_gravity_view(0)
	main.foveation.set_level(Menu.DEFAULT_FOVEATION)
	watch.watch(way, main.xr_view, main.camera, main)
	var hidden: Array[PackedVector2Array] = [PackedVector2Array(), PackedVector2Array()]
	var mesh := main.vis_mask.get_base() if main.vis_mask else RID()
	if mesh.is_valid() and RenderingServer.mesh_get_surface_count(mesh) > 0:
		var arrays := RenderingServer.mesh_surface_get_arrays(mesh, 0)
		for i: int in arrays[Mesh.ARRAY_INDEX]:
			var at: Vector3 = arrays[Mesh.ARRAY_VERTEX][i]
			hidden[int(at.z)].append(Vector2(at.x, at.y))
	_lens_mask = hidden


## Draws the next picture in place of the one main has just prepared. True when all is done.
func advance() -> bool:
	if _flight == null:
		# not in begin: the runtime's own signal starts the check, while XRServer goes through its interfaces
		_begin(PixelWatch.WHOLE)
	watch.step()
	if done:
		return true
	if _proof < PROOF.size():
		_prove()
	elif _waiting > 0:
		_waiting -= 1
		if _waiting == 0 or _awaited.is_empty():
			_waiting = 0
			_land()
	elif _flight.drawn == pictures():
		_waiting = PATIENCE         # the last pictures' counts are on their way
		_flight.seconds = (Time.get_ticks_msec() - _flight.started) / 1000.0
		_number(PROOF.size(), 0)
	else:
		show(_flight.drawn * stride)
		_flight.drawn += 1
	return done


## The menu's row stops a flight in the middle (Bench.stop): the log then has no last word on it.
func stop() -> void:
	if not done:
		Journal.line("pixels: stopped")
	watch.stop()
	judge.stop()
	astray.stop()
	bodies = {"balls": [], "cubes": []}
	_patch.queue_free()
	var main := _bench.main
	main.renderer.floor_quad.visible = true
	_lenses(main, true)
	main.menu.visible = true
	done = true


## Whether what the lenses never show is left black, and out of foveation's texture too.
static func _lenses(main: Main, hide: bool) -> void:
	if main.vis_mask and main.vis_mask.visible != hide:
		main.vis_mask.visible = hide
		main._take_vis_mask()


## PROOF's parts are numbered down from -1, TURNS to a part, the flight's pictures up from 0: counts come frames later.
func _number(part: int, turn: int) -> void:
	watch.id = -1 - TURNS * part - turn


func _prove() -> void:
	var main := _bench.main
	var turn: int = _frame % (GROUPS[_proof].size() if GROUPS.has(_proof) else TURNS)
	_number(_proof, turn)
	bodies = {"balls": [], "cubes": []}
	main.place_head(PROOF_L, Vector3.RIGHT, Main.ON_AXIS)
	watch.marks.clear()
	_gaze = Vector3.FORWARD
	astray.none()
	if _proof == RED_GONE:
		_one_red(main, _frame)
	elif _proof >= FALSE_RAY:
		_by_the_axis(main, _frame, PROOF_L)
	var there := bodies
	if _proof == RED_GONE:
		bodies = {"balls": [], "cubes": []}
	elif _proof == GONE:
		bodies = {"balls": [] if turn == 0 else there.balls, "cubes": [] if turn == 1 else there.cubes}
	_draw(there)
	if _proof == FALSE_RAY:
		var at := _lonely(turn % 2, turn > 1)
		if at != Vector2.INF:       # else a picture without one
			astray.put(FalseRay.TEXEL if turn < 4 else FalseRay.PIXEL, turn % 2, at)
	main.foveation.set_gaze(_gaze, true)
	_frame += 1
	_patch.visible = _proof == NAN_PATCH
	main.renderer.floor_quad.visible = _proof != UNDRAWN
	_lenses(main, _proof != CLEAN)
	watch.learn = _proof == HIDDEN and _frame > settle
	if _frame < settle + proof_frames:
		return
	_frame = 0
	_proof += 1
	astray.none()
	if _proof < PROOF.size():
		return
	Journal.line("pixels: %s, proof, most in a picture [black left, right, undrawn left, right]: " % WAYS[_flight.way],
			", ".join(range(FALSE_RAY).map(func(i: int) -> String: return "%s %s" % [PROOF[i], _flight.seen[i]])))
	for part: int in GROUPS:
		for i in GROUPS[part].size():
			var n: PackedInt32Array = _flight.proof.get([part, i], PackedInt32Array())
			Journal.line("pixels: %s, proof, %s, %s: %s" % [WAYS[_flight.way], PROOF[part], GROUPS[part][i], "no picture judged" if n.is_empty() else _said(n)])
	Journal.line("pixels: %s, proof, %s [points left, right, without the body left, right]: %s" % [WAYS[_flight.way], PROOF[RED_GONE], _red_gone(_flight)])
	failed = _unproven(_flight)
	if failed != "":
		_land()
		return
	_flight.started = Time.get_ticks_msec()


## What PixelWatch counted of the bodies.
static func _said(n: PackedInt32Array) -> String:
	return "%s pixels of a body's colour, %s with no body there; %s have to show one, %s don't" % [n.slice(PixelWatch.BODY_L, PixelWatch.BODY_L + 2),
			n.slice(PixelWatch.STRAY_L, PixelWatch.STRAY_L + 2), n.slice(PixelWatch.INSIDE_L, PixelWatch.INSIDE_L + 2), n.slice(PixelWatch.HOLE_L, PixelWatch.HOLE_L + 2)]


## Whether the lenses hide what eye v sees that way, d in the head's space.
func _under_lenses(v: int, d: Vector3) -> bool:
	var tris := _lens_mask[v]
	for i in range(0, tris.size(), 3):
		if Geometry2D.point_is_inside_triangle(Vector2(d.x, d.y) / -d.z, tris[i], tris[i + 1], tris[i + 2]):
			return true
	return false


## A pixel of eye v that the lenses show and whose ray passes no body: where a false one is to be put; INF: none found. coarse: where foveation's texels are
## wider than pixels, else the eyes are to look by it (_gaze), for where they looked bodies may be all about. Found on the CPU
func _lonely(v: int, coarse: bool) -> Vector2:
	var main := _bench.main
	var sp: WormholeSpace = main.space
	var xr := XRServer.primary_interface
	var rng := RandomNumberGenerator.new()
	rng.seed = 5400 + _frame
	var head := main.camera.transform
	var hp: Array = main._head_pose
	var view := xr.get_transform_for_view(v, Transform3D.IDENTITY)
	var eye := _from_head(sp, hp, hp[2], view.origin - head.origin)
	var wide := main.renderer.frustum(v)
	var px := Vector2(main.xr_view.size)
	var fine := main.foveation._r0 / px.x * (wide.y - wide.x)
	var look := view.basis.inverse() * (head.basis * _gaze)
	var gaze := Vector2(look.x, look.y) / -look.z
	for _try in 200:
		var to := Vector2(rng.randf_range(0.6 * wide.x, 0.6 * wide.y), rng.randf_range(0.6 * wide.z, 0.6 * wide.w))
		var d := view.basis * Vector3(to.x, to.y, -1.0).normalized()
		if coarse and (to - gaze).length() < 1.3 * fine or _under_lenses(v, head.basis.inverse() * d):
			continue
		var U := WormholeSpace.combine(hp[2], d)
		var path: Array = sp.ray(eye[0], eye[1], U.normalized(), RED_FAR)
		var free := func(c: Vector4, reach: float) -> bool:
			for i in path[0].size() - 1:
				if not _clear(path[0].slice(i, i + 2), c, reach + FALSE_OFF * path[1][i + 1]):
					return false
			return true
		if bodies.balls.all(func(b: Array) -> bool: return free.call(b[0], b[1].w)) and bodies.cubes.all(func(c: Array) -> bool: return free.call(c[0], sqrt(3.0) * c[3].w)):
			if not coarse:
				gaze = to + Vector2.from_angle(rng.randf_range(0.0, TAU)) * 0.8 * fine * sqrt(rng.randf())
				_gaze = head.basis.inverse() * (view.basis * Vector3(gaze.x, gaze.y, -1.0).normalized())
			return Vector2((to.x - wide.x) / (wide.y - wide.x), (wide.w - to.y) / (wide.w - wide.z)) * px
	return Vector2.INF


func _red_gone(f: Flight) -> Array:
	var out := [0, 0, 0, 0]
	for i in TURNS:
		var n: PackedInt32Array = f.proof.get([RED_GONE, i], PackedInt32Array())
		for k in 4 if not n.is_empty() else 0:
			out[k] += n[PixelWatch.ASKED_L + k]
	return out


## Why the watch can't be trusted here, "" if it can.
func _unproven(f: Flight) -> String:
	var seen := f.seen
	var size := _bench.main.xr_view.size
	if seen[CLEAN].max() > 0:
		return "the scene itself has such pixels"
	if seen[HIDDEN].max() > HIDDEN_MOST * size.x * size.y:
		return "more is black than the lenses hide"
	if mini(seen[NAN_PATCH][0], seen[NAN_PATCH][1]) == 0:
		return "a colour that is not a number is not black here"
	if mini(seen[UNDRAWN][2], seen[UNDRAWN][3]) == 0:
		return "an undrawn picture went unseen"
	for part: int in GROUPS:
		for i in GROUPS[part].size():
			var what := "%s, %s" % [PROOF[part], GROUPS[part][i]]
			var n: PackedInt32Array = f.proof.get([part, i], PackedInt32Array())
			if n.is_empty():
				return "%s: no picture was judged" % what
			var stray := n.slice(PixelWatch.STRAY_L, PixelWatch.STRAY_L + 2)
			var hole := n.slice(PixelWatch.HOLE_L, PixelWatch.HOLE_L + 2)
			# a ray in one eye is seen there and nothing in the other; a body gone, in both
			if part == FALSE_RAY and (stray[i % 2] == 0 or stray[1 - i % 2] + hole[0] + hole[1] > 0) or part == GONE and (mini(hole[0], hole[1]) == 0 or stray[0] + stray[1] > 0):
				return "%s: %s" % [what, _said(n)]
	var out := _red_gone(f)
	if mini(out[0], out[1]) == 0 or out[2] != out[0] or out[3] != out[1]:
		return "the red body missing went unseen: %s" % [out]
	return ""


## Why a flight says nothing, however clean, "" if it does: something was not drawn or not judged.
func lacks(f: Flight) -> String:
	if f.drawn != pictures():
		return "only %d of %d pictures were drawn" % [f.drawn, pictures()]
	if f.watched != f.drawn:
		return "the pixels of only %d of %d pictures were watched" % [f.watched, f.drawn]
	for i in ROUNDS.size():
		if f.body[i].min() == 0:
			return "no body in round %d" % i
		# where the floor or the field lines may be before one the watch says nothing (RayJudge._open)
		if ROUNDS[i][3] > LOW and ROUNDS[i][2] < 2 and f.inside[i].min() == 0:
			return "no body was looked for in round %d" % i
	if f.marks.min() == 0:
		return "no red body was looked for out in a flat universe or in the zone"
	return ""


func _land() -> void:
	var f := _flight
	for number: int in _awaited:
		if _lines < LINES:
			_lines += 1
			Journal.line("pixels: not checked: %s %d; %s" % [WAYS[f.way], number, _awaited[number][0]])
	if failed == "":
		failed = lacks(f)
	var all := func(by_round: Array) -> Array: return [0, 1].map(func(v: int) -> int: return by_round.reduce(func(n: int, r: Array) -> int: return n + r[v], 0))
	Journal.line("pixels: %s, %.1f s, %d pictures of both eyes, %d watched; black in %d (%d pixels), undrawn in %d (%d pixels)"
			% [WAYS[f.way], f.seconds, f.drawn, f.watched, f.black_frames, f.black_px, f.undrawn_frames, f.undrawn_px])
	Journal.line("pixels: %s, of a body's colour, left, right: %s pixels asked; no body there: %s, in %d pictures, %.1f pixels off one at most; not judged %s; the farthest of the others %.2f pixels off one in the zone, %.2f off one out of it"
			% [WAYS[f.way], all.call(f.body), f.stray, f.stray_frames, f.worst[0], f.loose, f.far[0], f.far[1]])
	Journal.line("pixels: %s, rays: %d pixels to ask, %d asked, %d in a picture at most; the watch's longest pass %.1f ms of the GPU's, the most work of one %.1f million clocks of a core, of %.0f" % [
			WAYS[f.way], f.rays[0], f.rays[1], f.rays[2], f.longest, f.work / 1e6, PixelWatch.CLOCKS / 1e6])
	Journal.line("pixels: %s, have to show a body, left, right: %s of the pixels asked; don't: %s, in %d pictures, %.1f pixels deep at most; the eyes %.4f m off at most"
			% [WAYS[f.way], all.call(f.inside), f.hole, f.hole_frames, f.worst[1], f.apart])
	Journal.line("pixels: %s, the red body, points [out in a flat universe left, right, in the zone left, right]: looked for at %s, not there at %s, in %d pictures"
			% [WAYS[f.way], f.marks, f.unseen, f.unseen_frames])
	if failed == "" and f.way + 1 < WAYS.size():
		watch.stop()
		_begin(f.way + 1)
		return
	done = true
	stop()
	var bad := flights.reduce(func(n: int, x: Flight) -> int: return n + x.bad(), 0) as int
	Journal.line("pixels: ", ("FAILED, " + failed) if failed != "" else ("clean" if bad == 0 else "BAD, in %d pictures" % bad))


func _report(n: PackedInt32Array) -> void:
	if done:
		return
	var bad := n.slice(PixelWatch.BLACK_L, PixelWatch.BLACK_L + 4)
	var number := n[PixelWatch.ID]
	if number < 0:
		var part := (-1 - number) / TURNS
		if part == _proof and _proof < PROOF.size() and _frame > settle:
			for i in 4:
				_flight.seen[part][i] = maxi(_flight.seen[part][i], bad[i])
			var sum: PackedInt32Array = _flight.proof.get([part, (-1 - number) % TURNS], PackedInt32Array())
			sum.resize(PixelWatch.COUNTS)
			for i in range(PixelWatch.ASKED_L, PixelWatch.FAR_ZONE):
				sum[i] += n[i]
			_flight.proof[[part, (-1 - number) % TURNS]] = sum
		return
	if n[PixelWatch.SEEN] <= 0 or not _awaited.has(number):
		return                      # stays on the list
	var note: String = _awaited[number][0]
	var red := 2 * int(_awaited[number][1])
	_awaited.erase(number)
	var f := _flight
	var c := int(number * DT / ROUND) % ROUNDS.size()
	f.watched += 1
	for k in 2:
		f.far[k] = maxf(f.far[k], n[PixelWatch.FAR_ZONE + k] / 1000.0)
	f.apart = maxf(f.apart, judge.apart)
	f.rays = [f.rays[0] + n[PixelWatch.PICKED], f.rays[1] + n[PixelWatch.FOLLOWED], maxi(f.rays[2], n[PixelWatch.FOLLOWED])]
	f.longest = watch.longest
	f.work = maxf(f.work, PixelWatch.clocks(n).max())
	for v in 2:
		f.body[c][v] += n[PixelWatch.BODY_L + v]
		f.stray[v] += n[PixelWatch.STRAY_L + v]
		f.loose[v] += n[PixelWatch.LOOSE_L + v]
		f.inside[c][v] += n[PixelWatch.INSIDE_L + v]
		f.hole[v] += n[PixelWatch.HOLE_L + v]
		f.marks[red + v] += n[PixelWatch.ASKED_L + v]
		f.unseen[red + v] += n[PixelWatch.MISSING_L + v]
	for t: Array in _tells(n):
		f.worst[int(t[1])] = maxf(f.worst[int(t[1])], t[3])
	if n[PixelWatch.STRAY_L] + n[PixelWatch.STRAY_R] > 0:
		f.stray_frames += 1
		_bad(number, "%d pixels in the left eye and %d in the right have a body's colour where none is: %s" % [
				n[PixelWatch.STRAY_L], n[PixelWatch.STRAY_R], _told(n, false)], note)
	if n[PixelWatch.HOLE_L] + n[PixelWatch.HOLE_R] > 0:
		f.hole_frames += 1
		_bad(number, "%d of %d pixels asked in the left eye and %d of %d in the right don't show the body there: %s" % [
				n[PixelWatch.HOLE_L], n[PixelWatch.INSIDE_L], n[PixelWatch.HOLE_R], n[PixelWatch.INSIDE_R], _told(n, true)], note)
	if n[PixelWatch.MISSING_L] + n[PixelWatch.MISSING_R] > 0:
		f.unseen_frames += 1
		_bad(number, "the red body is not at %d of %d points of the left eye, %d of %d of the right" % [
				n[PixelWatch.MISSING_L], n[PixelWatch.ASKED_L], n[PixelWatch.MISSING_R], n[PixelWatch.ASKED_R]], note)
	if bad[0] + bad[1] + bad[2] + bad[3] == 0:
		return
	f.black_px += bad[0] + bad[1]
	f.undrawn_px += bad[2] + bad[3]
	f.black_frames += int(bad[0] + bad[1] > 0)
	f.undrawn_frames += int(bad[2] + bad[3] > 0)
	_bad(number, "black %d %d, undrawn %d %d, black within left (%d %d)-(%d %d), right (%d %d)-(%d %d)" % [bad[0], bad[1], bad[2], bad[3],
			n[PixelWatch.X0_L], n[PixelWatch.Y0_L], n[PixelWatch.X1_L], n[PixelWatch.Y1_L],
			n[PixelWatch.X0_R], n[PixelWatch.Y0_R], n[PixelWatch.X1_R], n[PixelWatch.Y1_R]], note)


## The pixels PixelWatch tells of: without a body there, or (hole) without its colour.
static func _told(n: PackedInt32Array, hole: bool) -> String:
	return "; ".join(_tells(n).filter(func(t: Array) -> bool: return t[1] == hole).map(func(t: Array) -> String:
			return "%s (%.2f %.2f) %.1f pixels %s" % [t[0], t[2].x, t[2].y, t[3], "deep in it" if hole else "off one"]))


## The same as numbers: [whose it is, whether it is a hole, where, how far off a body or deep in one], pixels.
static func _tells(n: PackedInt32Array) -> Array:
	var f := n.to_byte_array().to_float32_array().slice(PixelWatch.COUNTS)
	return range(mini(n[PixelWatch.TOLD], PixelWatch.TELL)).map(func(i: int) -> Array:
			var what := int(f[4 * i + 2])
			return ["%s %s" % ["right" if what & 1 else "left", "texel" if what & 2 else "pixel"], what >= 4, Vector2(f[4 * i], f[4 * i + 1]), f[4 * i + 3]])


func _bad(number: int, what: String, note: String) -> void:
	if _lines < LINES:
		_lines += 1
		Journal.line("pixels: bad %s %d, %s; %s" % [WAYS[_flight.way], number, what, note])


func _picture(number: int, pair: Array[Image]) -> void:
	if number < 0:
		_flight.proof_pictures[(-1 - number) / TURNS] = pair
		return
	if _pictures >= PICTURES:
		return
	_pictures += 1
	for e in 2:
		Journal.line("pixels: picture %d %s %s" % [number, ["left", "right"][e], Marshalls.raw_to_base64(pair[e].save_png_to_buffer())])


## The picture, with the bodies there; bodies: those the game is given of them.
func _draw(there: Dictionary) -> void:
	var main := _bench.main
	var head := main.camera.transform
	main._head_pose = main.viewer.head(head.origin.y)
	main.draw_toys()
	main.renderer.set_head(main._head_pose[0], main._head_pose[1], main._head_pose[2], head.origin)
	judge.expect(main._head_pose, head.origin, there)


## Picture k of the flight.
func show(k: int) -> void:
	var main := _bench.main
	var t := k * DT
	var c := int(t / ROUND)
	if c != _round:
		_round = c
		var way: Array = ROUNDS[c % ROUNDS.size()]
		main.set_length(way[0])
		main.set_lift(way[3])       # before the head: place_head holds it to the throat, not to the floor
		main.set_gravity_view(way[2])
		main.foveation.set_level(Menu.DEFAULT_FOVEATION if way[1] < 0 else way[1])
		if _flight:
			Journal.line("pixels: round %d, %s, foveation %d, gravity view %d; %d pictures, %d watched, %d black, %d undrawn" % [
					c, main.throat_text(), main.foveation.level, way[2], _flight.drawn, _flight.watched, _flight.black_frames, _flight.undrawn_frames])
	_gaze = Vector3.FORWARD
	_red_in_zone = false
	_scene(main, t)
	_draw(bodies)
	main.foveation.set_gaze(_gaze, true)
	watch.id = k
	_awaited[k] = ["round %d, %.2f s, l %.2f m, %.2f m off the axis, in the zone %s" % [c, t, main._head_pose[0],
			main.space.r(main._head_pose[0]) * (main._head_pose[1] as Vector3).angle_to(Vector3.RIGHT), main.renderer.zone_count], _red_in_zone]


## A number in [0, 1) of its own for each round and purpose.
static func _any(c: int, what: int) -> float:
	return fposmod(0.137 + 0.61803398875 * (c + 1) * (2 * what + 1), 1.0)


static func _wave(t: float, period: float, c: int, what: int) -> float:
	return sin(TAU * (t / period + _any(c, what)))


## The viewer and the bodies at t seconds of the flight.
func _scene(main: Main, t: float) -> void:
	var sp: WormholeSpace = main.space
	var c := int(t / ROUND)
	var s := t - c * ROUND
	var k := roundi(t / DT)
	var low := sp.floor_in_zone()   # then the bodies keep over it, as the viewer does (_aside)
	watch.marks.clear()
	if s >= APART:
		if k % 2 == 1 and main.renderer.gravity_view < 2:
			_one_red(main, k)       # among the field lines one may rightly be before it
		else:
			_by_the_axis(main, k)
		return
	var out := sp.L + 3.0
	var yaw := 360.0 * _any(c, 1) + 40.0 * _wave(t, 5.0, c, 2)
	var pitch := 45.0 * _wave(t, 7.3, c, 3)
	var roll := 25.0 * _wave(t, 6.1, c, 4)
	if s < 28.0:
		# through the throat and back, turning, up to 2.2 m off its axis (the wall is 3 m off)
		var way := s / 14.0
		var l := lerpf(out, -out, way) if way < 1.0 else lerpf(-out, out, way - 1.0)
		main.place_head(l, Vector3.RIGHT, Main.ON_AXIS, yaw + 25.0 * s, pitch, roll)
		_aside(main, 1.1 + 1.1 * _wave(t, 9.7, c, 5), TAU * _any(c, 6) + 0.35 * s)
	elif s < 35.0:
		# before the mouth, across the edge of the curved zone, facing it
		main.place_head(sp.L + 0.9 * _wave(t, 3.7, c, 7), Vector3.RIGHT, Main.ON_AXIS, 60.0 * _wave(t, 5.0, c, 2), 0.5 * pitch, roll)
		_aside(main, 1.0 + _wave(t, 4.3, c, 5), TAU * _any(c, 6) + s)
	else:
		# on the floor under it, looking up; a low throat has a hole in the floor there: by its rim, looking in
		var a := TAU * _any(c, 6) + 0.4 * s
		var from := Vector2(cos(a), sin(a)) * (sp.floor_hole() + 1.5 + 1.2 * _wave(t, 6.3, c, 5))
		_bench._put(Vector3(from.x, from.y, 1.0 if c % 2 == 0 else -1.0), 0.0, (0.0 if low else 60.0) + 0.4 * pitch, roll)

	var head := main.camera.transform
	var hp := main.viewer.head(head.origin.y)
	var hf: Array = hp[2]
	var balls := []
	var cubes := []
	for i in 2:
		var side := 2.0 * i - 1.0
		var at := Vector3(side * (0.25 + 0.12 * _wave(t, 2.1, c, 10 + i)), -0.2 + 0.2 * _wave(t, 2.9, c, 12 + i), -0.45 + 0.15 * _wave(t, 1.7, c, 14 + i))
		var g := _from_head(sp, hp, hf, head.basis * at)
		balls.append([sp.embed(g[0], g[1]), _colour(PixelWatch.BODY, Hands.RADIUS)])
	# the cube in the hand: across the view, over the line to the throat's centre too
	var d := Vector3(0.6 * _wave(t, 3.3, c, 16), 0.45 * _wave(t, 4.1, c, 17), -1.0).normalized() * (0.65 + 0.3 * _wave(t, 5.9, c, 18))
	cubes.append(_cube(sp, _from_head(sp, hp, hf, head.basis * d), t, c, 0, Hands.NEW_CUBE_HALF if c % 2 == 0 else 0.1))
	# and one on that line, wherever it is: there a body's images close into rings
	var along: float = hp[0] - signf(hp[0]) * (1.6 + 1.2 * _wave(t, 6.7, c, 19))
	var off := 0.12 * _wave(t, 1.9, c, 20)
	var beside := _across(hp[1])
	cubes.append(_cube(sp, [along, ((hp[1] as Vector3) + off / sp.r(along) * beside).normalized(), []], t, c, 1, 0.15))
	# the others, along the throat and out at both ends, each at its own pace
	for i in 6:
		var l := (sp.L + 1.5) * _wave(t, 7.0 + 1.3 * i, c, 21 + i)
		var a := TAU * _any(c, 27 + i) + (0.5 - _any(c, 33 + i)) * t
		var up := 0.8 * _wave(t, 11.0, c, 39 + i)
		if low:
			up = absf(up)
		var n := Vector3(cos(a) * cos(up), sin(a) * cos(up), sin(up))
		if i % 2 == 0:
			balls.append([sp.embed(l, n), _colour(PixelWatch.BODY, 0.2 + 0.05 * i)])
		else:
			cubes.append(_cube(sp, [l, n, []], t, c, 1 + i, 0.1 + 0.04 * i))
	bodies = {"balls": balls, "cubes": cubes}


## Picture k by itself: the head anywhere along the throat's axis, looking along it, or at head_l into the throat, and in the zone cubes
## with a corner, a place on an edge or the centre within 0.01 rad of the line from an eye to the throat's centre,
## and balls with their surface or centre there, a quarter of all just near it.
func _by_the_axis(main: Main, k: int, head_l := INF) -> void:
	var sp: WormholeSpace = main.space
	var rng := RandomNumberGenerator.new()
	rng.seed = 77 + k
	var l := rng.randf_range(-sp.L - 1.5, sp.L + 1.5)
	var yaw := 0.0 if rng.randf() < 0.5 or not is_inf(head_l) else 180.0
	main.place_head(l if is_inf(head_l) else head_l, Vector3.RIGHT, Main.ON_AXIS, yaw, rng.randf_range(-12.0, 12.0), rng.randf_range(-20.0, 20.0))
	var head := main.camera.transform
	var hp := main.viewer.head(head.origin.y)
	var hf: Array = hp[2]
	var eyes := []
	for v in 2:
		eyes.append(_from_head(sp, hp, hf, main.xr.get_transform_for_view(v, Transform3D.IDENTITY).origin - head.origin))
	var balls := []
	var cubes := []
	while balls.size() + cubes.size() < AXIS_BALLS + AXIS_CUBES:
		var i := balls.size() + cubes.size()
		var eye: Array = eyes[i % 2]
		var half: float = [0.1, 0.15, 0.25, 0.3][rng.randi() % 4]
		var at := clampf(eye[0] + rng.randf_range(-4.0, 4.0), -sp.L, sp.L)
		var way := absf(at - eye[0])
		if way < 1.8 * half + 0.1:
			continue
		var turn := Basis.from_euler(Vector3(rng.randf_range(-PI, PI), rng.randf_range(-1.5, 1.5), rng.randf_range(-PI, PI)))
		var point := Vector3(signf(rng.randf() - 0.5), signf(rng.randf() - 0.5), signf(rng.randf() - 0.5)) * half
		var kind := rng.randi() % 4
		if kind == 1:
			point.x = rng.randf_range(-0.9, 0.9) * half
		elif kind == 2:
			point = Vector3.ZERO
		var off := turn * point         # along l, and across the axis both ways
		if i < AXIS_BALLS:
			off = off.normalized() * half if kind < 2 else Vector3.ZERO
			off = Vector3(0.0, off.y, off.z).normalized() * half * signf(off.length())
		var miss := Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)) * way * (0.01 if kind < 3 else 0.3)
		var a := _across(eye[1])
		var b := (eye[1] as Vector3).cross(a)
		var n: Vector3 = (eye[1] + ((miss.x - off.y) * a + (miss.y - off.z) * b) / sp.r(at)).normalized()
		if i < AXIS_BALLS:
			balls.append([sp.embed(at, n), _colour(PixelWatch.BODY, half)])
		else:
			cubes.append(_cube_turned(sp, at, n, a, b, turn, PixelWatch.BODY, half))
	bodies = {"balls": balls, "cubes": cubes}
	_gaze = _any_gaze(rng)


static func _any_gaze(rng: RandomNumberGenerator) -> Vector3:
	return Vector3(rng.randf_range(-0.4, 0.4), rng.randf_range(-0.4, 0.4), -1.0).normalized()


## Picture k by itself: a body in MARK's colour before both eyes, among others, none of them in between. By turns the body is out in a flat
## universe and the viewer in the curved zone's last metres, just out of it, or with the zone's edge about at the eyes, so that it runs
## between them or through one; and both are anywhere, in the zone too. The eyes look at the body or elsewhere: foveation draws it
## finely or roughly. Where the light from it comes in at each eye goes to the watch.
func _one_red(main: Main, k: int) -> void:
	var sp: WormholeSpace = main.space
	var rng := RandomNumberGenerator.new()
	rng.seed = 7700000 + k
	var by_edge := rng.randf() < 0.5
	var pitch := rng.randf_range(-30.0, 30.0)
	var roll := rng.randf_range(-25.0, 25.0)
	if by_edge:
		var side := 1.0 if rng.randf() < 0.5 else -1.0
		var kind := rng.randi() % 4
		var l := sp.L + (rng.randf_range(-1.8, 0.0) if kind < 2 else (rng.randf_range(-0.04, 0.04) if kind == 2 else rng.randf_range(0.0, 1.0)))
		main.place_head(side * maxf(l, 0.0), Vector3.RIGHT, Main.ON_AXIS, (180.0 if side > 0.0 else 0.0) + rng.randf_range(-60.0, 60.0), pitch, roll)
		_aside(main, rng.randf_range(0.0, 1.5), rng.randf_range(0.0, TAU))
		if kind == 2 and rng.randf() < 0.5:
			to_edge(main, rng.randi() % 2, side, rng.randi_range(-16, 16))
	else:
		main.place_head(rng.randf_range(-sp.L - 1.0, sp.L + 1.0), Vector3.RIGHT, Main.ON_AXIS, rng.randf_range(-180.0, 180.0), pitch, roll)
		_aside(main, rng.randf_range(0.0, 2.2), rng.randf_range(0.0, TAU))
	bodies = {"balls": [], "cubes": []}
	var head := main.camera.transform
	var hp := main.viewer.head(head.origin.y)
	var wide := main.renderer.frustum(0)
	var scene := main.renderer.lens_static
	for _try in RED_TRIES:
		var cube := rng.randf() < 0.6
		var half: float = [0.1, 0.15, 0.25, 0.3][rng.randi() % 4]
		var toward := Vector3(rng.randf_range(wide.x, wide.y), rng.randf_range(wide.z, wide.w), -1.0).normalized()
		var d := toward * (rng.randf_range(0.5, 0.5 * RED_FAR) if rng.randf() < 0.5 else rng.randf_range(0.5 * RED_FAR, RED_FAR))
		var turn := Basis.from_euler(Vector3(rng.randf_range(-PI, PI), rng.randf_range(-1.5, 1.5), rng.randf_range(-PI, PI)))
		_gaze = toward if rng.randf() < 0.5 else _any_gaze(rng)
		var g := _from_head(sp, hp, hp[2], head.basis * d)
		var reach := half * (sqrt(3.0) if cube else 1.0) + 0.01
		if by_edge and absf(g[0]) < sp.L or sp.height(g[0], g[1]) < reach or d.length() < reach + 0.3:
			continue
		var seen := [_sight(main, hp, 0, g, half, head.basis * d), _sight(main, hp, 1, g, half, head.basis * d)]
		if seen[0].is_empty() or seen[1].is_empty():
			continue
		# whether a body within size of c is off both eyes' ways to the points
		var clear := func(c: Vector4, size: float) -> bool:
			return seen.all(func(s: Array) -> bool: return _clear(s[1], c, size + s[2] + 0.02))
		if not range(scene.size() / 4).all(func(i: int) -> bool:      # its height is from the floor
				var c := scene[4 * i]
				return clear.call(Vector4(c.x, c.y, c.z - sp.lift, sp.h if i < main.renderer.lens_static_n.x else -sp.h), Renderer._lens_ball(scene, i).w)):
			continue
		watch.marks = seen[0][0] + seen[1][0]
		_red_in_zone = absf(g[0]) < sp.L
		for i in RED_OTHERS:
			var up := rng.randf_range(-0.5, 0.9)
			var a := rng.randf_range(0.0, TAU)
			var n := Vector3(sqrt(1.0 - up * up) * cos(a), sqrt(1.0 - up * up) * sin(a), up)
			var at: float = (sp.L + 0.7 + rng.randf_range(0.0, 5.0)) * (1.0 if rng.randf() < 0.5 else -1.0) if by_edge else g[0] + rng.randf_range(-4.0, 4.0)
			var E := sp.embed(at, n)
			if sp.height(at, n) < 0.5 or not clear.call(E, 0.5):
				continue
			if i % 2 == 0:
				bodies.balls.append([E, _colour(PixelWatch.BODY, 0.25)])
			else:
				bodies.cubes.append(_cube_turned(sp, at, n, _across(n), n.cross(_across(n)), turn, PixelWatch.BODY, 0.25))
		# anywhere among them, as the lists go by fours
		if cube:
			bodies.cubes.insert(rng.randi() % (bodies.cubes.size() + 1), _cube_turned(sp, g[0], g[1], _across(g[1]), (g[1] as Vector3).cross(_across(g[1])), turn, PixelWatch.MARK, half))
		else:
			bodies.balls.insert(rng.randi() % (bodies.balls.size() + 1), [sp.embed(g[0], g[1]), _colour(PixelWatch.MARK, half)])
		return


## The viewer moved along l, so that eye v is on the curved zone's very edge on that side, or halves of l's last digit (float32's,
## there) farther out.
static func to_edge(main: Main, v: int, side: float, halves: int) -> void:
	var sp: WormholeSpace = main.space
	var l := sp.L + halves * pow(2.0, floorf(log(sp.L) / log(2.0)) - 24.0)
	var head := main.camera.transform
	var off := XRServer.primary_interface.get_transform_for_view(v, Transform3D.IDENTITY).origin - head.origin
	for _i in 4:
		var hp := main.viewer.head(head.origin.y)
		main.viewer.move(Vector4(side * l - _from_head(sp, hp, hp[2], off)[0], 0.0, 0.0, 0.0))


## Whether nothing within size of c, a point of R^4, is on the way path (of _sight): a body is what is that near its centre there.
static func _clear(path: Array, c: Vector4, size: float) -> bool:
	for i in path.size() - 1:
		var p: Vector4 = path[i]
		var way: Vector4 = path[i + 1] - p
		var t := clampf((c - p).dot(way) / maxf(way.length_squared(), 1e-12), 0.0, 1.0)
		if (p + t * way).distance_to(c) < size:
			return false
	return true


## Where the light from a body with its middle at at (l, n) and half its size comes in at eye v: [its middle and four points about it
## across the ray, in the eye's picture, NO_MARK for all four of a body too small there; the way from the eye to the middle, points of
## R^4; how far off that way anything passes that could hide one of them, m]. near: about that way from the head. Empty where the body
## is not in the picture, its middle too near its edge there, or the floor hides it.
func _sight(main: Main, hp: Array, v: int, at: Array, half: float, near: Vector3) -> Array:
	var sp: WormholeSpace = main.space
	var xr := XRServer.primary_interface
	var view := xr.get_transform_for_view(v, Transform3D.IDENTITY)
	var off := view.origin - main.camera.transform.origin
	var f: Array = hp[2]
	var T: Vector4 = off.x * f[0] + off.y * f[1] + off.z * f[2]
	var eye := sp.geodesic(hp[0], hp[1], T.normalized(), T.length(), f)
	var C := sp.embed(at[0], at[1])
	var e1 := _across(at[1])
	var e2 := (at[1] as Vector3).cross(e1)
	var axes: Array = [Vector4(1.0, 0.0, 0.0, 0.0), Vector4(0.0, e1.x, e1.y, e1.z), Vector4(0.0, e2.x, e2.y, e2.z)].map(
			func(u: Vector4) -> Vector4: return sp.embed_vector(at[0], at[1], u))
	# where the ray launched along way, as long as way, ends: off the middle, by these axes, and how far
	var lands := func(way: Vector3) -> Array:
		var g := _from_head(sp, eye, eye[2], way)
		var by := sp.embed(g[0], g[1]) - C
		return [Vector3(by.dot(axes[0]), by.dot(axes[1]), by.dot(axes[2])), by.length()]
	# Newton's steps on that
	var way := near - off
	var back := Basis()             # from a step at the body to the one of way
	var found := false
	for _i in 8:
		var by: Array = lands.call(way)
		const STEP := 0.01
		var to := Basis((lands.call(way + STEP * Vector3.RIGHT)[0] - by[0]) / STEP, (lands.call(way + STEP * Vector3.UP)[0] - by[0]) / STEP,
				(lands.call(way + STEP * Vector3.BACK)[0] - by[0]) / STEP)
		if not to.is_finite() or absf(to.determinant()) < 1e-9:
			return []
		back = to.inverse()
		found = by[1] < 1e-3
		if found:
			break
		way -= (back * by[0]).limit_length(0.5)
	if not found:
		return []
	var size := RED_POINT * half
	var arrives := (back.inverse() * way).normalized()
	var a := _across(arrives)
	# The floor has to leave free all that the body covers in the picture, and so the points as far from its edge as from the body's:
	# the ways to the middle and to the corners of a square about the body's outline. Each by itself, for they don't stay as near each other
	# on the way as they end: the throat is round about the axis, and rays apart round it part farther first and then come together
	var rays := [Vector3.ZERO, a, -a, arrives.cross(a), -arrives.cross(a)].map(func(to: Vector3) -> Vector4:
			return WormholeSpace.combine(eye[2], way + back * (sqrt(2.0) * half * to)))
	var paths := rays.map(func(U: Vector4) -> Array: return sp.ray(eye[0], eye[1], U.normalized(), U.length()))
	for i in rays.size():
		if paths[i][1].back() < (rays[i] as Vector4).length() - 0.01:
			return []
	var apart := 0.0
	for s: float in [0.2, 0.35, 0.5, 0.65, 0.8, 1.0]:
		var on := rays.map(func(U: Vector4) -> Vector4:
				var g := sp.geodesic(eye[0], eye[1], U.normalized(), s * U.length(), [])
				return sp.embed(g[0], g[1]))
		for P: Vector4 in on:
			apart = maxf(apart, P.distance_to(on[0]))
	var proj := xr.get_projection_for_view(v, 1.0, Main.NEAR, 100.0)
	var out := PackedVector2Array()
	var px := Vector2(main.xr_view.size)
	var least := RED_PX
	for to: Vector3 in [Vector3.ZERO, a, -a, arrives.cross(a), -arrives.cross(a)]:
		var there := way + back * (size * to)
		# the light bends: the straight step to a point aside may end elsewhere, and only within the body is a place to look at
		if to != Vector3.ZERO and (lands.call(there)[0] - size * to).length() > 0.5 * size:
			return []
		var c: Vector4 = proj * _w1(view.basis.inverse() * there)
		var uv := Vector2(0.5 + 0.5 * c.x / c.w, 0.5 - 0.5 * c.y / c.w)
		if c.w <= 0.0 or uv.clamp(Vector2(0.01, 0.01), Vector2(0.99, 0.99)) != uv:
			return []
		if out.is_empty() and main.foveation.enabled:
			# a texel's length there (foveation.gdshaderinc, fov_texel)
			var g: Vector4 = proj * _w1(_gaze)
			var from := ((uv - Vector2(0.5 + 0.5 * g.x / g.w, 0.5 - 0.5 * g.y / g.w)) * px).length()
			least = maxf(least, RED_TEXELS * Vector2(1.0, main.foveation._m * maxf(from - main.foveation._r0, 0.0)).length())
		out.append(uv)
	# These points are on an ellipse about the middle, and by the throat's edge an image is a sliver: how far they are from the middle
	# across it, its short half axis. The image's edge is as far again from them
	var u1 := (out[1] - out[0]) * px
	var u2 := (out[3] - out[0]) * px
	var sum := u1.length_squared() + u2.length_squared()
	var short := sqrt(maxf(0.5 * (sum - sqrt(maxf(sum * sum - 4.0 * pow(u1.cross(u2), 2.0), 0.0))), 0.0))
	if short < RED_POINT * least:
		return []
	if short < least:
		for i in range(1, out.size()):
			out[i] = PixelWatch.NO_MARK
	return [out, paths[0][0], apart]


static func _w1(v: Vector3) -> Vector4:
	return Vector4(v.x, v.y, v.z, 1.0)


## The viewer moved from the throat's axis by metres across it, toward the angle a round it. A low throat has the floor LOW under the axis:
## there only upward, for from under the floor the game never looks.
func _aside(main: Main, metres: float, a: float) -> void:
	var hp := main.viewer.head(main.camera.transform.origin.y)
	if main.space.floor_in_zone():
		a = pingpong(a, PI)
	var e1 := _across(hp[1])
	var e2 := (hp[1] as Vector3).cross(e1)
	var u := cos(a) * e1 + sin(a) * e2
	main.viewer.move(metres * Vector4(0.0, u.x, u.y, u.z))


static func _across(n: Vector3) -> Vector3:
	return (Vector3(0.0, 0.0, 1.0) if absf(n.z) < 0.9 else Vector3(1.0, 0.0, 0.0)).cross(n).normalized()


static func _colour(c: Color, size: float) -> Vector4:
	return Vector4(c.r, c.g, c.b, size)


static func _from_head(sp: WormholeSpace, hp: Array, f: Array, d: Vector3) -> Array:
	var T: Vector4 = d.x * f[0] + d.y * f[1] + d.z * f[2]
	return sp.geodesic(hp[0], hp[1], T.normalized(), T.length(), [])


## A cube at g (l, n), turning.
static func _cube(sp: WormholeSpace, g: Array, t: float, c: int, which: int, half: float) -> Array:
	var n: Vector3 = g[1]
	var a := _across(n)
	var b := n.cross(a)
	var turn := Basis.from_euler(Vector3(TAU * _any(c, 50 + which) + 0.9 * t, 1.2 * _wave(t, 8.3, c, 60 + which), TAU * _any(c, 70 + which) + 0.7 * t))
	return _cube_turned(sp, g[0], n, a, b, turn, PixelWatch.BODY, half)


## A cube at (l, n), its first two axes turn's in (along l, a, b), a and b across n or nearly.
static func _cube_turned(sp: WormholeSpace, l: float, n: Vector3, a: Vector3, b: Vector3, turn: Basis, color: Color, half: float) -> Array:
	var axes: Array[Vector4] = []
	for v: Vector3 in [turn.x, turn.y]:
		var u := v.y * a + v.z * b
		u -= u.dot(n) * n
		axes.append(sp.embed_vector(l, n, Vector4(v.x, u.x, u.y, u.z)).normalized())
	return [sp.embed(l, n), axes[0], (axes[1] - axes[1].dot(axes[0]) * axes[0]).normalized(), _colour(color, half)]
