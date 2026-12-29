class_name BenchPixels
extends RefCounted
## tools/frame.sh run --bench --pixels[=laps]: a flight at the throat and through it with nobody in the
## headset, every picture of both eyes watched for pixels nothing in the scene can have (PixelWatch), and
## every body of the zone for being drawn, each vertex where the light from it comes in (VertexWatch), then, in the second flight of
## the same pictures, each pixel (zone_mark.gdshaderinc). The shapes of issue #77 have their body's own colour, so it is these that
## find them; the first finds what is black.
## The flashes of issue #77 lasted a frame and how often they come depends on the GPU, so no still picture
## and no other machine can show that they are gone.
##
## The flight is what #77 was seen in: at the mouth, in the throat and before it, with both hands' balls and a
## cube turning before the eyes, while other balls and cubes come into the curved zone and leave it, all on
## different frames. That moves every body's slot, its images' meshes and the meshes' lists from frame to
## frame. Each round takes other places, and the rounds of a lap take turns with the length of the throat, the
## foveation, the gravity view and the throat's height over the floor (ROUNDS). A round ends with pictures that have nothing to do with
## one another, by turns: bodies with a corner, an edge, the surface or the centre next to an eye's line to the throat's centre
## (_by_the_axis), where those flashes came from; and one red body, near or far, before both eyes with nothing in between (_one_red).
## Every other body may rightly be hidden by something. This one has to show, so PixelWatch looks for its colour where the light from it comes
## in, in each eye. VertexWatch can't do that: a body out in a flat universe has no mesh when seen from the zone, the floor's pass
## finds it on each pixel's ray, and from outside it is an ordinary mesh, each eye by its own place; and one in the zone has a good
## mesh whose pixels may still be dropped, by their numbers or as if the floor hid them (floor_hides.gdshaderinc).
##
## A picture depends on its number alone (_scene), not on the clock nor on how the headset lies, so a bad one can be drawn
## again: number k is the flight at k * DT whatever the rate it was drawn at. The laps are flown twice, watched
## each way PixelWatch has. Clean is said of a flight with every picture drawn and judged; one that was not is named.
##
## Before each the watch learns the area the lenses never show, which is black on purpose, and has to
## prove itself on this GPU (PROOF): see a patch whose colour is not a number, a picture without its floor,
## bodies of no colour; and for the balls and the cubes, in the left eye and in the right, each by itself: their nodes
## spoiled, the ways to them spoiled, the bodies gone, and good nodes joined wrong. These last are VertexWatch's, the same
## whichever way the pixels are read: proven once.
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
const PROOF := ["clean", "hidden area", "not a number", "undrawn", "dropped", "vertex thrown", "nodes spoiled", "ways spoiled", "bodies gone", "joined wrong", "red body gone"]
enum { CLEAN, HIDDEN, NAN_PATCH, UNDRAWN, DROPPED, THROWN, NODES, PATHS, GONE, JOINED, RED_GONE }
# ZoneSpoil's, every texel of one of VertexWatch.GROUPS at a time
const SPOIL := {NODES: ["_tex", 1, "0.5", "0.5"], PATHS: ["_path", 1, "0.5", "0.5"], GONE: ["_cull", 1, "", "0.0"], JOINED: ["_tex", 3, "other column", ""]}
const GROUPS := VertexWatch.GROUPS
const PROOF_L := 5.0            # m: the head in the fillet, where every way to a body is by its table, none a straight line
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
var _landed := false            # both ways flown
var _patch: MeshInstance3D
var _plain: Array[Shader] = []  # the game's own, of the zone's bodies
var _marked := {}               # each of them -> the same with ZONE_MARK (_mark)
var _red_in_zone := false       # in the picture being made
var _pictures := 0
var _lines := 0
var _round := -1
var _again: Array[int] = []      # pictures with bad bodies, to be drawn once more at the end and kept
var _gaze := Vector3.FORWARD    # of the picture: where foveation is told the eyes look
var _awaited := {}              # pictures drawn and not judged yet: number -> [what was drawn, by PixelWatch, by VertexWatch, _red_in_zone]


