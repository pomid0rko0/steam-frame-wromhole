extends SceneTree
## Gravity through the wormhole and its view (desktop, run with --fixed-fps 60), exit status 1 on
## any failure (its numbers against float64, on every throat: ref/test_app.py):
##   godot --path . --resolution 320x240 --fixed-fps 60 -s res://tests/gravity_test.gd [-- shots_prefix]
## 1. the field solves Laplace's equation, (r^2 f')' = 2 f, also on the fillet's table
## 2. potential_grad is the gradient of potential (so the field conserves energy)
## 3. floor_gravity, the closed form on the floor, is the field (potential_grad) there, in either
##    universe
## 4. G cycles the views (Renderer.GRAVITY_VIEWS): the floor's shader and the arrows; not during
##    the speed check
## 5. the pictures: the floor yellow (1 g) far out and under the mouth (1.03 g), the sky
##    untouched (but for what comes through the throat); arrows drawn over the view with view 2
## 7. After moving the centre, field-line images reach a distant floor, stand over the floor
##    with the whole throat under it, none seen through it, and stand in the throat as the floor cuts through it.
## 8. a window made larger is filled to its corners with the same view
## With a prefix, saves the pictures it checks.

const U := preload("res://tests/util.gd")

var main: Main
var frames := 0
var shots := ""
var step := 0
var pics := {}
# [name, where the feet stand on universe A's floor facing -x (chart), degrees up, gravity view]
# optional last column: centre height. start_lens marks where the floor's quad draws what comes through the curved zone, from the start
# (Foveation.Shows.LENS)
const PICS := [["far", Vector3(20.0, 0.0, 0.0), -70.0, 1], ["under", Vector3(2.5, 0.0, 0.0), -70.0, 1],
		["under_off", Vector3(2.5, 0.0, 0.0), -70.0, 0], ["start_off", Main.START_POS, 0.0, 0],
		["start_floor", Main.START_POS, 0.0, 1], ["start_arrows", Main.START_POS, 0.0, 2],
		["start_lens", Main.START_POS, 0.0, 0],
		["high_floor", Main.START_POS, 0.0, 1, 70.0], ["high_lines", Main.START_POS, 0.0, 2, 70.0],
		["low_floor", Main.START_POS, 0.0, 1, -10.0], ["low_lines", Main.START_POS, 0.0, 2, -10.0],
		["cut_floor", Main.START_POS, 0.0, 1, 0.0], ["cut_lines", Main.START_POS, 0.0, 2, 0.0]]


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	shots = a[0] if a.size() > 0 else ""
	main = load("res://main.tscn").instantiate() as Main
	main.toys.enabled = false            # its pictures and checks without the toys
	main.xr_name = "none"
	root.add_child(main)


func _process(_delta: float) -> bool:
	if main.renderer and main.renderer._lines_task >= 0:
		return false
	frames += 1
	if frames == 2:
		main.menu.visible = false
		_math_checks(main.space)
		_control_checks()
	# the pictures: set a view and a pose, render, read back (3 frames each)
	if frames >= 4:
		var k := (frames - 4) % 3
		var i := (frames - 4) / 3
		if i == PICS.size() and k == 0:
			_picture_checks()
			main.set_gravity_view(0)
			main.set_lift(Main.LIFT)
			main.place(Main.START_POS, Main.START_FORWARD)
			main.camera.basis = Basis.IDENTITY
			root.size = 2 * pics.start_off.get_size()
		if i == PICS.size() + 1:
			var large := root.get_texture().get_image()
			large.convert(Image.FORMAT_RGB8)
			var size := large.get_size()
			large.resize(pics.start_off.get_width(), pics.start_off.get_height(), Image.INTERPOLATE_BILINEAR)
			var far: float = large.compute_image_metrics(pics.start_off, false).mean / 255.0
			U.check("a larger window is filled with the same view", size == 2 * pics.start_off.get_size() and far < 0.03, "%s, %.4f off on average" % [size, far])
			U.finish(self)
			return true
		if i >= PICS.size():
			return false
		var p: Array = PICS[i]
		if k == 0:
			if p.size() > 4:
				main.set_lift(p[4])
			main.set_gravity_view(p[3])
			main.place(p[1], Vector3(-1.0, 0.0, 0.0))
			main.camera.basis = Basis(Vector3.RIGHT, deg_to_rad(p[2]))
			main.foveation.shows = Foveation.Shows.LENS if p[0] == "start_lens" else Foveation.Shows.PICTURE
		elif k == 2:
			var img := root.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			pics[p[0]] = img
			if shots != "":
				img.save_png("%s_%s.png" % [shots, p[0]])
	return false


