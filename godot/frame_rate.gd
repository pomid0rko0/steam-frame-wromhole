class_name FrameRate
extends Node
## See README.md, «Как найти причину задержки кадра» for the timing fields and units.
## Use OpenXR predictions to estimate the cadence. Only the compositor can tell us
## which frames were actually shown (SteamFrames).
##
## SteamVR on Frame can accept XR_FB_display_refresh_rate yet ignore the request
## (ValveSoftware/SteamVR-for-Linux#1020). Prefer the per-app setting when available
## and check the measured rate because a change may take effect only at the next launch.
## That setting also outlives the app. The speed check only borrows the rate (borrow), and what
## to go back to is on disk before SteamVR hears of the other one (RateWrite): a check cut short, however
## the app ended, is made good by the next start (find_app_setting).
## A missed frame can leave SteamVR filling alternate refreshes on the same GPU,
## making the same scene more expensive. Avoid forcing a switch to recover (issue #99).
## Log the GPU clock too, since frequency changes can also affect frame time.
## project.godot keeps application/run/flush_stdout_on_print on: an export otherwise buffers
## print(), and an abort at exit loses the log's end (Journal).

signal changed                  # the lines (status, notes) or the verdict changed

const RateMeter := preload("res://rate_meter.gd")
const JUDGE_SECONDS := 5        # the verdict judges up to this many last seconds
const MIN_SECONDS := 2          # at a new rate, measure this long before judging
const MISSED_OK := 0.01         # tolerance for the live indicator only. The tour reports every miss.
const REQUEST_WAIT := 3.0       # s the headset gets to follow a request
# late frames logged one by one per second, at most, and none in a second after one with a quarter
# or more of its refreshes missed (at SteamVR's half rate every second frame is late: the second's
# line says how many): a run of minutes would otherwise log megabytes
const LATE_LINES := 3
const LATE_QUIET := 0.25
const NOTE_SECONDS := 8         # how long the answer to a choice stays
const FRAME_RATES := [72.0, 80.0, 90.0, 96.0, 108.0, 120.0, 144.0]   # SteamVR's per-app choices on the Frame
const VRCMD := "/opt/steamvr/bin/linuxarm64/vrcmd"
const VRSETTINGS := "/.config/openvr/config/steamvr.vrsettings"     # under $HOME
const SETTING := "preferredRefreshRate"
const RATE_BACK := "rate_back"   # the settings' section with what to put back, a key for each steam_key
const DEVFREQ := "/sys/class/devfreq"                             # the kernel's clock-scaled devices
const STEAM_HINT := "частота: SteamVR > Video >\nPer-Application Video Settings"
# the lines status() and notes() give: here, so widest_lines() takes them all
const LINE_FPS := "%.0f кадр/с"
const LINE_GPU := "GPU %.1f мс"
const NO_TIMING := "шлем не даёт время кадров"
const LINE_RATE := "%.0f Гц · %s"
const VERDICTS := ["меряю...", "успевает", "не успевает"]    # too little to judge, keeps up, not
const LINE_FRAMES := "кадров %d из %d · %s"
const LINE_BUDGET := "GPU %.1f из %.1f мс"
const NOTE_SWITCHING := "переключаю на %.0f Гц..."
const NOTE_RESTART := "задано %.0f Гц: выйди и запусти снова"
const NOTE_MISMATCH := "в SteamVR задано %.0f Гц, а шлем на %.0f"
const NOTE_FOLLOWED := "шлем перешёл на %.0f Гц"
const NOTE_STAYED := "шлем остался на %.0f Гц"
const NOTE_NOT_SET := "не получилось задать частоту"

