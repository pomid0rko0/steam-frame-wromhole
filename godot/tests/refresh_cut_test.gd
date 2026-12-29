extends SceneTree
## A speed check cut short leaves its own rate in SteamVR's setting for the app, which outlives the
## app: the next start puts back the one from before, whatever it was. The app here is this script
## in a second Godot, killed as a crash, the dashboard or tools/frame.sh stop would end it. The
## whole app, from the menu's row on: openxr_cut.gd.
##   godot --headless --xr-mode off --path . -s res://tests/refresh_cut_test.gd

const U := preload("res://tests/util.gd")
const APP := "4242"
const KEY := "steam.app." + APP

var fake := ProjectSettings.globalize_path("user://fake_steamvr")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		_run.call_deferred()
	elif args[0] == "full":
		var s := Settings.new()
		s.put("throat", {"length": 8.0})
		s.close()
		quit()
	else:
		_check_running.call_deferred(args)


## The app that gets killed: the rates given are asked for in turn, as Bench does. "written" at the end:
## killed only once the settings say which one SteamVR has, else maybe in the middle of writing that.
func _check_running(rates: PackedStringArray) -> void:
	var r := _start()
	for hz in rates:
		if hz == "written":
			r.settings.written()
			break
		r.borrow(hz.to_float())
		await _asked(r)
	U.store(fake + "/lent", "")
	await create_timer(60.0).timeout
	quit(3)


func _run() -> void:
	_whole()
	_no_room()
	var i := 0
	for own: float in FrameRate.FRAME_RATES:
		for check: Array in [[Bench.RATE], [Bench.RATE, Bench.TOUR_RATE]]:
			_steamvr(own)
			if not await _cut(check):
				U.finish(self)
				return
			# SteamVR's file may have caught up with the check's rate or not
			i += 1
			U.steamvr_file(APP, check[-1] if i % 2 else own)
			await _next_start("%.0f Hz, cut at %.0f, the file says %.0f" % [own, check[-1], check[-1] if i % 2 else own], own)

	# The file behind even the choice made right before the check.
	_steamvr(90.0)
	var r := _start()
	r.choose(120.0)
	r.borrow(Bench.RATE)
	await _settle(r)
	_kill(r)
	await _next_start("chosen right before the check, the file older than that", 120.0)

	# No rate of the app's own: what the display ran at.
	_steamvr(0.0)
	r = _start()
	r.rate = 90.0
	r.borrow(Bench.RATE)
	await _settle(r)
	_kill(r)
	await _next_start("no setting before the check", 90.0)

	# Dead between the two orders: SteamVR has neither the choice nor the check's rate yet.
	_steamvr(90.0)
	r = _start()
	r.choose(120.0)
	r.borrow(Bench.RATE)
	var record: Array = r.settings.value(FrameRate.RATE_BACK, KEY, [])
	await _settle(r)
	_kill(r)
	_steamvr(90.0)
	_keep(record)
	await _next_start("cut before SteamVR heard of the choice", 120.0)

	# In SteamVR's own settings after the cut, also the check's other rate or none (0).
	for case: Array in [[[Bench.RATE], 96.0], [[Bench.RATE], Bench.TOUR_RATE], [[Bench.RATE], 0.0],
			[[Bench.RATE, Bench.TOUR_RATE], Bench.RATE], [[Bench.RATE, Bench.TOUR_RATE], 0.0]]:
		_steamvr(120.0)
		await _cut(case[0], true)
		U.steamvr_file(APP, 120.0)
		U.store(fake + "/value", "%.0f" % case[1])
		r = _start()
		await _settle(r)
		U.check("cut at %.0f, then %.0f chosen in SteamVR: it stays" % [case[0][-1], case[1]],
				_value() == case[1] and _log() == "" and _kept() == [] and r.stored == case[1], "%.0f %s" % [_value(), _kept()])
		_kill(r)

	# SteamVR does not answer: the way back is not forgotten.
	_steamvr(120.0)
	await _cut([Bench.RATE])
	U.store(fake + "/broken", "")
	r = _start()
	await _settle(r)
	U.check("not put back while SteamVR refuses, and said so", _value() == 72.0 and r.note_failed and _kept()[0] == 120.0)
	r.choose(108.0)
	await _settle(r)
	U.check("... nor is the wearer's newer choice lost", _value() == 72.0 and _kept()[0] == 108.0)
	_kill(r)
	DirAccess.remove_absolute(fake + "/broken")
	await _next_start("SteamVR refused at the start before", 108.0)

	# SteamVR takes its time, or longer than the app waits for it: then the start after makes it good.
	for seconds: float in [1.0, 10.0]:
		_steamvr(120.0)
		await _cut([Bench.RATE])
		U.store(fake + "/slow", str(seconds))
		if seconds > 3.0:
			r = _start()
			await _settle(r)
			U.check("SteamVR answers after %.0f s: not put back yet, not forgotten either" % seconds, not r.writing
					and _value() == 72.0 and _kept()[0] == 120.0, "%.0f %s" % [_value(), _kept()])
			_kill(r)
			DirAccess.remove_absolute(fake + "/slow")
		await _next_start("SteamVR answers after %.0f s" % seconds, 120.0)
	DirAccess.remove_absolute(fake + "/slow")

	# Two of the same app's library entries have settings of their own.
	_steamvr(144.0)
	await _cut([Bench.RATE])
	r = _start("777")
	await _settle(r)
	U.check("another library entry: not its rate, kept for the one it is", r.steam_key == "steam.app.777" and _log() == "" and _kept()[0] == 144.0)
	_kill(r)
	await _next_start("... which gets it back", 144.0)

	# Started again for another check, before the first one's rate is back.
	_steamvr(144.0)
	await _cut([Bench.RATE])
	r = _start()
	r.borrow(Bench.RATE)
	await _settle(r)
	U.check("the next check takes over what to go back to", _value() == 72.0 and _kept()[0] == 144.0)
	r.give_back()
	await _settle(r)
	U.check("... and goes back to it", _value() == 144.0 and _kept() == [] and not r.lent)
	_kill(r)

	# Leaving properly in the middle: SteamVR hears before the app is gone.
	_steamvr(80.0)
	r = _start()
	r.borrow(Bench.RATE)
	r.borrow(Bench.TOUR_RATE)
	root.remove_child(r)
	U.check("quitting in the middle of the check puts the rate back", _value() == 80.0 and _kept() == [], "%s %s" % [_value(), _kept()])
	r.free()
	U.finish(self)