func _math_checks(sp: WormholeSpace) -> void:
	# 1: (r^2 f')' = 2 f by central differences, in doubles
	var res := 0.0
	var e := 1e-3
	var f2 := Vector2(INF, -INF)      # the range of 2 f, against which the residual is small
	for i in 400:
		var l := -sp.L - 3.0 + (2.0 * sp.L + 6.0) * (i + 0.5) / 400.0
		var lap := (_flux(sp, l + e) - _flux(sp, l - e)) / (2.0 * e) - 2.0 * sp.gravity_f(l)[0]
		res = U.worst(res, absf(lap))
		f2 = Vector2(minf(f2.x, 2.0 * sp.gravity_f(l)[0]), maxf(f2.y, 2.0 * sp.gravity_f(l)[0]))
	U.check("gravity solves Laplace's equation", res < 1e-4, "max |(r^2 f')' - 2 f| %s m over the shell and 3 m around it (2 f is %.1f..%.1f m)" % [_e(res), f2.x, f2.y])

	# 2: the gradient against differences of the potential, at points above the floor
	var gerr := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 60:
		var l := rng.randf_range(-sp.L - 2.0, sp.L + 2.0)
		var n := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(0.05, 1)).normalized()
		var G := sp.potential_grad(l, n)
		var dl := (sp.potential(l + e, n) - sp.potential(l - e, n)) / (2.0 * e)
		# along n: the tangent t moves n by angle eps, a distance r eps
		var t := Vector3(0, 0, 1) - n.z * n
		t = t.normalized() if t.length() > 1e-6 else Vector3(1, 0, 0)
		var nu := (n + e * t).normalized()
		var nd := (n - e * t).normalized()
		var dt := (sp.potential(l, nu) - sp.potential(l, nd)) / (2.0 * e * sp.r(l))
		gerr = U.worst(gerr, U.worst(absf(dl - G.x), absf(dt - Vector3(G.y, G.z, G.w).dot(t))))
	U.check("potential_grad is the potential's gradient", gerr < 1e-4, "max difference %s (in g)" % _e(gerr))

	# 3: floor_gravity against the field on the floor, in both universes, round the point under the
	# throat's centre
	var ferr := 0.0
	for i in 40:
		var rho := 0.75 * i
		var a := 0.7 * i
		for side in [1.0, -1.0]:
			var p := sp.point_from_chart(side, Vector3(rho * cos(a), rho * sin(a), 0.0))
			ferr = U.worst(ferr, absf(sp.potential_grad(p[0], p[1]).length() - sp.floor_gravity(rho)))
	U.check("floor_gravity is the field on the floor", ferr < 1e-5, "within %s g, 0 to 29 m along the floor in A and B" % _e(ferr))


## x as "1.5e-5"
static func _e(x: float) -> String:
	if x == 0.0:
		return "0"
	var ex := floori(log(absf(x)) / log(10.0))
	return "%.1fe%d" % [x / pow(10.0, ex), ex]


func _flux(sp: WormholeSpace, l: float) -> float:
	return sp.r(l) * sp.r(l) * sp.gravity_f(l)[1]


func _control_checks() -> void:
	var seen := []
	var r: Renderer = main.renderer
	for i in 3:
		U.key(KEY_G, true, true)
		main._process(0.0)
		U.key(KEY_G, false, true)
		main._process(0.0)
		seen.append([r.gravity_view, main.foveation.gravity, r.field_lines.enabled])
	U.check("G cycles the gravity views", seen == [[1, true, false], [2, true, true], [0, false, false]], str(seen))
	main.hold = true
	U.key(KEY_G, true, true)
	main._process(0.0)
	U.key(KEY_G, false, true)
	main._process(0.0)
	main.hold = false
	U.check("G does nothing during the speed check", r.gravity_view == 0, "view %d" % r.gravity_view)


