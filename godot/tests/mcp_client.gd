extends RefCounted
## An MCP client on the stream that tools/frame.sh forwards, for tests in the same process.

const U := preload("res://tests/util.gd")
const PATIENCE_MS := 150_000
var tree: SceneTree
var socket: StreamPeerTCP
var serial := 0


func _init(scene_tree: SceneTree) -> void:
	tree = scene_tree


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
	send({"id": serial, "method": method, "params": params})


## {} if nothing comes.
func reply(method: String) -> Dictionary:
	var bytes := PackedByteArray()
	# Frames are not a clock here. With nothing to draw or present, hundreds pass while a
	# worker encodes the pictures. Nor is the time: a step of 150 frames took over 15 s on one of
	# GitHub's machines. This only ends a test whose answer is lost.
	var until := Time.get_ticks_msec() + PATIENCE_MS
	while Time.get_ticks_msec() < until:
		await tree.process_frame
		socket.poll()
		var n := socket.get_available_bytes()
		if n:
			bytes.append_array(socket.get_data(n)[1])
			if bytes[-1] == 10:
				var response: Dictionary = JSON.parse_string(bytes.get_string_from_utf8())
				U.check("response to %s" % method, response.id == serial and response.jsonrpc == "2.0")
				if method == "tools/call" and response.has("result") and not response.result.get("isError", false):
					response.result.data = JSON.parse_string(response.result.content[0].text)
				return response
	U.check("reply to " + method, false)
	return {}


func rpc(method: String, params := {}) -> Dictionary:
	begin(method, params)
	return await reply(method)


func call_tool(tool: String, args := {}) -> Dictionary:
	return await rpc("tools/call", {"name": tool, "arguments": args})


func close() -> void:
	socket.disconnect_from_host()
