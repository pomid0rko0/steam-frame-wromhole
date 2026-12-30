extends SceneTree
## Each place of the speed check is one scene, whatever ran before it and whatever throat the wearer had in the menu:
## the throat, the head, every toy, the check's own bodies and where each is drawn, to the last bit (issue #384: toys pushed off a floor that moved stayed
## there, and two builds that went round the places in another order timed other scenes). So are the steps of the tour,
## of --angles and the scenes --play starts from, and a throat has the same toys in all of them. After each run the
## wearer's own throat and toys are back where they were.
##   godot --path . --xr-mode off --resolution 160x90 --fixed-fps 60 -s res://tests/bench_scene_test.gd

const U := preload("res://tests/util.gd")
# m: the menu's length and height before a run
const MENU := [[Main.LENGTH, Main.LIFT], [20.19, 1.02], [0.0, -2.5]]
# orders of places, besides the check's own and back: the issue's
const WALKS := [[0, 14, 19, 20, 21], [0, 19, 0, 19, 0, 14, 25, 14, 0, 19, 20, 21]]
const LAID := 0.01              # m: how far off the floor, or into another toy, a toy may lie

var main: Main
var bench: Bench
var first := {}                 # what of the check: its scene where it was first
var layouts := {}               # [length, lift]: the toys there
var off := {}                   # what of the check: how its scene differed later
var seen := {}


func _initialize() -> void:
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "none"
	root.add_child(main)
	_run()


## All of a toy that its picture or its motion depends on.
static func _toy(b: BallWorld.Body) -> Array:
	var c := b as BallWorld.Cube
	return [BallWorld._size(b), b.color, b.l, b.n, b.U, b.still] + ([c.F.duplicate(), c.w] if c else [])


func _toys() -> Array:
	return [main.toys.world.balls.map(_toy), main.toys.world.cubes.map(_toy)]


func _throat() -> Array:
	return [2.0 * main.space.Lc, main.space.lift]


## The scene as it is now against the one name had first. whole: the toys are all the start's.
func _same(name: String, after: String, whole := true) -> void:
	var now := {"throat": _throat(), "toys": _toys(), "head": main.viewer.head(main.camera.transform.origin.y).duplicate(true),
			"drawn": main.renderer.bodies.duplicate(true),
			"the bodies of the check": bench.extras(main._head_pose, main.camera.transform.basis).duplicate(true)}
	seen[name] = seen.get(name, 0) + 1
	if not first.has(name):
		first[name] = now
	var how := []
	for k: String in now:
		if now[k] != first[name][k]:
			how.append(_how(k, first[name][k], now[k]))
	if whole and layouts.get_or_add(now.throat, now.toys) != now.toys:
		how.append("other toys than elsewhere in this throat")
	if not how.is_empty():
		off.get_or_add(name, []).append("%s: %s" % [after, ", ".join(how)])


## A difference in words: of toys, how far the farthest is from its place.
func _how(what: String, a: Variant, b: Variant) -> String:
	if what == "throat":
		return "the throat %s, was %s" % [b, a]
	if what == "toys" and a[0].size() == b[0].size() and a[1].size() == b[1].size():
		var far := 0.0
		for kind in 2:
			for i in a[kind].size():
				far = U.worst(far, (main.space.embed(a[kind][i][2], a[kind][i][3]) - main.space.embed(b[kind][i][2], b[kind][i][3])).length())
		return "a toy %.2f m off" % far
	return what


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## The check begins with this throat in the menu and the toys flying about, then the test leads it.
func _begin(menu: Array, setup := Callable()) -> Array:
	main.set_length(menu[0])
	main.set_lift(menu[1])
	main.place(Main.START_POS, Main.START_FORWARD)
	main.toys.throw()
	main.toys.drop()
	await _frames(20)
	if setup.is_valid():
		setup.call()
	var before := [_throat(), _toys()]
	bench.start()
	bench.phase = "led by the test"
	return before


func _end(name: String, before: Array) -> void:
	bench.stop()
	U.check(name + ": the wearer's throat and toys back where they were", [_throat(), _toys()] == before, str(_throat()))


## One check over all the scenes of a kind.
func _verdict(kind: String, least: int) -> void:
	var mine := first.keys().filter(func(k: String) -> bool: return k.begins_with(kind))
	var wrong := mine.filter(func(k: String) -> bool: return off.has(k))
	var again := mine.all(func(k: String) -> bool: return seen[k] >= MENU.size())
	U.check("%s: the same scene every time" % kind, mine.size() >= least and again and wrong.is_empty(),
			"%d of %d not" % [wrong.size(), mine.size()])
	for k: String in wrong.slice(0, 40):
		print("    %s, %d times of %d, %s" % [k, off[k].size(), seen[k], off[k][0]])


