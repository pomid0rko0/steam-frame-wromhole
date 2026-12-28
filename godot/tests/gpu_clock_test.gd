extends SceneTree
## The speed check holds the GPU's clock (GpuClock) and SteamOS gets back what it had, whether the
## check lets go, the app dies or the holder itself is told to end, and however early that is.
## steamosctl is a stand-in.
## The whole app, with the check's phases and what its result says of the clock: openxr_smoke.gd.
##   godot --headless --xr-mode off --path . -s res://tests/gpu_clock_test.gd

const U := preload("res://tests/util.gd")
const TOP := "903..903"
const AUTO := "231..903"

var ctl := ProjectSettings.globalize_path("user://fake_steamosctl")


func _initialize() -> void:
	if OS.get_cmdline_user_args().is_empty():
		_run.call_deferred()
	else:
		_app_to_kill.call_deferred()


func _app_to_kill() -> void:
	var c := GpuClock.new()
	c.ctl = ctl
	c.hold(ctl + ".gpu")
	await create_timer(60.0).timeout
	quit(3)


func _run() -> void:
	for fixed: int in [0, 680, 903]:
		var own := "fixed at %d MHz" % fixed if fixed else "auto"
		var after := "%d..%d" % [fixed, fixed] if fixed else AUTO
		_steamos(fixed)
		var c := _held()
		U.check("%s: held at the top clock" % own, await _limits(TOP, 2), U.gpu_limits(ctl))
		U.check("... and the log says so", await _says(c, "held at 903 MHz, was " + own), c.answer())
		var said := await _let_go(c)
		U.check("... let go, as it was, and the log says so", U.gpu_limits(ctl) == after and _commands() == 3
				and said == "given back, %s MHz" % after, "%s, %s" % [U.gpu_limits(ctl), said])

		# The app dies: nothing of ours runs any more.
		_steamos(fixed)
		var held := await _killed(func() -> bool: return _commands() == 2)
		U.check("%s: the app killed while it is held, as it was" % own, held == TOP and await _limits(after, 3), U.gpu_limits(ctl))

	# As early as it gets: SteamOS is still at the first order when the check lets go, or the app dies.
	_steamos()
	U.store(ctl + ".slow", "0.5")
	var c := _held()
	await _let_go(c)
	U.check("let go before it was held: as it was", U.gpu_limits(ctl) == AUTO and _commands() == 3, _log())
	_steamos()
	await _killed(func() -> bool: return _commands() == 1)
	U.check("the app killed before it was held: as it was", await _limits(AUTO, 3), _log())

	# Started again while the last one is still putting it back: 903 MHz is no setting of the wearer's.
	_steamos()
	c = _held()
	await _says(c, "held at 903 MHz, was auto")
	var first: int = c._pipe.pid
	c.let_go()
	c.hold(ctl + ".gpu")
	U.check("held again at once: the wearer's setting is still known", await _says(c, "held at 903 MHz, was auto"), c.answer())
	U.check("... after the one before was through", not OS.is_process_running(first) and U.gpu_limits(ctl) == TOP, _log())
	await _let_go(c)
	U.check("... and is what is left", U.gpu_limits(ctl) == AUTO and _commands() == 6, _log())
	DirAccess.remove_absolute(ctl + ".slow")

	# Told to end with the app's whole tree, as Steam ends a game.
	_steamos()
	c = _held()
	await _limits(TOP, 2)
	OS.execute("kill", ["-TERM", str(c._pipe.pid)])
	U.check("the holder told to end: as it was", await _limits(AUTO, 3), U.gpu_limits(ctl))
	await _let_go(c)

	for no: String in [".broken", ".deaf"]:
		_steamos()
		U.store(ctl + no, "")
		c = _held()
		U.check("SteamOS %s: the log says so" % ("refuses" if no == ".broken" else "agrees and does nothing"),
				await _says(c, "not held, SteamOS refused"), c.answer())
		await _let_go(c)
		DirAccess.remove_absolute(ctl + no)

	# It refuses to take the clock back, for a while or for good.
	for good: bool in [false, true]:
		_steamos()
		c = _held()
		await _says(c, "held at 903 MHz, was auto")
		U.store(ctl + ".broken", "")
		if not good:
			create_timer(1.5).timeout.connect(func() -> void: DirAccess.remove_absolute(ctl + ".broken"))
		var said := await _let_go(c)
		if good:
			U.check("SteamOS never takes it back: the log says so", said == "NOT given back, SteamOS keeps %s MHz, it was %s" % [TOP, AUTO], said)
			DirAccess.remove_absolute(ctl + ".broken")
		else:
			U.check("SteamOS did not take it back at first: asked again", U.gpu_limits(ctl) == AUTO
					and said == "given back, %s MHz" % AUTO, said)

	# Its power saving, which steamosctl could not put back.
	_steamos()
	U.store(ctl + ".gpu/max_freq", "629000000\n")
	c = _held()
	U.check("SteamOS limits the GPU: nothing is touched", await _says(c, "not held, SteamOS keeps the GPU under 629 MHz")
			and _log() == "", c.answer())
	await _let_go(c)

	c = GpuClock.new()
	c.ctl = "/nonexistent/steamosctl"
	c.hold(ctl + ".gpu")
	U.check("no SteamOS (the PC)", c.answer() == "not held, no steamosctl here")
	c.let_go()
	U.check("... and nothing to put back", c.outcome() == "")
	U.finish(self)


