extends RefCounted
## The last CAPACITY recorded frames. Most of a frame is what the one before had: settings, the menu's
## rows, toys at rest, every name and type. As objects they took 20 to 34 KB each. So a frame becomes the
## bytes it has in an episode's file (codec.gd), and BLOCK of them are compressed together, where each
## costs what is new in it: 0.2 to 1.4 KB.
##
## After each draw the main thread turns one frame into bytes, and a worker compresses a block once it is
## full. A worker must not copy or free the game's values, nor ask an object for them. Godot keeps each
## Transform3D and Projection in a pool of all threads and looks up the object of each Callable in a list
## of them, behind locks that spin. A worker that loses its core in there holds the main thread up until
## it gets it back: 12 ms on a busy PC. So here and in episode.gd workers get bytes and nothing else.

const Codec := preload("res://scene/codec.gd")
const Frame := preload("res://scene/frame.gd")
const CAPACITY := preload("res://scene/tools.gd").HISTORY
const BLOCK := 24               # frames. More hardly take less, but each has to be unpacked to read one of them
const FRAME_BYTES := 2 << 10    # a frame with every toy on the move, 1.4 KB, and the heap's own needs


class Block:
	var first: int
	var count := 0
	var bytes := StreamPeerBuffer.new()     # each frame's length and bytes, as in an episode's file. null: packed
	var size := 0                           # of them
	var packed: PackedByteArray

	func add(f: Frame) -> void:
		bytes.put_var(Codec.encode(f))
		size = bytes.get_size()
		count += 1

	func part(from: int, end: int) -> Part:
		return Part.new(packed if bytes == null else bytes.data_array, size if bytes == null else 0,
				range(maxi(from - first, 0), mini(end - first + 1, count)))


## Some frames of a block, for a worker. The game may record on meanwhile, pack the block and drop it.
class Part:
	var data: PackedByteArray
	var size: int               # unpacked. 0: it is not packed
	var places: Array           # of the frames in the block, in order

	func _init(p_data: PackedByteArray, p_size: int, p_places: Array) -> void:
		data = p_data
		size = p_size
		places = p_places

	## Each one's length and bytes.
	func rows() -> Array[PackedByteArray]:
		var all := data.decompress(size, FileAccess.COMPRESSION_ZSTD) if size else data
		var out: Array[PackedByteArray] = []
		var at := 0
		for i in places[-1] + 1:
			var end := at + 4 + all.decode_u32(at)
			if i == places[out.size()]:
				out.append(all.slice(at, end))
			at = end
		return out


## Frames to read one by one while the game records on.
class Reading:
	var parts: Array[Part] = []
	var fresh: Array[Frame] = []        # they come after those of the parts
	var _rows: Array[PackedByteArray] = []

	## Before the first of them, on a worker if someone may be wearing the headset.
	func unpack() -> void:
		for part in parts:
			_rows.append_array(part.rows())
		_rows.reverse()

	func next() -> Frame:
		return fresh.pop_front() if _rows.is_empty() else Codec.decode(bytes_to_var(_rows.pop_back().slice(4)))


var last := 0
var events := []                # of its frames, each with their number and time
var _breaks := []               # [frame, whether it goes on from another than the one before, or steps are missing]
var _updates := 0               # of the last frame
var _fresh: Array[Frame] = []   # the newest, whose timing is not complete yet
var _blocks: Array[Block] = []
var _full: Array[Block] = []    # not packed yet
var _trace: FrameTrace
var _task := -1                 # the worker's, packs the first of them
var _made: PackedByteArray
var _top: PackedByteArray       # _reserve


func _init(trace: FrameTrace) -> void:
	_trace = trace
	_reserve(CAPACITY * FRAME_BYTES)


