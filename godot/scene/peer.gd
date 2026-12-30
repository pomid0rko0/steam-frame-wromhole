extends RefCounted
## One MCP stdio stream (tools/frame.sh mcp). At most one outstanding call on the stream.
## Read and write without blocking the frame, including a client that stops reading in the
## middle of a pair of PNGs. Only finished values, never game objects, go to the worker.
## Someone may be wearing the headset. What takes long is gathered a little between draws.

const VERSIONS := ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
const LIMIT := 65536
## Main thread time for a long reply between two draws, or one piece of it if that takes longer. A frame
## at 144 Hz has 6900, and the wearer must not see that somebody reads the history.
const SLICE_US := 200
## A list stops at this many bytes, so that the model reads all of it. Codex 0.177 lets 48 000
## through: it cuts out the middle and reports a few tokens lost where half the rows are gone.
## Claude Code 2.1 allows 25 000 tokens, and history takes one per 1.7 bytes.
const WHOLE := 36000
var socket: StreamPeerTCP
var _in := PackedByteArray()
var _out: Array[PackedByteArray] = []    # small pieces: freeing one of several megabytes took up to 20 ms on a PC
var _at := 0            # sent of the first one
var _task := -1
var _initialized := false
var _id: Variant
var _piece: Callable    # does one piece of the call under way, false after the last
var _then: Callable     # takes what the worker has made of the call (work)
var _made: Variant
var gone := false       # the client. Read by its work, which then ends early
var bytes := 0          # of the list in that reply so far
var last_ms := Time.get_ticks_msec()
var ended := ""    # why the game took control back from this client


func _init(connection: StreamPeerTCP) -> void:
	socket = connection
	socket.set_no_delay(true)


func close() -> void:
	gone = true
	socket.disconnect_from_host()
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	# Only now: they alone may hold the object at whose method the worker was.
	_piece = Callable()
	_then = Callable()


## Always, whatever is under way: with anything unread a client that has gone still counts as connected.
func _read() -> bool:
	socket.poll()
	if socket.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	var n := socket.get_available_bytes()
	if n > 0:
		if _in.size() + n > LIMIT:
			return false
		var r := socket.get_data(n)
		if r[0] != OK:
			return false
		_in.append_array(r[1])
	return true


## spare_us: how long this draw may take for the call under way.
func poll(build: String, tools: Dictionary, call_tool: Callable, spare_us := SLICE_US) -> bool:
	gone = gone or not _read()
	# First the worker, even for a client that has gone. close() would wait for it, and a
	# pair of pictures takes it many frames.
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return true
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if gone:
		return false
	if _then.is_valid():
		var then := _then
		_then = Callable()
		then.call(_made)
		return true
	if not _out.is_empty():
		var w := socket.put_partial_data(_out[0].slice(_at, _at + 262144))
		if w[0] != OK:
			return false
		_at += w[1]
		if _at == _out[0].size():
			_out.pop_front()
			_at = 0
		if not _out.is_empty():
			return true
	if _piece.is_valid():
		_advance(spare_us)
		return true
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
				var schema: Dictionary = tools[p.name].inputSchema
				var error := _validate(args, schema, p.name)
				if error != "":
					_error(-32602, error)
					return
				for key in schema.properties:
					if schema.properties[key].has("default") and not args.has(key):
						args[key] = schema.properties[key].default
				last_ms = Time.get_ticks_msec()
				call_tool.call(self, p.name, args)
		_:
			_error(-32601, "Method not found")


## The same small JSON Schema vocabulary as tools/list. An extra field is a mistake,
## especially on a request to change one condition of an experiment. The model has to be
## able to correct the call from the message alone.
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
					return "%s: unknown field %s, expected %s" % [path, key, ", ".join(schema.properties.keys())]
				var error := _validate(v[key], schema.properties[key], path + "." + key)
				if error != "":
					return error
		"array":
			if not v is Array or v.size() < schema.minItems or v.size() > schema.maxItems:
				return "%s must be a list of %s items" % [path, str(schema.minItems) if schema.minItems == schema.maxItems
						else "%d to %d" % [schema.minItems, schema.maxItems]]
			for item in v:
				var error := _validate(item, schema.items, path + "[]")
				if error != "":
					return error
		"integer", "number":
			if not (v is float or v is int) or not is_finite(v) or v < schema.minimum or v > schema.maximum or (schema.type == "integer" and v != floorf(v)):
				return "%s must be %s from %s to %s" % [path, "an integer" if schema.type == "integer" else "a number",
						schema.minimum, schema.maximum]
		"boolean":
			if not v is bool:
				return path + " must be true or false"
		"string":
			if not v is String:
				return path + " must be a string"
			if schema.has("enum") and not v in schema.enum:
				return "%s must be one of %s" % [path, ", ".join(schema.enum)]
	return ""


func fail(message: String) -> void:
	_result({"isError": true, "content": [{"type": "text", "text": message}]})


## Call piece between draws until it returns false. By then it has answered or left that to others.
func gather(piece: Callable) -> void:
	bytes = 0
	_piece = piece


## job runs on a worker, and nothing else for this client meanwhile. Between two draws then gets what it
## returned. Without it the pieces go on.
func work(job: Callable, then := Callable()) -> void:
	_then = then
	_task = WorkerThreadPool.add_task(_work.bind(job), false, "scene: MCP call")


func _work(job: Callable) -> void:
	_made = job.call()


func _advance(spare_us: int) -> void:
	var start := Time.get_ticks_usec()
	var before := start
	while _piece.call():
		# Not another one, if it would be over the time taking as long as this.
		var now := Time.get_ticks_usec()
		if _task >= 0 or now - start + now - before >= spare_us:
			return
		before = now
	_piece = Callable()


## Whether the list in this reply has room for the entry.
func fits(entry: Dictionary) -> bool:
	bytes += JSON.stringify(entry, "", false).to_utf8_buffer().size() + 1
	return bytes <= WHOLE


## No structuredContent: Codex 0.177 then drops content, the pictures of eyes included.
## pair: each picture's PNG as pieces of base64.
func answer(data: Dictionary, pair := []) -> void:
	_send({"jsonrpc": "2.0", "id": _id}, data, pair)


func _result(value: Dictionary) -> void:
	_send({"jsonrpc": "2.0", "id": _id, "result": value})


func _error(code: int, message: String) -> void:
	_send({"jsonrpc": "2.0", "id": _id, "error": {"code": code, "message": message}})


func _send(reply: Dictionary, data: Variant = null, pair := []) -> void:
	_id = null
	_task = WorkerThreadPool.add_task(_encode.bind(reply, data, pair), false, "scene: MCP response")


func _encode(reply: Dictionary, data: Variant, pair: Array) -> void:
	if data != null:
		reply.result = {"content": [{"type": "text", "text": JSON.stringify(data, "", false)}]}
	var json := JSON.stringify(reply, "", false) + "\n"
	if pair.is_empty():
		_out = [json.to_utf8_buffer()]
		return
	# The pictures go behind the text, before "]}}\n". A string of them would take four bytes a character.
	var out: Array[PackedByteArray] = [json.left(-4).to_utf8_buffer()]
	for png: Array[PackedByteArray] in pair:
		out[-1].append_array(',{"type":"image","mimeType":"image/png","data":"'.to_ascii_buffer())
		out.append_array(png)
		out.append('"}'.to_ascii_buffer())
	out[-1].append_array("]}}\n".to_ascii_buffer())
	_out = out