func _run() -> void:
	await main.ready
	await _frames(4)
	bench = main.bench
	await _places()
	await _tour()
	await _angles()
	await _play()
	_floors()
	U.finish(self)


## The comparison's places, with all that a variant can add drawn.
func _places() -> void:
	var all := range(Bench.PLACES.size())
	var back := all.duplicate()
	back.reverse()
	for m in MENU.size():
		var before := await _begin(MENU[m])
		bench.near = true
		bench.hand_balls = true
		bench.throat = true
		for walk: Array in ([all, back] if m % 2 == 0 else [back, all]) + WALKS:
			var last := "first"
			for i: int in walk:
				bench._put_place(Bench.PLACES[i])
				await _frames(1)
				_same("place %d" % i, last + ", the menu's throat %s" % [MENU[m]])
				last = "after %d" % i
		_end("the comparison, the menu's throat %s" % [MENU[m]], before)
	_verdict("place", Bench.PLACES.size())


## Each step where it begins, also in a second lap, with the ball and the cube in the throat.
func _tour() -> void:
	for menu: Array in MENU:
		var before := await _begin(menu, func() -> void: bench.laps = 2 if menu == MENU[0] else 1)
		var steps := bench.tour.size() / bench.laps
		bench.report = BenchReport.new(144)
		bench.throat_fixed = true
		bench.throat = true
		for i in bench.tour.size():
			bench._tour_step(i)
			bench._tour_pose(bench.tour[i], 0.0)
			await _frames(1)
			_same("step %d" % (i % steps + 1), "lap %d, the menu's throat %s" % [i / steps + 1, menu])
		_end("the tour, the menu's throat %s" % [menu], before)
	_verdict("step", 180)


## The first three poses of each group there and back.
func _angles() -> void:
	for menu: Array in MENU:
		var before := await _begin(menu, func() -> void: bench.angles = BenchAngles.new())
		var a := bench.angles
		var taken := {}
		var poses := range(a.plan.size() / 2).filter(func(i: int) -> bool:
			var group: String = a.plan[i].group + str(a.plan[i].get("length", ""))
			taken[group] = taken.get(group, 0) + 1
			return taken[group] <= 3)
		var back := poses.duplicate()
		back.reverse()
		for i: int in poses + back:
			a._place(main, a.plan[i])
			await _frames(1)
			_same("angles %d" % i, "the menu's throat %s" % [menu], false)
		_end("--angles, the menu's throat %s" % [menu], before)
	_verdict("angles", 20)


## The game goes on in it. Each step that begins at the start does so in the same scene, however the toys flew and the
## script left the throat.
func _play() -> void:
	for menu: Array in MENU:
		var before := await _begin(menu, func() -> void:
			bench.laps = 2
			bench.play = BenchPlay.new(main))
		var steps := bench.tour.size() / 2
		bench.report = BenchReport.new(144)
		bench.play.start()
		for i in bench.tour.size():
			if not bench.tour[i].recover:
				continue
			bench._tour_step(i)
			_same("play %d" % (i % steps + 1), "lap %d, the menu's throat %s" % [i / steps + 1, menu])
			main.toys.throw()
			main.toys.drop()
			await _frames(30)
			main.set_lift(BenchPlay.LOWEST)
		_end("--play, the menu's throat %s" % [menu], before)
	_verdict("play", 4)


## The scenes are ones the game could show: every toy lies on its floor and in no other.
func _floors() -> void:
	var wrong := []
	for throat: Array in layouts:
		main.set_length(throat[0])
		main.set_lift(throat[1])
		if Bench.PLACES.any(func(p: Array) -> bool: return Bench.toys_laid(p) and [Bench._length_of(p), Bench._lift_of(p)] == throat):
			bench.lay_in_throat()
		else:
			main.toys.spawn()
		U.check("the layout of %s is what the reset or the place gives there" % [throat], _toys() == layouts[throat])
		var world := main.toys.world
		for b: BallWorld.Body in world.balls + world.cubes:
			var gap := world._gap([b.l, b.n, BallWorld._carried(b)], b)
			if absf(gap) > LAID:
				wrong.append("%s: %.3f m off the floor" % [throat, gap])
		for a: BallWorld.Contact in world._find_contacts([], world._centres()):
			if a.pen > LAID:
				wrong.append("%s: %.3f m into another toy or an obstacle" % [throat, a.pen])
		for i in world.balls.size():
			for j in i:
				var a := world.balls[i]
				var b := world.balls[j]
				var deep := a.radius + b.radius - (main.space.embed(a.l, a.n) - main.space.embed(b.l, b.n)).length()
				if deep > LAID:
					wrong.append("%s: %.3f m into another ball" % [throat, deep])
	U.check("in each throat of the check every toy lies on the floor, in nothing else", layouts.size() > 8 and wrong.is_empty(), str(wrong))
