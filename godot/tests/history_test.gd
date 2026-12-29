extends SceneTree
## The scene history (scene/history.gd) gives back every frame as it was, whether it is still a row or
## packed, and holds all of them in the memory taken for it at the start.
##   godot --path . --resolution 64x64 --fixed-fps 60 -s res://tests/history_test.gd

const U := preload("res://tests/util.gd")
const Server := preload("res://scene/mcp.gd")
const History := Server.History
const Codec := History.Codec
const Frame := Server.Frame
const REST := 100       # frames recorded with toys at rest
const BUSY := 200       # and with every toy there may be on the move
const NOISE := 0.002    # m and rad of every tracked pose, several times that of a real tracker
var main: Main
var hmd
var hands: Array[XRControllerTracker] = []
var server: Server
var history: History
var live := {}          # number -> the frame itself
var was := {}           # and its bytes when it was recorded, all but the timing


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(64, 64))
	hands = [U.controller(&"left_hand"), U.controller(&"right_hand")]
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	_run()


func _finalize() -> void:
	U.unplug(hmd, hands)


## Each class of the state lists all its fields, in order. One field at a time differs from a new object's.
func _values() -> void:
	for what: Array in Frame.TYPES.map(func(t): return [t, Frame.fields(t)]) + [[Controls, Codec._input], [Controls.Hand, Codec._hand], [Frame, Codec._frame]]:
		var wrong := []
		for name: StringName in what[1]:
			var obj: RefCounted = what[0].new()
			obj.set(name, _other(obj, name))
			if obj.values() != what[1].map(obj.get) or obj.values().hash() == what[0].new().values().hash():
				wrong.append(name)
		U.check("values() of %s" % [what[1].slice(0, 3)], what[1].size() > 5 and wrong.is_empty(), "%d fields, wrong: %s" % [what[1].size(), wrong])


## Another value than the field has.
func _other(obj: RefCounted, name: StringName) -> Variant:
	var type: int = obj.get_property_list().filter(func(p): return p.name == name)[0].type
	match type:
		TYPE_BOOL: return not obj.get(name)
		TYPE_INT: return 7
		TYPE_FLOAT: return 7.5
		TYPE_STRING: return "seven"
		TYPE_STRING_NAME: return &"seven"
		TYPE_VECTOR2: return Vector2(7, 7)
		TYPE_VECTOR3: return Vector3(7, 7, 7)
		TYPE_VECTOR4: return Vector4(7, 7, 7, 7)
		TYPE_COLOR: return Color(0.7, 0.7, 0.7)
		TYPE_TRANSFORM3D: return Transform3D(Basis.IDENTITY, Vector3(7, 7, 7))
		TYPE_DICTIONARY: return {7: 7}
		TYPE_PACKED_FLOAT32_ARRAY: return PackedFloat32Array([7])
		TYPE_PACKED_VECTOR4_ARRAY: return PackedVector4Array([Vector4(7, 7, 7, 7)])
		TYPE_ARRAY:
			var list: Array = obj.get(name).duplicate()
			list.resize(7)
			return list
		TYPE_OBJECT:
			return {&"input": Controls.Hand, &"ball": BallWorld.Ball, &"held": BallWorld.Cube, &"aimed": BallWorld.Cube, &"pull": Hands.Pull, &"toy": BallWorld.Ball}[name].new()
	return 7        # a Variant


func _noise() -> Vector3:
	return Vector3(randfn(0.0, NOISE), randfn(0.0, NOISE), randfn(0.0, NOISE))


func _keep(f: Frame) -> void:
	live[f.number] = f
	was[f.number] = var_to_bytes(Codec.encode(f).slice(0, 6))