## An app killed while it writes the settings leaves the file as it is then: it is whole all the while.
func _whole() -> void:
	var lengths := [8.0, 40.0]
	var texts := lengths.map(func(m: float) -> String: return "[throat]\n\nlength=%s\n" % m)
	U.store(ProjectSettings.globalize_path(Settings.FILE), texts[1])
	var s := Settings.new()
	var seen := {}
	var until := Time.get_ticks_msec() + 60000
	for i in 400:
		s.put("throat", {"length": lengths[i % 2]})
		var now := ""
		while now != texts[i % 2] and Time.get_ticks_msec() < until:
			now = FileAccess.get_file_as_string(Settings.FILE)
			seen[now] = seen.get(now, 0) + 1
	s.close()
	var broken := seen.keys().filter(func(s: String) -> bool: return not texts.has(s))
	U.check("the settings file is whole in the middle of a write", seen.size() >= 2 and broken.is_empty(),
			"read %d times, broken %d" % [seen.values().reduce(func(a: int, b: int) -> int: return a + b, 0),
			broken.reduce(func(a: int, s: String) -> int: return a + seen[s], 0)])


## An app on a full disk leaves the settings there are. Here none of its files may grow: a write fails as
## it does without room, and only the file read back tells (Settings._replace).
func _no_room() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("throat", "length", 40.0)
	cfg.set_value("rate_back", KEY, [120.0, 72.0])
	U.store(ProjectSettings.globalize_path(Settings.FILE), cfg.encode_to_text())
	var full := ProjectSettings.globalize_path("user://full_disk.sh")
	U.store(full, "trap '' XFSZ\nulimit -f 0\nexec \"$@\"\n")
	var out := []
	OS.execute("sh", [full, OS.get_executable_path(), "--headless", "--xr-mode", "off",
			"--path", ProjectSettings.globalize_path("res://"), "-s", get_script().resource_path, "--", "full"], out, true)
	U.check("no room for the settings: the old ones stay, and the log says so",
			FileAccess.get_file_as_string(Settings.FILE) == cfg.encode_to_text()
			and "".join(out).contains("settings: not written") and not FileAccess.file_exists(Settings.FILE + ".new"),
			"%d bytes; %s" % [FileAccess.get_file_as_string(Settings.FILE).length(), "".join(out).right(300).replace("\n", " | ")])


