extends SceneTree
## On foot through the throat: set the centre at floor level in the menu
## through the desktop keys (the code paths the sticks and triggers drive), run with --fixed-fps 60
## in a small window (nothing here looks at the picture); exit status 1 on any failure:
##   godot --path . --resolution 160x90 --fixed-fps 60 -s res://tests/floor_walk_test.gd
## 1. Lowering the centre past both tangencies leaves the start in A,
##    radius, fillet and length untouched. Releasing the key saves the height.
## 2. Shift + W for 3 s runs 12 m: 6 m to the curved zone and 6 m into it, to the throat's cylinder,
##    0.43 m past its middle: on the floor there, up the floor's normal, the head 1.6 m up the
##    throat's wall (1.52 m over the floor)
## 3. without gravity (F), Space for half a second flies 2 m up the wall from there, C comes back
##    down and lands on the floor where it took off
## 4. Shift + W for 3 s more: out into universe B, 24 m from the start along the floor, at chart B
##    (-10.86, 0), facing away from the throat, on the floor
## 5. Walk back along the same 24 m to A, then test R from inside the throat.
## 6. Standing in the middle of the throat, lower the centre with the key until the floor closes the throat: the head
##    goes to its mouth in one frame, with the view black before and in it, and nothing else moves it by a stroke.
## Every lift, and what a floor does to balls and cubes: tests/floor_test.gd.

const U := preload("res://tests/util.gd")

var main: Main
var frames := 0
var lowering := true
var heights := []
var took_off := Vector4.ZERO
var head_was := []
var dark_was := 0.0
var throws := []


func _initialize() -> void:
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "none"
	main.toys.demo = false
	root.add_child(main)


func _feet() -> Vector3:
	return main.space.chart_position(main.viewer.l, main.viewer.n)


## How far the body is from standing on the floor: the feet's height, up against the floor's normal.
func _off_floor() -> float:
	var v := main.viewer
	return maxf(absf(v.height()), ((v.frame[1] as Vector4) - main.space.floor_normal(v.l, v.n)).length())


