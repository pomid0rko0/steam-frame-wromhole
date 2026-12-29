extends SceneTree
## The scene history (scene/history.gd) gives back every frame as it was, whether it is still a row or
## packed, and holds all of them in the memory taken for it at the start.
##   godot --path . --resolution 64x64 --fixed-fps 144 -s res://tests/history_test.gd

const U := preload("res://tests/util.gd")
const Server := preload("res://scene/mcp.gd")
const History := Server.History
const Codec := History.Codec
const Frame := Server.Frame
const REST := 100       # frames recorded with toys at rest
const BUSY := 100       # and at each of LIFTS with every toy there may be in the throat, its length held
const LIFTS := [5.0, -1.5, 1.0]    # m
const NOISE := 0.002    # m and rad of every tracked pose, several times that of a real tracker
var main: Main
var hmd
var hands: Array[XRControllerTracker] = []
var server: Server
var history: History
var live := {}          # number -> the frame itself
var was := {}           # and its bytes when it was recorded, all but the timing
var frames := 0


## A history whose thread does not get to its work.
class Slow extends History:
	var held := true

	func _turn() -> void:
		while held and OS.get_thread_caller_id() != OS.get_main_thread_id():
			OS.delay_usec(100)
		super()


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(64, 64))
	hands = [U.controller(&"left_hand"), U.controller(&"right_hand")]
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	RenderingServer.frame_pre_draw.connect(_pace)
	_run()


## As OpenXR paces them: the toys step for the next frame once this one is recorded (Main._drawn).
func _pace() -> void:
	if main.rate.trace.current:
		main.rate.trace.current.paced_ns = roundi(1e9 / 144.0)


## After an error the script goes no further.
func _process(_delta: float) -> bool:
	frames += 1
	if U.stuck(frames, "", 3000, 3000):
		U.finish(self)
	return false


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
	was[f.number] = var_to_bytes(Codec.encode(f))