var main: Main                  # where the feet are and the head looks, for the log
var target: Viewport            # the viewport the scene is rendered into
var xr: OpenXRInterface         # null without OpenXR (the desktop, the tests' fake headsets)
var api: OpenXRAPIExtension     # the frame timing OpenXR predicts
var meter := RateMeter.new()
var seconds: Array[Second] = []   # the last few at the current rate
var t := 0.0                    # s of this second so far
var now := Second.new()         # and its counts (shown and refreshes: _second)
var rate := 0.0                 # measured, Hz
# the GPU time's parts (_read_parts), by Part: the nodes' is nought with no body in the zone, the lines' while they are not shown
enum Part {BEFORE, RAYS, GROUND, ZONE, LINES, REST}
const PARTS := ["before ours", "the eyes and the tiles' first rays", "the floor, the sky and the lens", "the zone's bodies' nodes, paths and tail", "the field lines", "the rest (the 3D pass)"]
var last_query := -1
var measured: FrameTrace.Sample  # newly matched in this step, null if no result
var reported := 0.0             # what the runtime says, Hz (read once a second)
var settings: Settings           # keep what this has to put back at the next start (_keep)
var vrcmd := VRCMD
var vrsettings := ""
var steam_key := ""             # "steam.app.<SteamAppId>": this app's section of SteamVR's settings
var stored := 0.0               # this app's rate there; 0: not set
var stored_at_start := 0.0
var _write_job: RateWrite
var writing: bool:
	get: return _write_job != null
var desired := 0.0              # the rate last chosen; written after the one being written, if it differs
var requested := 0.0            # a rate the display has not followed yet
var lent := false               # the speed check has the display at a rate of its own (borrow)
var own := 0.0                  # the rate this app's setting has to go back to; 0: it is there already
var left := []                  # the rates SteamVR may have meanwhile: the last known to be there, then those asked for
var request_from := 0.0
var request_age := 0.0
var trace := FrameTrace.new()
var note := ""                  # what came of the last choice
var note_failed := false
var note_left := 0
var late_lines := 0             # late frames logged this second (LATE_LINES: none more)
var gap := 0                    # refreshes missed before this step, to log once it is submitted
var devfreq := DEVFREQ
var gpu_clock := ""             # the GPU's devfreq directory, if the kernel shows one
var clock_mhz := 0              # read once a second: a kernel file each frame is not free
var compiled := 0               # pipelines Godot had compiled at the last second's line (compilations())


func _ready() -> void:
	RenderingServer.viewport_set_measure_render_time(target.get_viewport_rid(), true)
	RenderingServer.frame_pre_draw.connect(_on_drawing)
	RenderingServer.frame_post_draw.connect(_on_drawn)
	if xr:
		api = OpenXRAPIExtension.new()
		# a method, not a lambda (main.gd, _ready)
		xr.refresh_rate_changed.connect(_on_runtime_rate)
		_find_gpu_clock()
		find_app_setting()


## A measured interval needs two consecutive headset frames. Godot can keep
## drawing while OpenXR is paused. Break both pairs of timestamps at the gap,
## keeping the counts of completed intervals and the measured refresh period.
func pause() -> void:
	set_process(false)
	trace.flush()
	measured = null
	meter.last_time = 0


func resume() -> void:
	set_process(true)
	changed.emit()


## The rate choices: SteamVR's per-app ones on the Frame, else what the runtime offers.
func options() -> Array:
	if steam_key != "":
		return FRAME_RATES
	if xr == null:
		return []
	var offered: Array = xr.get_available_display_refresh_rates()
	offered.sort()
	return offered


## The rate chosen, in effect or not yet.
func chosen() -> float:
	return requested if requested > 0.0 else (desired if writing else (stored if stored > 0.0 else rate))


## Started from the Steam library (SteamAppId set) with SteamVR's vrcmd at hand: this app's rate
## is its SteamVR setting.
func find_app_setting() -> void:
	vrsettings = OS.get_environment("HOME") + VRSETTINGS
	var app_id := OS.get_environment("SteamAppId")
	steam_key = ""
	if app_id.is_valid_int() and FileAccess.file_exists(vrcmd):
		steam_key = "steam.app." + app_id
		stored = _stored_rate()
		stored_at_start = stored
	Journal.line("refresh: SteamAppId '%s', vrcmd %s, %s.%s = %.1f"
			% [app_id, FileAccess.file_exists(vrcmd), steam_key, SETTING, stored])
	if steam_key != "":
		_make_good()


