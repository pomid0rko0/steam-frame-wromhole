extends SceneTree
## The floor does not give way to toys that push each other, most of all while it closes the throat they lie in (issue #333):
## no picture, exit status 1 on any failure:
##   godot --path . --headless --xr-mode off -s res://tests/floor_closing_test.gd
## As the throat's centre passes its radius under the floor, there is no floor left all along the cylinder at once. The
## nearest place for whatever lay there is the mouth, one place for all. They used to be put there one inside another and
## threw each other out, up to 1 m into the floor and up to 2.5 m in a frame.
## 1. SETS of toys on the throats of LENGTHS, ARRANGEMENTS of each, from -1.5 m down by the menu's step in every frame of
##    60 a second. In no frame, as it is drawn, is a toy deeper in the floor than DEEP. The change of height gives none
##    any speed, and the physics gives them all together no energy. No two are drawn deeper in each other than INTO. As
##    the throat closes they come to its mouth, no farther than a row of all of them would reach. None but those it takes
##    there goes farther in a frame, the change and the physics together, than its speed and the floor's wall take it, but
##    for JERK, and once it has closed, but for STIR.
## 2. No throat near: a toy that lies, another put into it from above or a hand pressed on it, a cube a hand pushes under an
##    overhang, and all the toys the world holds dropped in a heap. None is deeper than DEEP, and none that has come to
##    rest deeper than a contact at rest.
## 3. What a hand holds at the mouth stays there: the others go out of it.
## 4. The height changed at a stroke, as the menu's A does, the toys lying along the throat: after the step of the physics that
##    follows none is deeper in the floor than DEEP, and no two balls in each other but for what a frame's physics parts.
## 5. All the toys thrown about in the throat, its height going up and down five times as fast as the menu's: hard hits, which
##    turn a cube by degrees at once. None is deeper in the floor than DEEP.
## 6. One cube alone on the bent floor of a throat that stands: it stays where it is put and falls asleep.
## 7. A cube in the air struck from above, and one thrown at the bent floor, spinning: hits that turn it by degrees or push it by
##    centimetres in a step. One toy going along the throat as it closes. None is deeper in the floor than DEEP.
## 8. Toys that hands press onto others, the height changing: the world does not move the held ones, and none of the others leaps.
## 9. All the toys put into one place and the height changed: none is lost, to infinity or to no number at all.
## 10. The densest the toys can be as the throat closes: all of them of the biggest size and abreast. Each finds its free place long before it
##    runs out of tries (BallWorld._make_room).
## 11. A cube sliding through the throat's end, where one end of an edge is over a bulge and the other is not. By all along its
##    edges it is no deeper in the floor than DEEP.
## 12. A pile by the mouth, the height raised by the menu's step till the throat is open. None is deeper in the floor than DEEP, no two in
##    each other than INTO, and none goes farther in a frame than its speed and the floor's wall take it, but for STIR.
## 13. Toys lying in the throats of LENGTHS, the height taken by the menu's step all its way (WAY): up, down till the throat is closed,
##    and up. The change takes none from the cylinder to its mouth, up to 40 m, but where the closing floor leaves no place in it as
##    high over the floor as the toy's size. Else none goes farther in a frame than its speed and the floor's wall take it, but for
##    STIR as the floor goes away from under it, and for JERK as it comes up. None is deeper in the floor than LYING.
## 14. Toys afloat in the middle of a long throat, where they weigh next to nothing, the height going down and up: the change carries what
##    the floor does not touch no farther than it goes itself, the menu's step.
## 15. Toys lying on the floor under the mouth, the throat going up from them by the menu's step: they lie on.
## 16. One toy on another by the mouth, the height by one step of the menu: they go as one. What the change brings one into another by it
##    also takes apart (BallWorld._make_room), and that must not be for a pile that only goes with the floor.
## One toy alone on a floor that moves, and who stands on it: tests/floor_test.gd.

const U := preload("res://tests/util.gd")
const LENGTHS := [8.0, 30.0, 79.37]
const ARRANGEMENTS := 5
const SETS := [[3, 3], [BallWorld.MAX_BALLS, BallWorld.MAX_CUBES]]    # balls, cubes
const FROM := -1.5                      # m, and
const TO := -4.6
const DIVISIONS := Menu.LiftRow.DIVISIONS
const FRAME := 1.0 / 60.0
const BIGGEST := 0.25                   # m: a ball's radius, half a cube's edge
# m: a support at rest may be so deep, and by so much the physics is wrong about the floor on a short way (BallWorld._over_floor)
const DEEP := BallWorld.DEEP + 2e-4
# m in a frame, as it is drawn, beyond its speed's way and the wall's (_wall). Where the throat narrows till two that lay side
# by side have to lie one behind the other, one has to go past the other, by half of both: of two cubes askew, by their diagonals.
const JERK := 2.0 * 1.7321 * BIGGEST
const INTO := 0.1                       # m: half the least toy, as drawn. Put into one place they were 0.28 m in each other
const STIR := BIGGEST                   # and then the pit at the mouth only sinks away under them, and nothing forces any so far
# m: the height that a frame's physics may lift all the toys by, by the energy it gives them. Taking a toy out of the floor and
# out of another costs 0.02 m at the most; threw it them out of each other, it was 0.07 to 0.16 m.
const RISE := 0.04
# Of 90 piles raised with the throat's centre those in which a toy has the longest ways to a free place. Let go as far as four times the
# change had carried it, one leapt 0.37 m in 32 and 0.35 m in 28.
const RAISED := [28, 32, 36, 46]
const WAY := [FROM, 8.0, TO, 8.0]       # m
# m: and one asleep on the bent floor under the mouth for a step of the row (BallWorld.shifted)
const LYING := 2e-3

var scene: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scene.json"))
var sp: WormholeSpace
var world: BallWorld
var none: Array[BallWorld.Ball] = []


func _initialize() -> void:
	for set: Array in SETS:
		_closing(set[0], set[1])
	_pressed()
	_overhang()
	_heaps()
	_held()
	_strokes()
	_thrown()
	_alone()
	_struck()
	_running()
	_pressed_by_hand()
	_in_one_place()
	_densest()
	_sliding()
	_raised()
	_whole_way()
	_afloat()
	_under_the_mouth()
	_piled()
	U.finish(self)


## How far over the floor its lowest place is, m.
## How far over the floor b's lowest place is, negative: in it. A cube's corners are looked at besides, each by itself.
func _over(b: BallWorld.Body) -> float:
	var out := world._gap([b.l, b.n, BallWorld._carried(b)], b)
	return minf(out, _edges(b, 1)) if b is BallWorld.Cube else out