func _process(_delta: float) -> bool:
	var sp := main.space
	if lowering:
		frames += 1
		if frames == 6:
			main.menu.set_open(true)
			U.check("height row", main.menu.select("lift"))
			U.key(KEY_LEFT, true)
		if heights.is_empty() or heights.back() != sp.lift:
			heights.append(sp.lift)
		if sp.lift <= 0.0 or frames > 400:
			U.key(KEY_LEFT, false)
			U.check("both tangencies reached independently", heights.has(Main.LIFT) and heights.has(sp.Rout)
					and heights.has(sp.rho0) and sp.lift == 0.0 and sp.rho0 == Main.THROAT_RADIUS
					and sp.fillet == Main.FILLET and 2.0 * sp.Lc == Main.LENGTH, "%.4f m" % sp.lift)
			lowering = false
			frames = 0
		return false
	frames += 1
	var v := main.viewer
	match frames:
		3:
			var p := _feet()
			U.check("the throat's centre at the floor's level: the start as ever", v.standing and v.l > sp.L and p.distance_to(Vector3(10, 0, 0)) < 1e-4
					and sp.floor_through() and absf(sp.floor_edge() - sp.Rout) < 1e-9, "feet at %s, lift %s" % [p, sp.lift])
			U.check("the kept floor", U.kept(main, "throat", "lift", INF) == 0.0)
			main.menu.set_open(false)
			U.key(KEY_SHIFT, true)
			U.key(KEY_W, true)
		183:
			U.key(KEY_W, false)
			U.key(KEY_SHIFT, false)
		185:
			var hp := v.head(main.camera.transform.origin.y)
			var H := sp.height(hp[0], hp[1])
			var want := sp.rho0 * sin(Main.DESKTOP_HEAD_HEIGHT / sp.rho0)
			U.check("Shift + W for 3 s: 12 m, into the throat's cylinder", v.standing and absf(v.l - (sp.L - 6.0)) < 0.03 and absf(v.l) < sp.Lc
					and v.n.distance_to(Vector3(1, 0, 0)) < 1e-5, "l %.3f (expected %.3f), n %s" % [v.l, sp.L - 6.0, v.n])
			U.check("... on the floor, up its normal, the head up the throat's wall", _off_floor() < 1e-5 and absf(H - want) < 1e-4,
					"off by %s, the head %.4f m over the floor (expected %.4f)" % [_off_floor(), H, want])
			took_off = sp.embed(v.l, v.n)
			U.key(KEY_F, true)              # no gravity: it goes up and comes down by the keys alone
		187:
			U.key(KEY_F, false)
			U.key(KEY_SPACE, true)
		217:
			U.key(KEY_SPACE, false)
		218:
			var want := sp.rho0 * sin(2.0 / sp.rho0)
			U.check("Space for half a second flies 2 m up the throat's wall", not v.standing and absf(v.height() - want) < 2e-3,
					"standing %s, the feet %.4f m over the floor (expected %.4f)" % [v.standing, v.height(), want])
			U.key(KEY_C, true)
		260:
			U.key(KEY_C, false)
		262:
			var d := (sp.embed(v.l, v.n) - took_off).length()
			U.check("C comes back down and lands where it took off", v.standing and _off_floor() < 1e-5 and d < 2e-3,
					"standing %s, off the floor by %s, %.5f m from there" % [v.standing, _off_floor(), d])
			U.key(KEY_SHIFT, true)
			U.key(KEY_W, true)
		442:
			U.key(KEY_W, false)
			U.key(KEY_SHIFT, false)
		444:
			var p := _feet()
			var want := -(sp.Rout + 24.0 - (10.0 - sp.Rout) - 2.0 * sp.L)
			var fwd := WormholeSpace.vector_to_chart(-1.0, v.n, -v.frame[2])
			U.check("Shift + W for 3 s more: out into universe B, 24 m from the start", v.standing and v.l < -sp.L
					and absf(p.x - want) < 0.05 and absf(p.y) < 0.01, "l %.3f, chart B (%.3f, %.3f), expected (%.3f, 0)" % [v.l, p.x, p.y, want])
			U.check("... on B's floor, facing away from the throat", _off_floor() < 1e-5 and fwd.distance_to(Vector3(-1, 0, 0)) < 1e-4,
					"off by %s, forward %s" % [_off_floor(), fwd])
			U.key(KEY_SHIFT, true)
			U.key(KEY_S, true)
		804:
			U.key(KEY_S, false)
		806:
			var p := _feet()
			U.check("24 m back on foot from B to A", v.standing and v.l > sp.L
					and p.distance_to(Vector3(10, 0, 0)) < 0.05 and _off_floor() < 1e-5, "feet at %s" % p)
			U.key(KEY_W, true)
		986:
			U.key(KEY_W, false)
			U.key(KEY_SHIFT, false)
			U.check("reset starts in the throat", absf(v.l) < sp.Lc)
			U.key(KEY_R, true)
		988:
			U.key(KEY_R, false)
		990:
			var p := _feet()
			U.check("R goes back to the start in universe A", v.standing and v.l > sp.L and p.distance_to(Vector3(10, 0, 0)) < 1e-4, "feet at %s" % p)
			main.menu.set_open(true)
			main.menu.select("lift")
			main.menu.press()
		991:
			U.check("A restores the original height", sp.lift == Main.LIFT and U.kept(main, "throat", "lift", INF) == Main.LIFT)
			main.set_lift(1.0)
			main.place(Vector3(10, 0, 0), Vector3(-1, 0, 0))
			v.push(Vector3(0, 0, -1), sp.L + 5.5, main.camera.transform.origin.y)
			U.check("in the middle of the throat", v.standing and absf(v.l) < 1.0, "l %.2f" % v.l)
			head_was = _head()
			U.key(KEY_LEFT, true)
	if frames > 990:
		var here := _head()
		var step: float = (here[0] - head_was[0]).length()
		if step > 0.27 or here[1].dot(head_was[1]) < cos(0.27):
			throws.append([sp.lift, step, minf(dark_was, main._dark)])
		head_was = here
		dark_was = main._dark
		if sp.lift < -3.5 and main._dark == 0.0 or frames > 2000:
			U.key(KEY_LEFT, false)
			U.check("the floor closes the throat: one throw, to its mouth, in the dark", throws.size() == 1 and throws[0][2] == 1.0
					and throws[0][1] > 4.0 and v.l > sp.Lc and v.standing, "%s, l %.2f, lift %.2f" % [throws, v.l, sp.lift])
			U.check("... and the view is back", main._dark == 0.0 and not main.renderer._dark.visible)
			U.finish(self)
	return false


## The head's point of R^4 and up there.
func _head() -> Array:
	var hp := main.viewer.head(main.camera.transform.origin.y)
	return [main.space.embed(hp[0], hp[1]), main.space.embed_vector(hp[0], hp[1], hp[2][1])]