## A new stand-in, once the last case's holder is through with the old one: a killed app's has no one
## to wait for it but its lock.
func _steamos(fixed := 0) -> void:
	if DirAccess.dir_exists_absolute(ctl + ".gpu"):
		OS.execute("flock", ["-w", "15", ctl + ".gpu", "true"])
	U.fake_steamosctl(fixed)


func _held() -> GpuClock:
	var c := GpuClock.new()
	c.ctl = ctl
	OS.set_environment("LD_PRELOAD", "/nonexistent/overlay.so")    # as Steam sets it
	c.hold(ctl + ".gpu")
	return c


## Till its process is through: it must not write into the next case. What it said of that.
func _let_go(c: GpuClock) -> String:
	c.let_go()
	var said := ""
	var until := Time.get_ticks_msec() + 15000
	while said == "" and not c._pipe.is_empty() and Time.get_ticks_msec() < until:
		await create_timer(0.02).timeout
		said = c.outcome()
	return said


## A second app holds it and gets killed at a moment. The limits then.
func _killed(at: Callable) -> String:
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--xr-mode", "off", "--path",
			ProjectSettings.globalize_path("res://"), "-s", get_script().resource_path, "--", "die"])
	var until := Time.get_ticks_msec() + 30000
	while not at.call() and Time.get_ticks_msec() < until:
		await create_timer(0.02).timeout
	var limits := U.gpu_limits(ctl)
	OS.kill(pid)     # SIGKILL, and waits for its end
	return limits


## What SteamOS was asked for.
func _log() -> String:
	return FileAccess.get_file_as_string(ctl + ".log").strip_edges().replace("\n", " | ")


func _commands() -> int:
	return FileAccess.get_file_as_string(ctl + ".log").count("\n")


## The kernel has these limits after so many commands, no fewer: some lead to where they were already.
func _limits(want: String, commands: int) -> bool:
	var until := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < until:
		if _commands() == commands:
			return U.gpu_limits(ctl) == want
		await create_timer(0.02).timeout
	return false


func _says(c: GpuClock, want: String) -> bool:
	var until := Time.get_ticks_msec() + 8000
	var got := c.answer()
	while got == "no answer from SteamOS yet" and Time.get_ticks_msec() < until:
		await create_timer(0.02).timeout
		got = c.answer()
	return got == want