## Record so many frames, with busy the length held. A look at any of them meanwhile finds it as it was.
func _record(count: int, busy: bool, what: String) -> void:
	var wrong := []
	for t in count:
		if busy:
			hands[0].set_input(&"dpad_right", true)
			hmd.head = Transform3D(Basis(Vector3.UP, 0.3 * sin(t * 0.05)) * Basis.from_euler(_noise()), Vector3(0.0, 1.64, 0.0) + _noise())
			hmd.gaze = (Vector3(0.2 * sin(t * 0.02), 0.0, -1.0) + 5.0 * _noise()).normalized()
			for h in hands:
				for pose in [&"grip", &"aim"]:
					h.set_pose(pose, Transform3D(Basis.from_euler(_noise()), Vector3(0.1, 1.2 + 0.05 * sin(t * 0.03), -0.4) + _noise()),
							Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		await process_frame
		_keep(server.current)
		for n: int in [randi_range(live.keys()[0], history.last), randi_range(maxi(live.keys()[0], history.last - 60), history.last)]:
			if not _same(history.frame(n), n):
				wrong.append(n)
	hands[0].set_input(&"dpad_right", false)
	U.check("any frame while recording, %s" % what, wrong.is_empty(), "wrong: %s" % [wrong.slice(0, 5)])


## Whether f is frame n to the last bit, with what state tells of it.
func _same(f: Frame, n: int) -> bool:
	return var_to_bytes(Codec.encode(f)) == was[n] \
			and JSON.stringify(f.describe(), "", false, true) == JSON.stringify(live[n].describe(), "", false, true)


func _bytes(f: Frame) -> PackedByteArray:
	return Codec.whole(var_to_bytes(Codec.encode(f)), Frame.measured(f.timing))


## As long as a frame lasts, for the thread's part of it.
func _soon(h: History) -> void:
	for i in 100:
		if h._done.try_wait():
			h._done.post()
			return
		OS.delay_usec(20)


## Until all the frames there may be in blocks are.
func _wait_for(h: History) -> void:
	while h._busy:
		OS.delay_usec(50)
		h._hand_over()


## Bytes of the frames that are packed, per frame.
func _packed(from: int, end: int) -> float:
	var blocks := history._blocks.filter(func(b): return b.first >= from and b.first + History.BLOCK - 1 <= end)
	return blocks.reduce(func(sum, b): return sum + b.data.size(), 0.0) / blocks.size() / History.BLOCK


## The next frame of a long play made of the busy ones.
func _again(h: History, some: Array) -> Frame:
	var n := h.last + 1
	var f: Frame = some[n % some.size()]
	f.number = n
	f.parent = n - 1
	f.updates = h._updates + 1
	f.events = [{"id": "x", "kind": "ball", "action": "created", "reason": "spawn"}] if n % 1000 == 0 else []
	return f


func _run() -> void:
	_values()
	await main.ready
	server = Server.new(main, "test", 0)
	main.add_child(server)
	history = server.history
	while history.last < 150:
		await process_frame
	var calm := history.last + 1
	await _record(REST, false, "at rest")
	var busy := []
	main.hands.beam = true
	for lift: float in LIFTS:
		U.fill_throat(main, lift)
		busy.append(history.last + 1)
		await _record(BUSY, true, "all toys in the throat at %.1f m, its length held" % lift)
		U.check("... every toy there may be, the length changing", live[history.last].bodies.size() == BallWorld.MAX_BALLS + BallWorld.MAX_CUBES
				and live[history.last].settings.length_m > live[busy[-1]].settings.length_m + 0.1)

	# all of them, as a client gets them
	var numbers := range(calm, history.last + 1)
	var reading := history.read(numbers)
	WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(reading.open))
	var wrong := numbers.filter(func(n: int) -> bool: return not _same(reading.next(), n))
	U.check("every frame, packed and not", wrong.is_empty() and reading.blocks.size() > 10 and reading.rest.size() > FrameTrace.WAIT
			and reading.rest[-1][0] is Array and reading.rest[0][0] is PackedByteArray,
			"%d blocks, %d not in one, wrong: %s" % [reading.blocks.size(), reading.rest.size(), wrong.slice(0, 5)])
	var timed: Array = range(busy[0], history._blocks[-1].first).map(history.frame)
	U.check("the GPU's time, some draws late, is in the packed frames", timed.all(func(f: Frame) -> bool: return f.timing.gpu_ms != null and f.timing.next_us != null))
	var kept := history.frame(calm)
	kept.restore(main)
	main.hands.list[1].hist.append("changed")
	main.toys.world.balls[0].l += 1.0
	U.check("what is made of a restored frame does not change it", _same(kept, calm) and _same(history.frame(calm), calm))

	var rest := _packed(calm, calm + REST - 1)
	var heavy := busy.map(func(n: int) -> float: return _packed(n, n + BUSY - 1))
	U.check("a frame takes what is new in it", rest < 0.15 * heavy.min() and heavy.max() < History.FRAME_BYTES,
			"%.0f bytes at rest; in the throat %s" % [rest, heavy.map(roundi)])

	# As long as a play may be, all of it before the next draw. So no timing is still to come.
	main.rate.trace.flush()
	var heaviest: int = busy[heavy.find(heavy.max())]
	var some := range(heaviest, heaviest + BUSY).map(func(n: int) -> Frame: return live[n])
	var held := history.read([history.last - 100, history.last])
	var expected := [live[history.last - 100], live[history.last]].map(_bytes)
	var gone := history.last
	var before := OS.get_static_memory_usage()
	var most := 0
	var rows := 0           # the most of them at any time
	for i in 2 * History.CAPACITY:
		if i % History.BLOCK == 0:
			_wait_for(history)
		history.add(_again(history, some))
		_soon(history)
		rows = maxi(rows, history._rows.size() + history._spent.size())
		most = maxi(most, OS.get_static_memory_usage() - before)
	U.check("the memory taken at the start holds a history of the heaviest frames", most < History.CAPACITY * History.FRAME_BYTES, "%.1f MB of %.1f" % [most / 1048576.0, History.CAPACITY * History.FRAME_BYTES / 1048576.0])
	U.check("... and a frame's values live two frames, in the near cache", rows <= 3, "%d at a time" % rows)
	U.check("it has the last of them", history.first() == history.last - History.CAPACITY + 1 and history.has(history.first()) and not history.has(history.first() - 1)
			and [history.first(), history.last - 5000, history.last].all(func(n: int) -> bool: return history.frame(n).number == n))
	var told := history.events(history.first(), history.last)
	U.check("... with their events", told.size() == History.CAPACITY / 1000 and told.all(func(e: Dictionary) -> bool: return e.frame % 1000 == 0 and e.id == "x")
			and history._events.size() <= told.size() + 1 and history.events(told[1].frame, told[2].frame) == told.slice(1, 3))
	var late := _again(history, some)
	history.add(late)
	late.events.append({"id": "late", "kind": "ball", "action": "created", "reason": "spawn"})
	U.check("... also what happens after the draw, before the next step begins another list", history.events(late.number, late.number).size() == 1
			and history.frame(late.number).events.size() == 1)
	held.open()
	U.check("who holds a frame reads it long after it has gone", not history.has(gone) and expected.all(func(bytes: PackedByteArray) -> bool:
			return _bytes(held.next()) == bytes))

	# The thread does not get to its work for a while.
	var slow := Slow.new(main.rate.trace)
	for i in 200:
		slow.add(_again(slow, some))
	U.check("while the thread is held up no frame is lost, and the main thread does not do its work", slow._rows.size() == 200 and slow._turned.is_empty() and slow._bytes.is_empty()
			and range(1, 201).all(func(n: int) -> bool: return slow.frame(n).number == n), "%d rows" % slow._rows.size())
	slow.held = false
	var at_once := 0        # rows freed in one frame
	for i in 200:
		var had := slow._rows.size() + slow._spent.size()
		_wait_for(slow)
		slow.add(_again(slow, some))
		at_once = maxi(at_once, had + 1 - slow._rows.size() - slow._spent.size())
	U.check("... and then it catches up", slow._rows.size() + slow._spent.size() <= 3 and slow._times.size() < 3 * History.BLOCK and slow.frame(1).number == 1,
			"%d rows, %d to free, %d in no block" % [slow._rows.size(), slow._spent.size(), slow._times.size()])
	U.check("... without giving them back all at once", at_once <= 12, "%d rows at once" % at_once)
	var bare := _again(slow, some)
	bare.bodies = []
	slow.add(bare)
	slow.add(_again(slow, some))
	U.check("who had which toy", slow.lacks("none", 1, slow.last) == 1 and slow.lacks(live[heaviest].bodies[0].id, 1, slow.last) == slow.last - 1
			and slow.lacks(live[heaviest].bodies[0].id, 1, slow.last - 2) == 0 and slow.lacks(live[heaviest].bodies[0].id, slow.last, slow.last) == 0)
	var empty := Slow.new(main.rate.trace)
	bare = _again(empty, some)
	bare.bodies = []
	empty.add(bare)
	U.check("... in a scene without toys nobody", empty.lacks("none", 1, 1) == 1)
	empty.close()
	var newest: History.Reading = slow.read(range(slow.last - 19, slow.last + 1))
	var held_rows := newest.rest.duplicate(true)
	newest.open()
	U.check("a worker leaves the rows it reads to the main thread", held_rows[-1][0] is Array and newest.rest == held_rows)
	_wait_for(slow)
	var row: Array = slow._rows[0]
	var same := row.duplicate(true)
	slow._turning = [row]
	slow._turn()
	U.check("... and so does the thread that turns them into bytes", slow._turning.size() == 1 and is_same(slow._turning[0], row) and row == same)
	slow._turning = []
	slow.close()
	U.finish(self)
