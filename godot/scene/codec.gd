extends RefCounted
## A frame of the scene as plain values, and back. The history (history.gd) and the files of the episodes
## (episode.gd) keep frames in this one form.
## Only values and references by index are stored. No object deserialization. We select the scripts and
## fields locally, before reading any data.

const Frame := preload("res://scene/frame.gd")
const FORMAT := 2
const TYPES := [BallWorld.Ball, BallWorld.Cube, Hands.Hand, Hands.Pull]
# Reject a changed layout before restoring anything. Only the two input samples and the small
# simulation graph need links. Other fields are ordinary values, including matrices, 64-bit clocks
# and the random generator state (lossy through JSON).
static var _frame := Frame.fields(Frame).filter(func(k): return k not in [&"state", &"hands", &"bodies", &"controls", &"timing", &"recorded"])
static var _input := Frame.fields(Controls).filter(func(k): return k not in [&"left", &"right", &"hands"])
static var _hand := Frame.fields(Controls.Hand).filter(func(k): return k != &"pulses")
static var schema := [FORMAT, _frame, _input, _hand, TYPES.map(Frame.fields)]


## These are the frame's own values, no copies. Hands.update gives each hand one of the inputs, and
## Frame.record saves every toy a hand refers to, so each link has its place.
static func encode(f: Frame) -> Array:
	var nodes := f.state.keys()
	var links := nodes + f.controls.hands
	var graph := []
	for obj: RefCounted in nodes:
		var row: Array = f.state[obj]
		var refs := []
		for i: int in Frame.shape(obj.get_script()).links:
			if row[i]:
				if refs.is_empty():
					row = row.duplicate()
				refs.append(i)
				row[i] = links.find(row[i])
		graph.append([TYPES.find(obj.get_script()), row, refs])
	return [_frame.map(f.get), _input.map(f.controls.get), _hand.map(f.controls.left.get),
		_hand.map(f.controls.right.get), f.bodies.size(), graph, f.measured()]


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
		if entry[1].size() != Frame.fields(obj.get_script()).size():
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
	var links := nodes + f.controls.hands
	for i in nodes.size():
		var entry: Array = data[5][i]
		var row: Array = entry[1]
		for k in entry[2]:
			if not k is int or k < 0 or k >= row.size() or not row[k] is int or row[k] < 0 or row[k] >= links.size():
				return null
			row[k] = links[row[k]]
		f.state[nodes[i]] = row
	return f
