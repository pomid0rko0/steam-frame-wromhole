extends SceneTree
## main through the real OpenXR path, under Monado's simulated headset (one rate, 20 Hz):
## no script errors; the menu's head measures the display rate from OpenXR's frame timing and
## agrees with the runtime, judges the frames and shows both verdicts for known counts;
## with a stand-in for SteamVR's vrcmd, as if started
## from the Steam library, the menu's rate row (right: picked, not yet in effect; A: in effect)
## sets this app's rate in SteamVR's settings, and as the display stays at 20 Hz the head asks for
## a restart (a display that follows is answered too); choices made while vrcmd runs end with the
## last one written; settings written before the eye's size was the app's own go, and the eye
## starts at its full size (under Monado the runtime's own), foveation at its default level, neither
## written till chosen; the resolution row sets the size of the images OpenXR takes from the next
## frame on, the XR viewport follows, also when the menu takes a value by itself, and keeps it, and
## every frame the XR viewport is as big as those images; the foveation row turns foveated
## rendering on at its level (the floor from foveation.gd's texture, made for the picture's size)
## and keeps it, at any size, its fovea ahead without eye tracking (Monado has none); the zones row
## tints its coarse texels; the gaze dot shows and hides; the gravity row
## switches the gravity view (the floor, the arrows, off: A steps round);
## frames made too slow for the display turn the head and the line below red; an agent gets no
## control without a wear sensor (Monado has none) and loses it once the headset moves (Monado's
## always does), and the session goes on; a recorded frame replayed after changes to the rate, the
## size and the foveation shows the menu as it was; and the speed
## check's row runs it through (bench.gd: the comparison, then the tour, at rates Monado does not
## offer: it stays at 20; the tour all the way with the ball and the cube held in the throat),
## closing the menu, the line below saying how it goes and what came out, and puts the rate, the
## foveation, the bodies and the viewer back; and so does its row again, stopping it at the comparison's
## rate or in the tour.
## (The menu's buttons themselves: tests/walking_xr_test.gd; Monado's simulated controllers bind
## to none of our profiles, so here the menu's own calls stand for them.)
## In the speed check a frame counts as Monado's 1/20 s, however long this machine took over it: every
## step draws as many frames on all of them, give or take one, and a slow one only takes longer. So what
## never ends shows by its frames (U.stuck).
## With "share shares" after "--" the speed check goes only through its share of the places and of the
## tour's steps: at 20 Hz it is the longest part, and tools/test_openxr.sh can run all the shares at once.
## With "step" after them the check's first segment has no end, with "frames" its frames stop coming.
##   tools/test_openxr.sh

const U := preload("res://tests/util.gd")
const Client := preload("res://tests/mcp_client.gd")
const Server := preload("res://scene/mcp.gd")
const APP_ID := "4242"
const BEFORE_BENCH := 120.0    # distinct from both benchmark rates
const HZ := 20.0                # Monado's display
const SAME := 1000              # frames in one place (_where) at most: a sound run needs up to 60
const WHOLE := [1500, 8500]     # frames at most: for what every share goes through, and for what they share

var main: Main
var frames := 0
var fake: String
var slow_draw: FrameTrace.Sample
var mismatched := []            # frames drawn with the XR viewport not the size of the images OpenXR takes
var full_n := 0                 # foveation's texels across at 100%
var share := 0                  # of the comparison's places every shares-th, of the tour a stretch
var shares := 1
var fault := ""                 # what to break
var agent: Client = null        # in its turn (_agent) the frames below wait
var tour_frames := 0            # frames of the speed check's tour
var tour_bodies := 0            # of them with the ball and the cube held in the throat, in the curved zone
var gpu := ""                   # SteamOS' stand-in for the GPU's clock (U.fake_steamosctl)
var held := {}                  # what it was at while the comparison was timed, and in the tour
var stop_at := "prepare"        # the phase the next speed check is stopped in; "": none, it runs through
var stopped := 0                # frames since the last stop; 0: none waited for
var last_ms := 0                # when the last frame of the speed check was


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() >= 2:
		share = int(args[0])
		shares = int(args[1])
	if args.size() > 2:
		fault = args[2]
	# settings as written before the eye's size was the app's own (Settings)
	var old := ConfigFile.new()
	old.set_value("ui", "strip", true)
	old.set_value("render", "scale", 0.8)
	old.set_value("render", "foveation", 4)
	old.save("user://settings.cfg")
	main = load("res://main.tscn").instantiate() as Main
	# Keep the scene the same across runs. The throw and the drop: physics_test.gd.
	main.toys.demo = false
	root.add_child(main)


