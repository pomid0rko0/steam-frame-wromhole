extends RefCounted
## The last CAPACITY recorded frames. Most of a frame is what the one before had: settings, the menu's
## rows, toys at rest, every name and type. As objects they took 20 to 53 KB each. So a thread turns each
## into the bytes it has in an episode's file (codec.gd) and compresses BLOCK of them together, where a
## frame costs what is new in it: 0.2 to 4 KB.
##
## A frame's values are some 300 pieces of memory. The thread gets them right after the next frame, and
## the one after that frees them. Kept until there are BLOCK of them, they would be out of the nearest
## cache by then, and the main thread would wait for the memory a thousand times a frame: 0.1 ms on the
## Frame, though it runs fewer instructions.
## The thread is the history's own. The first block takes over a megabyte that a thread then keeps, and
## in the pool each of them would come to it sooner or later, in the middle of play.
##
## This thread or a worker must not copy or free the game's values, nor ask an object for them. Godot
## keeps each Transform3D and Projection in a pool of all threads and looks up the object of each Callable
## in a list of them, behind locks that spin. A worker that loses its core in there holds the main thread
## up until it gets it back: 12 ms on a busy PC. So it leaves the rows it gets as they are: var_to_bytes
## reads them in place, the main thread frees them. The game replaces what they share with it, it never
## changes that.

const Codec := preload("res://scene/codec.gd")
const Frame := preload("res://scene/frame.gd")
const CAPACITY := preload("res://scene/tools.gd").HISTORY
const BLOCK := 24               # frames. More hardly take less, but reading one of them unpacks all
const FRAME_BYTES := 5 << 10    # the heaviest frame known (tests/history_test.gd), 4.2 KB, and the heap's own needs


## Never changes, so a worker may read it while the history drops it.
class Block:
	var first: int
	var data: PackedByteArray       # compressed: each frame as Codec.pack makes it
	var size: int                   # uncompressed

	func _init(p_first: int, p_data: PackedByteArray, p_size: int) -> void:
		first = p_first
		data = p_data
		size = p_size

	## Those of these frames that are here, as Codec.pack made them. numbers: in order.
	func read(numbers: Array) -> Array[PackedByteArray]:
		var out: Array[PackedByteArray] = []
		var i := numbers.bsearch(first)
		if i == numbers.size() or numbers[i] >= first + BLOCK:
			return out
		var all := data.decompress(size, FileAccess.COMPRESSION_ZSTD)
		var at := 0
		for n in range(first, first + BLOCK):
			var end := at + 4 + all.decode_u32(at)
			if i < numbers.size() and n == numbers[i]:
				out.append(all.slice(at, end))
				i += 1
			at = end
		return out


## Some frames to read one by one, whatever the game records and drops meanwhile.
class Reading:
	var numbers: Array              # of the frames, in order
	var blocks: Array[Block] = []   # with the first of them
	var rest: Array                 # the others: [bytes or still a row, timing as plain values] each
	var _packed: Array[PackedByteArray] = []

	## Before the first of them, on a worker if someone may be wearing the headset.
	func open() -> void:
		for block in blocks:
			_packed.append_array(block.read(numbers))
		_packed.append_array(loose())
		_packed.reverse()

	## Those in no block, as Block.read gives the others.
	func loose() -> Array[PackedByteArray]:
		var out: Array[PackedByteArray] = []
		for r: Array in rest:
			out.append(Codec.whole(r[0] if r[0] is PackedByteArray else var_to_bytes(r[0]), r[1]))
		return out

	func next() -> Frame:
		return Codec.unpack(_packed.pop_back())


var last := 0
var _events := []               # [frame, its time, its list of events] where there are any, and the last frame
var _toys := []                 # [frame, the ids of the toys from it on, until the next of these]
var _bodies := []               # of the last frame
var _breaks := []               # [frame, whether it goes on from another than the one before, or steps are missing]
var _updates := 0               # of the last frame
var _rows := []                 # the newest frames (Codec.encode)
var _bytes: Array[PackedByteArray] = []    # those before them
var _blocks: Array[Block] = []  # and before those
var _times := []                # the timing of all that are in no block, from the first of _bytes on
var _timed := 0                 # how many of these are complete and plain values
var _spent := []                # rows nobody needs. If the thread was held up they are many, and freed bit by bit
var _trace: FrameTrace
var _thread := Thread.new()
var _given := Semaphore.new()   # what follows is the thread's until _done
var _done := Semaphore.new()
var _busy := false
var _turning := []              # the first of _rows. Held here, so that the thread is never the last to let one go
var _turned: Array[PackedByteArray] = []   # they as bytes
var _packing: Array[PackedByteArray] = []  # the first BLOCK of _bytes, if there are so many with their timing
var _packing_times := []
var _made: PackedByteArray      # they compressed
var _made_size := 0
var _top: PackedByteArray       # _reserve


func _init(trace: FrameTrace) -> void:
	_trace = trace
	_reserve(CAPACITY * FRAME_BYTES)
	_thread.start(_work)


## Take the memory of a full history now, while the app starts. Otherwise the heap grows in play, 2 MB at
## a time. SteamOS backs each such step with one huge page, and to find it the kernel may first have to
## move other pages, in the middle of a frame: up to 12 ms of the main thread.
## glibc keeps freed memory unless it is at the top of the heap, so the last block stays. It takes
## a block from the heap only below its mmap threshold, which rises to the size of the largest
## one freed (mallopt(3)). Another allocator would just lose the effect.
func _reserve(bytes: int) -> void:
	var block := 2 << 20
	var larger := PackedByteArray()
	larger.resize(2 * block)
	larger = PackedByteArray()
	var blocks: Array[PackedByteArray] = []
	for i in ceili(float(bytes) / block) + 1:
		blocks.append(PackedByteArray())
		blocks[-1].resize(block)      # writes zeros, so every page is really there
	_top = blocks[-1]


