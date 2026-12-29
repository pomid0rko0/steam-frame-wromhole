extends SceneTree
## A frame in which something is chosen in the menu must not wait for the disk: on Frame that can take longer
## than the frame lasts (Settings). This machine's disk is fast, so nothing here is timed. Every row is
## changed as the wearer does it, while the disk does nothing at all and the file on it says something
## else, and the main thread's reads and writes of files are counted. What was chosen is still there at
## the next start, also if the app is left at once: that is this script in a second Godot.
##   godot --path . --resolution 64x64 -s res://tests/settings_test.gd

const U := preload("res://tests/util.gd")
const APP := "4242"
const BEFORE := "[throat]\n\nlength=12.0\nlift=4.0\n\n[ui]\n\nbeam=true\n\n[other]\n\nkept=1\n"
const ELSE := "[throat]\n\nlength=77.0\n\n[other]\n\nkept=2\n"

var main: Main
var hmd
var frames := 0
var leaving := OS.get_cmdline_user_args().has("leave")
var disk: StuckDisk
var settings: Settings          # the app's, after it too
var left_at := 0.0


## Nothing gets to the disk from when this is made: a write that lasts till go, or till the settings are being
## closed. It gives up in the end, or a main thread that waits for it would do so for ever.
class StuckDisk:
	const GIVE_UP := 10000          # ms
	var gave_up := false
	var _settings: Settings
	var _held := Semaphore.new()
	var _go := false
	var _thread := Thread.new()

	func _init(settings: Settings) -> void:
		_settings = settings
		_thread.start(_hold)
		_held.wait()

	func _hold() -> void:
		_settings._disk.lock()
		_held.post()
		var until := Time.get_ticks_msec() + GIVE_UP
		while not _go and not _settings._over and not gave_up:
			OS.delay_msec(1)
			gave_up = Time.get_ticks_msec() > until
		_settings._disk.unlock()

	func go() -> void:
		_go = true

	func gone() -> void:
		go()
		_thread.wait_to_finish()


func _initialize() -> void:
	if not leaving:
		U.store(ProjectSettings.globalize_path(Settings.FILE), BEFORE)
		hmd = U.headset(0, 0.0, Vector2i(64, 64))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "none" if leaving else "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	if not leaving:
		_run()


## The second Godot: the row «длина горла» held, let go, and the app quits in that very frame, its disk still busy.
func _process(_delta: float) -> bool:
	if not leaving:
		return false
	frames += 1
	if frames == 5:
		main.menu.set_open(true)
		main.menu.select("length")
		U.key(KEY_RIGHT, true)
	elif frames == 10:
		settings = main.settings
		disk = StuckDisk.new(settings)
		U.key(KEY_RIGHT, false)
	elif frames > 10 and not main.menu.slid:
		left_at = 2.0 * main.space.Lc
		return true
	return false


## The app is gone by now, its process not yet.
func _finalize() -> void:
	if leaving:
		print("left at %.4f m, kept %.4f m, %s" % [left_at, Settings.new().value("throat", "length", 0.0),
				"nothing left to write" if _done(settings) else "still writing"])
		disk.gone()