## The lowest of a cube's edges over the floor, each looked at in as many places and one.
func _edges(c: BallWorld.Cube, parts: int) -> float:
	var box := world.box4(c)
	if box[0].z + sp.lift > 1.75 * c.half:
		return INF
	var B := Projection(box[0], box[1], box[2], box[3])
	var least := INF
	for k in 3:
		for m in 4:
			var p := Vector3.ZERO
			p[(k + 1) % 3] = c.half if m % 2 else -c.half
			p[(k + 2) % 3] = c.half if m / 2 else -c.half
			for i in parts + 1:
				p[k] = c.half * (2.0 * i / parts - 1.0)
				world._on_box(B, box[4], p)
				least = minf(least, world._on_h)
	return least


func _at(b: BallWorld.Body) -> Vector4:
	return sp.embed(b.l, b.n)


func _mass(b: BallWorld.Body) -> float:
	return BallWorld.cube_mass(b) if b is BallWorld.Cube else pow((b as BallWorld.Ball).radius, 3.0)


## anew: those the throat has let out in this frame. How high they lie by the mouth is not the physics' gift.
func _energy(toys: Array, anew: Array[bool] = []) -> float:
	var sum := 0.0
	for i in toys.size():
		var b: BallWorld.Body = toys[i]
		var high := 0.0 if not anew.is_empty() and anew[i] else sp.potential(b.l, b.n)
		sum += _mass(b) * (0.5 * b.U.length_squared() + BallWorld.GRAVITY * high)
		if b is BallWorld.Cube:
			sum += 0.5 * BallWorld.cube_inertia(b) * (b as BallWorld.Cube).w.length_squared()
	return sum


## How deep the deepest two are in each other, m: along the line of their centres and along each side of either they are apart by
## less than both reach that way, and here by how much the least.
func _into(toys: Array) -> float:
	var shapes := toys.map(func(b: BallWorld.Body) -> Array: return [_at(b), (b as BallWorld.Cube).half if b is BallWorld.Cube else 0.0,
			(world.box4(b) as Array).slice(1, 4) if b is BallWorld.Cube else [], BallWorld._reach(b)])
	var deepest := 0.0
	for i in shapes.size():
		for j in i:
			var p: Array = shapes[i]
			var q: Array = shapes[j]
			var D: Vector4 = p[0] - q[0]
			if D.length() >= p[3] + q[3] - deepest:
				continue
			var least := INF
			for A: Vector4 in [D.normalized()] + p[2] + q[2]:
				var both := -absf(D.dot(A))
				for one: Array in [p, q]:
					both += one[3] if one[2].is_empty() else one[1] * one[2].reduce(func(sum: float, E: Vector4) -> float: return sum + absf(E.dot(A)), 0.0)
				least = minf(least, both)
			deepest = maxf(deepest, least)
	return deepest


## Where the floor ends in the closed throat: r = -lift, the one point of the space there that touches it.
func _mouth(side: float) -> Vector4:
	return sp.embed(side * sp.l_of_r(-sp.lift), Vector3(0.0, 0.0, 1.0))


## How far the floor's wall has gone since that height: the free tube along the top of the open throat has got narrower, and
## the pit at the mouth of the closed one has gone outwards.
func _wall(old: float) -> float:
	if sp.lift <= -sp.Rout:
		return 0.0
	if sp.lift > -sp.rho0:
		return sp.rho0 * (acos(-old / sp.rho0) - acos(-sp.lift / sp.rho0))
	var now := sp.lift
	var there := _mouth(1.0)
	sp.lift = minf(old, -sp.rho0)
	var from := _mouth(1.0)
	sp.lift = now
	return there.distance_to(from)


## Toys at rest on the floor inside the throat, wherever rng says.
func _lay(rng: RandomNumberGenerator, balls: int, cubes: int) -> void:
	world = BallWorld.new(sp, scene)
	for i in balls + cubes:
		var z := -sp.lift / sp.rho0
		var side := Vector2.from_angle(rng.randf_range(-0.5, 0.5) + (PI if rng.randf() < 0.5 else 0.0)) * sqrt(1.0 - z * z)
		var n := Vector3(side.x, side.y, z)
		var l := rng.randf_range(-0.8, 0.8) * sp.Lc
		var size := rng.randf_range(0.1, BIGGEST)
		if i < balls:
			world.settle(world.add(l, n, Vector4.ZERO, size, Color.WHITE))
			continue
		var up := sp.height_grad(l, n).normalized()
		var e := Vector3(0.0, 0.0, 1.0).cross(n).normalized()
		var yaw := rng.randf_range(-PI, PI)
		var F := [Vector4(cos(yaw), sin(yaw) * e.x, sin(yaw) * e.y, sin(yaw) * e.z), up,
				Vector4(-sin(yaw), cos(yaw) * e.x, cos(yaw) * e.y, cos(yaw) * e.z)]
		world.settle(world.add_cube(l, n, Vector4.ZERO, F, Vector3.ZERO, size, Color.WHITE))
	for k in 240:
		world.step(FRAME, none)


## The greatest value of each kind, and where it was.
class Worst:
	var most := {}

	func see(what: String, value: float, where: String) -> void:
		if value > most.get(what, [0.0, ""])[0]:
			most[what] = [value, where]

	func of(what: String) -> float:
		return most.get(what, [0.0, ""])[0]

	func text(what: String, unit := "m") -> String:
		return "%.4f %s%s" % [of(what), unit, most.get(what, [0.0, ""])[1]]


