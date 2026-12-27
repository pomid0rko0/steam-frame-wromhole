extends SceneTree
## The throat's shape changed at run time (main.set_shape, the menu's rows of its radius, bend, length and
## height), exit status 1 on any failure:
##   godot --path . --resolution 480x270 --fixed-fps 30 -s res://tests/shape_test.gd [-- seed]
## 1. Each row held right reaches what the others have, Menu.SIZE_MAX, and held left its least; no frame's
##    scripts take BUSY ms on the way; A gives the video's value back and the settings keep it.
## 2. On a new length the body flying in the cylinder and a toy stay at the same share of it, in the
##    fillet as far from the mouth, the room's axes as they were.
## 3. Through WALKS random shapes in steps, each a frame's slide or a leap: whoever stands out of the
##    curved zone stays in place; the player, balls and cubes stay above the floor, nobody's axes come
##    apart; the head's place in the space moves by no more than the shape does.
## 4. A shape set at run time draws what the app started with that shape draws, pixel for pixel: the
##    floor, the sky, the scene's objects, the gravity view's floor and field lines (built again
##    off the main thread), and a ball and a cube in the throat's cylinder (_bodies: there from before
##    the throat changes), from the start. The app is started again with the shape kept in the
##    settings (Menu.saved_shape) for the second picture.

const U := preload("res://tests/util.gd")
const LONG := 40.0                        # m: a long throat's cylinder
const OTHER := [2.2, LONG, 1.7, 4.5]      # the shape of 4
const BUSY := 8.0                         # ms: main's scripts in a frame while it stretches, at most (Main.scripts_ms,
                                          # from the menu's input on: on this machine's CPU, not the headset's)
const HOLD := 30.0                        # s of menu time a row may take from end to end
const WALKS := 24
const STEPS := 40

var main: Main
var stage := 0
var wait := 0
var busy := 0.0
var held := 0.0
var rows := ["length", "radius", "fillet"]
var key := KEY_RIGHT
var stood: Vector3
var picture: Image
var video_picture: Image


func _initialize() -> void:
	_start()


func _start() -> void:
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "none"
	main.toys.enabled = false
	root.add_child(main)


func _settle(m: Main) -> void:
	m.menu.visible = false
	m.camera.position = Vector3(0.0, 1.6, 0.0)
	m.camera.basis = Basis.IDENTITY
	m.place(Main.START_POS, Main.START_FORWARD)
	m.hold = true
	m.set_gravity_view(2)