## SteamVR with this rate for the app (0: none), nothing to put back.
func _steamvr(hz: float) -> void:
	U.fake_steamvr(APP, hz)
	var cfg := ConfigFile.new()
	cfg.load(Settings.FILE)
	if cfg.has_section("rate_back"):
		cfg.erase_section("rate_back")
	cfg.save(Settings.FILE)


func _value() -> float:
	return FileAccess.get_file_as_string(fake + "/value").to_float()


func _log() -> String:
	return FileAccess.get_file_as_string(fake + "/log")


## As the next start finds it: what a FrameRate keeps now is on the disk once it has settled, or is gone.
func _kept() -> Array:
	return Settings.new().value(FrameRate.RATE_BACK, KEY, [])


func _keep(record: Array) -> void:
	var s := Settings.new()
	s.put(FrameRate.RATE_BACK, {KEY: record})
	s.close()


## A second app at these rates, killed once SteamVR has the last.
func _cut(rates: Array, written := false) -> bool:
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--xr-mode", "off", "--path",
			ProjectSettings.globalize_path("res://"), "-s", get_script().resource_path, "--"] + rates.map(func(r: float) -> String: return "%.0f" % r) + (["written"] if written else []))
	var until := Time.get_ticks_msec() + 30000
	while not FileAccess.file_exists(fake + "/lent") and Time.get_ticks_msec() < until:
		await create_timer(0.05).timeout
	OS.kill(pid)     # SIGKILL, and waits for its end
	DirAccess.remove_absolute(fake + "/lent")
	var ok: bool = _value() == rates[-1]
	U.store(fake + "/log", "")
	return ok or U.check("the check's rate was set when the app was killed", false, "%s, not %s" % [_value(), rates[-1]])


func _next_start(name: String, own: float) -> void:
	U.store(fake + "/log", "")
	var r := _start()
	await _settle(r)
	var once := _value() == own and _kept() == [] and _log() == "%s.preferredRefreshRate %.0f\n" % [KEY, own]
	_kill(r)
	U.steamvr_file(APP, own)
	r = _start()
	await _settle(r)
	U.check("%s: the next start puts back %.0f, the one after has nothing to do" % [name, own],
			once and not r.writing and _log().count("\n") == 1, "%.0f, %s" % [_value(), _log().replace("\n", " | ")])
	_kill(r)


## FrameRate as main starts it from the Steam library.
func _start(app := APP) -> FrameRate:
	var r := FrameRate.new()
	r.target = root
	r.settings = Settings.new()
	root.add_child(r)
	r.pause()
	r.xr = OpenXRInterface.new()     # no session: only the setting's side of FrameRate is at work
	U.from_steam(r, app)
	return r


## Gone without a word to SteamVR, as killed.
func _kill(r: FrameRate) -> void:
	r.lent = false
	r.free()


func _settle(r: FrameRate) -> void:
	await _asked(r)
	r.settings.written()


## SteamVR has heard all it is to hear. The disk may not have what came of it.
func _asked(r: FrameRate) -> void:
	var until := Time.get_ticks_msec() + 8000
	while r.writing and Time.get_ticks_msec() < until:
		await process_frame