## Put back the rate a speed check cut short had borrowed from, if SteamVR still has one the check left
## it with. Any other, or none, was chosen in SteamVR since: that stays. SteamVR's file may lag behind,
## so SteamVR itself is asked, right here: nothing is drawn yet.
func _make_good() -> void:
	var kept: Array = settings.value(RATE_BACK, steam_key, [])
	if kept.is_empty():
		return
	own = kept[0]
	left = kept.slice(1)
	var job := RateWrite.new()
	job.run(settings, vrcmd, steam_key + "." + SETTING)
	if job.code == 0:
		stored = job.answer(steam_key + "." + SETTING)
	if job.code != 0 or left.any(func(r: float) -> bool: return absf(r - stored) < 0.5):
		Journal.line("refresh: the last speed check was cut short, putting %.0f back" % own)
		give_back()
	else:
		Journal.line("refresh: the last speed check was cut short, %.0f chosen in SteamVR since" % stored)
		_returned()


func _exit_tree() -> void:
	trace.flush()
	if lent:
		give_back()         # quitting in the middle of a speed check
	# The benchmark can restore the rate and quit in the same frame. Finish the
	# in-flight write and any newer choice without waiting for another frame.
	while writing:
		_finish_write()
	settings.close()


func _process(delta: float) -> void:
	var bench := main.bench
	var stamp := 0
	var period := 0
	if api and api.is_running():
		stamp = api.get_predicted_display_time()
		period = api.get_next_frame_time() - stamp
	if meter.last_time and (stamp < meter.last_time or stamp - meter.last_time >= RateMeter.PAUSE_NS or period <= 0):
		trace.flush()
	var span := meter.add(stamp, period, reported)
	var prev := trace.begin(Engine.get_process_frames(), main.started_us, main.scripts_ms,
			main.parts_ms, stamp, period, meter.period, span)
	if prev:
		var mt := prev.cpu()
		if mt.x > now.main_max.x:
			now.main_max = mt
	if span > 1 and late_lines < LATE_LINES and not bench.running:
		late_lines += 1
		trace.highlight()
		gap = span - 1
	if xr:
		bench.frame_timing(stamp, period, reported, prev)
	t += delta
	now.drawn += 1
	if requested > 0.0:
		if absf(meter.rate() - requested) < 0.5:
			_answer_request()
		elif not writing:
			request_age += delta
			if request_age >= REQUEST_WAIT:
				_answer_request()


## The bookkeeping and the log's text wait until the frame is submitted (Main._drawn). A second's
## line alone takes the Frame over a millisecond.
func submitted() -> void:
	if not is_processing():
		return
	if gap > 0 and trace.current:
		var look: Vector2 = main.look_angles()
		Journal.line("refresh: OpenXR prediction gap to sim=%d, estimated missed=%d, feet l %.2f m, looking %.0f deg from the throat, %.0f deg up, pipelines compiled %d, %s"
				% [trace.current.sim, gap, main.viewer.l, look.x, look.y, compilations(), main.view_text()])
	gap = 0
	measured = _read_parts()
	if measured:
		now.parts_n += 1
		for i in measured.parts.size():
			now.parts[i] += measured.parts[i]
		now.gpu += measured.gpu_ms
		if measured.gpu_ms > now.gpu_max:
			now.gpu_max = measured.gpu_ms
			now.parts_max = measured.parts
		if not measured.zone.is_empty():
			now.zone_n += 1
			for k: String in measured.zone:
				now.zone[k] = now.zone.get(k, 0.0) + measured.zone[k]
	if t >= 1.0:
		_second()
		t = 0.0
		now = Second.new()


