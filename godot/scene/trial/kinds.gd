extends RefCounted
## The trial of #346 only: five ways to record the same scene, a second each in turn, in one run. "filling": main's history while it
## still has room. "full": main's once it frees the oldest frame for each new one. "pr": PR #378, a frame's values live up to 57 frames.
## "new": they live two. "none": nothing is recorded.
const Frame := preload("res://scene/frame.gd")
const OldFrame := preload("res://scene/trial/old_frame.gd")
const PrHistory := preload("res://scene/trial/pr_history.gd")
const NAMES := ["filling", "full", "pr", "new", "none"]
const STRETCH := 144
const CAPACITY := 8192
static var on := false
static var note := "-1 0"       # of the frame just recorded: the way and how many frames it has been that one
var main: Main
var ours                        # history.gd's
var pr
var rings := [[], []]
var counts := [0, 0]
var prior := [{}, {}]
var kind := 4
var at := STRETCH
var order := []
var number := 0
var filled := false
var chance := RandomNumberGenerator.new()
var _top: PackedByteArray


func _init(m: Main, history) -> void:
	main = m
	ours = history
	chance.randomize()
	pr = PrHistory.new(m.rate.trace)
	for r in rings:
		r.resize(CAPACITY)
	# as main took memory for one history, here for two of its size
	var blocks: Array[PackedByteArray] = []
	for i in 2 * CAPACITY * 40 / 6144 + 1:
		blocks.append(PackedByteArray())
		blocks[-1].resize(6 << 20)
	_top = blocks[-1]


func close() -> void:
	pr.close()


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
	return OldFrame.new() if kind < 2 else Frame.new()


func record(f: RefCounted, dt: float) -> void:
	note = "%d %d" % [kind, at]
	if f.eyes.size() == 2:
		number += 1
		match kind:
			0, 1: _old(kind, f, dt, prior[kind])
			2, 3:
				var h = pr if kind == 2 else ours
				f.record(main, h.last + 1, h.last, dt)
				h.add(f)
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
