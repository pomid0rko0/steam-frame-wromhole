class_name Journal
extends RefCounted
## The game's log. print() returns only once the line is in the file, and on Frame that can take
## longer than a frame. Every 5 s ext4 commits its journal, and a write to a file it is
## committing sleeps until the flash is done, 1 to 4 ms and sometimes tens. On the main thread
## this delays the frame with both processors idle, so a thread of its own does the writing.
##
## Main runs it. Without Main (tests of single classes) a line is printed at once. Engine errors
## still come from the thread they happen on, and so does a crash's backtrace.
##
## The price: a kill from outside (SIGKILL, or pkill in tools/frame.sh stop) loses what was said and
## not written yet. That is the last fraction of a millisecond, or as long as the disk holds the
## thread up. Lines said right before the kill may all be gone. We accept it, for such a kill comes
## at no particular moment of the game. A crash loses nothing: the thread runs on while the
## backtrace is printed.

## A benchmark's lines about every frame, one file per run, beside the log and not in it. What the
## app prints does not stay in its log: SteamVR keeps a copy, the Frame's OS puts that into the
## system journal, and once an hour an OS service (steamos-log-submitter) loads whatever is new
## there. 460 thousand such lines took all the free memory. The kernel then reclaimed the GPU's
## buffers too, and a submission waited 10 ms to get them back.
## The log names its run's file in a line of FRAMES_ARE (tools/frame.sh cat). A fixed name would
## pass an earlier run's frames off as those of a build that writes none.
const FRAMES := "user://logs/frames_%d.log"
const FRAMES_ARE := "every frame: "

static var _lines := []         # [Time.get_ticks_usec() at line(), text, whether it goes to FRAMES]
static var _mutex := Mutex.new()
static var _posted := Semaphore.new()
static var _printing := Mutex.new()
static var _thread: Thread
static var _at := 0
static var _frames := ""        # this run's FRAMES


## Takes values like print().
static func line(...parts: Array) -> void:
	var text := "".join(parts.map(str))
	if _thread == null:
		print(text)
		return
	_add([Time.get_ticks_usec(), text, false])


## A line about one frame, to FRAMES.
static func frame(text: String) -> void:
	if _thread == null:
		print(text)
		return
	_add([Time.get_ticks_usec(), text, true])


## The time of the message a Logger is receiving now: when the game said it, not when it was written.
static func time_us() -> int:
	return _at if _thread and OS.get_thread_caller_id() == _thread.get_id().to_int() else Time.get_ticks_usec()


static func start() -> void:
	if _thread == null:
		var logs := FRAMES.get_base_dir()
		for name in DirAccess.get_files_at(logs) if DirAccess.dir_exists_absolute(logs) else PackedStringArray():
			if name.begins_with("frames"):
				DirAccess.remove_absolute(logs.path_join(name))     # the last run's
		_frames = FRAMES % roundi(1000.0 * Time.get_unix_time_from_system())
		_thread = Thread.new()
		_thread.start(_write)


## Returns with everything written, so nothing is lost when the app quits.
static func stop() -> void:
	if _thread:
		_add([])
		_thread.wait_to_finish()
		_thread = null


## Godot goes through its loggers without a lock, so none may come or go while the thread prints.
static func add_logger(logger: Logger) -> void:
	_printing.lock()
	OS.add_logger(logger)
	_printing.unlock()


static func remove_logger(logger: Logger) -> void:
	_printing.lock()
	OS.remove_logger(logger)
	_printing.unlock()


## Between hush(true) and hush(false) Godot drops whatever is printed on any thread. Our lines
## wait for the end of it. Call both on the same thread, and never twice in a row.
static func hush(on: bool) -> void:
	if on:
		_printing.lock()
	Engine.print_to_stdout = not on
	if not on:
		_printing.unlock()


static func _add(entry: Array) -> void:
	_mutex.lock()
	_lines.append(entry)
	_mutex.unlock()
	_posted.post()


static func _write() -> void:
	var frames: FileAccess
	while true:
		_posted.wait()
		_mutex.lock()
		var entry: Array = _lines.pop_front()
		_mutex.unlock()
		if entry.is_empty():
			return
		_at = entry[0]
		if entry[2] and frames == null:
			DirAccess.make_dir_recursive_absolute(_frames.get_base_dir())
			frames = FileAccess.open(_frames, FileAccess.WRITE)
			if frames:
				_print(FRAMES_ARE + _frames.get_file())
		if entry[2] and frames:
			frames.store_line(entry[1])
			continue
		_print(entry[1])


static func _print(text: String) -> void:
	_printing.lock()
	print(text)
	_printing.unlock()