## The wearer's choice, kept by SteamVR.
func choose(r: float) -> void:
	if xr == null:
		return
	if own > 0.0:
		own = r
		_keep()             # also if this write fails: the older choice must not come back
	_ask(r)


## Another rate for a while, the speed check's, until give_back or the app's end.
func borrow(r: float) -> void:
	if xr == null:
		return
	if own <= 0.0:
		# a choice still on its way to SteamVR counts; no rate is measured yet right after the start
		own = chosen() if chosen() > 0.0 else xr.display_refresh_rate
		left = [stored] if stored > 0.0 else []
	left.append(r)
	lent = true
	_keep()
	_ask(r)


## No other rate is on its way: the display has followed the last request, or is not going to, and rate
## has caught up with it.
func settled() -> bool:
	return requested == 0.0 and not writing and absf(meter.rate() - rate) <= 0.5


func give_back() -> void:
	lent = false
	if own <= 0.0:
		return
	_ask(own)
	if steam_key == "":
		_returned()         # the runtime forgets the request with the app: nothing to wait for


func _returned() -> void:
	own = 0.0
	left = []
	_keep()


## Kept from before SteamVR is asked for another rate till it has taken this one back: this rate, then left.
func _keep() -> void:
	if steam_key != "":
		settings.put(RATE_BACK, {steam_key: [own] + left if own > 0.0 else null})


func _ask(r: float) -> void:
	note = ""
	desired = r
	requested = r
	request_from = rate
	request_age = 0.0
	if steam_key != "":
		if not writing:
			_write()
	else:
		Journal.line("refresh: asking for %.1f Hz (measured %.1f, runtime says %.1f, offers %s)"
				% [r, rate, xr.display_refresh_rate, xr.get_available_display_refresh_rates()])
		xr.display_refresh_rate = r
	changed.emit()


func _write() -> void:
	# Steam preloads its overlay into everything it starts; vrcmd needs none of it, and the
	# loader would only fill the log with complaints
	OS.unset_environment("LD_PRELOAD")
	Journal.line("refresh: setting %s.%s to %.0f" % [steam_key, SETTING, desired])
	_write_job = RateWrite.new()
	_write_job.hz = desired
	_write_job.task = WorkerThreadPool.add_task(_write_job.run.bind(settings, vrcmd, steam_key + "." + SETTING))
	# Frame timing can be paused independently of the scene tree.
	get_tree().process_frame.connect(_poll_write)


## This app's rate in SteamVR's settings file (read only: SteamVR rewrites it from memory).
func _stored_rate() -> float:
	if not FileAccess.file_exists(vrsettings):
		return 0.0
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(vrsettings))
	if data is Dictionary and data.get(steam_key) is Dictionary:
		Journal.line("refresh: SteamVR settings for this app: ", data[steam_key])
		return float(data[steam_key].get(SETTING, 0.0))
	return 0.0


## The worker owns just the command and its result, never a scene node.
class RateWrite:
	var hz := 0.0           # 0: ask what it is
	var task: int
	var code := -1
	var output := []

	func run(settings: Settings, cmd: String, key: String) -> void:
		# First what to go back to (_keep): killed right after the command, the app leaves its record behind.
		settings.written()
		# Bound shutdown even if SteamVR stops responding. Allow the command
		# three seconds, leaving the other half of Bench.RATE_WAIT for the display.
		code = OS.execute("/usr/bin/env", ["LD_PRELOAD=", "LD_LIBRARY_PATH=" + cmd.get_base_dir(),
				"timeout", "-k", "1", "3", cmd] + (["--set-settings-float", key, "%.0f" % hz] if hz > 0.0
				else ["--settings-float", key]), output, true)

	## "<key>=72.000000", or nothing if it is not set.
	func answer(key: String) -> float:
		return "".join(output).get_slice(key + "=", 1).to_float()


func _poll_write() -> void:
	if writing and WorkerThreadPool.is_task_completed(_write_job.task):
		_finish_write()
		changed.emit()


