extends SceneTree
## The speed check holds the GPU's clock (GpuClock) and SteamOS gets back what it had, whether the
## check lets go, the app dies or the holder itself is told to end. steamosctl is a stand-in.
## The whole app, with the check's phases and what its result says of the clock: openxr_smoke.gd.
##   godot --headless --xr-mode off --path . -s res://tests/gpu_clock_test.gd

const U := preload("res://tests/util.gd")

var ctl := ProjectSettings.globalize_path("user://fake_steamosctl")


func _initialize() -> void:
	if OS.get_cmdline_user_args().is_empty():
		_run.call_deferred()
	else:
		_app_to_kill.call_deferred()


func _app_to_kill() -> void:
	var c := GpuClock.new()
	c.ctl = ctl
	c.hold()
	await create_timer(60.0).timeout
	quit(3)


func _run() -> void:
	for before: Array in [["auto", 680], ["manual", 680], ["manual", 903]]:
		var own := "%s %d" % before
		var after := "auto 903" if before[0] == "auto" else own     # under auto the manual clock means nothing
		var all := 3 if before[0] == "auto" else 4      # commands: two to hold, the rest back
		U.fake_steamosctl(before[0], before[1])
		var c := _held()
		U.check("%s: held at the top clock" % own, await _state("manual 903", 2), _now())
		U.check("... and the log says so", await _says(c, "held at 903 MHz, was " + before[0]))
		await _let_go(c)
		U.check("... let go, as it was", await _state(after, all), _now())

		# The app dies: nothing of ours runs any more.
		U.fake_steamosctl(before[0], before[1])
		var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--xr-mode", "off", "--path",
				ProjectSettings.globalize_path("res://"), "-s", get_script().resource_path, "--", "die"])
		var held := await _state("manual 903", 2, 30000)
		OS.kill(pid)     # SIGKILL, and waits for its end
		U.check("%s: the app killed while it is held, as it was" % own, held and await _state(after, all), _now())

	# Told to end with the app's whole tree, as Steam ends a game.
	U.fake_steamosctl()
	var c := _held()
	await _state("manual 903", 2)
	OS.execute("kill", ["-TERM", str(c._pipe.pid)])
	U.check("the holder told to end: as it was", await _state("auto 903", 3), _now())
	await _let_go(c)

	U.fake_steamosctl()
	U.store(ctl + ".broken", "")
	c = _held()
	U.check("SteamOS refuses: the log says so", await _says(c, "not held, SteamOS refused"))
	await _let_go(c)
	DirAccess.remove_absolute(ctl + ".broken")

	U.fake_steamosctl()
	U.store(ctl + ".absent", "")
	c = _held()
	U.check("SteamOS does not know this GPU: nothing is touched", await _says(c, "not held, SteamOS does not offer it")
			and FileAccess.get_file_as_string(ctl + ".log") == "")
	await _let_go(c)

	c = GpuClock.new()
	c.ctl = "/nonexistent/steamosctl"
	c.hold()
	U.check("no SteamOS (the PC)", c.answer() == "not held, no steamosctl here")
	c.let_go()
	U.finish(self)


func _held() -> GpuClock:
	var c := GpuClock.new()
	c.ctl = ctl
	c.hold()
	return c


## Till its process is through: it must not write into the next case.
func _let_go(c: GpuClock) -> void:
	var pid: int = c._pipe.pid
	c.let_go()
	var until := Time.get_ticks_msec() + 8000
	while OS.is_process_running(pid) and Time.get_ticks_msec() < until:
		await create_timer(0.02).timeout


func _now() -> String:
	return FileAccess.get_file_as_string(ctl + ".state").strip_edges()


## SteamOS is at want after so many commands, no fewer: some lead to where it was already.
func _state(want: String, commands: int, ms := 8000) -> bool:
	var until := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < until:
		if FileAccess.get_file_as_string(ctl + ".log").count("\n") == commands:
			return _now() == want
		await create_timer(0.02).timeout
	return false


func _says(c: GpuClock, want: String) -> bool:
	var until := Time.get_ticks_msec() + 8000
	var got := c.answer()
	while got == "no answer from SteamOS yet" and Time.get_ticks_msec() < until:
		await create_timer(0.02).timeout
		got = c.answer()
	return got == want
