extends RefCounted
## A recording stays in the game's user directory across launches. The client
## supplies only the SHA-256 returned after saving. Check it before decoding.
## Only values and references by index are stored. No object deserialization.
## We select the scripts and fields locally, before reading any data.
##
## A whole history takes seconds, and someone may put the headset on meanwhile. So the main thread takes a
## few frames between two draws (add), and a worker does the rest (pack, write, open). A worker must not
## copy or free the game's values, nor ask an object for them. Godot keeps each Transform3D and Projection
## in a pool of all threads and looks up the object of each Callable in a list of them, behind locks that
## spin. A worker that loses its core in there holds the main thread up until it gets it back: 12 ms on a
## busy PC. So it gets rows and leaves them as they are: var_to_bytes reads them in place, add frees them.
## They share what the history holds, and the game replaces that, it never changes it.

const Frame := preload("res://scene/frame.gd")
const Peer := preload("res://scene/peer.gd")
const DIRECTORY := "user://episodes"
const FORMAT := 2
const TYPES := [BallWorld.Ball, BallWorld.Cube, Hands.Hand, Hands.Pull]
## The file is Godot's own compressed one, and FileAccess.open_compressed reads it. It would also write it,
## but keeps all of it uncompressed in memory until close: some 100 MB for a whole history. New memory in
## such lumps costs the headset frames, whichever thread takes it (eyes.gd). And with Godot's blocks of
## 4 KB the file is three times as large, since what repeats is mostly the frame before.
const MAGIC := "GCPF"
const BLOCK := 1 << 17
const ROWS := 24        # frames in one job of the worker. It ends before the next draw
const PORTION := 16     # blocks written at once, some 200 KB. New memory for the disk's cache delays frames, too

var id: String
var client: Peer      # who asked for it. Once it has gone, nobody will learn the id
var info: Dictionary
var source: Frame
var timing: Variant
var difference := {}
var events := []
var _file: FileAccess
var _rows := []                             # of a save, encoded
var _packed := 0                            # of them, in _raw and _blocks
var _raw := PackedByteArray()
var _blocks: Array[PackedByteArray] = []    # compressed
var _scene: Array
# Use the same order as the history ring. Reject a changed layout before
# restoring anything. Only the two input samples and the small simulation
# graph need links. Other fields are ordinary values, including matrices,
# 64-bit clocks and the random generator state (lossy through JSON).
var _frame := Frame.fields(Frame).filter(func(k): return k not in [&"state", &"hands", &"bodies", &"controls", &"timing", &"recorded"])
var _input := Frame.fields(Controls).filter(func(k): return k not in [&"left", &"right", &"hands"])
var _hand := Frame.fields(Controls.Hand).filter(func(k): return k != &"pulses")
var _schema := [FORMAT, _frame, _input, _hand, TYPES.map(Frame.fields)]


func _init(scene: Dictionary, peer: Peer = null) -> void:
	client = peer
	# Compare the obstacles the game loaded. Key order and comments don't
	# affect them. Array order does (sphere colours). Keep full precision.
	var obstacles := scene.duplicate()
	obstacles.erase("_comment")
	var layout := JSON.stringify(obstacles, "", true, true).sha256_text()
	# The first recorder (1c0f101) used the file's digest as the layout ID.
	# Keep that ID in both directions for precisely its set of obstacles.
	if layout == "0f6bd1fec70d73f2362f392f9c4b50319565d346a735a442f1bdb32f5fc0dc58":
		layout = "58f7960d6ce4b65aec4b7aef16568ea0912aea62a53746cb6828febff7780e7b"
	_scene = [Main.THROAT_RADIUS, Main.LIFT, Main.FILLET, layout]


func _encode(f: Frame) -> Array:
	var graph := []
	var nodes := f.state.keys()
	var links := nodes + f.controls.hands
	for obj: RefCounted in nodes:
		var row: Array = f.state[obj]
		var refs := []
		if obj is Hands.Hand or obj is Hands.Pull:
			row = row.duplicate()
			for i in row.size():
				if row[i] is RefCounted:
					refs.append(i)
					row[i] = links.find(row[i])
					if row[i] < 0:
						return []
		graph.append([TYPES.find(obj.get_script()), row, refs])
	return [_frame.map(f.get), _input.map(f.controls.get), _hand.map(f.controls.left.get),
		_hand.map(f.controls.right.get), f.bodies.size(), graph, f.timing.data() if f.timing else null]


