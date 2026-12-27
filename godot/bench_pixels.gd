class_name BenchPixels
extends RefCounted
## tools/frame.sh run --bench --pixels[=minutes]: a flight at the throat and through it with nobody in the
## headset, every picture of both eyes watched for pixels nothing in the scene can have (PixelWatch), and
## every vertex of the zone's bodies for being drawn where the light from it comes in (VertexWatch). The shapes of
## issue #77 have their body's own colour, so it is the second that finds them; the first finds what is black.
## The flashes of issue #77 lasted a frame and how often they come depends on the GPU, so no still picture
## and no other machine can show that they are gone.
##
## The flight is what #77 was seen in: at the mouth, in the throat and before it, with both hands' balls and a
## cube turning before the eyes, while other balls and cubes come into the curved zone and leave it, all on
## different frames. That moves every body's slot, its images' meshes and the meshes' lists from frame to
## frame. Each round takes other places, and the rounds take turns with the length of the throat, the
## foveation and the gravity view (ROUNDS). A round ends with pictures that have nothing to do with one another:
## cubes with a corner, an edge or the centre next to an eye's line to the throat's centre (_by_the_axis), where
## those flashes came from.
##
## A picture depends on its number alone (_scene), not on the clock, so a bad one can be drawn again: number k
## is the flight at k * DT whatever the rate it was drawn at. The flight is flown twice, watched each way
## PixelWatch has, half of the minutes each and a whole round at least.
##
## Before each the watch learns the area the lenses never show, which is black on purpose, and has to
## prove itself on this GPU (PROOF): see a patch whose colour is not a number, a picture without its floor,
## bodies of no colour, and vertices thrown aside by spoiled nodes and by spoiled ways to good ones.
## Log lines: "pixels: ...", a bad picture as PNG in base64.