## Record so many frames. A look at any of them meanwhile finds it as it was.
func _record(count: int, busy: bool) -> void:
	var wrong := []
	for t in count:
		if busy:
			hmd.head = Transform3D(Basis(Vector3.UP, 0.3 * sin(t * 0.05)) * Basis.from_euler(_noise()), Vector3(0.0, 1.64, 0.0) + _noise())
			hmd.gaze = (Vector3(0.2 * sin(t * 0.02), 0.0, -1.0) + 5.0 * _noise()).normalized()
			for h in hands:
				for pose in [&"grip", &"aim"]:
					h.set_pose(pose, Transform3D(Basis.from_euler(_noise()), Vector3(0.1, 1.2 + 0.05 * sin(t * 0.03), -0.4) + _noise()),
							Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
			if t % 60 == 0:
				for b in main.toys.world.balls + main.toys.world.cubes:
					b.U += Vector4(0.0, 0.5, 0.5, 0.0)
					b.still = 0.0
		await process_frame
		_keep(server.current)
		for n: int in [randi_range(live.keys()[0], history.last), randi_range(maxi(live.keys()[0], history.last - 60), history.last)]:
			if not _same(history.frame(n), n):
				wrong.append(n)
	U.check("any frame while recording, %s" % ("all on the move" if busy else "at rest"), wrong.is_empty(), "wrong: %s" % [wrong.slice(0, 5)])


## Whether f is frame n to the last bit, with what state tells of it.
func _same(f: Frame, n: int) -> bool:
	return var_to_bytes(Codec.encode(f).slice(0, 6)) == was[n] \
			and JSON.stringify(f.describe(), "", false, true) == JSON.stringify(live[n].describe(), "", false, true)


func _wait_for_worker() -> void:
	while history._task >= 0 and not WorkerThreadPool.is_task_completed(history._task):
		OS.delay_usec(100)


## Bytes of the frames that are packed, per frame.
func _packed(from: int, end: int) -> float:
	var blocks := history._blocks.filter(func(b): return b.first >= from and b.first + History.BLOCK - 1 <= end)
	return blocks.reduce(func(sum, b): return sum + b.data.size(), 0.0) / blocks.size() / History.BLOCK


## Frame n of a long play made of the busy ones.
func _again(n: int, some: Array) -> Frame:
	var f: Frame = some[n % some.size()]
	f.number = n
	f.parent = n - 1
	f.updates = history._updates + 1
	f.events = [{"id": "x", "kind": "ball", "action": "created", "reason": "spawn"}] if n % 1000 == 0 else []
	return f


func _run() -> void:
	_values()
	await main.ready
	server = Server.new(main, "test", 0)
	main.add_child(server)
	history = server.history
	while history.last < 60:
		await process_frame
	var calm := history.last + 1
	await _record(REST, false)
	for h in hands:
		h.set_pose(&"grip", Transform3D(Basis.IDENTITY, Vector3(0.1, 1.2, -0.4)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for i in 40:
		hands[1].set_input(&"by_button", i % 2 == 0)
		hands[0].set_input(&"ax_button", i % 2 == 0)
		await process_frame
		_keep(server.current)
	var busy := history.last + 1
	await _record(BUSY, true)
	U.check("every toy there may be", live[history.last].bodies.size() == BallWorld.MAX_BALLS + BallWorld.MAX_CUBES)

	# all of them, as a client gets them
	var numbers := range(calm, history.last + 1)
	var reading := history.read(numbers)
	WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(reading.open))
	var wrong := numbers.filter(func(n: int) -> bool: return not _same(reading.next(), n))
	U.check("every frame, packed and not", wrong.is_empty() and reading.blocks.size() > 10 and reading.rows.size() > FrameTrace.WAIT,
			"%d blocks, %d rows, wrong: %s" % [reading.blocks.size(), reading.rows.size(), wrong.slice(0, 5)])
	var timed: Array = range(busy, history._blocks[-1].first).map(history.frame)
	U.check("the GPU's time, some draws late, is in the packed frames", timed.all(func(f: Frame) -> bool: return f.timing.gpu_ms != null and f.timing.next_us != null))
	var kept := history.frame(calm)
	kept.restore(main)
	main.hands.list[1].hist.append("changed")
	main.toys.world.balls[0].l += 1.0
	U.check("what is made of a restored frame does not change it", _same(kept, calm) and _same(history.frame(calm), calm))

	var rest := _packed(calm, calm + REST - 1)
	var moving := _packed(busy, busy + BUSY - 1)
	U.check("a frame takes what is new in it", rest < 0.15 * moving and moving < 0.8 * History.FRAME_BYTES, "%.0f bytes at rest, %.0f all on the move" % [rest, moving])

	# As long as a play may be, all of it before the next draw. So no timing is still to come.
	main.rate.trace.flush()
	var some := range(busy, busy + BUSY).map(func(n: int) -> Frame: return live[n])
	var held := history.read([history.last - 100, history.last])
	var expected := [live[history.last - 100], live[history.last]].map(func(f: Frame) -> PackedByteArray: return Codec.pack(Codec.encode(f)))
	var gone := history.last
	var before := OS.get_static_memory_usage()
	var most := 0
	var at_once := 0        # rows freed in one frame
	for i in 2 * History.CAPACITY:
		if i % History.BLOCK == 0:
			_wait_for_worker()
		var rows := history._rows.size() + history._spent.size()
		history.add(_again(history.last + 1, some))
		at_once = maxi(at_once, rows + 1 - history._rows.size() - history._spent.size())
		most = maxi(most, OS.get_static_memory_usage() - before)
	U.check("the memory taken at the start holds the busiest history", most < History.CAPACITY * History.FRAME_BYTES, "%.1f MB of %.1f" % [most / 1048576.0, History.CAPACITY * History.FRAME_BYTES / 1048576.0])
	U.check("... and is given back bit by bit", at_once <= 3, "%d rows at once" % at_once)
	U.check("it has the last of them", history.first() == history.last - History.CAPACITY + 1 and history.has(history.first()) and not history.has(history.first() - 1)
			and [history.first(), history.last - 5000, history.last].all(func(n: int) -> bool: return history.frame(n).number == n))
	U.check("... with their events", history.events.size() == History.CAPACITY / 1000 and history.events[0].frame >= history.first())
	held.open()
	U.check("who holds a frame reads it long after it has gone", not history.has(gone) and expected.all(func(bytes: PackedByteArray) -> bool:
			return Codec.pack(Codec.encode(held.next())) == bytes))

	# No worker has time for the history.
	var busy_pool := [true]
	var tasks := range(OS.get_processor_count()).map(func(_i: int) -> int: return WorkerThreadPool.add_task(func() -> void:
		while busy_pool[0]:
			OS.delay_usec(200)))
	for i in 200:
		history.add(_again(history.last + 1, some))
	var waiting := history._rows.size()
	var all := range(history.last - 199, history.last + 1)
	U.check("while no worker has the time, no frame is lost", waiting > 200 - History.BLOCK and all.all(func(n: int) -> bool: return history.frame(n).number == n), "%d rows" % waiting)
	busy_pool[0] = false
	tasks.map(WorkerThreadPool.wait_for_task_completion)
	for i in 200:
		_wait_for_worker()
		history.add(_again(history.last + 1, some))
	U.check("... and then it catches up", history._rows.size() + history._spent.size() < 3 * History.BLOCK and history.frame(all[0]).number == all[0],
			"%d rows, %d to free" % [history._rows.size(), history._spent.size()])
	U.finish(self)
