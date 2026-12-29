extends SceneTree
## The scene history keeps a minute of frames, up to 2 KB each. Its memory has to be there before the
## game starts (History._reserve). A heap that grows in play makes the kernel find huge pages in the middle
## of a frame. Without the reservation it grows here by 6 MB.
##   godot --path . --fixed-fps 60 -s res://tests/memory_test.gd

const U := preload("res://tests/util.gd")
const Server := preload("res://scene/mcp.gd")
const History := Server.History
const SETTLE := 600         # frames until the shaders are compiled and the thrown toys are in the scene
const FRAMES := 900         # as they come, the toys on the move
const HEAP := 1.0           # MB the main thread's heap may grow
const GROWTH := 8.0         # and all of the process: each worker takes some 200 KB when it first packs frames
var main: Main
var hmd
var server: Server
var n := 0
var start := 0.0
var heap := 0.0
var some: Array[Server.Frame] = []


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(64, 64))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


## MB of this process in memory.
func _resident() -> float:
	var status := FileAccess.open("/proc/self/status", FileAccess.READ).get_buffer(8192).get_string_from_utf8()
	return status.get_slice("VmRSS:", 1).get_slice("kB", 0).strip_edges().to_int() / 1024.0


## MB of the main thread's heap, used or not.
func _heap() -> float:
	var maps := FileAccess.open("/proc/self/maps", FileAccess.READ)
	var sum := 0.0
	while true:
		var line := maps.get_line()
		if line == "":
			return sum / 1048576.0
		if line.ends_with("[heap]"):
			sum += line.get_slice(" ", 0).get_slice("-", 1).hex_to_int() - line.get_slice("-", 0).hex_to_int()
	return sum


## As long as a play may be, at once: the recorded frames over and over.
func _fill() -> void:
	main.rate.trace.flush()
	var history := server.history
	for i in History.CAPACITY:
		var f := some[i % some.size()]
		f.parent = history.last
		f.number = history.last + 1
		history.add(f)
		while history._rows.size() > 2 * History.BLOCK and not WorkerThreadPool.is_task_completed(history._task):
			OS.delay_usec(50)


func _process(_delta: float) -> bool:
	n += 1
	if n == 5:
		server = Server.new(main, "test", 0)
		main.add_child(server)
	if n < SETTLE:
		return false
	if n == SETTLE:
		start = _resident()
		heap = _heap()
	if n % 30 == 0:
		for b in main.toys.world.balls + main.toys.world.cubes:
			b.U += Vector4(0.0, 0.5, 0.5, 0.0)
			b.still = 0.0
	# A tracker is never still.
	hmd.head.origin = Vector3(randfn(0.0, 0.002), 1.64 + randfn(0.0, 0.002), randfn(0.0, 0.002))
	if n > SETTLE + FRAMES - 100:
		some.append(server.current)
	if n < SETTLE + FRAMES:
		return false
	U.check("every frame is in the history", server.history.last > FRAMES and start > 100.0 and heap > 10.0, "%.0f MB resident, %.0f of the heap" % [start, heap])
	U.check("the heap does not grow with it", _heap() - heap < HEAP, "%.1f MB in %d frames" % [_heap() - heap, FRAMES])
	_fill()
	var bytes: int = server.history._blocks.reduce(func(sum: int, b: History.Block) -> int: return sum + b.data.size(), 0)
	U.check("... until the history is full", _heap() - heap < HEAP and bytes > 5.0 * HEAP * 1048576.0, "%.1f MB, for %.1f of the history" % [_heap() - heap, bytes / 1048576.0])
	U.check("... nor does much of anything else", _resident() - start < GROWTH, "%.1f MB" % (_resident() - start))
	U.finish(self, hmd)
	return true