const WAYS := ["one pass", "split pass"]    # by PixelWatch.WHOLE, SPLIT
const DT := 1.0 / 72.0          # s of the flight a picture
const MINUTES := 10.0
const ROUND := 48.0             # s of the flight
const APART := 40.0             # s of a round flown, before the pictures by the axis
const AXIS_CUBES := 14
# by turns: the cylinder's length (m), foveation's level (-1: the menu's default), the gravity view
const ROUNDS := [[8.0, -1, 0], [8.0, -1, 0], [80.0, -1, 0], [8.0, 0, 0], [0.0, -1, 0], [8.0, -1, 0], [80.0, 0, 0], [8.0, -1, 2]]
const PROOF := ["clean", "hidden area", "not a number", "undrawn", "dropped", "nodes spoiled", "ways spoiled"]
enum { CLEAN, HIDDEN, NAN_PATCH, UNDRAWN, DROPPED, NODES, PATHS }
const SPOIL := {NODES: ["_tex", 7, "0.5", "0.5"], PATHS: ["_path", 11, "0.5", "0.5"]}   # ZoneSpoil's
const BODIES_LEAST := 2         # drawn a picture, both eyes together, on average: fewer is no flight at the throat
const DOUBTS_MOST := 1e-4       # of the vertices, not judged
const HOLE := 64                # pixels dropped in a picture that show: triangles of next to no area lose one now and then
const HIDDEN_MOST := 0.35       # of an eye's picture: more is not the lenses' corners
const PROOF_FRAMES := 24
const SETTLE := 12              # frames of each not judged: pipelines being made, reads of the one before
const PICTURES := 12            # of the bad ones, in the log
const LINES := 200
const NAN_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled;
uniform float below = -1.0;
void fragment() { ALBEDO = vec3(sqrt(below)); }
"""

var bodies := {"balls": [], "cubes": []}    # what Bench.extras draws
var minutes := MINUTES
var stride := 1                 # the flight's pictures drawn: every one, or every stride-th (tests)
var settle := SETTLE            # the PC's readbacks are fewer frames behind (tests)
var proof_frames := PROOF_FRAMES
var watch := PixelWatch.new()
var vertices := VertexWatch.new()
var spoil := ZoneSpoil.new()
var done := false
var failed := ""                # why the watch can't be trusted, "" if it can
var flights: Array[Flight] = [] # what each way saw

var _bench: Bench
var _flight: Flight             # the one now
var _proof := 0                 # PROOF's part, PROOF.size() once flying
var _frame := 0                 # in this part
var _waiting := 0
var _patch: MeshInstance3D
var _pictures := 0
var _lines := 0
var _round := -1
var _notes := {}                # what was drawn in the last pictures, by number


class Flight:
	var way: int
	var seen := []                  # [black left, right, undrawn left, right, dropped left, right] of PROOF's parts, the most in a picture
	var proof_pictures := {}        # PROOF's part -> [left, right]
	var started := 0
	var seconds := 0.0
	var drawn := 0
	var watched := 0
	var black_frames := 0
	var undrawn_frames := 0
	var black_px := 0
	var undrawn_px := 0
	var dropped_frames := 0         # with pixels dropped for their numbers: not black, what is behind the body shows
	var hole_frames := 0            # with HOLE of them
	var dropped_px := 0
	var dropped_most := 0           # in a picture
	var checked := 0                # pictures whose bodies' every vertex drawn was
	var bodies := 0                 # of them, by eye
	var vertices := 0
	var off_frames := 0             # pictures with a vertex off (VertexWatch.Seen)
	var doubts := 0                 # vertices not judged
	var farthest := 0.0             # a node from its body's surface, of its size
	var proof_off := {}             # PROOF's part -> vertices off, the most in a picture


func begin(b: Bench) -> void:
	_bench = b
	var main := b.main
	main.toys.world.balls.clear()
	main.toys.world.cubes.clear()
	main.menu.visible = false       # its panel is dark, and it follows the head
	watch.report = _report
	watch.picture = _picture
	vertices.report = _vertices
	vertices.watch(main.camera, main.renderer.zone_sections)
	spoil.watch(main.camera, main.renderer.zone_sections)   # before it
	_mark(true)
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
	print("pixels: start, %.1f minutes" % minutes)


func _begin(way: int) -> void:
	_flight = Flight.new()
	_flight.way = way
	for i in PROOF.size():
		_flight.seen.append([0, 0, 0, 0, 0, 0])
	flights.append(_flight)
	_proof = 0
	_frame = 0
	_round = -1
	_notes.clear()
	var main := _bench.main
	main.set_length(ROUNDS[0][0])
	main.set_gravity_view(0)
	main.foveation.set_level(Menu.DEFAULT_FOVEATION)
	watch.watch(way, main.xr_view, main.camera, main)


## Draws the next picture in place of the one main has just prepared. True when all is done.
func advance() -> bool:
	if _flight == null:
		# not in begin: the runtime's own signal starts the check, while XRServer goes through its interfaces
		_begin(PixelWatch.WHOLE)
	watch.step()
	if _proof < PROOF.size():
		_prove()
	elif _waiting > 0:
		_waiting -= 1
		if _waiting == 0:
			_land()
	elif _flight.drawn * stride >= roundi(ROUND / DT) and Time.get_ticks_msec() - _flight.started >= minutes * 60000.0 / WAYS.size():
		_waiting = settle           # the last pictures' counts are on their way
		_flight.seconds = (Time.get_ticks_msec() - _flight.started) / 1000.0
		watch.id = -1 - PROOF.size()
		vertices.id = watch.id
	else:
		show(_flight.drawn * stride)
		_flight.drawn += 1
	return done


## Also in the middle of a flight: the menu's row stops it (Bench.stop).
func stop() -> void:
	watch.stop()
	vertices.stop()
	spoil.stop()
	_mark(false)
	bodies = {"balls": [], "cubes": []}
	_patch.queue_free()
	var main := _bench.main
	main.renderer.floor_quad.visible = true
	if main.vis_mask:
		main.vis_mask.visible = true
	main.menu.visible = true
	done = true


func _mark(on: bool) -> void:
	for m in _bench.main.renderer.zone_mats:
		m.set_shader_parameter("zone_mark", on)


## PROOF's parts are numbered down from -1, the flight's pictures up from 0: counts come frames later.
func _prove() -> void:
	watch.id = -1 - _proof
	vertices.id = watch.id
	spoil.kind = SPOIL.get(_proof, [])
	bodies = {"balls": [], "cubes": []}
	_bench.main.place_on_axis(6.2)
	if _proof >= DROPPED:
		_by_the_axis(_bench.main, _frame)
	if _proof == DROPPED:
		for c: Array in bodies.cubes:
			c[3] = Vector4(-1.0, -1.0, -1.0, c[3].w)
	_draw()
	_frame += 1
	_patch.visible = _proof == NAN_PATCH
	_bench.main.renderer.floor_quad.visible = _proof != UNDRAWN
	if _bench.main.vis_mask:
		_bench.main.vis_mask.visible = _proof != CLEAN
	watch.learn = _proof == HIDDEN and _frame > settle
	if _frame < settle + proof_frames:
		return
	_frame = 0
	_proof += 1
	if _proof < PROOF.size():
		return
	spoil.kind = []
	var seen := _flight.seen
	print("pixels: %s, proof, most in a picture [black left, right, undrawn left, right, dropped left, right]: " % WAYS[_flight.way],
			", ".join(range(NODES).map(func(i: int) -> String: return "%s %s" % [PROOF[i], seen[i]])),
			"; vertices off: ", ", ".join(SPOIL.keys().map(func(i: int) -> String: return "%s %d" % [PROOF[i], _flight.proof_off.get(i, 0)])))
	if seen[CLEAN].max() > 0:
		failed = "the scene itself has such pixels"
	elif seen[HIDDEN].max() > HIDDEN_MOST * _bench.main.xr_view.size.x * _bench.main.xr_view.size.y:
		failed = "more is black than the lenses hide"
	elif mini(seen[NAN_PATCH][0], seen[NAN_PATCH][1]) == 0:
		failed = "a colour that is not a number is not black here"
	elif mini(seen[UNDRAWN][2], seen[UNDRAWN][3]) == 0:
		failed = "an undrawn picture went unseen"
	elif mini(seen[DROPPED][4], seen[DROPPED][5]) == 0:
		failed = "dropped pixels went unseen"
	for part: int in SPOIL:
		if failed == "" and _flight.proof_off.get(part, 0) == 0:
			failed = "vertices thrown aside went unseen (%s)" % PROOF[part]
	if failed != "":
		_land()
		return
	_flight.started = Time.get_ticks_msec()


## Why a flight says nothing, however clean, "" if it does: too little was drawn or judged.
func lacks(f: Flight) -> String:
	if f.drawn * stride < roundi(ROUND / DT):
		return "only %d pictures, not a round" % f.drawn
	if f.watched < f.drawn - 2:
		return "only %d of %d pictures were watched" % [f.watched, f.drawn]
	if f.checked < f.drawn - 2:
		return "the vertices of only %d of %d pictures were checked" % [f.checked, f.drawn]
	if f.bodies < BODIES_LEAST * f.drawn:
		return "only %d bodies in %d pictures" % [f.bodies, f.drawn]
	if f.doubts > DOUBTS_MOST * f.vertices:
		return "%d of %d vertices were not judged" % [f.doubts, f.vertices]
	return ""


func _land() -> void:
	var f := _flight
	if failed == "":
		failed = lacks(f)
	print("pixels: %s, %.1f s, %d pictures of both eyes, %d watched; black in %d (%d pixels), undrawn in %d (%d pixels)"
			% [WAYS[f.way], f.seconds, f.drawn, f.watched, f.black_frames, f.black_px, f.undrawn_frames, f.undrawn_px])
	print("pixels: %s, the zone's bodies: %d by eye in %d pictures, %d vertices drawn, some off in %d pictures; %d not judged; the farthest node %.4f of the size off the surface"
			% [WAYS[f.way], f.bodies, f.checked, f.vertices, f.off_frames, f.doubts, f.farthest])
	print("pixels: %s, pixels of the zone's bodies dropped for their numbers: %d in %d pictures, %d in one at most"
			% [WAYS[f.way], f.dropped_px, f.dropped_frames, f.dropped_most])
	if failed == "" and f.way + 1 < WAYS.size():
		watch.stop()
		_begin(f.way + 1)
		return
	stop()
	var bad := 0
	for x in flights:
		bad += x.black_frames + x.undrawn_frames + x.hole_frames + x.off_frames
	print("pixels: ", ("FAILED, " + failed) if failed != "" else ("clean" if bad == 0 else "BAD, in %d pictures" % bad))


func _vertices(seen: VertexWatch.Seen) -> void:
	if done:
		return
	if seen.id < 0:
		if -1 - seen.id == _proof and _frame > settle:
			_flight.proof_off[_proof] = maxi(_flight.proof_off.get(_proof, 0), seen.off)
		return
	if not seen.whole:
		return
	_flight.checked += 1
	_flight.bodies += seen.bodies
	_flight.vertices += seen.vertices
	_flight.doubts += seen.doubt
	_flight.farthest = maxf(_flight.farthest, seen.farthest)
	if not seen.bad():
		return
	_flight.off_frames += 1
	if _lines < LINES:
		_lines += 1
		print("pixels: bad vertices %s %d, of %d: %d not numbers, %d off, the farthest node %.3f of the size off the surface; one of them %s" % [
				WAYS[_flight.way], seen.id, seen.vertices, seen.no_number, seen.off, seen.farthest, seen.first])


func _report(n: PackedInt32Array) -> void:
	if done:
		return
	var bad := [n[PixelWatch.BLACK_L], n[PixelWatch.BLACK_R], n[PixelWatch.UNDRAWN_L], n[PixelWatch.UNDRAWN_R]]
	var dropped := [n[PixelWatch.DROPPED_L], n[PixelWatch.DROPPED_R]]
	var number := n[PixelWatch.ID]
	if number < 0:
		if -1 - number == _proof and _frame > settle:
			for i in 6:
				_flight.seen[_proof][i] = maxi(_flight.seen[_proof][i], (bad + dropped)[i])
		return
	var note: String = _notes.get(number, "")
	_notes.erase(number)
	if n[PixelWatch.SEEN] <= 0:
		return
	_flight.watched += 1
	_flight.dropped_px += dropped[0] + dropped[1]
	_flight.dropped_frames += int(dropped.max() > 0)
	_flight.hole_frames += int(dropped[0] + dropped[1] >= HOLE)
	_flight.dropped_most = maxi(_flight.dropped_most, dropped[0] + dropped[1])
	if bad.max() == 0:
		return
	_flight.black_px += bad[0] + bad[1]
	_flight.undrawn_px += bad[2] + bad[3]
	_flight.black_frames += int(bad[0] + bad[1] > 0)
	_flight.undrawn_frames += int(bad[2] + bad[3] > 0)
	if _lines < LINES:
		_lines += 1
		print("pixels: bad %s %d, black %d %d, undrawn %d %d, black within left (%d %d)-(%d %d), right (%d %d)-(%d %d); %s" % [
				WAYS[_flight.way], number, bad[0], bad[1], bad[2], bad[3],
				n[PixelWatch.X0_L], n[PixelWatch.Y0_L], n[PixelWatch.X1_L], n[PixelWatch.Y1_L],
				n[PixelWatch.X0_R], n[PixelWatch.Y0_R], n[PixelWatch.X1_R], n[PixelWatch.Y1_R], note])


func _picture(number: int, pair: Array[Image]) -> void:
	if number < 0:
		_flight.proof_pictures[-1 - number] = pair
		return
	if _pictures >= PICTURES:
		return
	_pictures += 1
	for e in 2:
		print("pixels: picture %d %s %s" % [number, ["left", "right"][e], Marshalls.raw_to_base64(pair[e].save_png_to_buffer())])


# ---------------------------------------------------------------- the flight

func _draw() -> void:
	var main := _bench.main
	var head := main.camera.transform
	var hp := main.viewer.head(head.origin.y)
	var hf: Array = Viewer.tilt(hp[2], deg_to_rad(main.view_pitch), deg_to_rad(main.view_roll), main._head_forward_xz())
	main._head_pose = [hp[0], hp[1], hf]
	main.draw_toys()
	main.renderer.set_head(hp[0], hp[1], hf, head.origin)


## Picture k of the flight.
func show(k: int) -> void:
	var main := _bench.main
	var t := k * DT
	var c := int(t / ROUND)
	if c != _round:
		_round = c
		var way: Array = ROUNDS[c % ROUNDS.size()]
		main.set_length(way[0])
		main.set_gravity_view(way[2])
		main.foveation.set_level(Menu.DEFAULT_FOVEATION if way[1] < 0 else way[1])
		if _flight:
			print("pixels: round %d, %s, foveation %d, gravity view %d; %d pictures, %d watched, %d black, %d undrawn" % [
					c, main.length_text(), main.foveation.level, way[2], _flight.drawn, _flight.watched, _flight.black_frames, _flight.undrawn_frames])
	_scene(main, t)
	_draw()
	watch.id = k
	vertices.id = k
	_notes[k] = "round %d, %.2f s, l %.2f m, %.2f m off the axis, in the zone %s" % [c, t, main._head_pose[0],
			main.space.r(main._head_pose[0]) * (main._head_pose[1] as Vector3).angle_to(Vector3.RIGHT), main.renderer.zone_count]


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
	if s >= APART:
		_by_the_axis(main, roundi(t / DT))
		return
	var out := sp.L + 3.0
	var yaw := 360.0 * _any(c, 1) + 40.0 * _wave(t, 5.0, c, 2)
	var pitch := 45.0 * _wave(t, 7.3, c, 3)
	var roll := 25.0 * _wave(t, 6.1, c, 4)
	if s < 28.0:
		# through the throat and back, turning, up to 2.2 m off its axis (the wall is 3 m off)
		var way := s / 14.0
		var l := lerpf(out, -out, way) if way < 1.0 else lerpf(-out, out, way - 1.0)
		main.place_on_axis(l, yaw + 25.0 * s, pitch, roll)
		_aside(main, 1.1 + 1.1 * _wave(t, 9.7, c, 5), TAU * _any(c, 6) + 0.35 * s)
	elif s < 35.0:
		# before the mouth, across the edge of the curved zone, facing it
		main.place_on_axis(sp.L + 0.9 * _wave(t, 3.7, c, 7), 60.0 * _wave(t, 5.0, c, 2), 0.5 * pitch, roll)
		_aside(main, 1.0 + _wave(t, 4.3, c, 5), TAU * _any(c, 6) + s)
	else:
		# on the floor under it, looking up
		var a := TAU * _any(c, 6) + 0.4 * s
		var from := Vector2(cos(a), sin(a)) * (1.5 + 1.2 * _wave(t, 6.3, c, 5))
		main.place(Vector3(from.x, from.y, 0.0), Vector3(-from.x, -from.y, 0.0), 1.0 if c % 2 == 0 else -1.0, 60.0 + 0.4 * pitch, roll)

	var head := main.camera.transform
	var hp := main.viewer.head(head.origin.y)
	var hf: Array = Viewer.tilt(hp[2], deg_to_rad(main.view_pitch), deg_to_rad(main.view_roll), main._head_forward_xz())
	var balls := []
	var cubes := []
	for i in 2:
		var side := 2.0 * i - 1.0
		var at := Vector3(side * (0.25 + 0.12 * _wave(t, 2.1, c, 10 + i)), -0.2 + 0.2 * _wave(t, 2.9, c, 12 + i), -0.45 + 0.15 * _wave(t, 1.7, c, 14 + i))
		var g := _from_head(sp, hp, hf, head.basis * at)
		balls.append([sp.embed(g[0], g[1]), _colour(Hands.COLOR, Hands.RADIUS)])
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
		var n := Vector3(cos(a) * cos(up), sin(a) * cos(up), sin(up))
		if i % 2 == 0:
			balls.append([sp.embed(l, n), _colour(Toys.BALL_COLORS[i], 0.2 + 0.05 * i)])
		else:
			cubes.append(_cube(sp, [l, n, []], t, c, 1 + i, 0.1 + 0.04 * i))
	bodies = {"balls": balls, "cubes": cubes}


## Picture k by itself: the head anywhere along the throat's axis, looking along it, and cubes in the zone with a
## corner, a place on an edge or the centre within 0.01 rad of the line from an eye to the throat's centre,
## a quarter of them just near it.
func _by_the_axis(main: Main, k: int) -> void:
	var sp: WormholeSpace = main.space
	var rng := RandomNumberGenerator.new()
	rng.seed = 77 + k
	var l := rng.randf_range(-sp.L - 1.5, sp.L + 1.5)
	main.place_on_axis(l, 0.0 if rng.randf() < 0.5 else 180.0, rng.randf_range(-12.0, 12.0), rng.randf_range(-20.0, 20.0))
	var head := main.camera.transform
	var hp := main.viewer.head(head.origin.y)
	var hf: Array = Viewer.tilt(hp[2], deg_to_rad(main.view_pitch), deg_to_rad(main.view_roll), main._head_forward_xz())
	var eyes := []
	for v in 2:
		eyes.append(_from_head(sp, hp, hf, main.xr.get_transform_for_view(v, Transform3D.IDENTITY).origin - head.origin))
	var cubes := []
	while cubes.size() < AXIS_CUBES:
		var eye: Array = eyes[cubes.size() % 2]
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
		var miss := Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)) * way * (0.01 if kind < 3 else 0.3)
		var a := _across(eye[1])
		var b := (eye[1] as Vector3).cross(a)
		var n: Vector3 = (eye[1] + ((miss.x - off.y) * a + (miss.y - off.z) * b) / sp.r(at)).normalized()
		cubes.append(_cube_turned(sp, at, n, a, b, turn, Toys.CUBE_COLORS[cubes.size() % Toys.CUBE_COLORS.size()], half))
	bodies = {"balls": [], "cubes": cubes}


## The viewer moved by metres across the throat's axis, toward the angle a round it.
func _aside(main: Main, metres: float, a: float) -> void:
	var hp := main.viewer.head(main.camera.transform.origin.y)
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
	return _cube_turned(sp, g[0], n, a, b, turn, Toys.CUBE_COLORS[which % Toys.CUBE_COLORS.size()], half)


## A cube at (l, n), its first two axes turn's in (along l, a, b), a and b across n or nearly.
static func _cube_turned(sp: WormholeSpace, l: float, n: Vector3, a: Vector3, b: Vector3, turn: Basis, color: Color, half: float) -> Array:
	var axes: Array[Vector4] = []
	for v: Vector3 in [turn.x, turn.y]:
		var u := v.y * a + v.z * b
		u -= u.dot(n) * n
		axes.append(sp.embed_vector(l, n, Vector4(v.x, u.x, u.y, u.z)).normalized())
	return [sp.embed(l, n), axes[0], (axes[1] - axes[1].dot(axes[0]) * axes[0]).normalized(), _colour(color, half)]
