class_name Toys
extends RefCounted
## Demo layout and timing. Keep spawn points in the flat charts, clear of scene.json's
## obstacles. See tests/physics_test.gd for where the thrown and dropped toys should land.

const BALL_COLORS := [Color(0.92, 0.25, 0.2), Color(0.2, 0.6, 0.95), Color(0.98, 0.8, 0.2),
		Color(0.3, 0.85, 0.4), Color(0.75, 0.35, 0.9), Color(0.95, 0.55, 0.15)]
const CUBE_COLORS := [Color(0.93, 0.93, 0.88), Color(0.95, 0.45, 0.55), Color(0.35, 0.8, 0.75),
		Color(0.95, 0.7, 0.3), Color(0.55, 0.6, 0.95), Color(0.6, 0.85, 0.35)]
const GLOW := Color(1.0, 0.55, 0.1)     # a toy a hand aims at or pulls is drawn toward this (glow)
const GLOW_NEAR := Color(0.2, 0.85, 1.0)  # or toward this, if its own colour is near GLOW
const LAUNCH_DELAY := 1.5       # s after the start or a reset: the throw
const DROP_DELAY := 6.5         # and the drop, late enough that the throw knocks nothing dropped (tests/physics_test.gd, 7)
const DROP_AT := Vector3(0.0, -0.2, 10.5)   # chart A, metres. See drop for the offset.
const DROP_RADIUS := 0.35       # m
const DROP_COLOR := Color(0.95, 0.95, 0.97)
# At rest in chart A. Balls [x, y, radius], cubes [x, y, half edge length, yaw].
# Lengths in metres, yaw in radians. A ball directly below the centre feels no sideways pull.
const BALLS_A := [[8.4, -1.5, 0.25], [8.4, 1.5, 0.25], [0.0, 0.0, 0.35]]
const CUBES_A := [[5.5, 2.4, 0.3, 0.35], [3.0, -2.2, 0.3, -0.5], [-2.0, 1.8, 0.25, 0.8]]
const HEAD_HEIGHT := 1.6        # m: the head at the start, for the line of sight through the throat
const RING_RADIUS := 0.4        # m: the ball on that line in universe B
const RING_CUBE_Y := 1.3        # m: the cube beside it, along chart B's y,
const RING_CUBE_HALF := 0.3     # and its half size

var space: WormholeSpace
var world: BallWorld
var enabled := true             # simulate and draw them
var demo := true                # the throw and the drop after the start and each reset
var launch_in := -1.0           # s until the throw; < 0: none pending
var drop_in := -1.0             # s until the drop; < 0: none pending


func _init(p_space: WormholeSpace, scene: Dictionary) -> void:
	space = p_space
	world = BallWorld.new(space, scene)


## Everything back in place: the balls and cubes at rest, the throw LAUNCH_DELAY s later, the
## drop DROP_DELAY s later.
func spawn() -> void:
	world.reset()
	for i in BALLS_A.size():
		var b: Array = BALLS_A[i]
		ball_on_floor(1.0, Vector2(b[0], b[1]), b[2], BALL_COLORS[i % BALL_COLORS.size()])
	for i in CUBES_A.size():
		var c: Array = CUBES_A[i]
		cube_on_floor(1.0, Vector2(c[0], c[1]), c[2], c[3], CUBE_COLORS[[0, 2, 5][i]])
	var ring := ring_point()
	ball_on_floor(-1.0, Vector2(ring.x, ring.y), RING_RADIUS, BALL_COLORS[3])
	cube_on_floor(-1.0, Vector2(ring.x, RING_CUBE_Y), RING_CUBE_HALF, 0.3, CUBE_COLORS[3])
	launch_in = LAUNCH_DELAY if demo else -1.0
	drop_in = DROP_DELAY if demo else -1.0


## Continue the radial line of sight from the default head position to chart B.
## Centring the ball on this axis produces Einstein rings. The cube to one side
## appears as separate arcs (docs/geometry.md, «Изображения»).
func ring_point() -> Vector3:
	var eye := Main.START_POS + Vector3(0.0, 0.0, HEAD_HEIGHT)
	var n: Vector3 = space.point_from_chart(1.0, eye)[1]
	# on from the centre along n in universe B: chart B height lift + r n.z
	var r := (RING_RADIUS - space.lift) / n.z
	return space.chart_position(-(r - space.Rout + space.L), n)