func _closing(balls: int, cubes: int) -> void:
	var worst := Worst.new()
	var caught := 0
	for cyl: float in LENGTHS:
		for k in ARRANGEMENTS:
			var rng := RandomNumberGenerator.new()
			rng.seed = 333 + k
			sp = WormholeSpace.new(3.0, 5.0, 1.0, FROM)
			sp.set_length(cyl)
			_lay(rng, balls, cubes)
			var toys: Array = world.balls + world.cubes
			var weight: float = BallWorld.GRAVITY * toys.map(_mass).reduce(func(p: float, q: float) -> float: return p + q)
			var row := 0.0
			for b: BallWorld.Body in toys:
				row += 2.0 * BallWorld._reach(b)
			for tick in range(roundi(FROM * DIVISIONS) - 1, roundi(TO * DIVISIONS) - 1, -1):
				var old := sp.lift
				var was := toys.map(_at)
				var speeds := toys.map(func(b: BallWorld.Body) -> float: return b.U.length())
				var open := absf(old) < sp.rho0
				var inside := toys.map(func(b: BallWorld.Body) -> bool: return absf(b.l) < sp.Lc)
				sp.lift = float(tick) / DIVISIONS
				world.shifted(old)
				var there := toys.map(_at)
				var left: Array[bool] = []
				for i in toys.size():
					var b: BallWorld.Body = toys[i]
					var where := " (%s %d, cylinder %.0f m, arrangement %d, centre at %.2f m)" % ["ball" if i < balls else "cube", i, cyl, k, sp.lift]
					left.append(inside[i] and absf(b.l) >= sp.Lc)
					caught += int(left[i])
					worst.see("given", absf(b.U.length() - speeds[i]), where)
					if open and sp.lift <= -sp.rho0:
						worst.see("far", there[i].distance_to(_mouth(signf(b.l))) / row, where)
				var before := _energy(toys, left)
				world.step(FRAME, none)
				worst.see("rise", (_energy(toys, left) - before) / weight, " (cylinder %.0f m, arrangement %d, centre at %.2f m)" % [cyl, k, sp.lift])
				worst.see("into", _into(toys), " (cylinder %.0f m, arrangement %d, centre at %.2f m)" % [cyl, k, sp.lift])
				for i in toys.size():
					var b: BallWorld.Body = toys[i]
					var where := " (%s %d, cylinder %.0f m, arrangement %d, centre at %.2f m)" % ["ball" if i < balls else "cube", i, cyl, k, sp.lift]
					var speed := maxf(b.U.length(), speeds[i])
					worst.see("under", -_over(b), where)
					if not left[i]:              # (from the cylinder there is no way out but at a stroke)
						worst.see("jerked" if sp.lift > -sp.rho0 - 0.01 else "stirred", _at(b).distance_to(was[i]) - speed * FRAME - _wall(old), where)
	var tag := "%d balls and %d cubes on the floor of a throat that closes: " % [balls, cubes]
	var all := (balls + cubes) * LENGTHS.size() * ARRANGEMENTS
	U.check(tag + "it takes most of them out of the cylinder", caught >= 0.8 * all, "%d of %d" % [caught, all])
	U.check(tag + "none goes into the floor", worst.of("under") <= DEEP, worst.text("under"))
	U.check(tag + "the change of height gives none any speed", worst.of("given") < 1e-3, worst.text("given", "m/s"))
	U.check(tag + "the physics gives them no energy", worst.of("rise") < RISE, worst.text("rise") + " higher all of them, by what it gives them in a frame")
	U.check(tag + "no two are in each other", worst.of("into") < INTO, worst.text("into"))
	U.check(tag + "they come to its mouth", worst.of("far") > 0.0 and worst.of("far") < 1.0, worst.text("far", "of a row of them") + " from it at most")
	U.check(tag + "and none that is not taken there jerks", worst.of("jerked") < JERK, worst.text("jerked") + " farther in a frame than its speed and the wall take it")
	U.check(tag + "nor any once it has closed", worst.of("stirred") < STIR, worst.text("stirred"))


func _pressed() -> void:
	var worst := Worst.new()
	sp = WormholeSpace.new(3.0, 5.0, 1.0, 5.0)
	var place := func(x: Vector3) -> Array: return sp.point_from_chart(1.0, x)
	for lies: String in ["ball", "cube"]:
		for on: String in ["ball", "cube", "hand"]:
			for aside: float in [0.0, 0.05, 0.12]:
				world = BallWorld.new(sp, scene)
				var hands: Array[BallWorld.Ball] = []
				var toys := []
				for one: Array in [[lies, Vector3(15.0, 0.0, 0.2)], [on, Vector3(15.0 + aside, 0.03, 0.5)]]:
					var p: Array = place.call(one[1])
					if one[0] == "cube":
						var F := []
						for e: Vector3 in [Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)]:
							F.append(WormholeSpace.vector_from_chart(1.0, p[1], e))
						toys.append(world.add_cube(p[0], p[1], Vector4.ZERO, F, Vector3.ZERO, 0.2, Color.WHITE))
					elif one[0] == "ball":
						toys.append(world.add(p[0], p[1], Vector4.ZERO, 0.2, Color.WHITE))
					else:
						var hand := BallWorld.Ball.new()
						hand.l = p[0]
						hand.n = p[1]
						hand.radius = 0.2
						hand.held = &"right_hand"
						hands.append(hand)
				for k in 30:
					world.step(FRAME, hands)
					for b: BallWorld.Body in toys:
						worst.see("under", -_over(b), " (a %s under a %s, %.2f m aside, frame %d)" % [lies, on, aside, k])
	U.check("what is put into a toy that lies does not press it into the floor", worst.of("under") <= DEEP, worst.text("under"))


func _heaps() -> void:
	var worst := Worst.new()
	var lying := 0
	sp = WormholeSpace.new(3.0, 5.0, 1.0, 5.0)
	for k in 8:
		var rng := RandomNumberGenerator.new()
		rng.seed = k
		world = BallWorld.new(sp, scene)
		for i in BallWorld.MAX_BALLS + BallWorld.MAX_CUBES:
			var p := sp.point_from_chart(1.0, Vector3(15.0 + rng.randf_range(-0.4, 0.4), rng.randf_range(-0.4, 0.4), 0.3 + 0.25 * i))
			var size := rng.randf_range(0.1, 0.25)
			if i % 7 < 4:
				world.add(p[0], p[1], Vector4.ZERO, size, Color.WHITE)
				continue
			var turn := Basis(Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized(), rng.randf_range(0.0, PI))
			var F := []
			for e: Vector3 in [turn.x, turn.y, turn.z]:
				F.append(WormholeSpace.vector_from_chart(1.0, p[1], e))
			world.add_cube(p[0], p[1], Vector4.ZERO, F, Vector3.ZERO, size, Color.WHITE)
		for f in 300:
			world.step(FRAME, none)
			for b: BallWorld.Body in world.balls + world.cubes:
				var under := -_over(b)
				var where := " (%s %s, heap %d, frame %d)" % ["ball" if b is BallWorld.Ball else "cube", b.id, k, f]
				worst.see("under", under, where)
				if BallWorld.asleep(b):
					lying += 1
					worst.see("at rest", under, where)
	U.check("toys dropped in a heap do not press each other into the floor", worst.of("under") <= DEEP, worst.text("under"))
	U.check("... and lie on it", lying > 1000 and worst.of("at rest") <= 1.2 * BallWorld.SLOP, "%s, over %d times" % [worst.text("at rest"), lying])