class Flight:
	var way: int
	var seen := []                  # [black left, right, undrawn left, right, dropped left, right] of PROOF's parts, the most in a picture
	var proof_pictures := {}        # PROOF's part -> [left, right]
	var proof_marks := [0, 0, 0, 0] # of RED_GONE's pictures: points of the left eye looked at, of the right, those without the body
	var proof_px := {}              # [PROOF's part, the group spoiled] -> pixels astray [left, right], images of bodies that have to be seen, those gone
	var proof := {}                 # [PROOF's part, the group spoiled] -> [vertices, those off or no numbers, images, those gone], each by group
	var started := 0
	var seconds := 0.0
	var drawn := 0
	var watched := 0
	var black_frames := 0
	var undrawn_frames := 0
	var black_px := 0
	var undrawn_px := 0
	var dropped_frames := 0         # with pixels dropped for their numbers: not black, what is behind the body shows
	var hole_frames := 0            # with PixelWatch.HOLE of them
	var astray_frames := 0          # with pixels of a triangle whose corner is not where its light comes from
	var astray_most := 0
	var aimed := [0, 0]             # images of the zone's bodies that have to be seen, by eye (PixelWatch.aimed)
	var lost := [0, 0]              # of them, not there
	var lost_frames := 0
	var dropped_px := 0
	var dropped_most := 0           # in a picture
	var checked := 0                # pictures whose bodies were, every vertex and every image
	var vertices := 0
	var images := []                # looked for, by ROUNDS' round and by group
	var gone := 0                   # of them
	var off_frames := 0             # pictures with a body not where it belongs (VertexWatch.Seen.bad)
	var marks := [0, 0, 0, 0]       # points where the red body has to be seen: out in a flat universe by the left eye, by the right, in the zone likewise
	var unseen := [0, 0, 0, 0]      # of them, without it
	var unseen_frames := 0
	var farthest := Vector2.ZERO    # a node from its body's surface, of its size: balls', cubes'


func begin(b: Bench) -> void:
	_bench = b
	var main := b.main
	main.toys.world.balls.clear()
	main.toys.world.cubes.clear()
	main.menu.visible = false       # its panel is dark, and it follows the head
	watch.report = _report
	watch.picture = _picture
	vertices.report = _vertices
	vertices.watch(main)
	spoil.watch(main.camera, main.renderer.zone_sections)   # before it
	for m in main.renderer.zone_mats:
		_plain.append(m.shader)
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
		_flight.seen.append([0, 0, 0, 0, 0, 0])
	for i in ROUNDS.size():
		_flight.images.append([0, 0, 0, 0])
	flights.append(_flight)
	_proof = 0
	_frame = 0
	_round = -1
	_awaited.clear()
	var main := _bench.main
	_mark(way == PixelWatch.SPLIT)
	main.set_length(ROUNDS[0][0])
	main.set_lift(ROUNDS[0][3])
	main.set_gravity_view(0)
	main.foveation.set_level(Menu.DEFAULT_FOVEATION)
	watch.watch(way, main.xr_view, main.camera, main)


## Draws the next picture in place of the one main has just prepared. True when all is done.
func advance() -> bool:
	if _flight == null:
		# not in begin: the runtime's own signal starts the check, while XRServer goes through its interfaces
		_begin(PixelWatch.WHOLE)
	watch.step()
	if done:
		return true
	if _landed:
		_once_more()
	elif _proof < PROOF.size():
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
	vertices.stop()
	spoil.stop()
	_mark(false)
	for m in _bench.main.renderer.zone_mats:
		m.set_shader_parameter("mark_throw", null)
	bodies = {"balls": [], "cubes": []}
	_patch.queue_free()
	var main := _bench.main
	main.renderer.floor_quad.visible = true
	if main.vis_mask:
		main.vis_mask.visible = true
	main.menu.visible = true
	done = true


