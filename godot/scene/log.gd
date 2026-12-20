extends Logger
## Correlate game messages with frames by monotonic time. The logger can be called from
## any thread. Keep only the running session and never expose an arbitrary file reader.

var mutex := Mutex.new()
var lines: Array = []


func _log_message(message: String, error: bool) -> void:
	var line := {"us": Time.get_ticks_usec(), "error": error, "text": message.strip_edges().left(2048)}
	mutex.lock()
	lines.append(line)
	if lines.size() > 4096:
		lines.pop_front()
	mutex.unlock()


func _log_error(_function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, _error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	_log_message("%s:%d %s %s" % [file, line, code, rationale], true)


func recent(limit: int, us: int, radius: int) -> Array:
	var result := []
	mutex.lock()
	for i in range(lines.size() - 1, -1, -1):
		var line: Dictionary = lines[i]
		if us == 0 or absi(line.us - us) <= radius:
			result.append(line)
			if result.size() == limit:
				break
	mutex.unlock()
	result.reverse()
	return result