static func _fill(obj: RefCounted, names: Array, values: Array) -> void:
	for i in names.size():
		obj.set(names[i], values[i])


func _decode(data: Array) -> Frame:
	for i in 4:
		if not data[i] is Array or data[i].size() != [_frame, _input, _hand, _hand][i].size():
			return null
	if not data[4] is int or not data[5] is Array or data[4] < 0 or data[4] > data[5].size():
		return null
	var f := Frame.new()
	_fill(f, _frame, data[0])
	f.controls = Controls.new()
	_fill(f.controls, _input, data[1])
	_fill(f.controls.left, _hand, data[2])
	_fill(f.controls.right, _hand, data[3])
	var nodes := []
	for entry in data[5]:
		if not entry is Array or entry.size() != 3 or not entry[0] is int or entry[0] < 0 or entry[0] >= TYPES.size() \
				or not entry[1] is Array or not entry[2] is Array:
			return null
		var obj: RefCounted = TYPES[entry[0]].new()
		if entry[1].size() != Frame.fields(obj.get_script()).size():
			return null
		nodes.append(obj)
		if obj is Hands.Hand:
			f.hands.append(obj)
	if f.hands.size() != 2 or f.eyes.size() != 2 or f.projections.size() != 2 or not is_finite(f.dt) or f.dt <= 0.0:
		return null
	f.bodies = nodes.slice(0, data[4])
	# Restore bypasses BallWorld.add. Reject an incompatible world before
	# touching the live scene. Controllers and stale aim references are graph
	# nodes too, but only the leading body list participates in collisions.
	var balls := 0
	var cubes := 0
	for b in f.bodies:
		if b is BallWorld.Ball:
			balls += 1
		elif b is BallWorld.Cube:
			cubes += 1
		else:
			return null
	if balls > BallWorld.MAX_BALLS or cubes > BallWorld.MAX_CUBES:
		return null
	var links := nodes + f.controls.hands
	for i in nodes.size():
		var entry: Array = data[5][i]
		var row: Array = entry[1]
		for k in entry[2]:
			if not k is int or k < 0 or k >= row.size() or not row[k] is int or row[k] < 0 or row[k] >= links.size():
				return null
			row[k] = links[row[k]]
		var obj: RefCounted = nodes[i]
		f.state[obj] = row
		# The reference can be inspected without restoring it into Main.
		_fill(obj, Frame.fields(obj.get_script()), row)
	timing = data[6]
	return f


static func _path(key: String) -> String:
	return DIRECTORY.path_join(key + ".whe")


func _collect(f: Frame) -> void:
	for e: Dictionary in f.events:
		events.append(e.merged({"frame": f.number, "us": f.us}))


func begin(first: int, last: int, build: String, marker: Dictionary) -> void:
	info = {"build": build, "marker": marker, "engine": Engine.get_version_info().string, "first": first, "last": last}
	_rows.append([_schema, _scene, info])


## The next frame. When full, pack comes before another.
func add(f: Frame) -> String:
	if _packed > 0:
		_rows.clear()
		_packed = 0
	var data := _encode(f)
	if data.is_empty() or not is_finite(f.dt) or f.dt <= 0.0:
		return "Missing input or invalid duration at frame %d" % f.number
	_rows.append(data)
	_collect(f)
	return ""


func full() -> bool:
	return _rows.size() >= ROWS


## On a worker.
func pack() -> void:
	while _packed < _rows.size():
		var bytes := var_to_bytes(_rows[_packed])
		_packed += 1
		_raw.append_array(PackedInt32Array([bytes.size()]).to_byte_array())
		_raw.append_array(bytes)
		while _raw.size() >= BLOCK:
			_blocks.append(_raw.slice(0, BLOCK).compress(FileAccess.COMPRESSION_ZSTD))
			_raw = _raw.slice(BLOCK)


