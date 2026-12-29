extends RefCounted
## An MCP client on the stream that tools/frame.sh forwards, for tests in the same process.
## It waits for an answer without a limit, since how long one takes is up to the machine. A test asks
## every frame whether the game still gets anywhere (stuck) and ends the run if not, so no line after
## a wait has to do without an answer.

const U := preload("res://tests/util.gd")
const SAME := 1000        # ticks from one question to the next at most (stuck): a sound run needs up to 300
const WHOLE := 20000      # and in all: 2300
var tree: SceneTree
var socket: StreamPeerTCP
var serial := 0
var asked := "nothing"    # the last question
var ticks := 0
var ticked := 0           # Time.get_ticks_msec() of the last one


func _init(scene_tree: SceneTree) -> void:
	tree = scene_tree


## For the test's _process, every frame. What it waits for takes a number of frames, such as a step,
## or a time, such as the quarter of a second between two looks at the headset (views.gd). So count
## the frames, but no more of them than a headset shows: a slow machine gets as many as elsewhere,
## and a fast one as much time. (Frames that are paced need only U.stuck: openxr_smoke.gd.)
## progress: how far the game is, where one question takes long. whole: for a test that asks for more.
func stuck(progress := "", whole := WHOLE) -> bool:
	var now := Time.get_ticks_msec()
	if now - ticked < 1000.0 / 60.0:
		return false
	ticked = now
	ticks += 1
	return U.stuck(ticks, asked + progress, SAME, whole)


func open(port: int) -> Dictionary:
	socket = StreamPeerTCP.new()
	socket.connect_to_host("127.0.0.1", port)
	for i in 60:
		socket.poll()
		if socket.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			break
		await tree.process_frame
	socket.set_no_delay(true)
	var init := await rpc("initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}})
	send({"method": "notifications/initialized"})
	return init


func send(message: Dictionary) -> void:
	socket.put_data((JSON.stringify(message.merged({"jsonrpc": "2.0"})) + "\n").to_utf8_buffer())


## Send now, read later: something can happen to the headset in between.
func begin(method: String, params := {}) -> void:
	serial += 1
	asked = "call %d, %s %s" % [serial, params.get("name", method), JSON.stringify(params.get("arguments", {})).left(120)]
	send({"id": serial, "method": method, "params": params})


func reply(method: String) -> Dictionary:
	var bytes := PackedByteArray()
	while bytes.is_empty() or bytes[-1] != 10:
		await tree.process_frame
		socket.poll()
		var n := socket.get_available_bytes()
		if n:
			bytes.append_array(socket.get_data(n)[1])
	var response: Dictionary = JSON.parse_string(bytes.get_string_from_utf8())
	U.check("response to %s" % method, response.id == serial and response.jsonrpc == "2.0")
	if method == "tools/call" and response.has("result") and not response.result.get("isError", false):
		response.result.data = JSON.parse_string(response.result.content[0].text)
	return response


func rpc(method: String, params := {}) -> Dictionary:
	begin(method, params)
	return await reply(method)


func call_tool(tool: String, args := {}) -> Dictionary:
	return await rpc("tools/call", {"name": tool, "arguments": args})


func close() -> void:
	socket.disconnect_from_host()