## A cube on the floor that a hand pushes under a sphere's overhang: that presses it down as well.
func _overhang() -> void:
	var worst := Worst.new()
	var touched := 0
	var ball: Array = scene["spheres_A"][0]
	sp = WormholeSpace.new(3.0, 5.0, 1.0, 5.0)
	for half: float in [0.1, 0.15, 0.25]:
		for speed: float in [0.5, 1.0, 2.0]:
			world = BallWorld.new(sp, scene)
			var at := Vector3(ball[0] + ball[3] + half + 0.05, ball[1], half)
			var p := sp.point_from_chart(1.0, at)
			var F := []
			for e: Vector3 in [Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)]:
				F.append(WormholeSpace.vector_from_chart(1.0, p[1], e))
			var c := world.add_cube(p[0], p[1], Vector4.ZERO, F, Vector3.ZERO, half, Color.WHITE)
			var hand := BallWorld.Ball.new()
			hand.radius = 0.04
			hand.held = &"right_hand"
			var hands: Array[BallWorld.Ball] = [hand]
			for k in 200:
				var q := sp.point_from_chart(1.0, at + Vector3(half + 0.1 - speed * k / 144.0, 0.0, 0.3 * half))
				hand.l = q[0]
				hand.n = q[1]
				hand.U = WormholeSpace.vector_from_chart(1.0, q[1], Vector3(-speed, 0, 0))
				world.step(1.0 / 144.0, hands)
				worst.see("under", -_over(c), " (half %.2f m, the hand at %.1f m/s, frame %d)" % [half, speed, k])
			touched += int(sp.chart_position(c.l, c.n).distance_to(at) > 0.03)
	U.check("a cube pushed under an overhang is not pressed into the floor", touched == 9 and worst.of("under") <= DEEP, "%d of 9 pushed, %s" % [touched, worst.text("under")])


## Balls in the throat, one more held by a hand at its mouth, and the step that closes it on them.
func _held() -> void:
	var moved := 0.0
	var met := 0
	for k in 30:
		var rng := RandomNumberGenerator.new()
		rng.seed = k
		sp = WormholeSpace.new(3.0, 5.0, 1.0, -2.98)
		var held := []
		for alone: bool in [true, false]:            # by itself the change takes it where it should be
			rng.seed = k
			sp.lift = -2.98
			world = BallWorld.new(sp, scene)
			var q := sp.to_floor(sp.Lc + 0.3, Vector3(0.0, 0.0, 1.0), [], rng.randf_range(0.05, 0.16))
			var b := world.add(q[0], q[1], Vector4.ZERO, 0.15, Color.WHITE)
			b.held = &"left_hand"
			for i in 0 if alone else 7:
				var a := rng.randf_range(0.0, 0.05)
				world.settle(world.add(rng.randf_range(0.5, 3.8), Vector3(sin(a), 0.0, cos(a)), Vector4.ZERO, rng.randf_range(0.1, 0.2), Color.WHITE))
			sp.lift = -3.0
			world.shifted(-2.98)
			held.append(_at(b))
			for c in world.balls:
				if c != b:
					met += int(_at(c).distance_to(_at(b)) < 0.6)
		moved = maxf(moved, held[0].distance_to(held[1]))
	U.check("what a hand holds at the mouth stays there as the throat closes on others", met > 30 and moved < 1e-5, "%d came by it, it moved %.4f m" % [met, moved])


func _strokes() -> void:
	var worst := Worst.new()
	for cyl: float in [8.0, 30.0]:
		for k in 3:
			for path: Array in [[-2.5, -3.5, -4.6, 1.0], [-3.1, -1.5, -5.0], [-3.02, -3.4, 5.0], [1.0, -2.9, -3.2]]:
				var rng := RandomNumberGenerator.new()
				rng.seed = 333 + k
				sp = WormholeSpace.new(3.0, 5.0, 1.0, FROM)
				sp.set_length(cyl)
				_lay(rng, BallWorld.MAX_BALLS, BallWorld.MAX_CUBES)
				var toys: Array = world.balls + world.cubes
				for to: float in path:
					var old := sp.lift
					sp.lift = to
					world.shifted(old)
					world.step(1.0 / 144.0, none)
					var where := " (%.2f to %.2f m, cylinder %.0f m, arrangement %d)" % [old, to, cyl, k]
					for b: BallWorld.Body in toys:
						worst.see("under", -_over(b), where)
					for i in world.balls.size():
						for j in i:
							var a := world.balls[i]
							var b := world.balls[j]
							worst.see("into", a.radius + b.radius - _at(a).distance_to(_at(b)), where)
	U.check("the height changed at a stroke: a step later none is in the floor", worst.of("under") <= DEEP, worst.text("under"))
	U.check("... nor a ball in another", worst.of("into") < 0.05, worst.text("into"))


func _thrown() -> void:
	var worst := Worst.new()
	for half: float in [1.0, 5.0]:
		for k in 3:
			var rng := RandomNumberGenerator.new()
			rng.seed = k
			sp = WormholeSpace.new(3.0, half, 1.0, 1.0)
			world = BallWorld.new(sp, scene)
			for i in BallWorld.MAX_BALLS + BallWorld.MAX_CUBES:
				var n := Vector3(rng.randfn(), rng.randfn(), absf(rng.randfn())).normalized()
				var U := WormholeSpace.tangent(n, Vector4(rng.randfn(), rng.randfn(), rng.randfn(), rng.randfn()))
				if i < BallWorld.MAX_BALLS:
					world.settle(world.add(rng.randf_range(-1.0, 1.0), n, U, rng.randf_range(0.1, 0.2), Color.WHITE))
					continue
				var e := n.cross(Vector3.UP).normalized()
				var g := n.cross(e)
				world.settle(world.add_cube(rng.randf_range(-1.0, 1.0), n, U, [Vector4(1.0, 0.0, 0.0, 0.0), Vector4(0.0, e.x, e.y, e.z),
						Vector4(0.0, g.x, g.y, g.z)], Vector3.ZERO, rng.randf_range(0.1, 0.2), Color.WHITE))
			for tick in 400:
				if tick % 3 == 0:
					var old := sp.lift
					sp.lift = 1.2 * sp.rho0 * sin(0.01 * tick)
					world.shifted(old)
				world.step(1.0 / 144.0, none)
				for b: BallWorld.Body in world.balls + world.cubes:
					worst.see("under", -_over(b), " (%s of throat %d, arrangement %d, frame %d)" % [b.id, roundi(half), k, tick])
	U.check("toys thrown about while the height goes up and down are not left in the floor", worst.of("under") <= DEEP, worst.text("under"))


