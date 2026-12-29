extends SceneTree
## The scene history keeps a minute of frames, about 30 KB each. Its memory has to be there before
## the game starts (Server._reserve). A heap that grows in play makes the kernel find huge pages in the middle
## of a frame. Without the reservation this scene grows by some 35 MB in 1000 frames.
##   godot --path . --fixed-fps 60 -s res://tests/memory_test.gd

const U := preload("res://tests/util.gd")
const Server := preload("res://scene/mcp.gd")
const SETTLE := 600         # frames until the shaders are compiled and the thrown toys are in the scene
const FRAMES := 1500
const GROWTH := 8.0         # MB: less than a quarter of what the history itself needs in that time
var main: Main
var hmd
var server: Server
var n := 0
var start := 0.0


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(64, 64))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


## MB of this process in memory.
func _resident() -> float:
	var status := FileAccess.open("/proc/self/status", FileAccess.READ).get_buffer(8192).get_string_from_utf8()
	return status.get_slice("VmRSS:", 1).get_slice("kB", 0).strip_edges().to_int() / 1024.0


func _process(_delta: float) -> bool:
	n += 1
	if n == 5:
		server = Server.new(main, "test", 0)
		main.add_child(server)
	if n == SETTLE:
		start = _resident()
	if n < SETTLE + FRAMES:
		return false
	var grown := _resident() - start
	U.check("every frame is in the history", server.history.last > FRAMES and start > 100.0, "%.0f MB resident" % start)
	U.check("the heap does not grow with it", grown < GROWTH, "%.1f MB in %d frames" % [grown, FRAMES])
	U.finish(self, hmd)
	return true