func _run() -> void:
	for i in 10:
		await process_frame
	U.check("the start reads what was kept", is_equal_approx(2.0 * main.space.Lc, 12.0) and is_equal_approx(main.chosen_lift(), 4.0)
			and main.hands.beam and main.menu.strip_on, main.throat_text())
	# the rows of a headset's runtime, without one
	var menu := main.menu
	var rate := main.rate
	var xr := OpenXRInterface.new()
	rate.pause()
	rate.xr = xr
	U.fake_steamvr(APP, 90.0)
	U.from_steam(rate, APP)
	menu.xr = xr
	menu.runtime_eye = Vector2(64, 64)
	menu.full_eye = 64
	menu.set_open(true)
	menu._layout()

	U.check("the count notices a file read and a file written", _touched(func() -> void: Settings.new()) > 0
			and _touched(func() -> void: U.store(ProjectSettings.globalize_path(Settings.FILE), ELSE)) > 0)
	disk = StuckDisk.new(main.settings)
	var keys := menu.rows.map(func(r: Menu.Row) -> String: return r.key)
	for key: String in keys:
		if key != "bench":          # nobody plays while that runs
			_change(key)
	for key in ["rate", "scale", "fov", "length", "lift", "beam", "strip"]:
		U.check("the menu has the row " + key, keys.has(key), str(keys))
	U.check("... and does not wait for a disk that does nothing", not disk.gave_up)
	U.check("... nor touches the file behind its back", FileAccess.get_file_as_string(Settings.FILE) == ELSE
			and not FileAccess.file_exists(Settings.FILE + ".new"))
	var chosen := rate.chosen()
	rate.borrow(Bench.RATE)
	for i in 30:
		await process_frame
		OS.delay_msec(10)
	U.check("the speed check begins without the disk too, and SteamVR does not hear of its rate before the disk has the wearer's",
			not disk.gave_up and rate.writing and _asked() == "", _asked())
	disk.gone()
	disk = null
	while rate.writing:
		await process_frame
	U.check("... then it does", _asked().ends_with(" %.0f\n" % Bench.RATE), _asked())
	main.settings.written()
	var next := Settings.new()
	U.check("the next start finds the wearer's rate", next.value(FrameRate.RATE_BACK, rate.steam_key, [0.0])[0] == chosen)
	U.check("... the throat", next.value("throat", "length", 0.0) == 2.0 * main.space.Lc and next.value("throat", "lift", 0.0) == main.chosen_lift())
	U.check("... the picture", next.value("render", "eye", 0.0) == menu.render_scale and next.value("render", "foveation_level", -1) == menu.foveation)
	U.check("... the beams and the line", next.value("ui", "beam", null) == main.hands.beam and next.value("ui", "strip", null) == menu.strip_on)
	U.check("... and what no row changes, as it was at this start", next.value("other", "kept", 0) == 1)
	rate.give_back()
	while rate.writing:
		await process_frame
	rate.xr = null
	menu.xr = null

	# The speed check's play has a file of its own, and the app can be left in the middle of it.
	var play := BenchPlay.new(main)
	menu.choices = play.choices
	menu.set_strip(not menu.strip_on)
	disk = StuckDisk.new(play.choices)
	menu.set_strip(not menu.strip_on)
	root.remove_child(main)
	U.check("left in the middle of the speed check's play, the app has written what that chose",
			_done(play.choices) and Settings.new(BenchPlay.CHOICES).value("ui", "strip", null) == menu.strip_on)
	disk.gone()
	disk = null
	main.free()

	DirAccess.remove_absolute(ProjectSettings.globalize_path(Settings.FILE))
	var out := []
	var code := OS.execute(OS.get_executable_path(), ["--audio-driver", "Dummy", "--path", ProjectSettings.globalize_path("res://"),
			"--resolution", "64x64", "-s", get_script().resource_path, "--", "leave"], out, true)
	var length: float = Settings.new().value("throat", "length", 0.0)
	U.check("the length let go in the app's last frame is there at the next start", code == 0 and length > Main.LENGTH
			and "".join(out).contains("left at %.4f m, kept %.4f m, nothing left to write" % [length, length]), "%.4f m, exit status %d, %s" % [length, code, "".join(out).right(200).strip_edges()])
	U.finish(self, hmd)


## Closed: a thread still there would have to win a race with the app's end.
static func _done(s: Settings) -> bool:
	return s._thread == null and s._text == null


## Another value of this row by the buttons alone, and the video's again if the row slides.
func _change(key: String) -> void:
	var menu := main.menu
	var was := []                   # what the row says before and after
	var touched := _touched(func() -> void:
		menu.select(key)
		var row := menu.rows[menu.cursor]
		was.append(row.text(row.current()))
		var way := &"dpad_right" if row.slides() or row.current() < row.count() - 1 else &"dpad_left"
		for i in 12 if row.slides() else 1:
			_press(way)
		_press()
		if not row.slides():
			_press(&"ax_button")
		was.append(row.text(row.current()))
		if row.slides():
			_press(&"ax_button")
			_press()
			_press(way)
		_press())
	U.check("%s: from %s to %s without touching a file" % ([key] + was), was[1] != was[0] and menu.pending < 0 and touched == 0, "%d times" % touched)


func _press(button := &"") -> void:
	var c := Controls.new()
	if button:
		(c.right if button == &"ax_button" else c.left).down.append(button)
	main.menu.handle_input(1.0 / 30.0, c)


## How often this thread reads or writes a file in f. The kernel does not count the opening of one.
static func _touched(f: Callable) -> int:
	var own := _accesses()
	own = _accesses() - own
	var before := _accesses()
	f.call()
	return _accesses() - before - own


static func _accesses() -> int:
	var n := 0
	var f := FileAccess.open("/proc/thread-self/io", FileAccess.READ)
	for i in 4:
		var line := f.get_line()
		if line.begins_with("sysc"):    # syscr, syscw
			n += line.get_slice(": ", 1).to_int()
	return n


## What SteamVR's stand-in was asked for.
func _asked() -> String:
	return FileAccess.get_file_as_string(ProjectSettings.globalize_path("user://fake_steamvr/log"))