func _process(delta: float) -> bool:
	if U.stuck(Engine.get_process_frames(), _where(), SAME, WHOLE[0] + WHOLE[1] / shares):
		U.finish(self)
		return true
	if agent:
		return false
	frames += 1
	# the frame before was drawn at these sizes (Menu.set_eye changes them at a frame's start)
	if frames > 2 and main.in_xr and Vector2i(main.xr.get_render_target_size()) != main.xr_view.size:
		mismatched.append([frames - 1, Vector2i(main.xr.get_render_target_size()), main.xr_view.size])
	var p: Menu = main.menu
	var r: FrameRate = main.rate
	if frames == 1:
		U.check("before the headset shows anything the frames are held back", Engine.max_fps == Main.HIDDEN_FPS)
	if frames == 2:
		fake = U.fake_steamvr(APP_ID, 90.0)
		U.from_steam(r, APP_ID)
		gpu = U.fake_steamosctl()
		r.gpu_clock = gpu + ".gpu"
		main.bench.clock.ctl = gpu
		U.check("app setting found: steam.app.%s, 90 Hz" % APP_ID, r.steam_key == "steam.app." + APP_ID and r.stored == 90.0)
	if frames == 100:
		U.check("the menu says the setting and the display differ", p.text.contains("в SteamVR задано 90 Гц, а шлем на 20"))
		U.check("rate choices: SteamVR's per-app ones", p.rate_options == FrameRate.FRAME_RATES)
		U.check("the menu is closed, the line below shows the rate", not p.open and p.strip.visible
				and p.strip_label.text.begins_with("20 Гц · "))
		p.set_open(true)
		U.check("opened: the menu shows, the line hides, the rate row picked", p.open and p.menu.visible
				and not p.strip.visible and p.picked() == "rate")
		U.check("20 Hz is not among them, 90 Hz is chosen (yellow)", _value(p, "rate") == "90 Гц" and _color(p, "rate") == p.COLOR_PENDING)
		OS.set_environment("LD_PRELOAD", "/nonexistent/overlay.so")    # as Steam sets it
		p.change(1)
		U.check("right: 96 picked, nothing written yet", _value(p, "rate") == "96 Гц" and p.pending >= 0
				and not r.writing and r.desired != 96.0)
		p.press()
		U.check("A: 96 chosen, being written", r.desired == 96.0 and r.writing and p.pending == -1)
		U.check("the menu says it is switching", p.text.contains("переключаю на 96 Гц"))
	if frames == 180:
		U.check("vrcmd stored 96", FileAccess.get_file_as_string(fake + "/value").strip_edges() == "96")
		U.check("vrcmd ran with SteamVR's library path", FileAccess.get_file_as_string(fake + "/lib").strip_edges() == fake)
		U.check("vrcmd ran without Steam's preload", FileAccess.get_file_as_string(fake + "/preload").strip_edges() == "")
		U.check("display stayed: the menu asks for a restart", r.stored == 96.0 and p.text.contains("задано 96 Гц: выйди и запусти снова"))
		U.check("96 shown chosen, not in effect", _value(p, "rate") == "96 Гц" and _color(p, "rate") == p.COLOR_PENDING)
		OS.set_environment("LD_PRELOAD", "")
		# three choices in a row while vrcmd runs: the last one is what ends up written
		r.choose(108.0)
		r.choose(120.0)
		r.choose(144.0)
	if frames == 230:
		U.check("quick choices: the last one written", FileAccess.get_file_as_string(fake + "/value").strip_edges() == "144" and r.stored == 144.0 and not r.writing)
		r.requested = 20.0          # as if the setting had been 20 Hz: the display follows
		r.request_age = 0.0
	var j := frames - 232       # frames since checking the display and the indicators
	if j == 0:
		U.check("display followed: the menu says so at once", p.text.contains("шлем перешёл на 20 Гц"))
		var oxr := main.xr as OpenXRInterface
		print("in_xr ", main.in_xr, "  session state ", oxr.get_session_state() if oxr else -1,
				"  hands ", main.hands.list.size(), "  await_pose ", main.await_pose)
		print("runtime: rates ", oxr.get_available_display_refresh_rates() if oxr else [],
				"  current ", oxr.display_refresh_rate if oxr else 0.0)
		print("measured %.3f Hz, seconds %s" % [r.rate, r.seconds])
		print("menu: ", p.text.replace("\n", " | "))
		U.check("in XR", main.in_xr and oxr != null)
		U.check("only the runtime paces the frames it shows", oxr.get_session_state() < OpenXRInterface.SESSION_STATE_VISIBLE
				or Engine.max_fps == 0, "at most %d a second" % Engine.max_fps)
		if oxr:
			U.check("the session has the input focus, and main knows", main.focused
					and oxr.get_session_state() == OpenXRInterface.SESSION_STATE_FOCUSED)
			U.check("measured rate = runtime's", absf(r.rate - oxr.display_refresh_rate) < 0.5)
			U.check("the menu heads with the rate", p.text.begins_with("%.0f Гц · " % oxr.display_refresh_rate))
		_check_indicators()
		U.check("the old settings' scale and foveation gone: neither chosen", main.settings.value("render", "eye", 0.0) == 0.0
				and main.settings.value("render", "foveation_level", -1) == -1)
		U.check("foveation at first: предельная, the default, the floor from its texture", main.foveation.level == p.DEFAULT_FOVEATION
				and _value(p, "fov") == "предельная" and main.foveation.enabled
				and main.renderer.floor_quad.material_override == main.renderer.floor_sample_mat)
		U.check("the eye at its full size at first: Monado's own", p.full_eye == int(p.runtime_eye.x)
				and _eye() == _at(p, 1.0) and main.xr_view.size == _at(p, 1.0) and _value(p, "scale") == _shown(p, 1.0),
				"%s, viewport %s, Monado's %s" % [_eye(), main.xr_view.size, p.runtime_eye])
		p.select("scale")
		p.change(1)
		U.check("the resolution row, right: 110% picked, not yet in effect", _eye() == _at(p, 1.0)
				and _value(p, "scale") == _shown(p, 1.1) and _color(p, "scale") == p.COLOR_PENDING)
		p.move(1)       # another row: what was picked takes effect
		var cfg := ConfigFile.new()
		main.settings.written()
		cfg.load("user://settings.cfg")
		U.check("on to the next row: 110% chosen, kept, the foveation as it was; the size from the next frame on",
				p.render_scale == 1.1 and cfg.get_value("render", "eye", 0.0) == 1.1 and p.picked() == "fov"
				and main.foveation.level == p.DEFAULT_FOVEATION and _eye() == _at(p, 1.0))
		U.check("the old settings gone from the file, the foveation not written till chosen",
				not cfg.has_section_key("render", "scale") and not cfg.has_section_key("render", "foveation")
				and not cfg.has_section_key("render", "foveation_level"))
		U.check("the row shows it", _value(p, "scale") == _shown(p, 1.1) and _color(p, "scale") == p.COLOR_TEXT)
	if j == 2:
		var fov := main.foveation
		U.check("the next frame: the images OpenXR takes at 110%, the XR viewport too, foveation made for them",
				_eye() == _at(p, 1.1) and main.xr_view.size == _at(p, 1.1) and fov._size == _at(p, 1.1),
				"%s, viewport %s, foveation %s" % [_eye(), main.xr_view.size, fov._size])
		# the menu takes a value by itself after SETTLE, in its own _process: after the XR viewport's
		# (the size changing there was the headset's lost frames)
		p.select("scale")
		p.change(-1)
	if j == 20:
		U.check("left, then nothing: the menu took 100% by itself, the images and the XR viewport at 100%",
				p.pending == -1 and p.render_scale == 1.0 and _eye() == _at(p, 1.0)
				and main.xr_view.size == _at(p, 1.0), "%s, viewport %s" % [_eye(), main.xr_view.size])
		_foveation(p, 0)
	if j == 22:
		_foveation(p, 1)
	if j == 24:
		_foveation(p, 2)
	if j == 26:
		_foveation(p, 3)
	if j == 32:
		slow_draw = r.trace.current   # this draw finished before the delay below
	if j > 0 and j <= 60:
		OS.delay_msec(70)           # longer than a 50 ms refresh: every frame misses one
	if j == 60:
		U.check("delayed OpenXR frame keeps its prediction, post-draw wait and viewport queries",
				slow_draw.xr_ns > 0 and slow_draw.paced_ns > 0 and slow_draw.period_ns > 0
				and slow_draw.post_us > slow_draw.pre_us and slow_draw.next_us - slow_draw.post_us >= 70000
				and slow_draw.rd >= 0 and slow_draw.gpu_ms > 0 and slow_draw.parts.size() == FrameRate.PARTS.size(),
				slow_draw.text())
		print("slow frames: ", p.text.replace("\n", " | "), "  seconds ", r.seconds)
		U.check("too slow: judged, red", _indicator(false), str(r.seconds))
	if j == 61:
		_agent(p)
	var b: Bench = main.bench
	if j == 70:
		b.warm = 0.1
		b.time = 0.2
		b.tour_scale = 0.15
		r.choose(BEFORE_BENCH)   # start before SteamVR has confirmed the new setting
		_press_bench()
		U.check("speed check: keeps the pending choice", r.own == BEFORE_BENCH)
		U.check("speed check: its row and A start it, ask for 72 Hz, close the menu", b.running and r.desired == 72.0
				and not p.open)
		U.check("speed check: the line below says how it goes", p.strip.visible and p.strip_label.text.contains("замер:"))
	if j > 70 and b.running:
		b.phase_t += 1.0 / HZ - delta     # it adds delta in this same frame
		# Waits for what a headset alone does pass quickly: for a rate to follow (Monado's never does),
		# for each variant to compile before its timing.
		if b.phase in ["rate", "prepare"]:
			b.phase_t += 0.25
		if b.phase == "segments" and fault == "step":
			b.phase_t = 0.0
		while b.phase == "segments" and b.step == 10 and fault == "frames":
			OS.delay_msec(100)
	var now := Time.get_ticks_msec()
	if j > 70 and b.running and last_ms > 0 and now - last_ms > 3000:
		print("a frame took %.1f s: %s, segment %d of %d, place %s, %s" % [(now - last_ms) / 1000.0, b.phase, b.step, b.plan.size(),
				Bench.PLACES[b.plan[b.step].x] if b.phase == "segments" else "-", b.variants[b.plan[b.step].y].label if b.phase == "segments" else "-"])
	last_ms = now
	if j > 70 and stop_at != "":
		_stop(b, p, r)
		return false
	if j > 70 and b.running and b.phase in ["segments", "tour"]:
		held[b.phase + " at " + U.gpu_limits(gpu)] = true
	if j > 70 and b.running and b.phase == "tour":
		tour_frames += 1
		if b.throat_fixed and b.throat and main.renderer.zone_count.x >= 1 and main.renderer.zone_count.y >= 1:
			tour_bodies += 1
	if j > 70 and not b.running:
		U.check("speed check: the tour all the way with the ball and the cube in the throat",
				tour_frames > 0 and tour_bodies == tour_frames, "%d of %d frames" % [tour_bodies, tour_frames])
		U.check("speed check: no bodies in the throat after it", not b.throat and not b.throat_fixed)
		# each variant at each of its places (those of the long throat only, at those)
		var segs: int = 2 if b.variants.size() > 1 else 1
		var timed := true
		for i in b.results.size():
			for k in b.variants.size():
				var want: int = 0 if i % shares != share or b.variants[k].long and not Bench._long(b.PLACES[i]) else segs
				timed = timed and b.results[i][k].size() == want
		U.check("speed check: every place timed", timed)
		U.check("speed check: compared at the GPU's held clock, the tour at the one play gets",
				held.keys() == ["segments at 903..903", "tour at 231..903"], str(held.keys()))
		U.check("speed check: ... and the result names it, for the comparison only", p.bench_text.count("видеокарта") == 1
				and p.bench_text.contains("на глаз · видеокарта 903 МГц"), p.bench_text)
		U.check("speed check: the tour went round, frames counted", b.report.steps.size() == b.tour.size()
				and b.report.steps.back().refreshes > 0)
		var pose: Array = main.get_pose()
		U.check("speed check: back where it stood, no cube before the eyes", absf(pose[0] - b.saved_pose[0]) < 1e-3 and not b.near)
		U.check("speed check: the foveation set back (off)", main.foveation.level == 0 and not main.foveation.enabled)
		var actual := "20 Гц, %d×%d на глаз" % [_eye().x, _eye().y]
		U.check("speed check: neither requested rate was reached, both measurements kept at the actual mode",
				b.report.timed_out and not b.report.measured_target() and p.bench_text.count(actual) == 2
				and p.bench_text.contains("144 Гц при 2160×2160 не проверен")
				and p.bench_text.contains("72 Гц при 2160×2160 не проверен") and p.bench_text.contains("фовеация")
				and p.bench_text.contains("SteamVR · показ неизвестен"), p.bench_text)
		var total := b.report.total
		U.check("speed check: the menu reports predicted misses including zero",
				p.bench_text.contains("оценке OpenXR") and p.bench_text.contains("пропусков %d из %d"
				% [total.refreshes - total.frames, total.refreshes]))
		U.check("... on the line below, until the menu opens", p.strip_label.text.contains(p.bench_text))
		p.set_open(true)
		U.check("... and in the menu, under its row", p.bench_label.visible and p.bench_label.text == p.bench_text
				and not p.strip_label.text.contains(p.bench_text))
		U.check("every frame: the XR viewport as big as the images OpenXR takes", mismatched.is_empty(), str(mismatched))
		p.set_open(false)
		stop_at = "tour"
		_press_bench()
	return false