func _press(on: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = key
	ev.physical_keycode = key
	ev.pressed = on
	Input.parse_input_event(ev)


func _value() -> float:
	return main.space.sizes()[Menu.SHAPE_KEYS.find(rows[0])]


func _process(delta: float) -> bool:
	if wait > 0:
		wait -= 1
		return false
	match stage:
		0:
			_settle(main)
			main.hold = false
			wait = 12
			stage = 1
		1:
			if video_picture == null:
				video_picture = root.get_texture().get_image()
			stood = main.space.chart_position(main.viewer.l, main.viewer.n)
			main.menu.set_open(true)
			U.check("the menu has the row", main.menu.select(rows[0]), rows[0])
			busy = 0.0
			held = 0.0
			stage = 2
		2:
			_press(true)
			if held > 0.0:
				busy = U.worst(busy, main.scripts_ms)
			held += minf(delta, 0.1)
			_bodies()
			var least := 0.0 if rows[0] == "length" else Menu.SIZE_MIN
			if _value() == (Menu.SIZE_MAX if key == KEY_RIGHT else least) or held >= HOLD:
				U.check("%s held %s: to its end" % [rows[0], "right" if key == KEY_RIGHT else "left"], held < HOLD,
						"%.3f m after %.1f s" % [_value(), held])
				U.check("while it slides, no frame's scripts take %.0f ms" % BUSY, busy < BUSY, "%.1f ms at most" % busy)
				_press(false)
				stage = 3
				wait = 3
		3:
			U.check("the value is kept", is_equal_approx(Menu.saved_shape(Main.SHAPE)[Menu.SHAPE_KEYS.find(rows[0])], _value()),
					"%s of %.3f m" % [Menu.saved_shape(Main.SHAPE), _value()])
			if rows[0] == "length":
				var x := main.space.chart_position(main.viewer.l, main.viewer.n)
				U.check("standing, the body stays on the same place of the floor", stood.distance_to(x) < 1e-5 and main.viewer.standing,
						"%s -> %s" % [stood, x])
			if key == KEY_RIGHT:
				key = KEY_LEFT
				busy = 0.0
				held = 0.0
				stage = 2
				return false
			main.menu.press()
			U.check("A: the video's value", main.space.sizes() == Main.SHAPE, str(main.space.sizes()))
			main.menu.set_open(false)
			key = KEY_RIGHT
			rows.pop_front()
			main.place(Main.START_POS, Main.START_FORWARD)
			if not rows.is_empty():
				stage = 1
				return false
			_carried()
			_walks()
			main.set_shape.callv(OTHER)
			main.menu._save()
			_settle(main)
			_bodies()
			stage = 4
			wait = 2
		4:
			# the field lines built off the main thread, then the picture
			if main.renderer._lines_task >= 0:
				return false
			wait = 12
			stage = 5
		5:
			picture = root.get_texture().get_image()
			root.remove_child(main)
			main.free()
			_start()
			wait = 2
			stage = 6
		6:
			U.check("started with the kept shape", main.space.sizes() == OTHER, str(main.space.sizes()))
			_settle(main)
			_bodies()
			wait = 12
			stage = 7
		7:
			var img := root.get_texture().get_image()
			var diff := _differ(img, picture)
			U.check("the shape set at run time draws what the app started with it draws", diff == 0,
					"%d of %d pixels differ" % [diff, img.get_width() * img.get_height()])
			var other := _differ(img, video_picture)
			U.check("and the video's throat draws another picture there (the check sees the shape)",
					other > img.get_width() * img.get_height() / 100, "%d pixels differ" % other)
			picture = img
			main.renderer.set_objects(PackedVector4Array(), PackedVector4Array(), PackedVector4Array(), PackedVector4Array(), PackedVector4Array())
			wait = 2
			stage = 8
		8:
			var seen := _seen(picture, root.get_texture().get_image())
			U.check("the ball and the cube in the throat are in the picture", seen.x > 20 and seen.y > 20,
					"%d pixels redder with them, %d greener" % [seen.x, seen.y])
			# back to the video's for the next runs of the app on this machine
			main.set_shape.callv(Main.SHAPE)
			main.menu._save()
			U.finish(self)
			return true
	return false


## 2: flying in the cylinder and in the fillet, and a toy.
func _carried() -> void:
	var sp := main.space
	var bad := []
	for at in [[0.3, "in the cylinder"], [-0.5 * (sp.Lc + sp.L), "in B's fillet"]]:
		main.set_length(Main.LENGTH)
		var l0: float = at[0] * (sp.Lc if at[0] > 0.0 and at[0] < 1.0 else 1.0)
		main.place_on_axis(l0)
		var st0 := main.viewer.get_state()
		var Lc0 := sp.Lc
		var ball := main.toys.world.add(l0 * 0.5, Vector3(0.0, 0.0, 1.0), Vector4.ZERO, 0.2, Color.RED)
		var bl0 := ball.l
		var head0 := main.viewer.head(main.viewer._height)
		main.set_length(LONG)
		var st := main.viewer.get_state()
		# the head's l is what is kept: the feet hang from it
		var f0: float = head0[0]
		var want := f0 * sp.Lc / Lc0 if absf(f0) < Lc0 else signf(f0) * (absf(f0) - Lc0 + sp.Lc)
		var got: float = main.viewer.head(main.viewer._height)[0]
		var wantb := bl0 * sp.Lc / Lc0 if absf(bl0) < Lc0 else signf(bl0) * (absf(bl0) - Lc0 + sp.Lc)
		var same := true
		for k in 3:
			same = same and (main.viewer.head(main.viewer._height)[2][k] as Vector4).is_equal_approx(head0[2][k])
		if absf(got - want) > 1e-5 or not same or st[3] != st0[3]:
			bad.append("%s: l %.4f -> %.4f (want %.4f)" % [at[1], f0, got, want])
		if absf(ball.l - wantb) > 1e-6:
			bad.append("%s: the toy at l %.4f -> %.4f (want %.4f)" % [at[1], bl0, ball.l, wantb])
		main.toys.world.balls.erase(ball)
	main.set_length(Main.LENGTH)
	U.check("flying, the body (and a toy) stay where they were against their part of the throat, the room's axes as they were",
			bad.is_empty(), ", ".join(bad))


## 3
func _walks() -> void:
	var args := OS.get_cmdline_user_args()
	var rng := RandomNumberGenerator.new()
	rng.seed = int(args[0]) if not args.is_empty() else 1
	var world := main.toys.world
	var sp := main.space
	var pick := func(k: int) -> float:
		return rng.randf_range(-6.0, 12.0) if k == 3 else exp(rng.randf_range(log(0.05), log(30.0)))
	var floor_ := INF
	var axes := 0.0
	var drift := 0.0
	var finite := true
	var at := ""
	for walk in WALKS:
		var from := range(4).map(pick)
		var to := range(4).map(pick)
		main.set_shape.callv(from)
		if walk % 3 == 0:
			main.place_on_axis(rng.randf_range(-1.0, 1.0) * sp.L)
		else:
			main.place(Vector3(rng.randf_range(0.5, 25.0), rng.randf_range(-5.0, 5.0), 0.0), Vector3(-1.0, 0.0, 0.0), 1.0 if walk % 2 else -1.0)
		world.balls.clear()
		world.cubes.clear()
		for i in 4:
			var side := 1.0 if i % 2 else -1.0
			main.toys.ball_on_floor(side, Vector2(rng.randf_range(-20.0, 20.0), rng.randf_range(-20.0, 20.0)), 0.2, Color.RED)
			main.toys.cube_on_floor(side, Vector2(rng.randf_range(-20.0, 20.0), rng.randf_range(-20.0, 20.0)), 0.2, i, Color.RED)
			world.add(rng.randf_range(-1.0, 1.0) * sp.Lc, Vector3(rng.randfn(), rng.randfn(), rng.randfn() + 1.0).normalized(), Vector4.ZERO, 0.1, Color.RED)
			world.settle(world.balls.back())
		for step in range(1, STEPS + 1):
			var old := sp.shape()
			var was := [main.viewer.l, main.viewer.n, main.viewer.standing]
			var t := float(step) / STEPS
			var shape := range(4).map(func(k: int) -> float:
				return lerpf(from[k], to[k], t) if k == 3 else exp(lerpf(log(from[k]), log(to[k]), t)))
			main.set_shape.callv(shape)
			var v := main.viewer
			if was[2] and v.standing and absf(was[0]) > old.L and absf(v.l) > sp.L:
				drift = U.worst(drift, old.chart_position(was[0], was[1]).distance_to(sp.chart_position(v.l, v.n)))
			for b: BallWorld.Body in world.balls + world.cubes:
				finite = finite and is_finite(b.l) and b.n.is_normalized()
				if b is BallWorld.Ball:
					var gap: float = sp.floor_distance(b.l, b.n) - (b as BallWorld.Ball).radius
					if gap < floor_:
						floor_ = gap
						at = "walk %d, step %d: %s, l %.3f" % [walk, step, sp.sizes(), b.l]
				else:
					var c := b as BallWorld.Cube
					for i in 3:
						for j in 3:
							axes = U.worst(axes, absf((c.F[i] as Vector4).dot(c.F[j]) - float(i == j)))
			var hp := v.head(1.6)
			finite = finite and is_finite(hp[0]) and (hp[1] as Vector3).is_normalized()
			if sp.height(hp[0], hp[1]) < 0.0:
				floor_ = -INF
				at = "the head, walk %d, step %d: %s" % [walk, step, sp.sizes()]
			for i in 3:
				for j in 3:
					axes = U.worst(axes, absf((v.frame[i] as Vector4).dot(v.frame[j]) - float(i == j)))
	world.balls.clear()
	world.cubes.clear()
	main.set_shape.callv(Main.SHAPE)
	U.check("random shapes: everyone has a place", finite)
	U.check("... and above the floor", floor_ > -1e-4, "%.6f m at the least, %s" % [floor_, at])
	U.check("... standing out of the zone, in place", drift < 1e-4, "%.6f m" % drift)
	U.check("... and nobody's axes come apart", axes < 1e-4, "%.6f" % axes)


## A ball and a cube in the throat's cylinder, at the same shares of its length whatever it is, as
## the renderer takes them (toys are off: main sends none of its own).
func _bodies() -> void:
	var sp := main.space
	var bn := Vector3(0.75, 0.0, 0.66).normalized()
	var pos := PackedVector4Array([sp.embed(0.35 * sp.Lc, bn)])
	var col := PackedVector4Array([Vector4(4.0, 0.0, 0.0, 0.35)])
	var cl := -0.45 * sp.Lc
	var cn := Vector3(0.6, 0.5, 0.62).normalized()
	var e1 := cn.cross(Vector3(0.0, 0.0, 1.0)).normalized()
	var e2 := cn.cross(e1)
	var axes := PackedVector4Array([sp.embed_vector(cl, cn, Vector4(0.0, e1.x, e1.y, e1.z)).normalized(),
			sp.embed_vector(cl, cn, Vector4(0.0, e2.x, e2.y, e2.z)).normalized()])
	main.renderer.set_objects(pos, col, PackedVector4Array([sp.embed(cl, cn)]), axes,
			PackedVector4Array([Vector4(0.0, 4.0, 0.0, 0.3)]))


## The pixels a ball and a cube make redder and greener than the picture without them, by a tenth: their
## images in the throat are thinner than a pixel and only tint it.
static func _seen(img: Image, without: Image) -> Vector2i:
	var n := Vector2i.ZERO
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y) - without.get_pixel(x, y)
			if c.r - maxf(c.g, c.b) > 0.1:
				n.x += 1
			elif c.g - maxf(c.r, c.b) > 0.1:
				n.y += 1
	return n


static func _differ(a: Image, b: Image) -> int:
	var n := 0
	for y in a.get_height():
		for x in a.get_width():
			if a.get_pixel(x, y) != b.get_pixel(x, y):
				n += 1
	return n
