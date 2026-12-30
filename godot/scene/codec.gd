extends RefCounted
## A frame of the scene as plain values, and back. The history (history.gd) and the files of the episodes
## (episode.gd) keep frames in this one form.
## Only values and references by index are stored. No object deserialization. We select the scripts and
## fields locally, before reading any data.

const Frame := preload("res://scene/frame.gd")
const FORMAT := 2
const TYPES := Frame.TYPES
# Reject a changed layout before restoring anything. Only the two input samples and the small
# simulation graph need links. Other fields are ordinary values, including matrices, 64-bit clocks
# and the random generator state (lossy through JSON).
static var _frame := Frame.fields(Frame).filter(func(k): return k not in [&"objects", &"types", &"fields_of", &"hands", &"bodies", &"controls", &"timing", &"recorded"])
static var _input := Frame.fields(Controls).filter(func(k): return k not in [&"left", &"right", &"hands"])
static var _hand := Frame.fields(Controls.Hand).filter(func(k): return k != &"pulses")
static var schema := [FORMAT, _frame, _input, _hand, TYPES.map(Frame.fields)]


## The frame as an array of its own values, no copies, for pack. Its timing is the last: the last numbers of that
## come some draws late.
static func encode(f: Frame) -> Array:
	return [f.values(), f.controls.values(), f.controls.left.values(), f.controls.right.values(), f.bodies.size(), f.types, f.fields_of, f.timing]


## The same as the files have it: the state is a list of [type, values, which of them refer to an object], the
## timing has its names. Of an encoded frame whose timing is plain. Any thread may do it: it copies references to
## the lists with matrices in them, never these, and leaves what it gets as it is (history.gd).
static func nested(row: Array) -> Array:
	var graph := []
	var at := 0
	for type: int in row[5]:
		var size: int = Frame.names[type].size()
		var values: Array = row[6].slice(at, at + size)
		graph.append([type, values, Frame.links[type].filter(func(i: int) -> bool: return values[i] != null)])
		at += size
	return row.slice(0, 5) + [graph, FrameTrace.named(row[7]) if row[7] is Array else row[7]]


## Its length and bytes, as FileAccess.store_var writes them.
static func pack(row: Array) -> PackedByteArray:
	var bytes := var_to_bytes(nested(row))
	return PackedInt32Array([bytes.size()]).to_byte_array() + bytes


## The same row with its timing as far as it is known.
static func timed(row: Array) -> Array:
	row = row.duplicate()
	row[-1] = plain(row[-1])
	return row


static func plain(timing: Variant) -> Variant:
	return timing.values() if timing is FrameTrace.Sample else timing


static func unpack(bytes: PackedByteArray) -> Frame:
	return decode(bytes_to_var(bytes.slice(4)))


static func _fill(obj: RefCounted, names: Array, values: Array) -> void:
	for i in names.size():
		obj.set(names[i], values[i])


## The frame of data, which becomes part of it. Null if it cannot be one.
static func decode(data: Variant) -> Frame:
	if not data is Array or data.size() != 7:
		return null
	for i in 4:
		if not data[i] is Array or data[i].size() != [_frame, _input, _hand, _hand][i].size():
			return null
	if not data[4] is int or not data[5] is Array or data[4] < 0 or data[4] > data[5].size():
		return null
	var f := Frame.new()
	_fill(f, _frame, data[0])
	f.timing = data[6]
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
		if entry[1].size() != schema[4][entry[0]].size():
			return null
		nodes.append(obj)
		if obj is Hands.Hand:
			f.hands.append(obj)
	if f.hands.size() != 2 or f.eyes.size() != 2 or f.projections.size() != 2:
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
	f.objects = nodes
	for entry: Array in data[5]:
		var row: Array = entry[1]
		for k: int in Frame.links[entry[0]]:
			if (k in entry[2]) != (row[k] != null) or (k in entry[2] and (not row[k] is int or row[k] < 0 or row[k] >= nodes.size() + f.controls.hands.size())):
				return null
		f.types.append(entry[0])
		f.fields_of.append_array(row)
	return f