## The step the test is at: in a sound run no more than SAME frames in a row.
func _where() -> String:
	var b: Bench = main.bench
	if agent:
		return "an agent's turn, " + agent.asked
	if frames <= 232 + 70:      # before the first speed check every frame is a step
		return "frame %d" % frames
	var stop := "to be stopped in %s" % stop_at if stop_at else "all the way"
	if not b.running:
		return "speed check %s: %s" % [stop, "stopped, the wearer's rate not back yet" if stopped else "not running"]
	return "speed check %s: %s, step %d of %d, %d to prepare" % [stop, b.phase, b.step,
			b.tour.size() if b.phase == "tour" else b.plan.size(), b.preparing.size()]


## The menu's row and A, wherever the menu was.
func _press_bench() -> void:
	main.menu.set_open(true)
	main.menu.select("bench")
	main.menu.press()


## Stopped by its row at the comparison's 72 Hz, then in the tour's 144, once SteamVR has that rate.
func _stop(b: Bench, p: Menu, r: FrameRate) -> void:
	if stopped == 0:
		if stop_at == "tour" and b.phase == "prepare":
			b._rate(Bench.TOUR_RATE, "recorder")     # the comparison ran through already
		if b.phase != stop_at or r.writing or b.phase_t < 0.2:
			return
		var lent := Bench.RATE if stop_at == "prepare" else Bench.TOUR_RATE
		U.check("stopping in %s: SteamVR has the check's rate, the way back is on disk" % stop_at,
				_in_steamvr() == lent and Settings.new().value(FrameRate.RATE_BACK, r.steam_key, [0.0])[0] == BEFORE_BENCH and main.hold)
		p.set_open(true)
		p.press()
		U.check("... stopped, the menu says so and which rate it goes back to", not b.running and not main.hold and p.open
				and p.bench_text.begins_with("Замер остановлен") and p.text.contains("переключаю на 120 Гц"), p.bench_text + p.text)
		U.check("... the picture as chosen", main.foveation.level == p.foveation and p.eye_share == p.render_scale
				and is_equal_approx(2.0 * main.space.Lc, Main.LENGTH) and not b.throat and not b.near)
		stopped = 1
		return
	stopped += 1
	var clock := U.gpu_limits(gpu)
	if r.writing or stopped < 5 or (clock != "231..903" and stopped < 100):
		return
	U.check("... the GPU's clock is the governor's again", clock == "231..903", clock)
	U.check("... and SteamVR has it, nothing left for the next start", _in_steamvr() == BEFORE_BENCH and r.stored == BEFORE_BENCH
			and U.kept(main, FrameRate.RATE_BACK, r.steam_key, []) == [])
	stopped = 0
	if stop_at == "prepare":
		stop_at = ""
		_press_bench()              # now all the way through
		b.plan.assign(b.plan.filter(func(s: Vector2i) -> bool: return s.x % shares == share))
		b.tour.assign(b.tour.slice(b.tour.size() * share / shares, b.tour.size() * (share + 1) / shares))
		b.tour[0].recover = true     # a step between two others goes on in the scene of the one before
		return
	# Like --bench, quit immediately, and with a check under way. tree_exiting runs after FrameRate._exit_tree.
	_press_bench()
	U.check("quitting in the middle of a check", b.running and r.lent)
	r.tree_exiting.connect(_check_restored)
	stop_at = "quit"
	quit()


