extends SceneTree
## A log that takes 20 ms a line, as a file does while its disk is busy, must not hold up the
## caller (Journal). No line may be lost, moved or given a later time because of that.
##   godot --headless --xr-mode off --path . -s res://tests/journal_test.gd

const U := preload("res://tests/util.gd")
const LINES := 30
const SLOW_MS := 20


class SlowDisk extends Logger:
	var got := []           # [text, Journal's time, thread]
	var mutex := Mutex.new()

	func _log_message(message: String, _error: bool) -> void:
		if message.begins_with("line "):
			OS.delay_msec(SLOW_MS)
			mutex.lock()
			got.append([message.strip_edges(), Journal.time_us(), OS.get_thread_caller_id()])
			mutex.unlock()


func _initialize() -> void:
	var disk := SlowDisk.new()
	OS.add_logger(disk)
	Journal.line("line ", 0)
	U.check("without Main a line is printed at once", disk.got.size() == 1 and disk.got[0][0] == "line 0")
	disk.got.clear()

	for run in 2:       # the app can start again in the same process (tests)
		Journal.start()
		U.check("an earlier run's frames are gone", not FileAccess.file_exists(Journal.FRAMES))
		var said := []
		var longest := 0
		for i in LINES:
			var t := Time.get_ticks_usec()
			Journal.line("line ", i, " of ", LINES)
			Journal.frame("line about frame %d" % i)
			said.append(Time.get_ticks_usec())
			longest = maxi(longest, said[-1] - t)
		U.check("the caller does not wait for the disk", longest < SLOW_MS * 500, "longest %d us" % longest)
		U.check("while the lines are still being written", disk.got.size() < LINES)
		Journal.stop()
		var texts := disk.got.map(func(g: Array) -> String: return g[0])
		U.check("stopping writes every line in order", texts == range(LINES).map(func(i: int) -> String: return "line %d of %d" % [i, LINES]), str(texts.size()))
		var late := 0
		for i in LINES:
			late = maxi(late, absi(disk.got[i][1] - said[i]))
		U.check("a line about a frame goes to its own file only", FileAccess.get_file_as_string(Journal.FRAMES)
				== "".join(range(LINES).map(func(i: int) -> String: return "line about frame %d\n" % i)))
		U.check("each with the time it was said", late < SLOW_MS * 500, "%d us apart at most" % late)
		U.check("on a thread of its own", disk.got.all(func(g: Array) -> bool: return g[2] != OS.get_main_thread_id()))
		disk.got.clear()
	OS.remove_logger(disk)
	DirAccess.remove_absolute(Journal.FRAMES)
	U.finish(self)