func _finish_write() -> void:
	get_tree().process_frame.disconnect(_poll_write)
	var job := _write_job
	WorkerThreadPool.wait_for_task_completion(job.task)
	_write_job = null
	var text_out := "".join(job.output).strip_edges().replace("\n", " | ")
	Journal.line("refresh: vrcmd set %.0f: exit %d [%s]" % [job.hz, job.code, text_out])
	if job.code == 0:
		stored = job.hz
		if own > 0.0 and not lent and absf(own - job.hz) < 0.5:
			_returned()
		elif left.rfind(job.hz) > 0:
			left = left.slice(left.rfind(job.hz))
			_keep()
	if absf(desired - job.hz) > 0.5:
		_write()            # chosen again meanwhile
	elif job.code != 0:
		requested = 0.0
		_set_note(NOTE_NOT_SET, true)
	else:
		request_age = 0.0   # the display gets REQUEST_WAIT from now to follow


func _answer_request() -> void:
	var now := meter.rate()
	var followed := absf(now - requested) < 0.5
	if followed:
		_set_note(NOTE_FOLLOWED % now, false)
	elif steam_key == "":
		_set_note(NOTE_STAYED % now, true)
	Journal.line("refresh: asked for %.1f Hz, the display runs at %.1f Hz (was %.1f), runtime says %.1f"
			% [requested, now, request_from, xr.display_refresh_rate])
	requested = 0.0
	changed.emit()


func _set_note(s: String, failed: bool) -> void:
	note = s
	note_failed = failed
	note_left = NOTE_SECONDS


func _on_runtime_rate(r: float) -> void:
	Journal.line("refresh: runtime event, rate %.1f Hz" % r)


## Up to the last JUDGE_SECONDS seconds: true if at most MISSED_OK of the refreshes went without
## a new frame, false if more, null while there is too little to judge.
static func keeps_up(window: Array[Second]) -> Variant:
	if window.size() < MIN_SECONDS:
		return null
	var f := 0
	var r := 0
	for s in window:
		f += s.shown
		r += s.refreshes
	if r == 0:
		return null
	return float(r - f) <= MISSED_OK * r


## The verdict now: true, false, or null (too little to judge, or no headset).
func verdict() -> Variant:
	return keeps_up(seconds) if xr else null


## The GPU's clock-scaling device: its name has "gpu" in it (on msm: <address>.gpu).
func _find_gpu_clock() -> void:
	if not DirAccess.dir_exists_absolute(devfreq):
		Journal.line("refresh: no %s, no GPU clock" % devfreq)
		return
	var names := DirAccess.get_directories_at(devfreq) + DirAccess.get_files_at(devfreq)
	for n in names:
		var dir := devfreq + "/" + n
		if n.to_lower().contains("gpu") and FileAccess.file_exists(dir + "/cur_freq"):
			gpu_clock = dir
			Journal.line("refresh: GPU clock %s: governor %s, %s..%s Hz, steps %s"
					% [dir, read_line(dir + "/governor"), read_line(dir + "/min_freq"),
					read_line(dir + "/max_freq"), read_line(dir + "/available_frequencies")])
			return
	Journal.line("refresh: no GPU among %s: %s" % [devfreq, names])


## The GPU's clock now, MHz; 0 where the kernel does not show it.
func gpu_mhz() -> int:
	if gpu_clock == "":
		return 0
	return read_line(gpu_clock + "/cur_freq").to_int() / 1_000_000