## The programs of the zone's bodies: the game's own, or (on) the same but for the colour, by which PixelWatch judges what they have drawn
## (zone_mark.gdshaderinc). The first way flies with the game's and looks at the game's picture; the second, the same pictures again, with the
## marked ones, and so do the proofs with something spoiled. A flag in the game's own would cost every pixel of every body for a check.
func _mark(on: bool) -> void:
	var mats := _bench.main.renderer.zone_mats
	for i in mats.size():
		var own := _plain[i]
		if on and not _marked.has(own):
			_marked[own] = Shader.new()
			_marked[own].code = own.code.replace("shader_type spatial;", "shader_type spatial;\n#define ZONE_MARK")
		var k := i % Renderer.ZONE_LODS.size()
		mats[i].set_shader_parameter("mark_grid", Vector2(Renderer.ZONE_LODS[k][1] / ZoneSections.pieces(k), Renderer.ZONE_LODS[k][2]) if on else null)
		var sh: Shader = _marked[own] if on else own
		if mats[i].shader != sh:
			mats[i].shader = sh


## A vertex of each body thrown aside in an eye (the marked programs only), -1: in none.
func _throw(eye: int) -> void:
	for m in _bench.main.renderer.zone_mats:
		m.set_shader_parameter("mark_throw", eye)


## PROOF's parts are numbered down from -1, four to a part, the flight's pictures up from 0: counts come frames later.
func _number(part: int, group: int) -> void:
	watch.id = -1 - GROUPS.size() * part - group
	vertices.id = watch.id


func _prove() -> void:
	var main := _bench.main
	var group := _frame % GROUPS.size()
	_number(_proof, group)
	bodies = {"balls": [], "cubes": []}
	main.place_head(PROOF_L, Vector3.RIGHT, Main.ON_AXIS)
	watch.marks.clear()
	if _proof == RED_GONE:
		_one_red(main, _frame)
		bodies = {"balls": [], "cubes": []}
	elif _proof >= DROPPED:
		_by_the_axis(main, _frame, PROOF_L)
	if _proof == DROPPED:
		for b: Array in bodies.balls + bodies.cubes:
			b[-1] = Vector4(-1.0, -1.0, -1.0, b[-1].w)
	_draw()
	_throw(group % 2 if _proof == THROWN else -1)
	spoil.kinds = []
	if SPOIL.has(_proof):
		var balls := main.renderer.zone_count.x
		var slots := Vector2i(0, balls) if group < 2 else Vector2i(balls, balls + main.renderer.zone_count.y)
		spoil.kinds = [SPOIL[_proof] + [Vector4i(slots.x, slots.y, group % 2, group % 2 + 1)]]
	_frame += 1
	_patch.visible = _proof == NAN_PATCH
	main.renderer.floor_quad.visible = _proof != UNDRAWN
	if main.vis_mask:
		main.vis_mask.visible = _proof != CLEAN
	watch.learn = _proof == HIDDEN and _frame > settle
	if _frame < settle + proof_frames:
		return
	_frame = 0
	_proof += 1
	if _proof == SPOIL.keys()[0] and _flight.way > 0:
		_flight.proof = flights[0].proof
		_flight.proof_px.merge(flights[0].proof_px)     # keeps its own
		_proof += SPOIL.size()
	_mark(_flight.way == PixelWatch.SPLIT or _proof >= DROPPED and _proof < RED_GONE)
	if _proof < PROOF.size():
		return
	spoil.kinds = []
	var seen := _flight.seen
	Journal.line("pixels: %s, proof, most in a picture [black left, right, undrawn left, right, dropped left, right]: " % WAYS[_flight.way],
			", ".join(range(NODES if _flight.way > 0 else RED_GONE).map(func(i: int) -> String: return "%s %s" % [PROOF[i], seen[i]])))
	for part: int in SPOIL if _flight.way == 0 else {}:
		for g in GROUPS.size():
			Journal.line("pixels: %s, proof, %s: %s [vertices, off, images, gone, each %s]: %s" % [WAYS[_flight.way], PROOF[part], GROUPS[g],
					", ".join(GROUPS), _flight.proof.get([part, g], [])])
	Journal.line("pixels: %s, proof, %s [points left, right, without the body left, right]: %s" % [WAYS[_flight.way], PROOF[RED_GONE], _flight.proof_marks])
	failed = _unproven(_flight)
	if failed != "":
		_land()
		return
	_flight.started = Time.get_ticks_msec()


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
	for z in 2:
		# in each eye's, balls and cubes together (the cubes hide most of the balls there): what is wrong with it, and nothing in the other
		var px := [[0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0]]
		for i in 2:
			for g in [z, z + 2]:
				var n: Array = f.proof_px.get([[THROWN, GONE][i], g], [0, 0, 0, 0, 0, 0])
				for k in 6:
					px[i][k] += n[k]
		if px[0][z] == 0 or px[0][1 - z] > 0:
			return "%s in one eye: %s pixels astray, left and right" % [PROOF[THROWN], px[0].slice(0, 2)]
		if px[1][4 + z] == 0 or px[1][5 - z] > 0:
			return "%s in one eye: the pixels lack %s of %s images, left and right" % [PROOF[GONE], px[1].slice(4), px[1].slice(2, 4)]
	if mini(seen[DROPPED][4], seen[DROPPED][5]) == 0:
		return "dropped pixels went unseen"
	var out := f.proof_marks
	if mini(out[0], out[1]) == 0 or out[2] != out[0] or out[3] != out[1]:
		return "the red body missing went unseen: %s" % [out]
	for part: int in SPOIL:
		for g in GROUPS.size():
			# of the group spoiled nearly all (joined wrong: each vertex is right, of the triangles only the large
			# ones are looked at), of the others nothing
			var n: Array = f.proof.get([part, g], [])
			if n.is_empty():
				return "no picture of %s, %s was judged" % [GROUPS[g], PROOF[part]]
			var all: PackedInt32Array = n[2 if part == GONE else 0]
			var bad: PackedInt32Array = n[3 if part == GONE else 1]
			if all[g] == 0 or bad[g] < (0.9 if part != JOINED else 1e-4) * all[g]:
				return "%s, %s: only %d of %d seen" % [GROUPS[g], PROOF[part], bad[g], all[g]]
			for k in GROUPS.size():
				if k != g and n[1][k] + n[3][k] > 0:
					return "%s, %s: seen in %s too" % [GROUPS[g], PROOF[part], GROUPS[k]]
	return ""


