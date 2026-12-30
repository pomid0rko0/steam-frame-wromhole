extends SceneTree
## Exit with SteamVR's per-app setting in flight, with another choice queued,
## and after the write has finished. The fake command never touches SteamVR.
##   godot --headless --xr-mode off --path . -s res://tests/refresh_write_test.gd

const U := preload("res://tests/util.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var cmd := ProjectSettings.globalize_path("user://fake-writer")
	var f := FileAccess.open(cmd, FileAccess.WRITE)
	f.store_string("""#!/bin/sh
case "$3" in
    108) sleep 0.4 ;;
    80) exit 1 ;;
    72) sleep 10 ;;
esac
echo "$3" >> "$0.saved"
""")
	f.close()
	OS.execute("chmod", ["+x", cmd])
	DirAccess.remove_absolute(cmd + ".saved")

	var r := _rate(cmd)
	r.choose(96.0)
	await _settle(r)
	U.check("a write completes while frame timing is paused", not r.writing and r.stored == 96.0)
	r.free()

	r = _rate(cmd)
	r.choose(108.0)
	r.choose(120.0)
	r.choose(144.0)
	U.check("the first write is still pending", r.writing)
	# No more frames or deferred calls before the node leaves the tree.
	root.remove_child(r)
	var saved := FileAccess.get_file_as_string(cmd + ".saved")
	U.check("exit finishes the current and last choices in order",
			not r.writing and r.stored == 144.0 and saved == "96\n108\n144\n", saved.strip_edges().replace("\n", ", "))
	# Only on failure can a worker still be holding the node after the check.
	await _settle(r)
	r.free()
	if U.fails:
		U.finish(self)
		return

	r = _rate(cmd)
	r.choose(80.0)
	r.choose(90.0)
	root.remove_child(r)
	saved += "90\n"
	U.check("a failed write cannot discard a newer choice",
			not r.writing and not r.note_failed and r.stored == 90.0 and FileAccess.get_file_as_string(cmd + ".saved") == saved)
	r.free()

	r = _rate(cmd)
	r.choose(72.0)
	root.remove_child(r)
	U.check("a stuck command times out without claiming success",
			not r.writing and r.note_failed and r.stored == 0.0 and FileAccess.get_file_as_string(cmd + ".saved") == saved)
	r.free()
	U.finish(self)


func _settle(r: FrameRate) -> void:
	var until := Time.get_ticks_msec() + 5000
	while r.writing and Time.get_ticks_msec() < until:
		await process_frame


func _rate(cmd: String) -> FrameRate:
	var r := FrameRate.new()
	r.target = root
	root.add_child(r)
	r.pause()
	# Only the per-app branch of choose() needs to be active.
	r.xr = OpenXRInterface.new()
	r.steam_key = "steam.app.4242"
	r.vrcmd = cmd
	r.settings = Settings.new()
	return r
