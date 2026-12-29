extends SceneTree
## A height of the throat's centre that takes the head away at a stroke (Main.lift_to), by the menu's row at the headset's
## 144 frames a second; exit status 1 on any failure:
##   godot --path . --resolution 160x90 --fixed-fps 144 -s res://tests/lift_test.gd
## 1. The stick held as the centre sinks past the radius under the floor, from the middle of the throat: the view goes
##    black and light again once and evenly, the head moves in the black, and the height goes on from the one that waited.
## 2. The stick let go before it is black, and A, wherever it takes the head away: the row shows the height chosen at
##    once, the throat gets it, and the next start has it too.
## The way there on foot: tests/floor_walk_test.gd.

const U := preload("res://tests/util.gd")
const STEPS := 60                          # places from the start to the throat's middle
const DEEP := [-3.5, -2.0, -0.5, 1.0, 2.5]

var main: Main
var frames := 0
var part := 0
var since := 0                             # the frame this part began in
var dark: Array[float] = []
var moved_in := []                         # how black the frames were in which the head moved away
var head_was := Vector4.ZERO
var from := 0.0
var thrown := 0                            # places where A took the head away
var wrong: Array[String] = []


func _initialize() -> void:
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "none"
	main.toys.demo = false
	root.add_child(main)


## The feet on the floor, that far from the start toward and into the throat.
func _stand(lift: float, way: float) -> void:
	main.set_lift(lift)
	main.place(Main.START_POS, Main.START_FORWARD)
	main.viewer.push(Vector3(0.0, 0.0, -1.0), way, main.camera.transform.origin.y)


func _head() -> Vector4:
	var hp := main.viewer.head(main.camera.transform.origin.y)
	return main.space.embed(hp[0], hp[1])


func _next(p: int) -> void:
	part = p
	since = frames


func _row() -> String:
	return main.menu.rows[main.menu.cursor].text(0)


func _shown(lift: float) -> String:
	return ("%.2f м" % lift).replace(".", ",")


func _process(_delta: float) -> bool:
	frames += 1
	match part:
		0:
			if frames == 8:
				main.menu.set_open(true)
				main.menu.select("lift")
				_stand(-2.9, main.space.L + 5.5)
				head_was = _head()
				U.key(KEY_LEFT, true)
				_next(1)
		1:
			var at := _head()
			if at.distance_to(head_was) > 1.0:
				moved_in.append(main._dark)
				from = main.space.lift
			head_was = at
			if main._dark > 0.0 or not moved_in.is_empty():
				dark.append(main._dark)
			if frames - since > 144:
				U.key(KEY_LEFT, false)
				_judge_hold()
				_next(2)
		2:
			if frames - since == 10:
				_stand(-2.98, main.space.L + 5.5)
				U.key(KEY_LEFT, true)
			if frames - since > 10 and main._dark > 0.3:
				U.key(KEY_LEFT, false)
				_next(3)
			elif frames - since > 144:
				U.check("the centre sinks and the view darkens", false)
				_next(3)
		3:
			if frames - since == 60:
				U.check("let go before it is black: the height goes on to the one chosen, kept for the next start", main.space.lift < -3.0
						and is_equal_approx(main.space.lift, U.kept(main, "throat", "lift", INF)) and _row() == _shown(main.space.lift),
						"%.2f m, the row %s, kept %.2f" % [main.space.lift, _row(), U.kept(main, "throat", "lift", INF)])
				_press_everywhere()
				_next(4)
		4:
			# the last of those places: a second later
			if frames - since == 144:
				U.check("... and the throat has it soon after", main.space.lift == Main.LIFT and main._dark == 0.0 and _row() == _shown(Main.LIFT)
						and U.kept(main, "throat", "lift", INF) == Main.LIFT, "%.2f m, the row %s, kept %.2f" % [main.space.lift, _row(), U.kept(main, "throat", "lift", INF)])
				U.finish(self)
	return false


func _judge_hold() -> void:
	var top := dark.max() as float if not dark.is_empty() else 0.0
	var k := dark.find(top)
	var even := true
	for i in range(1, dark.size()):
		even = even and (dark[i] >= dark[i - 1] if i <= k else dark[i] <= dark[i - 1])
	var n := dark.filter(func(x: float) -> bool: return x > 0.0).size()
	U.check("the stick held: the head goes to the mouth once, in the black", moved_in == [1.0], "how black it was: %s" % [moved_in])
	U.check("... which comes and goes once, evenly, in 2 BLINK", even and top == 1.0 and n <= 2.0 * Main.BLINK * 144.0 + 2.0,
			"%d frames of 144 a second: %s" % [n, " ".join(dark.slice(0, 50).map(func(x: float) -> String: return "%.2f" % x))])
	U.check("... and the centre sinks on", main.space.lift < from - 0.3, "%.2f m, thrown at %.2f" % [main.space.lift, from])


## A, which goes back to Main.LIFT, all along the way into the throat under each of DEEP.
func _press_everywhere() -> void:
	for lift: float in DEEP:
		for i in STEPS:
			_stand(lift, 0.2 * i)
			if not main._throws(Main.LIFT):
				continue
			thrown += 1
			main.menu._slid()
			main.menu.press()
			if _row() != _shown(Main.LIFT) or U.kept(main, "throat", "lift", INF) != Main.LIFT:
				wrong.append("%.1f m, %.1f m on: the row %s, kept %.2f" % [lift, 0.2 * i, _row(), U.kept(main, "throat", "lift", INF)])
	U.check("A where it takes the head away: the row and the next start have 5 m at once", thrown > 0 and wrong.is_empty(),
			"%d places, wrong at %d: %s" % [thrown, wrong.size(), wrong.slice(0, 3)])
	# and once more, to see it through
	for lift: float in DEEP:
		for i in STEPS:
			_stand(lift, 0.2 * i)
			if main._throws(Main.LIFT):
				main.menu._slid()
				main.menu.press()
				return
