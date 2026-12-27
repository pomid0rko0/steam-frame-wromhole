extends SceneTree
## Bodies at the eye's own l (desktop), exit status 1 on any failure:
##   godot --path . --resolution 640x360 -s res://tests/throat_test.gd [-- shots_prefix]
## A pink cube hangs in front of a white ball round the throat, the eye at their l (flying on the
## axis through the throat's centre: main.place_on_axis) looking along the throat's round at them;
## the eye steps 0.3 mm along l at a time across them, in the cylinder and at its end (where the
## fillet starts). The geodesic to a vertex at about the eye's l is launched nearly tangent: where
## its length came out short, the ball's vertices there came in front of the cube and the ball showed
## through it in a strip that changed with every step. The ball between the cube's pixels of a row
## (where the cube's top edge sags, it is seen there) may change by at most MOVE pixels over the
## steps. Only bodies are drawn (no floor or sky, black behind).
## Then from the start, through the throat: a hand's beam in universe B across a ray, 3 m behind a ball
## there and 3 m before it, with foveation and without: hidden and not.
## With a prefix, saves each step's picture.

const U := preload("res://tests/util.gd")
const STEP := 0.0003             # m of l per step
const STEPS := 30                # from -4 mm to +4.7 mm round the bodies' l
const MOVE := 20                 # pixels
const SEEN := 40                 # pixels of the ball there have to be: 87 to 91 when all is drawn
const CUBE := Color(0.95, 0.45, 0.55)
const BALL := Color(4.0, 4.0, 4.0)     # white however lit, unlike the floor and the sky

var main: Main
var frames := 0
var shots := ""
var places: Array = []           # the bodies' l: in the cylinder, at its end
var pi_ := 0
var k := -1
var wait := 0
const ASIDE := 0.035
var stage := -1                  # of the beam's four pictures, -1: before them
var seen: Array[int] = []        # the ball's pixels between the cube's, each step of this place


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	shots = a[0] if a.size() > 0 else ""
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "none"
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	if frames == 2:
		main.menu.visible = false
		main.camera.position = Vector3(0.0, 1.6, 0.0)
		main.camera.basis = Basis.IDENTITY
		main.hold = true                 # the toys stay put
		main.toys.demo = false
		main.renderer.show_scene(false)
		RenderingServer.set_default_clear_color(Color.BLACK)
		places = [0.0, main.space.Lc]
		_bodies(places[0])
	if frames < 4:
		return false
	if stage >= 0:
		return _beam()
	if wait > 0:
		wait -= 1
		if wait == 0:
			_look()
		return false
	k += 1
	if k >= STEPS:
		var lo: int = seen.min()
		var hi: int = seen.max()
		U.check("throat, bodies at l %.3f: none shows through one in front, eye within 4 mm" % places[pi_], lo >= SEEN and hi - lo <= MOVE,
				"the ball between the cube's pixels: %d to %d pixels (eye %+.1f mm off at the most)" % [lo, hi, _off_at(seen.find(hi)) * 1000.0])
		pi_ += 1
		if pi_ >= places.size():
			stage = 0
			return false
		_bodies(places[pi_])
		k = 0
		seen.clear()
	main.place_on_axis(places[pi_] + _off(), 90.0, 30.0)
	main.draw_toys()
	wait = 2
	return false