## On a worker, after the last frame. Never leaves a partial file under an episode's name.
func write() -> String:
	pack()
	if DirAccess.open("user://").is_link("episodes") or DirAccess.make_dir_recursive_absolute(DIRECTORY) != OK:
		return "Cannot create the episode directory"
	var path := DIRECTORY.path_join(Crypto.new().generate_random_bytes(16).hex_encode() + ".tmp")
	var error := _store(path)
	_blocks.clear()
	if error == "":
		id = FileAccess.get_sha256(path)
		if id == "" or DirAccess.rename_absolute(path, _path(id)) != OK:
			error = "Cannot publish the episode"
	if error != "":
		DirAccess.remove_absolute(path)
	return error


func _store(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file:
		return "Cannot write recording: " + error_string(FileAccess.get_open_error())
	var length := _blocks.size() * BLOCK + _raw.size()
	_blocks.append(_raw.compress(FileAccess.COMPRESSION_ZSTD))    # the only one that is not full, even if it is empty
	file.store_buffer(MAGIC.to_ascii_buffer())
	for n in [FileAccess.COMPRESSION_ZSTD, BLOCK, length]:
		file.store_32(n)
	for block in _blocks:
		file.store_32(block.size())
	var size := 2 * MAGIC.length() + 12 + 4 * _blocks.size()
	for i in _blocks.size():
		file.store_buffer(_blocks[i])
		size += _blocks[i].size()
		if i % PORTION == PORTION - 1:
			if client and client.gone:
				return "Nobody waits for the episode"
			OS.delay_msec(5)
	file.store_buffer(MAGIC.to_ascii_buffer())
	file.close()
	# What the disk had no room for is missing in the size, even if there was room again after it.
	return "" if FileAccess.get_size(path) == size else "Incomplete episode, check free space"


## On a worker.
func open(key: String) -> String:
	if key.length() != 64 or key != key.to_lower() or not key.is_valid_hex_number(false) or key[0] in ["+", "-"]:
		return "Expected the 64 lowercase hex digits from save_episode"
	var path := _path(key)
	if DirAccess.open("user://").is_link("episodes"):
		return "Cannot use a linked episode directory"
	var dir := DirAccess.open(DIRECTORY)
	if not dir or dir.is_link(path.get_file()) or not dir.file_exists(path.get_file()):
		return "Episode not found on this device"
	if FileAccess.get_sha256(path) != key:
		return "Damaged or incomplete episode (SHA-256 mismatch)"
	_file = FileAccess.open_compressed(path, FileAccess.READ)
	if not _file:
		return "Invalid episode file"
	var header: Variant = _file.get_var()
	if not header is Array or header.size() != 3 or header[0] != _schema:
		return "Incompatible episode format or simulation fields"
	if header[1] != _scene:
		return "The static scene or wormhole geometry differs from the recording"
	if not header[2] is Dictionary or not header[2].get("first") is int or not header[2].get("last") is int \
			or header[2].first < 1 or header[2].last < header[2].first:
		return "Invalid recorded frame range"
	info = header[2]
	id = key
	return ""


func read(number: int) -> String:
	var data: Variant = _file.get_var()
	if not data is Array or data.size() != 7:
		return "Missing episode data at frame %d" % number
	source = _decode(data)
	if not source:
		return "Invalid episode state, inputs or stereo views at frame %d" % number
	if source.number != number or (number > info.first and source.parent != number - 1):
		return "Broken episode sequence at frame %d" % number
	return ""


# Compare every step. The final state alone misses transient errors before
# a reset. Timing is evidence from the original run, never a replay metric.
func compare(actual: Frame) -> void:
	_collect(actual)
	if not difference.is_empty():
		return
	var before := source.describe()
	var after := actual.describe()
	for key in ["head", "viewer", "controllers", "objects", "settings", "dark", "gaze", "eyes", "events"]:
		if before[key] != after[key]:
			var expected: Variant = before[key]
			var got: Variant = after[key]
			if expected is Array:
				for i in maxi(expected.size(), got.size()):
					var a: Variant = expected[i] if i < expected.size() else null
					var b: Variant = got[i] if i < got.size() else null
					if a != b:
						expected = a
						got = b
						break
			difference = {"frame": source.number, "field": key, "expected": expected, "actual": got}
			return
