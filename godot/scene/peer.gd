extends RefCounted
## One MCP stdio stream (tools/frame.sh mcp). At most one outstanding call on the stream.
## Read and write without blocking the frame, including a client that stops reading in the
## middle of a pair of PNGs. Only finished values, never game objects, go to the worker.

const VERSIONS := ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
const LIMIT := 65536
var socket: StreamPeerTCP
var _in := PackedByteArray()
var _out := PackedByteArray()
var _at := 0
var _task := -1
var _initialized := false
var _id: Variant
var last_ms := Time.get_ticks_msec()
var ended := ""    # why the game took control back from this client


func _init(connection: StreamPeerTCP) -> void:
	socket = connection
	socket.set_no_delay(true)


func close() -> void:
	socket.disconnect_from_host()
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func poll(build: String, tools: Dictionary, call_tool: Callable) -> bool:
	socket.poll()
	if socket.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return true
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if _at < _out.size():
		var w := socket.put_partial_data(_out.slice(_at, _at + 262144))
		if w[0] != OK:
			return false
		_at += w[1]
		if _at < _out.size():
			return true
		_out = PackedByteArray()
		_at = 0
	var n := socket.get_available_bytes()
	if n > 0:
		if _in.size() + n > LIMIT:
			return false
		var r := socket.get_data(n)
		if r[0] != OK:
			return false
		_in.append_array(r[1])
	if _id == null and not _in.is_empty():
		var end := _in.find(10)
		if end >= 0:
			var line := _in.slice(0, end).get_string_from_utf8()
			_in = _in.slice(end + 1)
			_handle(line, build, tools, call_tool)
	return true


func _handle(line: String, build: String, tools: Dictionary, call_tool: Callable) -> void:
	var json := JSON.new()
	if json.parse(line) != OK:
		_error(-32700, "Invalid JSON")
		return
	var req: Variant = json.data
	if not req is Dictionary or req.get("jsonrpc") != "2.0" or not req.get("method") is String:
		_error(-32600, "Invalid request")
		return
	if not req.has("id"):
		return    # notifications never have a response
	_id = req.id
	if _id is float and is_finite(_id) and floorf(_id) == _id:
		_id = int(_id)
	if not (_id is String or _id is int):
		_id = null
		_error(-32600, "Expected string or integer ID")
		return
	var p: Variant = req.get("params", {})
	if not p is Dictionary:
		_error(-32602, "Expected named parameters")
		return
	match req.method:
		"initialize":
			if not p.get("protocolVersion") is String:
				_error(-32602, "Missing protocolVersion")
				return
			_initialized = true
			_result({"protocolVersion": p.protocolVersion if p.protocolVersion in VERSIONS else VERSIONS[0],
					"capabilities": {"tools": {}}, "serverInfo": {"name": "Wormhole VR", "version": build},
					"instructions": "Read the live scene first. Only take control with the owner's explicit permission and the headset unworn. Release when done."})
		"ping":
			_result({})
		"tools/list", "tools/call":
			if not _initialized:
				_error(-32600, "Initialize first")
			elif req.method == "tools/list":
				_result({"tools": tools.values()})
			elif not p.get("name") is String or not tools.has(p.name):
				_error(-32602, "Unknown tool")
			else:
				var args: Variant = p.get("arguments", {})
				var error := _validate(args, tools[p.name].inputSchema, p.name)
				if error != "":
					_error(-32602, error)
					return
				last_ms = Time.get_ticks_msec()
				call_tool.call(self, p.name, args)
		_:
			_error(-32601, "Method not found")


## The same small JSON Schema vocabulary as tools/list. An extra field is a mistake,
## especially on a request to change one condition of an experiment.
static func _validate(v: Variant, schema: Dictionary, path: String) -> String:
	match schema.type:
		"object":
			if not v is Dictionary:
				return path + " must be an object"
			for field in schema.get("required", []):
				if not v.has(field):
					return path + " needs " + field
			for key in v:
				if not schema.properties.has(key):
					return path + ": unknown field " + key
				var error := _validate(v[key], schema.properties[key], path + "." + key)
				if error != "":
					return error
		"array":
			if not v is Array or v.size() < schema.minItems or v.size() > schema.maxItems:
				return path + " has the wrong length"
			for item in v:
				var error := _validate(item, schema.items, path + "[]")
				if error != "":
					return error
		"integer", "number":
			if not (v is float or v is int) or not is_finite(v) or v < schema.minimum or v > schema.maximum or (schema.type == "integer" and v != floorf(v)):
				return path + " is outside its numeric range"
		"boolean":
			if not v is bool:
				return path + " must be boolean"
		"string":
			if not v is String or (schema.has("enum") and not v in schema.enum):
				return path + " is not an allowed string"
	return ""


func fail(message: String) -> void:
	_result({"isError": true, "content": [{"type": "text", "text": message}]})


func answer(data: Dictionary, pair := []) -> void:
	var content := [{"type": "text", "text": JSON.stringify(data, "", false)}]
	for png in pair:
		content.append({"type": "image", "mimeType": "image/png", "data": png})
	_result({"content": content, "structuredContent": data})


func _result(value: Dictionary) -> void:
	_send({"jsonrpc": "2.0", "id": _id, "result": value})


func _error(code: int, message: String) -> void:
	_send({"jsonrpc": "2.0", "id": _id, "error": {"code": code, "message": message}})


func _send(reply: Dictionary) -> void:
	_id = null
	_task = WorkerThreadPool.add_task(_encode.bind(reply), false, "scene: MCP response")


func _encode(reply: Dictionary) -> void:
	_out = (JSON.stringify(reply, "", false) + "\n").to_utf8_buffer()