## Why a flight says nothing, however clean, "" if it does: something was not drawn or not judged.
func lacks(f: Flight) -> String:
	if f.drawn != pictures():
		return "only %d of %d pictures were drawn" % [f.drawn, pictures()]
	if f.watched != f.drawn:
		return "the pixels of only %d of %d pictures were watched" % [f.watched, f.drawn]
	if f.checked != f.drawn:
		return "the bodies of only %d of %d pictures were checked" % [f.checked, f.drawn]
	for i in ROUNDS.size():
		for g in GROUPS.size():
			if f.images[i][g] == 0:
				return "no %s in round %d" % [GROUPS[g], i]
	if f.way == PixelWatch.SPLIT and f.aimed.min() == 0:
		return "no body of the zone was looked for in the pixels"
	if f.marks.min() == 0:
		return "no red body was looked for out in a flat universe or in the zone"
	return ""


func _land() -> void:
	var f := _flight
	for number: int in _awaited:
		if _lines < LINES:
			_lines += 1
			Journal.line("pixels: not checked: %s %d: %s%s; %s" % [WAYS[f.way], number, "" if _awaited[number][1] else "its pixels ",
					"" if _awaited[number][2] else "its bodies", _awaited[number][0]])
	if failed == "":
		failed = lacks(f)
	Journal.line("pixels: %s, %.1f s, %d pictures of both eyes, %d watched; black in %d (%d pixels), undrawn in %d (%d pixels)"
			% [WAYS[f.way], f.seconds, f.drawn, f.watched, f.black_frames, f.black_px, f.undrawn_frames, f.undrawn_px])
	Journal.line("pixels: %s, the zone's bodies: %d pictures checked, wrong in %d; %d vertices drawn; images looked for %d (%s), gone %d; the farthest node off the surface: a ball's %.4f of the radius, a cube's %.4f of the half size"
			% [WAYS[f.way], f.checked, f.off_frames, f.vertices, f.images.reduce(func(n: int, r: Array) -> int: return n + r[0] + r[1] + r[2] + r[3], 0),
			", ".join(range(GROUPS.size()).map(func(g: int) -> String: return "%s %d" % [GROUPS[g], f.images.reduce(func(n: int, r: Array) -> int: return n + r[g], 0)])),
			f.gone, f.farthest.x, f.farthest.y])
	if f.way == PixelWatch.SPLIT:
		Journal.line("pixels: %s, pixels of the zone's bodies dropped for their numbers: %d in %d pictures, %d in one at most; of a triangle whose corner is not where its light comes in: %d in one at most, in %d"
				% [WAYS[f.way], f.dropped_px, f.dropped_frames, f.dropped_most, f.astray_most, f.astray_frames])
		Journal.line("pixels: %s, images of the zone's bodies that have to be seen, left, right: %s, not in the pixels %s, in %d pictures"
				% [WAYS[f.way], f.aimed, f.lost, f.lost_frames])
	Journal.line("pixels: %s, the red body, points [out in a flat universe left, right, in the zone left, right]: looked for at %s, not there at %s, in %d pictures"
			% [WAYS[f.way], f.marks, f.unseen, f.unseen_frames])
	if failed == "" and f.way + 1 < WAYS.size():
		watch.stop()
		_begin(f.way + 1)
		return
	_landed = true
	_frame = 0