## Pictures 0 .. 3: the beam behind the ball or (odd) before it, without foveation, then with. Its pixels
## round the middle of the view, where the ball is.
func _beam() -> bool:
	if wait == 0:
		main.camera.fov = 8.0            # the throat shows it small
		main.foveation.set_level(Menu.DEFAULT_FOVEATION if stage >= 2 else 0)
		main.place(Main.START_POS, Main.START_FORWARD, 1.0, rad_to_deg(atan2(Main.LIFT - 1.6, Main.START_POS.x)))
		main.toys.world.balls.clear()
		main.toys.world.cubes.clear()
		# along a ray 2 degrees beside the throat's centre
		var eye: Array = main.viewer.head(1.6)
		var aside := WormholeSpace.tangent(eye[1], Vector4(0.0, 0.0, 1.0, 0.0)).normalized()
		var dir := cos(ASIDE) * Vector4(-1.0, 0.0, 0.0, 0.0) + sin(ASIDE) * aside
		var g := main.space.geodesic(eye[0], eye[1], dir, 21.4, [])
		main.toys.world.add(g[0], g[1], Vector4.ZERO, 0.5, BALL)
		g = main.space.geodesic(eye[0], eye[1], dir, 24.4 if stage % 2 == 0 else 18.4, [])
		var C := main.space.embed(g[0], g[1])
		var pts := PackedVector4Array()
		var radii := PackedFloat32Array()
		for k_ in 9:
			pts.append(C + Vector4(0.0, 0.0, 0.3 * (k_ - 4), 0.0))
			radii.append(0.12)
		main.renderer.set_beam(0, pts, radii, Color(0.0, 1.0, 0.0))
		main.draw_toys()
	wait += 1
	if wait < 4:
		return false
	wait = 0
	var img := root.get_texture().get_image()
	if shots != "":
		img.save_png("%s_beam_%d.png" % [shots, stage])
	var green := 0
	var white := 0
	var ends := 0
	var mid := Vector2i(main.camera.unproject_position(main.camera.global_transform * Vector3(sin(ASIDE), 0.0, -cos(ASIDE))))
	for x in range(-9, 10):
		for y in range(-14, 15):
			var c := img.get_pixel(mid.x + x, mid.y + y)
			if c.g > 0.5 and c.r < 0.5:
				if absi(x) <= 3 and absi(y) <= 3:
					green += 1
				elif absi(y) > 9:
					ends += 1
			elif absi(y) <= 9 and c.r > 0.9 and c.g > 0.9 and c.b > 0.9:
				white += 1
	var where := "%s a ball seen through the throat, %s foveation" % ["before" if stage % 2 else "behind", "with" if stage >= 2 else "without"]
	U.check("a beam " + where + (": over it" if stage % 2 else ": hidden by it"),
			(green >= 7 if stage % 2 else green == 0) and white >= 20 and ends >= 10,
			"%d of the beam's pixels in the middle, %d of the ball's, %d of the beam's beside it" % [green, white, ends])
	stage += 1
	if stage < 4:
		return false
	U.finish(self)
	return true


func _off() -> float:
	return _off_at(k)


func _off_at(step: int) -> float:
	return -0.004 + STEP * step


## The cube round the throat at l, the ball behind it (farther round, showing over the cube's top
## edge), a little cube beside: by the great circle the eye looks along (from n = +x toward +y, 30
## degrees up), each its height (m) off it toward the view's up.
func _bodies(l: float) -> void:
	var w: BallWorld = main.toys.world
	w.balls.clear()
	w.cubes.clear()
	_cube(l, 0.3, -0.3, 0.25, CUBE)
	_cube(l + 0.05, 0.55, -0.4, 0.15, Color(0.35, 0.8, 0.75))
	w.add(l - 0.02, _round(l, 0.42, -0.1), Vector4.ZERO, 0.3, BALL)


const LOOK := Vector3(0.0, 0.8660254, 0.5)       # the look's direction at n = +x
const LOOK_UP := Vector3(0.0, -0.5, 0.8660254)   # and the view's up


## n at angle phi round the great circle from +x along LOOK, height m toward LOOK_UP.
func _round(l: float, phi: float, height: float) -> Vector3:
	var z := height / main.space.r(l)
	return (sqrt(1.0 - z * z) * (cos(phi) * Vector3(1.0, 0.0, 0.0) + sin(phi) * LOOK) + z * LOOK_UP).normalized()


## A cube of half size half at l, phi round, height up, square to the circle.
func _cube(l: float, phi: float, height: float, half: float, color: Color) -> void:
	var n := _round(l, phi, height)
	var across := WormholeSpace.tangent(n, Vector4(0.0, 0.0, LOOK.y, LOOK.z) * cos(phi) - Vector4(0.0, 1.0, 0.0, 0.0) * sin(phi))
	var up := WormholeSpace.tangent(n, Vector4(0.0, LOOK_UP.x, LOOK_UP.y, LOOK_UP.z))
	main.toys.world.add_cube(l, n, Vector4.ZERO, [Vector4(1.0, 0.0, 0.0, 0.0), up, across], Vector3.ZERO, half, color)


## The ball's pixels (white) between two of the cube's in a row.
func _look() -> void:
	var img := root.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	if shots != "":
		img.save_png("%s_%d_%02d.png" % [shots, pi_, k])
	var w := img.get_width()
	var d := img.get_data()
	var n := 0
	for y in img.get_height():
		var row := y * w * 3
		var first := -1
		var last := -1
		for x in w:
			var i := row + 3 * x
			if d[i] > d[i + 1] + 40:         # the cube: red over green, lit or on its dark edges
				if first < 0:
					first = x
				last = x
		for x in range(first + 1, last):
			var i := row + 3 * x
			var lo := mini(d[i], mini(d[i + 1], d[i + 2]))
			if lo == 255:                    # the ball
				n += 1
	seen.append(n)
