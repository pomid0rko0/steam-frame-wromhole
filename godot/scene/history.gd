extends RefCounted
## The last CAPACITY recorded frames. Most of a frame is what the one before had: settings, the menu's
## rows, toys at rest, every name and type. As objects they took 20 to 34 KB each. So only the newest stay
## as they are. A thread turns BLOCK of them at a time into the bytes they have in an episode's file
## (codec.gd) and compresses these together, where a frame costs what is new in it: 0.2 to 4 KB.
## The thread is the history's own. The first block takes over a megabyte that a thread then keeps, and
## in the pool each of them would come to it sooner or later, in the middle of play.
##
## This thread or a worker must not copy or free the game's values, nor ask an object for them. Godot keeps each
## Transform3D and Projection in a pool of all threads and looks up the object of each Callable in a list
## of them, behind locks that spin. A worker that loses its core in there holds the main thread up until
## it gets it back: 12 ms on a busy PC. So it leaves the rows it gets as they are: var_to_bytes reads them in
## place, the main thread frees them. The game replaces what they share with it, it never changes that.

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
	var rows: Array                 # and the rest, not packed yet
	var _packed: Array[PackedByteArray] = []
	var _spent: Array               # the history's

	## Before the first of them, on a worker if someone may be wearing the headset.
	func open() -> void:
		for block in blocks:
			_packed.append_array(block.read(numbers))
		for row: Array in rows:
			_packed.append(Codec.pack(row))
		_packed.reverse()

	func next() -> Frame:
		return Codec.unpack(_packed.pop_back())

	## This may be the last to have the rows, and all of them freed at once would take a frame's time.
	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE:
			_spent.append_array(rows)


static var dose := 1
static var notes := []
var _note := PackedInt64Array()
var last := 0
var _events := []               # [frame, its time, its list of events] where there are any, and the last frame
var _toys := []                 # [frame, the ids of the toys from it on, until the next of these]
var _bodies := []               # of the last frame
var _breaks := []               # [frame, whether it goes on from another than the one before, or steps are missing]
var _updates := 0               # of the last frame
var _rows := []                 # the newest frames (Codec.encode)
var _timed := 0                 # how many of them, the oldest, have their timing complete and plain
var _blocks: Array[Block] = []  # those before them
var _spent := []                # rows nobody needs, freed bit by bit
var _trace: FrameTrace
var _thread := Thread.new()
var _given := Semaphore.new()   # _packing is the thread's, until
var _done := Semaphore.new()    # _made has it
var _packing := []              # the first BLOCK of _rows. Held here, so that the thread is never the last to let one go
var _made: PackedByteArray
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
	if _packing:
		_done.wait()
		_packing = []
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
	_spent.resize(maxi(_spent.size() - 1 - _spent.size() / BLOCK, 0))
	_pack()
	while _blocks and _blocks[0].first + BLOCK <= first():
		_blocks.pop_front()
	while _events[0][0] < first():
		_events.pop_front()
	while _toys.size() > 1 and _toys[1][0] <= first():
		_toys.pop_front()
	while _breaks and _breaks[0][0] <= first():
		_breaks.pop_front()


## The oldest rows, once their timing is complete: the GPU's part of it comes some draws late. While the
## thread does not get to it they stay rows.
func _pack() -> void:
	while _timed < _rows.size() and not _trace.recent.has(_rows[_timed][6]):
		_rows[_timed][6] = Frame.measured(_rows[_timed][6])
		_timed += 1
	if _packing and _done.try_wait():
		# A copy, as _reserve has taken the memory for the main thread's heap. Each thread has its own.
		var data := PackedByteArray()
		data.append_array(_made)
		_made = PackedByteArray()
		notes.append(_note)
		_blocks.append(Block.new(last - _rows.size() + 1, data, _made_size))
		_rows = _rows.slice(BLOCK)
		_timed -= BLOCK
		_spent.append_array(_packing)
		_packing = []
	if _packing.is_empty() and _timed >= BLOCK:
		_packing = _rows.slice(0, BLOCK)
		_given.post()


func _work() -> void:
	while true:
		_given.wait()
		if _packing.is_empty():
			return
		_compress()
		_done.post()


static func _clock() -> PackedInt64Array:
	OS.delay_usec(1)        # the kernel brings the time it ran up to date only as it leaves its core
	var run := FileAccess.open("/proc/thread-self/schedstat", FileAccess.READ).get_line().split(" ")
	var stat := FileAccess.open("/proc/thread-self/stat", FileAccess.READ).get_line().get_slice(") ", 1).split(" ")
	return PackedInt64Array([Time.get_ticks_usec(), run[0].to_int() / 1000, run[1].to_int() / 1000, stat[36].to_int()])


func _compress() -> void:
	var a := _clock()
	if dose == 0:
		_made_size = 1
		_made.resize(40000)      # what the main thread does with it stays the same
	for i in dose:
		var all := PackedByteArray()
		for row: Array in _packing:
			all.append_array(Codec.pack(row))
		_made_size = all.size()
		_made = all.compress(FileAccess.COMPRESSION_ZSTD)
	var b := _clock()
	_note = PackedInt64Array([a[0], b[0], b[1] - a[1], b[2] - a[2], b[3]])


## These frames, all of which it has. numbers: in order.
func read(numbers: Array) -> Reading:
	var r := Reading.new()
	r.numbers = numbers
	r._spent = _spent
	var fresh := last - _rows.size() + 1
	var packed := numbers.bsearch(fresh)      # how many of them are in blocks
	r.rows = numbers.slice(packed).map(func(n: int) -> Array:
		return _rows[n - fresh] if n - fresh < _timed else Codec.timed(_rows[n - fresh]))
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