## PixelWatch keeps only pictures with bad pixels, and a body in the wrong place has none. A picture depends on its number
## alone: the first with bad bodies are drawn again and kept too.
func _once_more() -> void:
	if not _again.is_empty():
		show(_again[0])
		watch.enough = 0 if _frame == 2 * settle else 1000000000
		_frame += 1
		if _frame == 4 * settle:
			_frame = 0
			_again.pop_front()
		return
	done = true
	stop()
	var bad := 0
	for x in flights:
		bad += x.black_frames + x.undrawn_frames + x.hole_frames + x.off_frames + x.unseen_frames + x.lost_frames + x.astray_frames
	Journal.line("pixels: ", ("FAILED, " + failed) if failed != "" else ("clean" if bad == 0 else "BAD, in %d pictures" % bad))


## A picture judged by one of the two watches, what _awaited has on it: off the list when by both.
func _judged(number: int, by: int) -> Array:
	if not _awaited.has(number):
		return ["", true, true, false]
	var a: Array = _awaited[number]
	a[by] = true
	if a[1] and a[2]:
		_awaited.erase(number)
	return a


func _vertices(seen: VertexWatch.Seen) -> void:
	if done or _landed:
		return
	if seen.id < 0:
		var part := (-1 - seen.id) / GROUPS.size()
		if part != _proof or _frame <= settle or not SPOIL.has(part) or not seen.whole:
			return
		var n: Array = _flight.proof.get_or_add([part, (-1 - seen.id) % GROUPS.size()], [])
		var now := [seen.vertices, seen.off.duplicate(), seen.images, seen.gone]
		for g in GROUPS.size():
			now[1][g] += seen.no_number[g]
		if n.is_empty():
			n.append_array(now)
		else:
			for i in n.size():
				for g in GROUPS.size():
					n[i][g] += now[i][g]
		return
	if not seen.judged():
		return                      # stays on the list
	var note: String = _judged(seen.id, 2)[0]
	var sum := VertexWatch.Seen.sum
	_flight.checked += 1
	_flight.vertices += sum.call(seen.vertices)
	_flight.gone += sum.call(seen.gone)
	var c := int(seen.id * DT / ROUND) % ROUNDS.size()
	for g in GROUPS.size():
		_flight.images[c][g] += seen.images[g]
	_flight.farthest = _flight.farthest.max(seen.farthest)
	if not seen.bad():
		return
	_flight.off_frames += 1
	if _again.size() < PICTURES and not seen.id in _again:
		_again.append(seen.id)
	if _lines < LINES:
		_lines += 1
		Journal.line("pixels: bad bodies %s %d [%s]: of %s vertices %s not numbers, %s off, the farthest node %s of the size off the surface, one of them %s; of %s images %s gone, one of them %s; the eyes %.4f m off; %s" % [
				WAYS[_flight.way], seen.id, ", ".join(GROUPS), seen.vertices, seen.no_number, seen.off, seen.farthest, seen.first,
				seen.images, seen.gone, seen.first_gone, seen.eyes, note])