## The throw and the drop when due, then the physics (hands: the hands' balls, which push).
func step(delta: float, hands: Array[BallWorld.Ball]) -> void:
	if launch_in >= 0.0:
		launch_in -= delta
		if launch_in < 0.0:
			throw()
	if drop_in >= 0.0:
		drop_in -= delta
		if drop_in < 0.0:
			drop()
	world.step(delta, hands)


## Aim the ball through the mouth and let the tumbling cube slide to a stop in front of it.
func throw() -> Array[BallWorld.Body]:
	var p := space.point_from_chart(1.0, Vector3(9.0, -1.9, 1.4))
	var b := Basis.from_euler(Vector3(0.4, 0.3, 0.2))
	var F := []
	for ax in [b.x, b.y, b.z]:
		F.append(WormholeSpace.vector_from_chart(1.0, p[1], ax))
	var cube := world.add_cube(p[0], p[1], WormholeSpace.vector_from_chart(1.0, p[1], Vector3(-2.8, -0.55, 1.0)),
			F, Vector3(2.5, -3.0, 1.5), 0.25, CUBE_COLORS[1], "demo_throw")
	var q := space.point_from_chart(1.0, Vector3(9.0, -2.0, 1.4))
	var ball := world.add(q[0], q[1], WormholeSpace.vector_from_chart(1.0, q[1], Vector3(-10.0, 3.5, 9.5)), 0.25, BALL_COLORS[5], "demo_throw")
	Journal.line("toys: thrown")
	var out: Array[BallWorld.Body] = [cube, ball]
	return out


## Offset the drop from the vertical axis so the ball falls past the far mouth
## instead of oscillating along the axis (docs/gravity.md, «Сквозь горло»).
func drop() -> BallWorld.Ball:
	var p := space.point_from_chart(1.0, DROP_AT)
	Journal.line("toys: a ball dropped into the throat's top")
	return world.add(p[0], p[1], Vector4.ZERO, DROP_RADIUS, DROP_COLOR, "demo_drop")


## A ball at rest on the floor of universe side at chart position pos.
func ball_on_floor(side: float, pos: Vector2, radius: float, color: Color) -> BallWorld.Ball:
	var p := space.point_from_chart(side, Vector3(pos.x, pos.y, radius))
	return world.add(p[0], p[1], Vector4.ZERO, radius, color)


## A cube resting on the floor of universe side at chart position pos, turned by yaw.
func cube_on_floor(side: float, pos: Vector2, half: float, yaw: float, color: Color) -> BallWorld.Cube:
	var p := space.point_from_chart(side, Vector3(pos.x, pos.y, half))
	var F := []
	for ax in [Vector3(cos(yaw), sin(yaw), 0.0), Vector3(-sin(yaw), cos(yaw), 0.0), Vector3(0.0, 0.0, 1.0)]:
		F.append(WormholeSpace.vector_from_chart(side, p[1], ax))
	return world.add_cube(p[0], p[1], Vector4.ZERO, F, Vector3.ZERO, half, color)


## The balls and cubes (those in lit, Hands.lit, glowing), the hands' balls (hands: [centre, colour
## with the radius]) and the speed check's bodies (extra: Bench.extras'), to the renderer
## (Renderer.set_objects).
func draw(renderer: Renderer, hands: Array, extra := {}, lit := {}) -> void:
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	for b in world.balls:
		var c := glow(b.color, lit[b]) if lit.has(b) else b.color
		pos.append(space.embed(b.l, b.n))
		col.append(Vector4(c.r, c.g, c.b, b.radius))
	for h in hands:
		pos.append(h[0])
		col.append(h[1])
	for b: Array in extra.get("balls", []):
		pos.append(b[0])
		col.append(b[1])
	var cpos := PackedVector4Array()
	var axes := PackedVector4Array()
	var ccol := PackedVector4Array()
	for c in world.cubes:
		var box := world.box4(c)
		var k := glow(c.color, lit[c]) if lit.has(c) else c.color
		cpos.append(box[0])
		axes.append(box[1])
		axes.append(box[2])
		ccol.append(Vector4(k.r, k.g, k.b, c.half))
	for c: Array in extra.get("cubes", []):
		cpos.append(c[0])
		axes.append(c[1])
		axes.append(c[2])
		ccol.append(c[3])
	renderer.set_objects(pos, col, cpos, axes, ccol)


## Colour c a fraction k of the way to GLOW (GLOW_NEAR for a colour near it): a toy aimed at.
static func glow(c: Color, k: float) -> Color:
	var near := Vector3(c.r - GLOW.r, c.g - GLOW.g, c.b - GLOW.b).length() < 0.5
	return c.lerp(GLOW_NEAR if near else GLOW, k)