## The first line of a kernel file. A sysfs file says it holds 4096 bytes whatever it holds, and
## FileAccess.get_file_as_string reads that many: garbage after the value, and the log filled
## with Unicode errors.
static func read_line(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_line().strip_edges() if f else ""


## Once a second: close the second's counts, tell the menu, log.
func _second() -> void:
	if xr:
		reported = xr.display_refresh_rate
	var r := meter.rate()
	if absf(r - rate) > 0.5:
		if rate > 0.0:
			Journal.line("refresh: the display went from %.1f to %.1f Hz" % [rate, r])
		rate = r
		seconds.clear()
	else:
		now.shown = meter.frames
		now.refreshes = meter.refreshes
		seconds.append(now)
		if seconds.size() > JUDGE_SECONDS:
			seconds.pop_front()
	late_lines = LATE_LINES if meter.missed() >= LATE_QUIET * maxi(meter.refreshes, 1) else 0
	meter.reset_window()
	note_left -= 1
	if note_left <= 0:
		note = ""
	changed.emit()
	if gpu_clock != "":
		clock_mhz = gpu_mhz()
	if xr:
		_log()


func _on_drawing() -> void:
	var s := trace.current
	if s:
		if s.pre_us:
			# More than one draw for one step. No unique association.
			s.draw = -1
			s.post_us = 0
			return
		s.pre_us = Time.get_ticks_usec()
		s.draw = Engine.get_frames_drawn()


func _on_drawn() -> void:
	var s := trace.current
	if s and s.pre_us and s.draw >= 0:
		s.post_us = Time.get_ticks_usec()


## Decode the newest viewport query pair and its passes as one unit.
func _read_parts() -> FrameTrace.Sample:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return null
	var id := rd.get_captured_timestamps_frame()
	if id == last_query:
		return null
	last_query = id
	var vp := str(target.get_viewport_rid().get_id())
	var vb := "vp_begin_" + vp
	var ve := "vp_end_" + vp
	var begin_us := -1
	var end_us := -1
	var at := {}    # GPU nanoseconds. Only the CPU ticks can be compared with Time.get_ticks_usec().
	for i in rd.get_captured_timestamps_count():
		var marker := rd.get_captured_timestamp_name(i)
		if marker == vb or marker == ve:
			if at.has(marker):
				return null
			if marker == vb:
				begin_us = rd.get_captured_timestamp_cpu_time(i)
			else:
				end_us = rd.get_captured_timestamp_cpu_time(i)
		at[marker] = rd.get_captured_timestamp_gpu_time(i)
	if begin_us < 0 or end_us < begin_us or at[ve] < at[vb]:
		return null
	var zone := {}
	var parts := PackedFloat32Array([0, 0, 0, 0, 0, 0])
	var first: int = -1             # the first of our passes' marks
	if at.has(Foveation.TS_BEGIN) and at.has(Foveation.TS_PROBE) and at.has(Foveation.TS_END):
		parts[Part.RAYS] = (at[Foveation.TS_PROBE] - at[Foveation.TS_BEGIN]) / 1e6
		parts[Part.GROUND] = (at[Foveation.TS_END] - at[Foveation.TS_PROBE]) / 1e6
		first = at[Foveation.TS_BEGIN]
	if at.has(ZoneSections.TS_BEGIN) and at.has(ZoneSections.TS_END):
		parts[Part.ZONE] = (at[ZoneSections.TS_END] - at[ZoneSections.TS_BEGIN]) / 1e6
		first = at[ZoneSections.TS_BEGIN] if first < 0 else mini(first, at[ZoneSections.TS_BEGIN])
		# each pass from the mark before it
		var marks := []
		for k: String in at:
			if k.begins_with(ZoneSections.TS_PASS):
				marks.append([at[k], k.substr(ZoneSections.TS_PASS.length())])
		marks.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
		var t0: int = at[ZoneSections.TS_BEGIN]
		for m: Array in marks:
			zone[m[1]] = (m[0] - t0) / 1e6
			t0 = m[0]
	if at.has(FieldLines.TS_BEGIN) and at.has(FieldLines.TS_END):
		parts[Part.LINES] = (at[FieldLines.TS_END] - at[FieldLines.TS_BEGIN]) / 1e6
	parts[Part.BEFORE] = (first - at[vb]) / 1e6 if first >= 0 else 0.0
	var gpu: float = (at[ve] - at[vb]) / 1e6
	parts[Part.REST] = gpu
	for i in Part.REST:
		parts[Part.REST] -= parts[i]
	return trace.attach(id, begin_us, end_us, gpu, parts, zone)


## The zone's passes' GPU ms (name -> ms summed over n frames), in the order they ran.
static func zone_text(sums: Dictionary, n: int) -> String:
	var out := []
	for k: String in sums:
		out.append("%s %.3f" % [k, sums[k] / maxi(n, 1)])
	return ", ".join(out) + " ms"


func _parts_text(p: PackedFloat32Array) -> String:
	if p.size() != PARTS.size():
		return "none"
	var out := []
	for i in p.size():
		out.append("%s %.2f" % [PARTS[i], p[i]])
	return ", ".join(out) + " ms"


## Pipelines Godot has compiled so far, of every kind (its PIPELINE_COMPILATIONS_* monitors). A
## compilation happens the first time something is drawn in a new way (a material, the gravity view,
## a variant of a pass) and can hold a frame up. Compare the counts around a hitch.
static func compilations() -> int:
	var n := 0
	for m in [Performance.PIPELINE_COMPILATIONS_CANVAS, Performance.PIPELINE_COMPILATIONS_MESH,
			Performance.PIPELINE_COMPILATIONS_SURFACE, Performance.PIPELINE_COMPILATIONS_DRAW,
			Performance.PIPELINE_COMPILATIONS_SPECIALIZATION]:
		n += int(Performance.get_monitor(m))
	return n


## The GPU time per frame so far this second, ms.
func gpu_ms() -> float:
	return now.gpu / now.parts_n if now.parts_n > 0 else 0.0


## The first lines: the rate and the verdict, the frames and the GPU time.
func status() -> Array:
	var fps := now.drawn / t if t > 0.0 else 0.0
	if xr == null:
		return [LINE_FPS % fps, LINE_GPU % gpu_ms()]
	if rate <= 0.0:
		return [LINE_FPS % fps, LINE_GPU % gpu_ms(), NO_TIMING]
	var ok: Variant = keeps_up(seconds)
	var last: Second = seconds.back() if not seconds.is_empty() else Second.new()
	return [LINE_RATE % [rate, VERDICTS[0 if ok == null else (1 if ok else 2)]],
			LINE_FRAMES % [last.shown, last.refreshes, gpu_budget()]]


## "GPU <ms> из <ms> мс": the GPU time against the time one frame may take.
func gpu_budget() -> String:
	return LINE_BUDGET % [gpu_ms(), 1000.0 / rate]


## Lines as wide as the widest that status() and notes() give, for the menu's width: their formats
## with the widest numbers (three digits a rate or the frames in a second, four the desktop's frames
## a second, two before the point a time).
static func widest_lines() -> Array:
	var lines := [LINE_FPS % 8888.0, LINE_GPU % 88.8, NO_TIMING,
			LINE_FRAMES % [888, 888, LINE_BUDGET % [88.8, 88.8]], NOTE_SWITCHING % 888.0,
			NOTE_RESTART % 888.0, NOTE_MISMATCH % [888.0, 888.0], NOTE_FOLLOWED % 888.0,
			NOTE_STAYED % 888.0, NOTE_NOT_SET, STEAM_HINT]
	for v: String in VERDICTS:
		lines.append(LINE_RATE % [888.0, v])
	return lines


## What came of a rate choice, and what to do about it.
func notes() -> Array:
	var lines := []
	if xr == null or rate <= 0.0:
		return lines
	if requested > 0.0:
		lines.append(NOTE_SWITCHING % requested)
	elif note != "":
		lines.append(note)
	if steam_key != "":
		if stored > 0.0 and absf(stored - rate) > 0.5 and requested == 0.0:
			if stored != stored_at_start:
				lines.append(NOTE_RESTART % stored)
			else:
				lines.append(NOTE_MISMATCH % [stored, rate])
		if note_failed and note != "":
			lines.append(STEAM_HINT)
	elif options().size() < 2 or (note_failed and note != ""):
		lines.append(STEAM_HINT)
	return lines


## The last second, in one line of the log: where the feet are and where the head looks, the
## frames and refreshes, the GPU time, the verdict over the last few seconds and the settings.
func _log() -> void:
	if seconds.is_empty():
		return
	var s: Second = seconds.back()
	var eye := xr.get_render_target_size()
	var l: float = main.viewer.l
	var edge: float = main.space.L
	var look: Vector2 = main.look_angles()
	var where := "feet l %.1f m (%s), looking %.0f deg from the throat, %.0f deg up, " % [l,
			"world A" if l >= edge else ("world B" if l <= -edge else "in the curved zone"), look.x, look.y]
	var f: Vector4 = main.renderer.frustum(0)
	var n := compilations()
	var cost := "%.2f ms avg %.2f max" % [s.gpu / s.parts_n, s.gpu_max] if s.parts_n else "unknown"
	Journal.line("refresh: " + where + "display %.2f Hz, paced %.2f Hz, %d frames of %d refreshes (%d missed) in 1 s by OpenXR predictions, gpu %s of %.2f ms (%d results received), gpu clock %d MHz, runtime says %.1f of %s, stored %.0f, eye %dx%d (the runtime's own %dx%d), its frustum %.1f..%.1f deg up, keeps up %s, gaze %s, pipelines compiled %d in 1 s (%d in all); %s"
			% [rate, meter.paced_rate(), s.shown, s.refreshes, s.refreshes - s.shown, cost,
			1000.0 / rate if rate > 0.0 else 0.0, s.parts_n, clock_mhz, reported,
			xr.get_available_display_refresh_rates(), stored, int(eye.x), int(eye.y), int(main.menu.runtime_eye.x), int(main.menu.runtime_eye.y),
			rad_to_deg(atan(f.z)), rad_to_deg(atan(f.w)), keeps_up(seconds), main.gaze_text(),
			n - compiled, n, main.view_text()] + "; GPU by part, the second's average: "
			+ _parts_text(s.parts_mean()) + "; the dearest frame's: " + _parts_text(s.parts_max)
			+ ("; the zone's passes, the average where they ran: " + zone_text(s.zone, s.zone_n) if s.zone_n > 0 else "")
			+ "; the main thread's longest frame %.2f ms from main's start to drawn (main's script %.2f, the drawing %.2f), then %.2f ms till the next" % [
			s.main_max.x, s.main_max.y, s.main_max.w, s.main_max.z])
	compiled = n


## A second's counts.
class Second:
	var shown := 0                  # OpenXR intervals (rate_meter.gd)
	var refreshes := 0              # and its refreshes
	var drawn := 0                  # frames Godot drew
	var gpu := 0.0                  # their GPU ms, summed
	var gpu_max := 0.0
	var parts := PackedFloat32Array([0, 0, 0, 0, 0, 0])   # their GPU ms by part (_read_parts, PARTS), summed
	var parts_n := 0                # frames in parts
	var parts_max := PackedFloat32Array()   # the GPU time by part of the dearest of them
	var main_max := Vector4.ZERO    # the longest frame on the main thread (FrameTrace.Sample.cpu)
	var zone := {}                  # the zone's passes' GPU ms (ZoneSections.TS_PASS), summed over zone_n frames
	var zone_n := 0

	## The GPU time by part per frame, ms (empty: none read).
	func parts_mean() -> PackedFloat32Array:
		var m := PackedFloat32Array()
		for v in parts:
			m.append(v / parts_n if parts_n > 0 else 0.0)
		return m if parts_n > 0 else PackedFloat32Array()

	## As the tests print it.
	func _to_string() -> String:
		return "%d of %d refreshes by OpenXR predictions, %d drawn, GPU %.1f ms avg %.1f max" % [shown, refreshes, drawn,
				gpu / parts_n if parts_n > 0 else 0.0, gpu_max]