func _report(n: PackedInt32Array) -> void:
	if done or _landed:
		return
	var bad := [n[PixelWatch.BLACK_L], n[PixelWatch.BLACK_R], n[PixelWatch.UNDRAWN_L], n[PixelWatch.UNDRAWN_R]]
	var dropped := [n[PixelWatch.DROPPED_L], n[PixelWatch.DROPPED_R]]
	var number := n[PixelWatch.ID]
	if number < 0:
		if (-1 - number) / GROUPS.size() == _proof and _proof < PROOF.size() and _frame > settle:
			for i in 6:
				_flight.seen[_proof][i] = maxi(_flight.seen[_proof][i], (bad + dropped)[i])
			for i in 4:
				_flight.proof_marks[i] += n[PixelWatch.ASKED_L + i]
			var px: Array = _flight.proof_px.get_or_add([_proof, (-1 - number) % GROUPS.size()], [0, 0, 0, 0, 0, 0])
			for i in 6:
				px[i] += n[(PixelWatch.ASTRAY_L if i < 2 else PixelWatch.AIMED_L - 2) + i]
		return
	if n[PixelWatch.SEEN] <= 0:
		return                      # stays on the list
	var drawn := _judged(number, 1)
	var note: String = drawn[0]
	_flight.watched += 1
	_flight.dropped_px += dropped[0] + dropped[1]
	_flight.dropped_frames += int(dropped.max() > 0)
	_flight.dropped_most = maxi(_flight.dropped_most, dropped[0] + dropped[1])
	if dropped[0] + dropped[1] >= PixelWatch.HOLE:
		_flight.hole_frames += 1
		_bad(number, "%s pixels of the zone's bodies left and right dropped for their numbers" % [dropped], note)
	var astray := n[PixelWatch.ASTRAY_L] + n[PixelWatch.ASTRAY_R]
	_flight.astray_most = maxi(_flight.astray_most, astray)
	if astray > 0:
		_flight.astray_frames += 1
		_bad(number, "%d pixels of the zone's bodies in the left eye and %d in the right are of a triangle whose corner is not where its light comes in" % [
				n[PixelWatch.ASTRAY_L], n[PixelWatch.ASTRAY_R]], note)
	for i in 2:
		_flight.aimed[i] += n[PixelWatch.AIMED_L + i]
		_flight.lost[i] += n[PixelWatch.LOST_L + i]
	if n[PixelWatch.LOST_L] + n[PixelWatch.LOST_R] > 0:
		_flight.lost_frames += 1
		_bad(number, "of the zone's bodies' images that have to be seen the pixels lack %d of %d in the left eye, %d of %d in the right" % [
				n[PixelWatch.LOST_L], n[PixelWatch.AIMED_L], n[PixelWatch.LOST_R], n[PixelWatch.AIMED_R]], note)
	for i in 2:
		_flight.marks[2 * int(drawn[3]) + i] += n[PixelWatch.ASKED_L + i]
		_flight.unseen[2 * int(drawn[3]) + i] += n[PixelWatch.MISSING_L + i]
	if n[PixelWatch.MISSING_L] + n[PixelWatch.MISSING_R] > 0:
		_flight.unseen_frames += 1
		_bad(number, "the red body is not at %d of %d points of the left eye, %d of %d of the right" % [
				n[PixelWatch.MISSING_L], n[PixelWatch.ASKED_L], n[PixelWatch.MISSING_R], n[PixelWatch.ASKED_R]], note)
	if bad.max() == 0:
		return
	_flight.black_px += bad[0] + bad[1]
	_flight.undrawn_px += bad[2] + bad[3]
	_flight.black_frames += int(bad[0] + bad[1] > 0)
	_flight.undrawn_frames += int(bad[2] + bad[3] > 0)
	_bad(number, "black %d %d, undrawn %d %d, black within left (%d %d)-(%d %d), right (%d %d)-(%d %d)" % [bad[0], bad[1], bad[2], bad[3],
			n[PixelWatch.X0_L], n[PixelWatch.Y0_L], n[PixelWatch.X1_L], n[PixelWatch.Y1_L],
			n[PixelWatch.X0_R], n[PixelWatch.Y0_R], n[PixelWatch.X1_R], n[PixelWatch.Y1_R]], note)


