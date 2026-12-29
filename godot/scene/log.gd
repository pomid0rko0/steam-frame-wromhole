extends Logger
## Correlate game messages with frames by monotonic time. The logger can be called from
## any thread. Keep only the running session and never expose an arbitrary file reader.

var mutex := Mutex.new()
var lines: Array = []


func _log_message(message: String, error: bool) -> void:
	var line := {"us": Journal.time_us(), "error": error, "text": message.strip_edges().left(2048)}
	mutex.lock()
	# In order of time, which recent() searches by. The journal's thread writes a line later than
	# it was said, and an error from another thread may have come in between.
	var at := lines.size()
	while at > 0 and lines[at - 1].us > line.us:
		at -= 1
	lines.insert(at, line)
	if lines.size() > 4096:
		lines.pop_front()
	mutex.unlock()


func _log_error(_function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, _error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	_log_message("%s:%d %s %s" % [file, line, code, rationale], true)


## The newest lines, or those within radius of us. older: some before them were left out.
func recent(limit: int, us: int, radius: int) -> Dictionary:
	var before := func(line: Dictionary, t: int) -> bool: return line.us < t
	mutex.lock()
	var end := lines.bsearch_custom(us + radius + 1, before) if us else lines.size()
	var start := lines.bsearch_custom(us - radius, before) if us else 0
	var result := {"older": end - start > limit, "lines": lines.slice(maxi(start, end - limit), end)}
	mutex.unlock()
	return result