## The colour in the middle of a picture, averaged over 5 x 5 pixels (between the floor's lines).
static func _mid(img: Image) -> Color:
	var s := Color(0, 0, 0)
	var x0 := img.get_width() / 2 + 7
	var y0 := img.get_height() / 2 + 5
	for dy in 5:
		for dx in 5:
			s += img.get_pixel(x0 + dx, y0 + dy)
	return s / 25.0


func _picture_checks() -> void:
	var far := _mid(pics.far)
	var und := _mid(pics.under)
	var off := _mid(pics.under_off)
	U.check("floor far out: yellow, 1 g", far.r > 0.8 and far.g > 0.7 and far.r > far.b + 0.35 and far.g > far.b + 0.3,
			"middle of the view %s" % far)
	U.check("floor under the mouth: yellow too, 1.03 g", und.r > 0.8 and und.g > 0.7 and und.r > und.b + 0.35 and und.g > und.b + 0.3
			and (und - off).get_luminance() != 0.0, "middle of the view %s (without the view %s)" % [und, off])
	# from the start: the sky (the top fifth, but for the throat: the floor seen through it is coloured too) is the
	# same with the floor view and without, the floor (bottom fifth) changes with the floor view, and the arrows
	# show only with view 2 (the lines a metre apart across the plane through the throat, seen face on from 10 m:
	# 2 % of the view)
	var sky := _diff(pics.start_off, pics.start_floor, 0.0, 0.2, pics.start_lens)
	var flo := _diff(pics.start_off, pics.start_floor, 0.8, 1.0)
	var arr := _diff(pics.start_floor, pics.start_arrows, 0.0, 1.0)
	U.check("from the start: sky untouched, floor coloured, arrows drawn", sky.x < 3.0 / 255.0 and sky.z > 0.5 and flo.y > 0.9 and arr.y > 0.01 and arr.y < 0.6,
			"sky differs by %.1f/255 at most, %.0f%% of it clear of the throat; %.0f%% of the floor's pixels changed; arrows on %.0f%% of the view" % [sky.x * 255.0, 100.0 * sky.z, 100.0 * flo.y, 100.0 * arr.y])
	var high := _diff(pics.high_floor, pics.high_lines, 0.0, 1.0)
	var low := _diff(pics.low_floor, pics.low_lines, 0.0, 1.0)
	var cut := _diff(pics.cut_floor, pics.cut_lines, 0.0, 1.0)
	# (they stand 10 m off: the floor nearer than that, the lowest quarter of the view, shows none)
	var through := _diff(pics.low_floor, pics.low_lines, 0.75, 1.0)
	U.check("field lines after moving the throat: at 70 m, over the floor with the throat 10 m under it, then in the opening",
			high.y > 0.01 and low.y > 0.01 and through.x == 0.0 and cut.y > 0.01,
			"%.2f%%, %.2f%%, %.2f%% of pixels changed" % [100.0 * high.y, 100.0 * low.y, 100.0 * cut.y])


## Between two pictures, over the rows from y0 to y1 (fractions of the height), but where lens (a
## picture of Foveation.Shows.LENS) is blue: (largest difference of a channel, share of pixels that differ by
## more than 4/255, share of the rows' pixels compared).
static func _diff(a: Image, b: Image, y0: float, y1: float, lens: Image = null) -> Vector3:
	var mx := 0.0
	var n := 0
	var changed := 0
	for y in range(int(y0 * a.get_height()), int(y1 * a.get_height())):
		for x in a.get_width():
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			if lens != null and lens.get_pixel(x, y).b > 0.5 and lens.get_pixel(x, y).r < 0.2:
				continue
			var d := U.worst(U.worst(absf(p.r - q.r), absf(p.g - q.g)), absf(p.b - q.b))
			mx = U.worst(mx, d)
			n += 1
			if d > 4.0 / 255.0:
				changed += 1
	return Vector3(mx, float(changed) / maxf(n, 1), float(n) / (a.get_width() * (int(y1 * a.get_height()) - int(y0 * a.get_height()))))
