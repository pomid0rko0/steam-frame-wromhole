extends SceneTree
## main under Monado as in openxr_smoke.gd, killed in the middle of a speed check, twice over. Each
## start checks that the ones before left nothing behind, starts a check from the menu's row and
## dies at the rate its argument names: SteamVR's setting is then the check's. The next one puts
## the wearer's back by itself, with the throat's length and the rest as chosen. The GPU's clock, held
## while the check compares, is back as soon as the app is dead.
## tools/test_openxr.sh runs it with 72, then 144, both to die, then 0 to end well.

const U := preload("res://tests/util.gd")
const APP_ID := "4242"
const RATE := 108.0             # Hz: the wearer's
const LENGTH := 12.5            # m

var main: Main
var frames := 0
var checked := false
var die_at := OS.get_cmdline_user_args()[0].to_float()
var fake := ProjectSettings.globalize_path("user://fake_steamvr")
var gpu := ProjectSettings.globalize_path("user://fake_steamosctl")


func _initialize() -> void:
	if die_at == Bench.RATE:
		U.fake_steamvr(APP_ID, RATE)
		U.fake_steamosctl()
		U.store(ProjectSettings.globalize_path(Settings.FILE),
				"[throat]\nlength=%s\n[render]\nfoveation_level=2\neye=0.8\n" % LENGTH)
	main = load("res://main.tscn").instantiate() as Main
	main.toys.demo = false
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	var at := "to die at %.0f Hz: %s Hz in SteamVR, the check's phase \"%s\", the GPU %s" % [die_at, _in_steamvr(),
			main.bench.phase, U.gpu_limits(gpu)]
	if U.stuck(frames, at, 1000, 2000):
		U.finish(self)
		return true
	var r: FrameRate = main.rate
	var m: Menu = main.menu
	var b: Bench = main.bench
	if frames == 2:
		U.from_steam(r, APP_ID)
		r.gpu_clock = gpu + ".gpu"
		b.clock.ctl = gpu
	if frames < 40 or r.writing:
		return false
	if not checked:
		checked = true
		U.check("start before %.0f: SteamVR has the wearer's rate, nothing left to put back" % die_at,
				_in_steamvr() == RATE and r.stored == RATE and main.settings.value(FrameRate.RATE_BACK, r.steam_key, []) == [], str(_in_steamvr()))
		U.check("... the throat, the foveation and the eye's size as chosen", is_equal_approx(2.0 * main.space.Lc, LENGTH)
				and main.foveation.level == 2 and m.render_scale == 0.8, "%.1f m, %d, %.1f" % [2.0 * main.space.Lc, main.foveation.level, m.render_scale])
		U.check("... no check running, the line chosen in the middle of one kept", not b.running and not main.hold
				and m.strip_on == (die_at == Bench.RATE))
		U.check("... the GPU's clock the governor's", U.gpu_limits(gpu) == "231..903", U.gpu_limits(gpu))
		if die_at == 0.0:
			U.finish(self)
			return true
		m.set_open(true)
		m.select("bench")
		m.press()
		return false
	if die_at == Bench.TOUR_RATE and b.phase == "prepare":
		b._rate(Bench.TOUR_RATE, "recorder")
	if _in_steamvr() == die_at and b.phase in ["prepare", "tour"] and U.gpu_limits(gpu) == "903..903":
		if die_at == Bench.RATE:
			main.set_length(Bench.LONG)      # as at the long throat's places
			m.set_strip(false)
			main.settings.written()             # the cut comes later than the choice reaches the disk
		print("dying at %.0f Hz, the throat %.1f m, FAILURES: %d" % [die_at, 2.0 * main.space.Lc, U.fails])
		OS.kill(OS.get_process_id())
	return false


func _in_steamvr() -> float:
	return FileAccess.get_file_as_string(fake + "/value").to_float()
