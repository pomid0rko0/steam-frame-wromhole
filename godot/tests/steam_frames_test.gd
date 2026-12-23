extends SceneTree
## The actual IPC path, with a synthetic SteamVR history and no headset.
##   godot --headless --xr-mode off --path . -s res://tests/steam_frames_test.gd

const U := preload("res://tests/util.gd")


func _initialize() -> void:
	var s := SteamFrames.new()
	U.check("no compositor never reports zero", s.summary(true).contains("неизвестен"))
	var fake := ProjectSettings.globalize_path("res://tests/steam_frames_test.py")
	s._client = OS.execute_with_pipe("python3", ["-ISB", fake], false)
	if U.check("started the simulated background reader", not s._client.is_empty()):
		var err: FileAccess = s._client.stderr
		var wait := Time.get_ticks_msec()
		while not s.poll(Time.get_ticks_msec() - wait > 10000):
			OS.delay_msec(10)
		U.check("wait for the OpenVR client before drawing", not s._client.is_empty() and s._reply.is_empty())
		for i in 256:
			var measured := i % 128 >= 16
			var stamp := 1000000 + 6944 * i + (113 * i * i) % 1093
			s.drawn(stamp, 900 + i, measured, 144, 1 if i < 128 else 2, i / 144.0, [float(i), 0.0, 0.0, 0.0])
		var start := Time.get_ticks_msec()
		if s.finish():
			while not s.poll(Time.get_ticks_msec() - start > 10000):
				OS.delay_msec(10)
		var message := err.get_buffer(err.get_length()).get_string_from_utf8() if err.get_length() else ""
		U.check("history maps to both measured ranges despite jitter and delay", s.reason == "", s.reason + message)
		# 224 measured submissions, one never shown, three extra presents,
		# two scans of an old image. Other-vsync counts are not added again.
		U.check("release the tour poses after reading the result", s._places.is_empty() and s._reply.is_empty())
		U.check("recovery, not-presented, repeats and rescans", s.tally.frames == 223 and s.tally.refreshes == 228
				and s.extra == 3 and s.skipped == 1 and s.dropped == 2 and s.shifted == 2
				and s.summary(true).contains("без нового кадра 5 из 228"), s.summary(true))
		U.check("reprojection reasons and smoothing do not add misses", s.reprojections == 3 and s.motion == 1)
		U.check("repeats and scans touch across the batch boundary", s.tally.gap == 3 and s.tally.peak == 4
				and s.tally.longest == 2 and s.tally.peak_at.pose[0] == 31.0)
		U.check("per-step presentations include only the selected step and skip recovery",
				s.steps.size() == 2 and s.steps[1].frames == 111 and s.steps[1].refreshes == 115
				and s.steps[2].frames == 112 and s.steps[2].refreshes == 113
				and s.steps[1].peak == 4 and s.steps[2].gap_at.pose[0] == 255.0)
	U.finish(self)
