extends SceneTree
## A log that takes 20 ms a line, as a file does while its disk is busy, must not hold up the
## caller (Journal). No line may be lost, moved or given a later time because of that, and nothing
## in the game may go round it.
##   godot --headless --xr-mode off --path . -s res://tests/journal_test.gd

const U := preload("res://tests/util.gd")
const LINES := 30
const SLOW_MS := 20


class SlowDisk extends Logger:
	var got := []           # [text, Journal's time, thread]
	var named := []
	var mutex := Mutex.new()

	func _log_message(message: String, _error: bool) -> void:
		if message.begins_with(Journal.FRAMES_ARE):
			named.append(message.trim_prefix(Journal.FRAMES_ARE).strip_edges())
		if message.begins_with("line "):
			OS.delay_msec(SLOW_MS)
			mutex.lock()
			got.append([message.strip_edges(), Journal.time_us(), OS.get_thread_caller_id()])
			mutex.unlock()


## The file of the lines about every frame, as the log names it for tools/frame.sh.
func _frames(disk: SlowDisk) -> String:
	return Journal.FRAMES.get_base_dir().path_join(disk.named[-1]) if disk.named else ""


## The scripts that print by themselves, on whatever thread they run, or silence the log on their own.
func _printing(dir: String) -> Array:
	var found := []
	var call := RegEx.create_from_string("(?m)^[^#\\n\"]*(\\b(print|prints|printt|print_rich|printraw)\\(|\\bprint_to_stdout\\b)")
	for name in DirAccess.get_files_at(dir):
		if name.get_extension() == "gd" and name != "journal.gd" and call.search(FileAccess.get_file_as_string(dir.path_join(name))):
			found.append(dir.path_join(name))
	for sub in DirAccess.get_directories_at(dir):
		if sub != "tests" and not sub.begins_with("."):
			found += _printing(dir.path_join(sub))
	return found


func _initialize() -> void:
	U.check("the search finds a script that prints", _printing("res://tests").size() > 0)
	U.check("the game's lines all go through Journal", _printing("res://").is_empty(), str(_printing("res://")))
	var disk := SlowDisk.new()
	OS.add_logger(disk)
	Journal.line("line ", 0)
	U.check("without Main a line is printed at once", disk.got.size() == 1 and disk.got[0][0] == "line 0")
	disk.got.clear()

	for run in 2:       # the app can start again in the same process (tests)
		var last := _frames(disk)
		Journal.start()
		U.check("an earlier run's frames are gone", run == 0 or last != "" and not FileAccess.file_exists(last), last)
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
		U.check("a line about a frame goes to its own file only", FileAccess.get_file_as_string(_frames(disk))
				== "".join(range(LINES).map(func(i: int) -> String: return "line about frame %d\n" % i)))
		U.check("each with the time it was said", late < SLOW_MS * 500, "%d us apart at most" % late)
		U.check("on a thread of its own", disk.got.all(func(g: Array) -> bool: return g[2] != OS.get_main_thread_id()))
		disk.got.clear()
	OS.remove_logger(disk)
	U.check("each run names a file of its own", disk.named.size() == 2 and disk.named[0] != disk.named[1], str(disk.named))
	DirAccess.remove_absolute(_frames(disk))
	U.finish(self)