## Before it goes, or its thread would never end.
func close() -> void:
	if _busy:
		_done.wait()
		_busy = false
	_given.post()
	_thread.wait_to_finish()


func first() -> int:
	return maxi(1, last - CAPACITY + 1)


func has(n: int) -> bool:
	return n >= first() and n <= last


## The next frame, numbered last + 1.
func add(f: Frame) -> void:
	if f.parent != last or f.updates != _updates + 1:
		_breaks.append([f.number, f.parent != last])
	if f.bodies != _bodies or _toys.is_empty():
		_toys.append([f.number, f.bodies.map(f.object_id)])
	_bodies = f.bodies
	# The scene may add to a list until the next step begins another (Main.advance). So what is empty goes only now.
	if _events and _events[-1][2].is_empty():
		_events.pop_back()
	_events.append([f.number, f.us, f.events])
	last = f.number
	_updates = f.updates
	_rows.append(Codec.encode(f))
	_times.append(f.timing)
	_hand_over()
	_spent.resize(maxi(_spent.size() - 2 - _spent.size() / BLOCK, 0))
	while _blocks and _blocks[0].first + BLOCK <= first():
		_blocks.pop_front()
	while _events[0][0] < first():
		_events.pop_front()
	while _toys.size() > 1 and _toys[1][0] <= first():
		_toys.pop_front()
	while _breaks and _breaks[0][0] <= first():
		_breaks.pop_front()


## Take what the thread has made and give it the next. While it does not get to its work, frames stay rows.
func _hand_over() -> void:
	# The GPU's part of a timing comes some draws late.
	while _timed < _times.size() and not _trace.recent.has(_times[_timed]):
		_times[_timed] = Frame.measured(_times[_timed])
		_timed += 1
	if _busy and _done.try_wait():
		_busy = false
		if not _packing.is_empty():
			# A copy, as _reserve has taken the memory for the main thread's heap. Each thread has its own.
			var data := PackedByteArray()
			data.append_array(_made)
			_blocks.append(Block.new(last - _times.size() + 1, data, _made_size))
			_made = PackedByteArray()
			_packing = []
			_bytes = _bytes.slice(BLOCK)
			_times = _times.slice(BLOCK)
			_timed -= BLOCK
		_bytes.append_array(_turned)
		_rows = _rows.slice(_turning.size())
		_spent.append_array(_turning)
		_turning = []
	if not _busy:
		# Not the last one: until the next step begins, the scene may add to its events.
		_turning = _rows.slice(0, -1)
		if _timed >= BLOCK and _bytes.size() >= BLOCK:
			_packing = _bytes.slice(0, BLOCK)
			_packing_times = _times.slice(0, BLOCK)
		if _turning or _packing:
			_busy = true
			_given.post()


func _work() -> void:
	while true:
		_given.wait()
		if not _busy:
			return
		_turn()
		_done.post()


func _turn() -> void:
	_turned = []
	for row: Array in _turning:
		_turned.append(var_to_bytes(row))
	if _packing.is_empty():
		return
	var all := PackedByteArray()
	for i in BLOCK:
		all.append_array(Codec.whole(_packing[i], _packing_times[i]))
	_made_size = all.size()
	_made = all.compress(FileAccess.COMPRESSION_ZSTD)


## These frames, all of which it has. numbers: in order.
func read(numbers: Array) -> Reading:
	var r := Reading.new()
	r.numbers = numbers
	var fresh := last - _times.size() + 1
	var packed := numbers.bsearch(fresh)      # how many of them are in blocks
	r.rest = numbers.slice(packed).map(func(n: int) -> Array:
		var i := n - fresh
		return [_bytes[i] if i < _bytes.size() else _rows[i - _bytes.size()], Frame.measured(_times[i])])
	if packed > 0:
		var start := _blocks[0].first
		r.blocks = _blocks.slice((numbers[0] - start) / BLOCK, (numbers[packed - 1] - start) / BLOCK + 1)
	return r


## Frame n at once. Only under control: unpacking is too long for a draw of the wearer's.
func frame(n: int) -> Frame:
	var r := read([n])
	r.open()
	return r.next()


## What happened to the toys in these frames, each with its frame and time.
func events(from: int, end: int) -> Array:
	var out := []
	for entry: Array in _events:
		if entry[0] >= from and entry[0] <= end:
			out.append_array(entry[2].map(func(e: Dictionary) -> Dictionary: return e.merged({"frame": entry[0], "us": entry[1]})))
	return out


## The first of these frames that does not have the toy. 0: all have it.
func lacks(toy: String, from: int, end: int) -> int:
	for i in _toys.size():
		var until: int = _toys[i + 1][0] - 1 if i + 1 < _toys.size() else last
		if until >= from and _toys[i][0] <= end and toy not in _toys[i][1]:
			return maxi(from, _toys[i][0])
	return 0


## Why these frames are not one recording, "" if they are. every_step: no step of the simulation is missing either.
func broken(from: int, end: int, every_step: bool) -> String:
	for b: Array in _breaks:
		if b[0] > from and b[0] <= end and (b[1] or every_step):
			return ("Range crosses a branch at frame %d" if b[1] else "Missing simulation step before frame %d") % b[0]
	return ""