## A cube at (l, n), its first side up from the floor's level there.
func _cube_at(l: float, n: Vector3, yaw: float, half: float) -> BallWorld.Cube:
	var up := sp.height_grad(l, n).normalized()
	var e := Vector3(0.0, 0.0, 1.0).cross(n).normalized()
	return world.add_cube(l, n, Vector4.ZERO, [Vector4(cos(yaw), sin(yaw) * e.x, sin(yaw) * e.y, sin(yaw) * e.z), up,
			Vector4(-sin(yaw), cos(yaw) * e.x, cos(yaw) * e.y, cos(yaw) * e.z)], Vector3.ZERO, half, Color.WHITE)


func _alone() -> void:
	var worst := Worst.new()
	var awake := 0
	var all := 0
	# [half the throat's length, its centre's height, l from and to: where the floor is no steeper than a cube can lie on]
	for scene_: Array in [[5.0, -2.9, 4.7, 5.6], [5.0, -1.0, 4.6, 5.8], [5.0, -0.4, 4.1, 5.8], [1.0, -2.9, 0.5, 1.6]]:
		for k in 40:
			var rng := RandomNumberGenerator.new()
			rng.seed = k
			sp = WormholeSpace.new(3.0, scene_[0], 1.0, scene_[1])
			world = BallWorld.new(sp, scene)
			var l := rng.randf_range(scene_[2], scene_[3])
			var z := clampf(-sp.lift / sp.r(l), -1.0, 1.0)
			var a := rng.randf_range(-PI, PI)
			var c := _cube_at(l, Vector3(cos(a) * sqrt(1.0 - z * z), sin(a) * sqrt(1.0 - z * z), z), rng.randf_range(-PI, PI), rng.randf_range(0.1, 0.3))
			world.settle(c)
			var put := _at(c)
			for f in 720:
				world.step(1.0 / 144.0, none)
			all += 1
			awake += int(not BallWorld.asleep(c))
			worst.see("went", put.distance_to(_at(c)), " (centre at %.1f m, half the throat %.0f m, arrangement %d)" % [sp.lift, scene_[0], k])
	U.check("a cube alone on the bent floor falls asleep", awake == 0, "%d of %d awake after 5 s" % [awake, all])
	U.check("... where it was put", worst.of("went") < 0.1, worst.text("went"))


## The cube in the chart at x, turned at random.
func _cube_in(x: Vector3, rng: RandomNumberGenerator, v: Vector3, spin: Vector3, half: float) -> BallWorld.Cube:
	var p := sp.point_from_chart(1.0, x)
	var turn := Basis(Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized(), rng.randf() * PI)
	var F := [turn.x, turn.y, turn.z].map(func(e: Vector3) -> Vector4: return WormholeSpace.vector_from_chart(1.0, p[1], e))
	return world.add_cube(p[0], p[1], WormholeSpace.vector_from_chart(1.0, p[1], v), F, spin, half, Color.WHITE)


func _struck() -> void:
	var worst := Worst.new()
	for speed: float in [2.0, 6.0, 10.0]:
		var rng := RandomNumberGenerator.new()
		rng.seed = 11
		for k in 40:
			sp = WormholeSpace.new(3.0, 5.0, 1.0, 5.0)
			world = BallWorld.new(sp, scene)
			var half := rng.randf_range(0.1, 0.25)
			var c := _cube_in(Vector3(15.0, 0.0, 1.8 * half + rng.randf_range(0.0, 0.15)), rng, Vector3.ZERO, Vector3.ZERO, half)
			var at := Vector3(15.0 + rng.randf_range(-0.7, 0.7) * half, rng.randf_range(-0.7, 0.7) * half, sp.height(c.l, c.n) + 0.5)
			var by := _cube_in(at, rng, Vector3.ZERO, Vector3.ZERO, 0.15)
			by.held = &"right_hand"
			for f in 60:
				# down till it is over where the cube would lie
				var z := maxf(at.z - speed * f / 144.0, 2.0 * half + 0.15)
				var p := sp.point_from_chart(1.0, Vector3(at.x, at.y, z))
				by.l = p[0]
				by.n = p[1]
				by.U = WormholeSpace.vector_from_chart(1.0, p[1], Vector3(0.0, 0.0, -speed if z > 2.0 * half + 0.15 else 0.0))
				world.step(1.0 / 144.0, none)
				worst.see("struck", -_over(c), " (%.0f m/s, arrangement %d, frame %d)" % [speed, k, f])
	U.check("a cube struck down in the air is not driven into the floor", worst.of("struck") <= DEEP, worst.text("struck"))
	for lift: float in [-2.0, -1.5, -0.7, 1.5]:
		var rng := RandomNumberGenerator.new()
		rng.seed = 3
		for k in 60:
			sp = WormholeSpace.new(3.0, 5.0, 1.0, lift)
			world = BallWorld.new(sp, scene)
			var half := rng.randf_range(0.1, 0.25)
			var out := Vector2.from_angle(rng.randf_range(-PI, PI))
			var at := out * (sp.floor_edge() * rng.randf_range(0.6, 1.0) + 0.3) + out.orthogonal() * rng.randf_range(-0.6, 0.6)
			var v := 10.0 * Vector3(-out.x, -out.y, rng.randf_range(-2.0, -0.3)).normalized()
			var c := _cube_in(Vector3(at.x, at.y, 1.8 * half + rng.randf_range(0.3, 0.8)), rng, v, 12.0 * Vector3(rng.randfn(), rng.randfn(), rng.randfn()), half)
			for f in 60:
				world.step(1.0 / 144.0, none)
				worst.see("spun", -_over(c), " (centre at %.1f m, arrangement %d, frame %d)" % [lift, k, f])
	U.check("... nor one thrown at the bent floor, spinning", worst.of("spun") <= DEEP, worst.text("spun"))


func _running() -> void:
	var worst := Worst.new()
	for speed: float in [3.0, 6.0]:
		var rng := RandomNumberGenerator.new()
		rng.seed = 7
		for k in 160:
			sp = WormholeSpace.new(3.0, 5.0, 1.0, -2.9)
			world = BallWorld.new(sp, scene)
			var l := rng.randf_range(-1.0, 1.0) * (sp.Lc + 0.3)
			var z := 2.9 / sp.r(l)
			var a := rng.randf_range(-PI, PI)
			var n := Vector3(cos(a) * sqrt(1.0 - z * z), sin(a) * sqrt(1.0 - z * z), z)
			var half := rng.randf_range(0.1, 0.25)
			var U := Vector4(speed * signf(rng.randf() - 0.5), 0.0, 0.0, 0.0) + WormholeSpace.tangent(n, 0.1 * speed * Vector4(rng.randfn(), rng.randfn(), rng.randfn(), rng.randfn()))
			var b: BallWorld.Body = _cube_at(l, n, rng.randf_range(-PI, PI), half) if k % 2 else world.add(l, n, U, half, Color.WHITE)
			world.settle(b)
			b.U = U
			for tick in 15:
				var old := sp.lift
				sp.lift = -2.9 - 0.02 * (tick + 1)
				world.shifted(old)
				for f in 3:
					world.step(1.0 / 144.0, none)
					worst.see("under", -_over(b), " (a %s at %.0f m/s, arrangement %d, centre at %.2f m)" % ["cube" if k % 2 else "ball", speed, k, sp.lift])
	U.check("a toy going along the throat as it closes is not left in the floor", worst.of("under") <= DEEP, worst.text("under"))