func _in_steamvr() -> float:
	return FileAccess.get_file_as_string(fake + "/value").to_float()


class Unworn extends RefCounted:
	func is_user_presence_supported() -> bool: return true
	func is_user_present() -> bool: return false
	func get_session_state() -> int: return OpenXRInterface.SESSION_STATE_FOCUSED


## Monado's headset wobbles for ever, 5 cm in about a second. As if it had lain where it is
## for the whole time before. Every frame, for as long as the test needs control.
func _still() -> void:
	main.wear._rest = (XRServer.get_tracker(&"head") as XRPositionalTracker).get_pose(&"default").transform
	main.wear._moved = Time.get_ticks_msec() - Main.Wear.STILL_MS


## An agent asks as it would, over the port: the server picks the moment between two of OpenXR's frames.
func _agent(p: Menu) -> void:
	agent = Client.new(self)
	var server := _server()
	await agent.open(server.server.get_local_port())
	await _control(server, agent)
	await _replay(server, agent, p)
	agent.close()
	agent = null


func _control(server: Server, client: Client) -> void:
	var reply: Dictionary = await client.call_tool("take_control")
	U.check("Monado has no wear sensor: control refused", reply.result.get("isError", false)
			and "no reading" in reply.result.content[0].text and not server.control, str(reply.result.content[0].text))
	reply = await client.call_tool("state")
	U.check("... the scene can still be read", "no reading" in reply.result.data.headset)
	var live: Dictionary = (await client.call_tool("eyes", {"width": 0})).result
	main.wear.sensor = Unworn.new()
	process_frame.connect(_still)
	for i in 2:
		await process_frame
	await client.call_tool("take_control")
	U.check("with a sensor that says nobody: control", server.control != null and XRServer.primary_interface != main.xr)
	await _same_picture(client, live)
	process_frame.disconnect(_still)
	var start := Time.get_ticks_msec()
	while server.control and Time.get_ticks_msec() - start < 10_000:
		await process_frame
	reply = await client.call_tool("step")
	U.check("the headset moved: OpenXR's picture is back", not server.control and XRServer.primary_interface == main.xr
			and "has moved" in reply.result.content[0].text, "after %d ms" % (Time.get_ticks_msec() - start))
	var last := server.last
	for i in 20:
		await process_frame
	U.check("... and the session goes on", server.last >= last + 15 and main.rate.trace.current.xr_ns > 0
			and not server.logbook.recent(4096, 0, 0).lines.any(func(l: Dictionary) -> bool: return "use_xr" in l.text))