func _bad(number: int, what: String, note: String) -> void:
	if _lines < LINES:
		_lines += 1
		Journal.line("pixels: bad %s %d, %s; %s" % [WAYS[_flight.way], number, what, note])


func _picture(number: int, pair: Array[Image]) -> void:
	if number < 0:
		_flight.proof_pictures[(-1 - number) / GROUPS.size()] = pair
		return
	if _pictures >= PICTURES and not _landed:
		return
	_pictures += int(not _landed)
	for e in 2:
		Journal.line("pixels: picture %d %s %s" % [number, ["left", "right"][e], Marshalls.raw_to_base64(pair[e].save_png_to_buffer())])


# ---------------------------------------------------------------- the flight

func _draw() -> void:
	var main := _bench.main
	var head := main.camera.transform
	main._head_pose = main.viewer.head(head.origin.y)
	main.draw_toys()
	main.renderer.set_head(main._head_pose[0], main._head_pose[1], main._head_pose[2], head.origin)
	vertices.expect(main._head_pose, head.origin, bodies)
	# among the field lines one may rightly be before a body
	watch.aimed = vertices if main.renderer.gravity_view < 2 and main.renderer.zone_mats[0].shader != _plain[0] else null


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
	_draw()
	main.foveation.set_gaze(_gaze, true)
	watch.id = k
	vertices.id = k
	_awaited[k] = ["round %d, %.2f s, l %.2f m, %.2f m off the axis, in the zone %s" % [c, t, main._head_pose[0],
			main.space.r(main._head_pose[0]) * (main._head_pose[1] as Vector3).angle_to(Vector3.RIGHT), main.renderer.zone_count], false, false, _red_in_zone]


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
		if low:
			up = absf(up)
		var n := Vector3(cos(a) * cos(up), sin(a) * cos(up), sin(up))
		if i % 2 == 0:
			balls.append([sp.embed(l, n), _colour(Toys.BALL_COLORS[i], 0.2 + 0.05 * i)])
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
			balls.append([sp.embed(at, n), _colour(Toys.BALL_COLORS[i % Toys.BALL_COLORS.size()], half)])
		else:
			cubes.append(_cube_turned(sp, at, n, a, b, turn, Toys.CUBE_COLORS[i % Toys.CUBE_COLORS.size()], half))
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
				return clear.call(Vector4(c.x, c.y, c.z - sp.lift, sp.h if i < main.renderer.lens_static_n.x else -sp.h), Renderer._lens_reach(scene, i))):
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
				bodies.balls.append([E, _colour(Toys.BALL_COLORS[i], 0.25)])
			else:
				bodies.cubes.append(_cube_turned(sp, at, n, _across(n), n.cross(_across(n)), turn, Toys.CUBE_COLORS[i], 0.25))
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
	return _cube_turned(sp, g[0], n, a, b, turn, Toys.CUBE_COLORS[which % Toys.CUBE_COLORS.size()], half)


## A cube at (l, n), its first two axes turn's in (along l, a, b), a and b across n or nearly.
static func _cube_turned(sp: WormholeSpace, l: float, n: Vector3, a: Vector3, b: Vector3, turn: Basis, color: Color, half: float) -> Array:
	var axes: Array[Vector4] = []
	for v: Vector3 in [turn.x, turn.y]:
		var u := v.y * a + v.z * b
		u -= u.dot(n) * n
		axes.append(sp.embed_vector(l, n, Vector4(v.x, u.x, u.y, u.z)).normalized())
	return [sp.embed(l, n), axes[0], (axes[1] - axes[1].dot(axes[0]) * axes[0]).normalized(), _colour(color, half)]
