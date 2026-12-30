extends RefCounted
## The trial of #346 only: ways to record the same scene, a second each in turn, in one run.
## What is asked: "filling", main's history while it still has room; "full", main's once it frees the oldest frame for each new one;
## "pr", PR #378; "flat", the reworked one.
## Why it costs: one thing changed in each. "alone": "flat" whose thread never gets anything, all of the main thread's work stays.
## "lines": nothing recorded, but 256 KB of cold memory read instead, about as much as a frame takes: what pushing the game's own data out of
## the cache costs it. "blocks": nothing recorded, but 300 small blocks taken and those of 48 frames ago freed: what the allocator's work
## costs the rest. "none": nothing.
const Frame := preload("res://scene/frame.gd")
const OldFrame := preload("res://scene/trial/old_frame.gd")
const PrFrame := preload("res://scene/trial/pr_frame.gd")
const PrHistory := preload("res://scene/trial/pr_history.gd")
const Alone := preload("res://scene/trial/alone_history.gd")
const NAMES := ["filling", "full", "pr", "flat", "alone", "lines", "blocks", "none"]
const STRETCH := 144
const CAPACITY := 8192
const LINES := 32768            # numbers of 8 bytes
static var on := false
static var note := "-1 0"       # of the frame just recorded: the way and how many frames it has been that one
var main: Main
var ours                        # history.gd's
var pr
var alone
var rings := [[], []]
var counts := [0, 0]
var prior := [{}, {}]
var kind := 7
var at := STRETCH
var order := []
var filled := false
var chance := RandomNumberGenerator.new()
var cold := PackedInt64Array()
var _line := 0
var _shapes := []
var _kept := []
var _turn := 0
var _top: PackedByteArray


func _init(m: Main, history) -> void:
	main = m
	ours = history
	chance.randomize()
	pr = PrHistory.new(m.rate.trace)
	alone = Alone.new(m.rate.trace)
	for r in rings:
		r.resize(CAPACITY)
	cold.resize(LINES * 64)       # 16 MB, more than all the caches: what is read again is cold
	for i in 64:
		cold[(i + 1) * LINES - 1] = 1
	for i in 150:                 # an array is two blocks: itself and its values
		_shapes.append(range(1 + i % 12))
	_kept.resize(48)
	# as main took memory for one history, here for two of its size
	var blocks: Array[PackedByteArray] = []
	for i in 2 * CAPACITY * 40 / 6144 + 1:
		blocks.append(PackedByteArray())
		blocks[-1].resize(6 << 20)
	_top = blocks[-1]


func close() -> void:
	pr.close()
	alone.close()


func begin() -> RefCounted:
	if at == STRETCH:
		at = 0
		if order.is_empty():
			order = range(NAMES.size())
			for i in range(order.size() - 1, 0, -1):
				var j := chance.randi_range(0, i)
				var was: int = order[i]
				order[i] = order[j]
				order[j] = was
		kind = order.pop_back()
	at += 1
	return OldFrame.new() if kind < 2 else (PrFrame.new() if kind == 2 else Frame.new())


func record(f: RefCounted, dt: float) -> void:
	note = "%d %d" % [kind, at]
	if f.eyes.size() == 2:
		match kind:
			0, 1:
				_old(kind, f, dt, prior[kind])
			2, 3, 4:
				var h = [pr, ours, alone][kind - 2]
				f.record(main, h.last + 1, h.last, dt)
				h.add(f)
			5:
				_line = (_line + 1) % 64
				cold.find(1, _line * LINES)
			6:
				var made := []
				for shape: Array in _shapes:
					made.append(shape.duplicate())
				_turn = (_turn + 1) % 48
				_kept[_turn] = made
	if not filled and main.bench.play and main.bench.play.step.get("what", "").begins_with("hold: lay") and main.toys.world.balls.size() + main.toys.world.cubes.size() == 14:
		filled = true
		for i in CAPACITY:
			var old := OldFrame.new()
			old.eyes.assign(f.eyes)
			old.projections.assign(f.projections)
			_old(1, old, dt, {})
		Journal.line("trial: main's history is full, %d frames" % counts[1])


func _old(which: int, f: RefCounted, dt: float, before: Dictionary) -> void:
	counts[which] += 1
	f.record(main, counts[which], counts[which] - 1, dt, before)
	prior[which] = f.state
	rings[which][counts[which] % CAPACITY] = f