## The picture taken from OpenXR's own image against the same frame drawn again by the game.
## Only here is there such an image. A wrong eye, or the image of the frame before, shows.
func _same_picture(client: Client, live: Dictionary) -> void:
	await client.call_tool("replay", {"first": live.data.frame})
	var again: Dictionary = (await client.call_tool("eyes", {"width": 0})).result
	for i in 2:
		var same: Dictionary = _image(live, i).compute_image_metrics(_image(again, i), false)
		var other: Dictionary = _image(live, 1 - i).compute_image_metrics(_image(again, i), false)
		U.check("eye %d from OpenXR's image: every pixel of that frame" % i, same.max == 0 and other.max > 0,
				"max %d/255, mean %f, the other eye %f" % [same.max, same.mean, other.mean])


func _image(shot: Dictionary, eye: int) -> Image:
	var img := Image.new()
	img.load_png_from_buffer(Marshalls.base64_to_raw(shot.content[1 + eye].data))
	return img


func _check_restored() -> void:
	var r := main.rate
	U.check("speed check: the saved rate written back before exit",
			r.desired == BEFORE_BENCH and not r.writing and r.stored == BEFORE_BENCH
			and FileAccess.get_file_as_string(fake + "/value").strip_edges() == "%.0f" % BEFORE_BENCH)
	U.finish(self)