func _pressed_by_hand() -> void:
	var worst := Worst.new()
	for k in 24:
		var rng := RandomNumberGenerator.new()
		rng.seed = k
		var far := k % 3 == 0                    # on the flat floor, or in the throat
		sp = WormholeSpace.new(3.0, 5.0, 1.0, 1.0 if far else -1.5)
		world = BallWorld.new(sp, scene)
		for i in 5:
			var l := (9.0 if far else 1.0) + rng.randf_range(-0.3, 0.3)
			var z := -sp.lift / sp.r(l)
			var a := rng.randf_range(-0.1, 0.1)
			var n := Vector3(cos(a) * sqrt(1.0 - z * z), sin(a) * sqrt(1.0 - z * z), z)
			var size := rng.randf_range(0.1, 0.2)
			world.settle(world.add(l, n, Vector4.ZERO, size, Color.WHITE) if i % 2 == 0 else _cube_at(l, n, 0.0, size))
		for f in 200:
			world.step(1.0 / 144.0, none)
		var held: Array[BallWorld.Body] = [world.balls[0], world.cubes[0]]
		held[0].held = &"left_hand"
		held[1].held = &"right_hand"
		var free: Array = (world.balls + world.cubes).filter(func(b: BallWorld.Body) -> bool: return b.held == &"")
		for f in 150:
			for i in 2:
				# at 0.8 m/s to a free toy and down on it
				var h := held[i]
				var low := 0.6 * BallWorld._size(h) + 0.25 * maxf(0.0, 1.0 - f / 100.0)
				var to := sp.to_floor(free[0].l + (0.05 if i == 0 else -0.05), free[0].n, [], low)
				var way := sp.project(h.l, h.n, sp.embed(to[0], to[1]) - _at(h))
				if way.length() > 1e-6:
					world._place(h, sp.nudge(h.l, h.n, way.normalized() * minf(way.length(), 0.8 / 144.0), BallWorld._carried(h)))
			var was := free.map(_at)
			var speeds := free.map(func(b: BallWorld.Body) -> float: return b.U.length())
			if f % 3 == 0:
				var old := sp.lift
				sp.lift -= 0.02
				# where the change takes them by themselves
				var alone := BallWorld.new(sp, scene)
				alone.add(held[0].l, held[0].n, Vector4.ZERO, (held[0] as BallWorld.Ball).radius, Color.WHITE)
				alone.add_cube(held[1].l, held[1].n, Vector4.ZERO, (held[1] as BallWorld.Cube).F, Vector3.ZERO, (held[1] as BallWorld.Cube).half, Color.WHITE)
				for b: BallWorld.Body in alone.balls + alone.cubes:
					b.held = &"left_hand"
				alone.shifted(old)
				world.shifted(old)
				for i in 2:
					worst.see("held", _at(held[i]).distance_to(_at((alone.balls + alone.cubes)[i])), " (arrangement %d, frame %d)" % [k, f])
			world.step(1.0 / 144.0, none)
			for i in free.size():
				worst.see("leapt", _at(free[i]).distance_to(was[i]) - maxf(speeds[i], free[i].U.length()) / 144.0, " (arrangement %d, frame %d)" % [k, f])
	U.check("what hands press onto others the change takes no farther than by themselves", worst.of("held") < 1e-5, worst.text("held"))
	U.check("... and those do not leap from under it as the height changes", worst.of("leapt") < 0.2, worst.text("leapt"))


func _in_one_place() -> void:
	var lost := 0
	var all := 0
	for half: float in [1.0, 1.15, 5.0]:
		for lift: float in [3.0, 0.0, -2.9, -3.0]:
			for k in 3:
				var rng := RandomNumberGenerator.new()
				rng.seed = k
				sp = WormholeSpace.new(3.0, half, 1.0, lift)
				world = BallWorld.new(sp, scene)
				var n0: Vector3 = [Vector3(0.0, 0.0, -signf(lift)), Vector3(1.0, 0.0, 0.0), Vector3(0.6, 0.0, 0.8)][k]
				for i in BallWorld.MAX_BALLS + BallWorld.MAX_CUBES:
					var n := (n0 + 0.1 * Vector3(rng.randfn(), rng.randfn(), rng.randfn())).normalized()
					var l := sp.Lc + 0.1 * rng.randfn()
					var size := rng.randf_range(0.1, 0.25)
					world.settle(world.add(l, n, Vector4.ZERO, size, Color.WHITE) if i < BallWorld.MAX_BALLS else _cube_at(l, n, rng.randf_range(-PI, PI), size))
				for tick in 12:
					var old := sp.lift
					sp.lift += 0.02 if k == 1 else -0.02
					world.shifted(old)
					world.step(1.0 / 144.0, none)
				for b: BallWorld.Body in world.balls + world.cubes:
					all += 1
					var there := is_finite(b.l) and absf(b.l) < 100.0 and b.n.is_finite() and b.U.is_finite()
					if b is BallWorld.Cube:
						there = there and (b as BallWorld.Cube).F.all(func(v: Vector4) -> bool: return v.is_finite()) and (b as BallWorld.Cube).w.is_finite()
					lost += int(not there)
	U.check("no toy is lost out of a pile put into one place", lost == 0, "%d of %d" % [lost, all])


class Counted extends BallWorld:
	var past := 0

	func _make_room(toys: Array, was: Array) -> int:
		past = maxi(past, super(toys, was))
		return past


