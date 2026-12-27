class_name SteamFrames
extends RefCounted
## The compositor's observations for a tour. Only on the Frame, in a background
## OpenVR client. A failed or ambiguous recording is never a zero.

const LIB := "/opt/steamvr/bin/linuxarm64/libopenvr_api.so"
const READER := "res://steam_frames.py"
const BATCH := 32    # steam_frames.py reads one history of 128 for each packet

var tally := BenchReport.Tally.new()
var steps: Dictionary[int, BenchReport.Tally] = {}     # step numbers in the log start at 1
var skipped := 0     # submissions with no present
var extra := 0       # additional presents of the same submission
var dropped := 0     # previous image scanned out again without a new present
var shifted := 0     # presentation on a different vsync, not necessarily a repeat
var reprojections := 0    # records with a CPU or GPU reason, independent of present counts
var motion := 0           # records with motion smoothing triggered
var reason := "no SteamVR compositor history on this runtime"
var _client := {}
var _packet := PackedInt64Array()
var _reply := PackedByteArray()
var _draws := 0
var _places: Array[Array] = []     # measured draws only
var _after_rest := true


func start(xr: OpenXRInterface) -> void:
	if not xr or not str(xr.get_system_info().get("XRRuntimeName", "")).begins_with("SteamVR"):
		return
	if not FileAccess.file_exists(LIB) or not FileAccess.file_exists("/usr/bin/python3"):
		return
	var code := FileAccess.get_file_as_string(READER)
	if code.is_empty():
		return
	_client = OS.execute_with_pipe("/usr/bin/env", ["LD_PRELOAD=", "LD_LIBRARY_PATH=" + LIB.get_base_dir(),
			"/usr/bin/python3", "-IS", "-c", code, LIB, str(OS.get_process_id())], false)
	reason = "SteamVR reader did not return a complete record"
	Journal.line("steam: recording presentations for PID ", OS.get_process_id())


## Called for the draw just completed, before Bench moves to the next pose.
func drawn(us: int, draw: int, measured: bool, hz: int, step: int, t: float, pose: Array) -> void:
	if _client.is_empty():
		return
	if us <= 0 or draw < 0 or hz <= 0:
		_close("missing render time or refresh rate")
		return
	if measured:
		_places.append([_after_rest, hz, step, t, pose, draw])
	_after_rest = not measured
	_draws += 1
	_packet.append(us if measured else -us)
	if _packet.size() == BATCH:
		_send()


func finish() -> bool:
	if _client.is_empty():
		return false
	_packet.append(0)      # end even after a full batch
	_packet.resize(BATCH)
	_send()
	return not _client.is_empty()


## Cut short: the pipes close, and the reader ends with its input.
func stop() -> void:
	if not _client.is_empty():
		_close("the tour was stopped")


func _send() -> void:
	var pipe: FileAccess = _client.stdio
	if not OS.is_process_running(_client.pid):
		poll(true)
		return
	if not pipe.store_buffer(_packet.to_byte_array()):
		_close("SteamVR reader unavailable")
	_packet.clear()


func _close(why: String) -> void:
	reason = why
	_client.clear()
	# Keep only the handful of poses referenced by the final tally.
	_places.clear()
	_reply.clear()
	_packet.clear()


## Wait for startup or the final report without blocking rendering. On a
## missing or failed reader the tour continues with just the OpenXR result.
func poll(timeout: bool) -> bool:
	if _client.is_empty():
		return true
	var pipe: FileAccess = _client.stdio
	var n := pipe.get_length()
	if n:
		_reply.append_array(pipe.get_buffer(n))
		if _reply[-1] == 10:
			for line in _reply.get_string_from_utf8().split("\n"):
				if line == "steam_ready" and _draws == 0:
					_reply.clear()
					return true
				if line.begins_with("steam_frames "):
					var result: Variant = JSON.parse_string(line.trim_prefix("steam_frames "))
					if result is Dictionary:
						accept(result)
					else:
						_close("unexpected SteamVR reader output")
					return true
	if timeout or not OS.is_process_running(_client.pid):
		var err: FileAccess = _client.stderr
		var why := err.get_buffer(err.get_length()).get_string_from_utf8().strip_edges() if err.get_length() else ""
		_close("SteamVR reader timed out or exited " + why.left(300))
		return true
	return false


## A plain record is one present. Only exceptions cross the pipe. A skipped
## submission adds no new image. A rescan of the previous image precedes
## this presentation; extra presents of this same image follow it.
func accept(result: Dictionary) -> void:
	if "error" in result:
		_close(result.error)
		return
	if result.draws != _draws or result.measured != _places.size() or _places.is_empty():
		_close("different numbers of measured frames")
		return
	Journal.line("steam: first frame %d, %d draws with recovery, %d measured" % [result.first, _draws, _places.size()])
	Journal.line("steam: after each recovery [sample, frame] (zero-based): ", JSON.stringify(result.starts))
	var e := 0
	for i in _places.size():
		var p := _places[i]
		var step: int = p[2]
		if not steps.has(step):
			steps[step] = BenchReport.Tally.new()
		var local := steps[step]
		if p[0]:
			tally.interrupt()
			local.interrupt()
		if e == result.events.size() or result.events[e][0] != i:
			tally.fresh(p[1])
			local.fresh(p[1])
			continue
		var event: Array = result.events[e]
		e += 1
		var shows := int(event[2])
		var scans := int(event[3])
		var other := int(event[4])
		var flags := int(event[5])
		var cause: String = ["none", "CPU", "GPU", "CPU+GPU"][flags & 3]
		if flags & 3:
			reprojections += 1
		if flags & 8:
			motion += 1
		Journal.line("steam: sample %d, frame %d, draw=%d, step %d at %.3f s, presents %d, dropped %d, other vsync %d, reprojection reason %s, motion smoothing %s"
				% [i, event[1], p[5], p[2], p[3], shows, scans, other, cause, bool(flags & 8)])
		dropped += scans
		shifted += other
		if shows == 0:
			skipped += 1
		else:
			extra += shows - 1
		for r: BenchReport.Tally in [tally, local]:
			if scans > 0:
				r.repeat_slots(scans, p[1], step, p[3], p[4])
			if shows > 0:
				r.fresh(p[1])
			if shows > 1:
				r.repeat_slots(shows - 1, p[1], step, p[3], p[4])
	if e != result.events.size() or tally.refreshes == 0:
		_close("invalid presentation history")
		return
	_close("")


func summary(for_menu: bool) -> String:
	if reason != "":
		return "SteamVR · показ неизвестен" if for_menu else "presentation unknown: " + reason
	if for_menu:
		var s := "Показ SteamVR · без нового кадра %d из %d" % [extra + dropped, tally.refreshes]
		if skipped:
			s += " · кадров не показано %d" % skipped
		if shifted:
			s += " · на другом такте %d" % shifted
		return s
	return "%s, extra presents %d, rescans %d, not presented %d, other vsync %d, frames with reprojection reason %d, motion smoothing %d" \
			% [tally.counts(false), extra, dropped, skipped, shifted, reprojections, motion]