## Monado and software Vulkan share the cores of one machine. Even a healthy
## run can miss a refresh every second. Check what the menu says about the live
## window, then drive it from red to green with known counts at the same rate.
func _check_indicators() -> void:
	var r := main.rate
	var shown := 0
	var refreshes := 0
	for s in r.seconds:
		shown += s.shown
		refreshes += s.refreshes
	U.check("Monado: indicator agrees with measured frames", shown > 0 and shown <= refreshes
			and _indicator((refreshes - shown) * 100 <= refreshes), "%d of %d" % [shown, refreshes])

	r.seconds.clear()
	for count in [20, 19]:
		var s := FrameRate.Second.new()
		s.shown = count
		s.refreshes = 20
		r.seconds.append(s)
	r.changed.emit()
	U.check("20 Hz: 39 of 40, red", _indicator(false))
	r.seconds[1].shown += 1
	r.changed.emit()
	U.check("20 Hz: 40 of 40, green", _indicator(true))

	# Only Monado can turn the indicators red again during the deliberate slowdown.
	r.seconds.clear()
	r.changed.emit()
	U.check("waiting for fresh OpenXR frames", _indicator(null))


func _indicator(ok: Variant) -> bool:
	var p := main.menu
	var color := p.COLOR_WAIT
	var title := "20 Гц · меряю..."
	if ok != null:
		color = p.COLOR_OK if ok else p.COLOR_BAD
		title = "20 Гц · успевает" if ok else "20 Гц · не успевает"
	return main.rate.verdict() == ok and p.plate_mat.albedo_color == color and p.strip_mat.albedo_color == color \
			and p.status_label.text.get_slice("\n", 0) == title and p.strip_label.text.begins_with(title)