## Take the memory of a full history now, while the app starts. Otherwise the heap grows in play, 2 MB at
## a time. SteamOS backs each such step with one huge page, and to find it the kernel may first have to
## move other pages, in the middle of a frame: up to 12 ms of the main thread.
## glibc keeps freed memory unless it is at the top of the heap, so the last block stays. It takes
## a block from the heap only below its mmap threshold, which rises to the size of the largest
## one freed (mallopt(3)). Another allocator would just lose the effect.
func _reserve(bytes: int) -> void:
	var block := 6 << 20
	var larger := PackedByteArray()
	larger.resize(2 * block)
	larger = PackedByteArray()
	var blocks: Array[PackedByteArray] = []
	for i in ceili(float(bytes) / block) + 1:
		blocks.append(PackedByteArray())
		blocks[-1].resize(block)      # writes zeros, so every page is really there
	_top = blocks[-1]


## Before it goes: the worker may still be at it.
func close() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func first() -> int:
	return maxi(1, last - CAPACITY + 1)


func has(n: int) -> bool:
	return n >= first() and n <= last


## The next frame, numbered last + 1.
func add(f: Frame) -> void:
	if f.parent != last or f.updates != _updates + 1:
		_breaks.append([f.number, f.parent != last])
	for e: Dictionary in f.events:
		events.append(e.merged({"frame": f.number, "us": f.us}))
	last = f.number
	_updates = f.updates
	_fresh.append(f)
	_settle()
	_pack()
	while _blocks and _blocks[0].first + BLOCK <= first():
		_blocks.pop_front()
	while events and events[0].frame < first():
		events.pop_front()
	while _breaks and _breaks[0][0] <= first():
		_breaks.pop_front()


## The frames whose timing is complete become bytes. The GPU's part of it comes some draws late.
func _settle() -> void:
	while _fresh and (_fresh[0].timing == null or not _trace.recent.has(_fresh[0].timing)):
		if _blocks.is_empty() or _blocks[-1].count == BLOCK:
			_blocks.append(Block.new())
			_blocks[-1].first = _fresh[0].number
		_blocks[-1].add(_fresh.pop_front())
		if _blocks[-1].count == BLOCK:
			_full.append(_blocks[-1])


## One block at a time. While no worker has the time for it, the others stay as they are.
func _pack() -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		var block: Block = _full.pop_front()
		# A copy, as _reserve has taken the memory for the main thread's heap. Each worker has its own.
		block.packed.append_array(_made)
		block.bytes = null
		_made = PackedByteArray()
	if _task < 0 and _full:
		_task = WorkerThreadPool.add_task(_compress.bind(_full[0].bytes.data_array), false, "scene: history")


func _compress(bytes: PackedByteArray) -> void:
	_made = bytes.compress(FileAccess.COMPRESSION_ZSTD)


func _block(n: int) -> int:
	return (n - _blocks[0].first) / BLOCK if _blocks else 0


## The blocks with these frames, which may all be dropped before one has got to the last of them. Only under
## control: no frame has its timing incomplete then.
func blocks(from: int, end: int) -> Array[Block]:
	_settle()
	return _blocks.slice(_block(from), _block(end) + 1)


## Hold these frames, in order, to read them bit by bit.
func hold(numbers: Array) -> Reading:
	_settle()
	var r := Reading.new()
	var before: Block
	for n: int in numbers:
		if _fresh and n >= _fresh[0].number:
			r.fresh.append(_fresh[n - _fresh[0].number])
			continue
		var b := _blocks[_block(n)]
		if b == before:
			r.parts[-1].places.append(n - b.first)
		else:
			r.parts.append(b.part(n, n))
			before = b
	return r


## Frame n at once, or null. Only under control: unpacking is too long for a draw of the wearer's.
func frame(n: int) -> Frame:
	if not has(n):
		return null
	var r := hold([n])
	r.unpack()
	return r.next()


## Why these frames are not one recording, "" if they are. every_step: no step of the simulation is missing either.
func broken(from: int, end: int, every_step: bool) -> String:
	for b: Array in _breaks:
		if b[0] > from and b[0] <= end and (b[1] or every_step):
			return ("Range crosses a branch at frame %d" if b[1] else "Missing simulation step before frame %d") % b[0]
	return ""