func _densest() -> void:
	var past := 0
	var all := 0
	var let_out := 0
	var worst := Worst.new()
	for k in 40:
		var rng := RandomNumberGenerator.new()
		rng.seed = k
		var from := -2.74                    # the least height at which the throat still has room for them
		sp = WormholeSpace.new(3.0, 5.0, 1.0, from)
		world = Counted.new(sp, scene)
		var l := rng.randf_range(-0.9, 0.9) * sp.Lc
		for i in BallWorld.MAX_BALLS + BallWorld.MAX_CUBES:
			var z := -from / sp.rho0
			var a := rng.randf_range(-PI, PI)
			var n := Vector3(cos(a) * sqrt(1.0 - z * z), sin(a) * sqrt(1.0 - z * z), z)
			var at := l + rng.randf_range(-0.2, 0.2)
			world.settle(world.add(at, n, Vector4.ZERO, BIGGEST, Color.WHITE) if i < BallWorld.MAX_BALLS else _cube_at(at, n, rng.randf_range(-PI, PI), BIGGEST))
		var toys: Array = world.balls + world.cubes
		var before := _pairs(toys)
		var inside := toys.filter(func(b: BallWorld.Body) -> bool: return absf(b.l) < sp.Lc).size()
		sp.lift = -3.0
		world.shifted(from)
		all += inside
		let_out += inside - toys.filter(func(b: BallWorld.Body) -> bool: return absf(b.l) < sp.Lc).size()
		var after := _pairs(toys)
		for i in after.size():
			worst.see("into", after[i] - maxf(before[i], 0.0), " (arrangement %d)" % k)
		past = maxi(past, (world as Counted).past)
	var tries := 2 * (BallWorld.MAX_BALLS + BallWorld.MAX_CUBES - 1)
	U.check("the biggest toys all abreast as the throat closes: none runs out of tries for a free place", let_out == all and 2 * past <= tries,
			"the most %d of %d, %d of %d let out at once" % [past, tries, let_out, all])
	U.check("... and none is left deeper in another than it was", worst.of("into") < 2.0 * BallWorld.PARTS, worst.text("into"))


## _into of each two.
func _pairs(toys: Array) -> Array:
	var out := []
	for i in toys.size():
		for j in i:
			out.append(_into([toys[i], toys[j]]))
	return out


func _sliding() -> void:
	var worst := Worst.new()
	for lift: float in [-2.7, -2.0, -1.0, 2.0]:
		for k in 30:
			var rng := RandomNumberGenerator.new()
			rng.seed = k
			sp = WormholeSpace.new(3.0, 5.0, 1.0, lift)
			world = BallWorld.new(sp, scene)
			var out := rng.randf() < 0.5
			var l := 3.3 if out else 4.8
			var z := clampf(-lift / sp.r(l), -1.0, 1.0)
			var a := rng.randf_range(-PI, PI)
			var c := _cube_at(l, Vector3(cos(a) * sqrt(1.0 - z * z), sin(a) * sqrt(1.0 - z * z), z), rng.randf_range(-PI, PI), rng.randf_range(0.15, 0.3))
			world.settle(c)
			c.U = WormholeSpace.tangent(c.n, Vector4(3.0 if out else -3.0, 0.45 * rng.randfn(), 0.45 * rng.randfn(), 0.0))
			c.w = 1.5 * Vector3(rng.randfn(), rng.randfn(), rng.randfn())
			for f in 120:
				world.step(1.0 / 144.0, none)
				worst.see("under", -_edges(c, 12), " (centre at %.1f m, arrangement %d, frame %d)" % [lift, k, f])
	U.check("a cube sliding through the throat's end is not in the floor anywhere along its edges", worst.of("under") <= DEEP, worst.text("under"))


## All the toys in a pile by the mouth of a closed throat, the centre raised till the throat is open.
func _raised() -> void:
	var worst := Worst.new()
	for k: int in RAISED:
		var rng := RandomNumberGenerator.new()
		rng.seed = 7000 + k
		var from := -3.3
		sp = WormholeSpace.new(3.0, 5.0, 1.0, from)
		world = BallWorld.new(sp, scene)
		for i in BallWorld.MAX_BALLS + BallWorld.MAX_CUBES:
			var l := maxf(sp.Lc + rng.randf_range(0.35, 1.05), sp.l_of_r(-from) + 0.02)
			var z := minf(-from / sp.r(l), 1.0)
			var a := rng.randf_range(-0.25, 0.25)
			var n := Vector3(cos(a) * sqrt(1.0 - z * z), sin(a) * sqrt(1.0 - z * z), z)
			var size := rng.randf_range(0.1, BIGGEST)
			var b: BallWorld.Body = world.add(l, n, Vector4.ZERO, size, Color.WHITE) if i < BallWorld.MAX_BALLS else _cube_at(l, n, rng.randf_range(-PI, PI), size)
			world.settle(b)
			world._place(b, sp.to_floor(b.l, b.n, BallWorld._carried(b), sp.height(b.l, b.n) + 0.12 * i))
		for i in 100:
			world.step(FRAME, none)
		var toys: Array = world.balls + world.cubes
		for tick in range(roundi(from * DIVISIONS) + 1, roundi(-2.6 * DIVISIONS) + 1):
			var old := sp.lift
			var was := toys.map(_at)
			var speeds := toys.map(func(b: BallWorld.Body) -> float: return b.U.length())
			sp.lift = float(tick) / DIVISIONS
			world.shifted(old)
			world.step(FRAME, none)
			var at := " (arrangement %d, centre at %.2f m)" % [k, sp.lift]
			worst.see("into", _into(toys), at)
			for i in toys.size():
				var b: BallWorld.Body = toys[i]
				worst.see("under", -_over(b), at)
				worst.see("stirred", _at(b).distance_to(was[i]) - maxf(b.U.length(), speeds[i]) * FRAME - absf(_wall(old)), at)
	U.check("a pile by the mouth as the throat opens: none goes into the floor", worst.of("under") <= DEEP, worst.text("under"))
	U.check("... no two are in each other", worst.of("into") < INTO, worst.text("into"))
	U.check("... and none leaps", worst.of("stirred") < STIR, worst.text("stirred") + " farther in a frame than its speed and the wall take it")