## The foveation rows, a step every other frame (a size chosen takes effect at the next frame):
## 0, off; the right hand presses "средняя" with the eye at 80%; 1, both stay, also at another size;
## "сильная" at 100%; 2, its texture for the picture, made again at 80%; 3, made again, then off,
## the zones row, the gaze dot and the gravity row.
func _foveation(p: Menu, step: int) -> void:
	var fov := main.foveation
	var cfg := ConfigFile.new()
	if step == 0:
		p.choose_foveation(0)
		U.check("выкл: the floor per pixel", fov.level == 0 and _value(p, "fov") == "выкл" and not fov.enabled
				and main.renderer.floor_quad.material_override == main.renderer.floor_mat)
		U.check("Monado: no eye tracking, the fovea ahead", not fov.gaze_on
				and _labels(p, "fov")[0].text == "фовеация · по центру")
		p.choose_scale(0.8)
		p.select("fov")
		p.change(1)
		p.change(1)
		p.press()
		main.settings.written()
		cfg.load("user://settings.cfg")
		U.check("the foveation row, right twice, A: средняя, foveation 2, the floor from its texture", fov.level == 2
				and fov.enabled and main.renderer.floor_quad.material_override == main.renderer.floor_sample_mat and _value(p, "fov") == "средняя")
		U.check("foveation on: the eye stays at 80%, both kept", p.render_scale == 0.8
				and cfg.get_value("render", "foveation_level", -1) == 2 and cfg.get_value("render", "eye", 0.0) == 0.8)
	elif step == 1:
		U.check("... the images at 80%", _eye() == _at(p, 0.8) and main.xr_view.size == _at(p, 0.8), str(_eye()))
		p.choose_scale(0.9)
		main.settings.written()
		cfg.load("user://settings.cfg")
		U.check("another size: the foveation stays, kept", fov.level == 2 and fov.enabled
				and cfg.get_value("render", "foveation_level", -1) == 2)
		p.choose_scale(1.0)
		p.change(1)
		p.press()
		U.check("right, A: сильная, the floor from its texture", fov.level == 3 and fov.enabled and _value(p, "fov") == "сильная"
				and main.renderer.floor_quad.material_override == main.renderer.floor_sample_mat)
	elif step == 2:
		var size := main.xr.get_render_target_size()
		U.check("its texture: made for the picture at 100%, smaller than it", fov._size == _at(p, 1.0)
				and fov.fov_tex.get_width() < size.x and fov.fov_tex.get_layers() == 2,
				"%s, %d of %d" % [fov._size, fov.fov_tex.get_width(), size.x])
		full_n = fov.fov_tex.get_width()
		p.choose_scale(0.8)
	else:
		U.check("at 80%: its texture made again for the picture at 80%", fov._size == _at(p, 0.8)
				and fov.fov_tex.get_width() < full_n and fov.enabled,
				"%s, %d texels" % [fov._size, fov.fov_tex.get_width()])
		p.choose_scale(1.0)
		p.choose_foveation(0)
		U.check("off again: the floor per pixel", not fov.enabled
				and main.renderer.floor_quad.material_override == main.renderer.floor_mat)
		# the zones: the coarse texels tinted, not kept
		p.move(1)
		p.press()
		U.check("зоны фовеации, A: tinted", p.picked() == "zones" and fov.show and _value(p, "zones") == "вкл")
		p.show_foveation(false)
		U.check("... and not", not fov.show and _value(p, "zones") == "выкл")
		# the gaze dot: Monado has no eye tracking, so the gaze is "none"; the dot shows and hides
		p.move(1)
		p.press()
		U.check("точка взгляда, A: the gaze dot shows; Monado: no gaze", p.picked() == "gaze" and main.gaze_dot.visible
				and _value(p, "gaze") == "вкл" and main.gaze_angles() == null)
		p.show_gaze(false)
		U.check("the gaze dot hides", not main.gaze_dot.visible)
		_gravity(p)


