extends SceneTree
## The speed check's scripted play (BenchPlay) has to exercise what a wearer does. Otherwise
## "no late frames in play" would only describe an empty scene. Both cylinder lengths.
## The whole script runs, but nothing here looks at the picture, so it is tiny. At 30 frames a second
## a frame still falls into the script's shortest press (0.05 s, BenchPlay), at 20 one can miss it. Without the piles, which need the
## headset's rate: tests/bench_piles_test.gd.
##   godot --path . --resolution 160x90 --fixed-fps 30 -s res://tests/bench_play_test.gd

const U := preload("res://tests/util.gd")


class Play extends BenchPlay:
	func steps() -> Array[Dictionary]:
		return super().filter(func(d: Dictionary) -> bool: return d.input.get_method() != &"_pile")


var main: Main
var hmd
var seen := {}
var blocking := Blocking.new()
var deep := []                  # the play's pose in the long throat, where the menu's is long over


## Every line written by the thread that draws can hold up a frame (Journal).
class Blocking extends Logger:
	var lines := []

	func _log_message(message: String, _error: bool) -> void:
		if OS.get_thread_caller_id() == OS.get_main_thread_id():
			lines.append(message.strip_edges())


## SteamVR's record of the lap takes a second to come, and the game runs on for as long.
class SlowReader extends SteamFrames:
	var left := 30

	func finish() -> bool:
		return true

	func poll(_timeout: bool) -> bool:
		left -= 1
		return left <= 0


const KEPT := "[throat]\n\nlength=8.0\nlift=4.5\n"


func _initialize() -> void:
	U.store(ProjectSettings.globalize_path(Settings.FILE), KEPT)
	hmd = U.headset(1, 10.0, Vector2i(64, 72))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


## Every frame as it was drawn. After that the toys are already stepped for the next one.
func _submitted() -> void:
	var b := main.bench
	if b.phase == "tour" and b.counting:
		var at := "%.0f m " % (2.0 * main.space.Lc)
		for e: Dictionary in main.toys.world.events:
			seen[at + str(e.get("reason", e))] = seen.get(at + str(e.get("reason", e)), 0) + 1
			# a hand closing for a throw can pull and catch a toy by chance
			if e.get("reason") == "catch" and b.tour[b.step].what == "pulling toys":
				seen[at + "catch of a pull"] = true
		if absf(main.viewer.l) < main.space.Lc:
			seen[at + "in the cylinder"] = true
			if absf(main.viewer.l) > Main.LENGTH:
				deep = b.pose
			if main.renderer.zone_count.x > 2 and main.renderer.zone_count.y > 0:
				seen[at + "toys in the zone"] = true
		if main.viewer.l < -main.space.Lc:
			seen[at + "world B side"] = true
		if main.renderer.gravity_view == 2:
			seen[at + "field lines"] = true
		# the balls roll out of the throat, the cubes stay on its floor
		if "height" in b.tour[b.step].what and main.renderer.zone_count.y == BallWorld.MAX_CUBES:
			for lift: float in [BenchPlay.LOWEST, BenchPlay.HIGHEST]:
				if absf(main.space.lift - lift) < 0.03:
					seen[at + "all cubes in the throat at %.0f m" % lift] = true
			if main.space.lift > 2.5 and main.toys.world.balls.size() == BallWorld.MAX_BALLS:
				seen[at + "the throat coming down on all toys"] = true
		if main.space.lift < BenchPlay.CLOSED + 0.03:
			seen[at + "closed"] = true
		if main.space.lift < 3.0 and absf(main.viewer.l) < main.space.Lc and main.viewer.standing:
			seen[at + "on the floor in the throat"] = true
		if main.hold:
			seen["held"] = true
	elif b.phase == "presentations":
		var v := main.viewer
		seen["waited"] = seen.get("waited", 0) + 1
		if not v.standing or (v.frame[1] as Vector4).dot(main.space.floor_normal(v.l, v.n)) < 1.0 - 1e-6 \
				or main.space.chart_position(v.l, v.n).distance_to(Main.START_POS) > 1e-3:
			seen["fell"] = seen.get("fell", 0) + 1


func _process(_delta: float) -> bool:
	var b := main.bench
	if main.warm <= Main.WARM_FOVEATION.size():
		return false
	if b.tour.is_empty():
		b.laps = 1
		b.play = Play.new(main)
		OS.add_logger(blocking)
		main.submitted.connect(_submitted)
		b.start()
		return false
	if b.phase == "tour" and b.steam is not SlowReader:
		b.steam = SlowReader.new()
	if b.running:
		return false
	OS.remove_logger(blocking)
	print(JSON.stringify(seen, "  "))
	U.check("nothing of the game is written to the log from the drawing thread", blocking.lines.is_empty(), str(blocking.lines.slice(0, 5)))
	for length: String in ["8 m ", "%.0f m " % Bench.LONG]:
		for what in ["demo_throw", "demo_drop", "throw", "catch of a pull", "in the cylinder", "toys in the zone",
				"world B side", "field lines", "capacity", "the throat coming down on all toys",
				"all cubes in the throat at -1 m", "all cubes in the throat at 1 m", "closed",
				"on the floor in the throat"]:
			U.check(length + what, seen.has(length + what))
	# a late frame there, as the result tells of it when the throat is short again
	var said := b._location(BenchReport.Miss.new(0, 1, 0.0, deep), true) if deep else "never there"
	U.check("a place in the long throat is still in it after the lap", "в горле" in said, said)
	U.check("after the lap the player stands at the start on a level floor", seen.get("waited", 0) > 20 and not seen.has("fell"),
			"%d frames, not so in %d" % [seen.get("waited", 0), seen.get("fell", 0)])
	U.check("the scene ran as in play, and the wearer's controls are back", not seen.has("held")
			and main.controls_from == Controls.devices and not main.hold and not b.running)
	main.settings.written()
	U.check("the script slid the menu's rows, and the wearer's settings are as they were", FileAccess.file_exists(BenchPlay.CHOICES)
			and FileAccess.get_file_as_string(Settings.FILE) == KEPT and main.menu.choices == main.settings,
			FileAccess.get_file_as_string(Settings.FILE).replace("\n", " "))
	U.finish(self, hmd, [])
	return true