func _whole_way() -> void:
	var worst := Worst.new()
	var raised := 0
	var let_out := 0
	for cyl: float in LENGTHS:
		var rng := RandomNumberGenerator.new()
		rng.seed = 333
		sp = WormholeSpace.new(3.0, 5.0, 1.0, WAY[0])
		sp.set_length(cyl)
		_lay(rng, BallWorld.MAX_BALLS, BallWorld.MAX_CUBES)
		var toys: Array = world.balls + world.cubes
		for leg in WAY.size() - 1:
			var way := signi(roundi((WAY[leg + 1] - WAY[leg]) * DIVISIONS))
			for tick in range(roundi(WAY[leg] * DIVISIONS) + way, roundi(WAY[leg + 1] * DIVISIONS) + way, way):
				var old := sp.lift
				var was := toys.map(_at)
				var speeds := toys.map(func(b: BallWorld.Body) -> float: return b.U.length())
				var inside := toys.map(func(b: BallWorld.Body) -> bool: return absf(b.l) < sp.Lc)
				sp.lift = float(tick) / DIVISIONS
				world.shifted(old)
				var there := toys.map(func(b: BallWorld.Body) -> bool: return absf(b.l) < sp.Lc)
				world.step(FRAME, none)
				for i in toys.size():
					var b: BallWorld.Body = toys[i]
					var at := " (%s %d, cylinder %.0f m, centre at %.2f m, going %s)" % ["ball" if b is BallWorld.Ball else "cube", i, cyl, sp.lift, "up" if way > 0 else "down"]
					worst.see("under", -_over(b), at)
					raised += int(way > 0 and there[i] and old <= sp.rho0 and sp.lift > sp.rho0)
					if inside[i] and not there[i] and sp.rho0 + sp.lift < BallWorld._reach(b):
						let_out += 1
						continue
					worst.see("up" if way > 0 else "down", _at(b).distance_to(was[i]) - maxf(b.U.length(), speeds[i]) * FRAME - absf(_wall(old)), at)
	U.check("the throat's centre up and down all its way: the toys in the throat stay there as it goes up past its radius",
			raised >= 0.8 * LENGTHS.size() * (BallWorld.MAX_BALLS + BallWorld.MAX_CUBES), "%d times one" % raised)
	U.check("... as it goes up and the floor goes away, none leaps", worst.of("up") < STIR, worst.text("up") + " farther in a frame than its speed and the wall take it")
	U.check("... as it comes down none does but where the floor closes on it", let_out > 0 and worst.of("down") < JERK, worst.text("down") + ", %d let out" % let_out)
	U.check("... and none goes into the floor", worst.of("under") <= LYING, worst.text("under"))


func _afloat() -> void:
	var worst := Worst.new()
	var seen := 0
	for way: Array in [[4.0, -2.5], [-2.0, 4.0]]:
		for k in 4:
			var rng := RandomNumberGenerator.new()
			rng.seed = k
			sp = WormholeSpace.new(3.0, 5.0, 1.0, way[0])
			sp.set_length(40.0)
			world = BallWorld.new(sp, scene)
			while world.balls.size() + world.cubes.size() < 6:
				var i := world.balls.size() + world.cubes.size()
				var n := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
				var l := -6.0 + 2.4 * i
				if sp.height(l, n) < 0.5:
					continue
				if i < 3:
					world.add(l, n, Vector4.ZERO, rng.randf_range(0.1, BIGGEST), Color.WHITE)
				else:
					_cube_at(l, n, rng.randf_range(-PI, PI), rng.randf_range(0.1, BIGGEST))
			var by := signi(roundi((way[1] - way[0]) * DIVISIONS))
			for tick in range(roundi(way[0] * DIVISIONS) + by, roundi(way[1] * DIVISIONS) + by, by):
				var old := sp.lift
				var toys: Array = world.balls + world.cubes
				var clear := toys.map(func(b: BallWorld.Body) -> bool: return sp.height(b.l, b.n) > BallWorld._reach(b) + 1.0 / DIVISIONS)
				var was := toys.map(_at)
				sp.lift = float(tick) / DIVISIONS
				world.shifted(old)
				for i in toys.size():
					if clear[i]:
						seen += 1
						worst.see("carried", _at(toys[i]).distance_to(was[i]), " (toy %d, arrangement %d, centre at %.2f m, going %s)" % [i, k, sp.lift, "up" if by > 0 else "down"])
				world.step(FRAME, none)
	U.check("the height changed: what floats in the throat it carries no farther than its own step", seen > 5000 and worst.of("carried") < 1.0 / DIVISIONS + 1e-3,
			worst.text("carried") + ", %d looked at" % seen)


func _under_the_mouth() -> void:
	var worst := Worst.new()
	for k in 12:
		var rng := RandomNumberGenerator.new()
		rng.seed = k
		sp = WormholeSpace.new(3.0, 5.0, 1.0, 3.3)
		var toys := Toys.new(sp, scene)
		world = toys.world
		var xy := Vector2.from_angle(rng.randf_range(-PI, PI)) * rng.randf_range(0.0, 1.2)
		var b: BallWorld.Body = toys.cube_on_floor(1.0, xy, rng.randf_range(0.1, BIGGEST), rng.randf_range(-PI, PI), Color.WHITE) if k % 2 else toys.ball_on_floor(1.0, xy, rng.randf_range(0.1, BIGGEST), Color.WHITE)
		for f in 120:
			world.step(FRAME, none)
		for tick in range(roundi(3.3 * DIVISIONS) + 1, roundi(5.0 * DIVISIONS) + 1):
			var old := sp.lift
			sp.lift = float(tick) / DIVISIONS
			world.shifted(old)
			world.step(FRAME, none)
			worst.see("over", _over(b), " (a %s, arrangement %d, centre at %.2f m)" % ["cube" if k % 2 else "ball", k, sp.lift])
	U.check("the throat going up from toys that lie under its mouth takes none along", worst.of("over") < 10.0 * BallWorld.SLOP, worst.text("over"))


func _piled() -> void:
	var worst := Worst.new()
	for k in 200:
		var rng := RandomNumberGenerator.new()
		rng.seed = k
		sp = WormholeSpace.new(3.0, 5.0, 1.0, rng.randf_range(-2.9, 2.9))
		world = BallWorld.new(sp, scene)
		var l := rng.randf_range(sp.Lc + 0.3, sp.L)
		var z := -sp.lift / sp.r(l)
		var half := rng.randf_range(0.1, BIGGEST)
		for i in 3:
			var at := sp.to_floor(l, Vector3(sqrt(1.0 - z * z), 0.0, z), [], half + i * 2.0 * half)
			_cube_at(at[0], at[1], 0.0, half)
		var was := world.cubes.map(_at)
		var old := sp.lift
		sp.lift += 1.0 / DIVISIONS if k % 2 else -1.0 / DIVISIONS
		world.shifted(old)
		for i in 2:
			var apart := _at(world.cubes[i]).distance_to(_at(world.cubes[i + 1]))
			worst.see("changed", absf(apart - was[i].distance_to(was[i + 1])), " (arrangement %d, centre at %.2f m, l %.2f m)" % [k, old, l])
	U.check("a step of the height moves toys piled by the mouth as one", worst.of("changed") < BallWorld.PARTS, worst.text("changed"))