## The gravity row: right and A, right and A, then A alone steps round (its values: Menu.GRAVITY_NAMES).
func _gravity(p: Menu) -> void:
	var seen := []
	p.select("grav")
	for v in [1, 2, 0]:
		if v > 0:
			p.change(1)
		p.press()
		seen.append([main.renderer.gravity_view, main.renderer.floor_mat.shader.resource_path.get_file(), main.renderer.arrows_shown,
				_value(p, "grav") == p.GRAVITY_NAMES[v]])
	var want := [[1, "floor_gravity.gdshader", false, true], [2, "floor_gravity.gdshader", true, true],
			[0, "floor.gdshader", false, true]]
	U.check("the gravity row: each view, then off", seen == want)
	if seen != want:
		print("  ", seen)


## The game's own. Its port is one per machine, so the test's other run (SHARES) may have it.
func _server() -> Server:
	for n in main.get_children():
		if n is Server:
			return n
	var other := Server.new(main, "test", 0)
	main.add_child(other)
	return other


func _draws(n: int) -> void:
	for i in n + 1:             # the first one comes in the same frame as _process
		await process_frame


## What only a real runtime's menu has: the rate, the size, the foveation. All of them change after
## the frame is recorded, one of them (110%, yellow) before it has taken effect. scene_mcp_test.gd has
## the rest.
func _replay(server: Server, client: Client, p: Menu) -> void:
	p.set_open(true)
	p.bench_status("замер: 3,1 мс")
	p.select("scale")
	p.change(1)
	p.pending_t = -60.0         # it still waits when the frame is recorded, however slow the machine
	main.rate.pause()           # and the head's lines stay from that frame to the reading below
	var before := server.last
	await _draws(2)
	var recorded := server.last
	var look := U.menu_look(p)
	U.check("a frame recorded with 110% picked, 144 Hz chosen, the foveation off", recorded > before and _value(p, "scale") == _shown(p, 1.1)
			and _color(p, "scale") == p.COLOR_PENDING and _value(p, "rate") == "144 Гц" and _value(p, "fov") == "выкл")
	main.rate.resume()
	p.move(1)
	p.choose_scale(0.9)
	p.choose_foveation(2)
	p.show_foveation(true)
	main.rate.choose(90.0)
	p.bench_status("замер: другой\nпропусков 0")
	await _draws(2)
	var rows := p.drawn
	U.check("other settings since", _value(p, "scale") == _shown(p, 0.9) and _value(p, "rate") == "90 Гц"
			and _value(p, "fov") == "средняя" and _value(p, "zones") == "вкл" and _eye() == _at(p, 0.9))
	process_frame.connect(_still)
	await _draws(1)
	var reply: Dictionary = await client.call_tool("take_control")
	U.check("control", server.control != null, str(reply).left(300))
	await client.call_tool("replay", {"first": recorded})
	main.rate.changed.emit()    # as when vrcmd has written the rate
	await process_frame
	var now := U.menu_look(p)
	U.check("replay: the rate, the size, the foveation and the result as they were", server.control != null and now == look,
			str(look.filter(func(l: String) -> bool: return not now.has(l))).left(300))
	await client.call_tool("release")
	process_frame.disconnect(_still)
	await _draws(2)
	U.check("release: the menu of now, the images at 90%", server.control == null and p.drawn.lines == rows.lines
			and p.drawn.bench == rows.bench and _eye() == _at(p, 0.9) and main.xr_view.size == _at(p, 0.9), str(_eye()))
	p.show_foveation(false)
	p.choose_foveation(0)
	p.choose_scale(1.0)
	p.bench_status("")
	p.set_open(false)
	await _draws(2)


## The images OpenXR takes for each eye, as Godot makes them (truncated).
func _eye() -> Vector2i:
	return Vector2i(main.xr.get_render_target_size())


## Each eye's picture at share s of the runtime's own size, worked out here as the menu should make
## it (Menu._multiplier): s of its width rounded, the height in proportion, Godot truncating both.
## The runtime's eye need not be square: Monado's simulated one is in some of its versions.
func _at(p: Menu, s: float) -> Vector2i:
	var w := roundf(p.runtime_eye.x * s)
	return Vector2i(int(w), int(p.runtime_eye.y * (w + 0.25) / p.runtime_eye.x))


## The resolution row's value at share s.
func _shown(p: Menu, s: float) -> String:
	var e := _at(p, s)
	return "%d%% (%d×%d)" % [roundi(s * 100.0), e.x, e.y]


## The menu row's two labels: its name, its value.
func _labels(p: Menu, key: String) -> Array:
	for i in p.rows.size():
		if p.rows[i].key == key:
			return p.labels[i]
	return []


## The menu row's value as shown, and its colour.
func _value(p: Menu, key: String) -> String:
	return _labels(p, key)[1].text


func _color(p: Menu, key: String) -> Color:
	return _labels(p, key)[1].modulate
