extends RefCounted
## A fixed piece of script, to tell the cost of the game's in: what it takes tells how fast this machine is at this moment. It
## never changes, or the limits measured in it would have to be measured again (physics_cost_test.gd, length_hold_test.gd).
## Of the kinds the physics is made of: bodies moved in small steps, pairs of them looked at, and what
## touches gathered in objects and gone over in rounds. As varied as the physics on purpose. A loop of sums speeds up more
## than the physics does where the processor is free, and the measure would stretch by a tenth.


static func run(times: int) -> void:
	for _again in times:
		_once()


static func _once() -> void:
	var things: Array[Thing] = []
	for i in 8:
		var t := Thing.new()
		t.name = str(i)
		t.at = Vector3(sin(i), cos(2.0 * i), 0.1 * i)
		things.append(t)
	for t in things:
		var s := _move(t.at, t.speed, 0.007)
		t.at = s[0]
		t.speed = s[1]
		t.axes = Basis(t.axes.x, 0.01).orthonormalized() * t.axes if t.speed.length() > 0.001 else t.axes
	var centres := things.map(func(t: Thing) -> Vector3: return t.at)
	var found: Array[Touch] = []
	for i in things.size():
		for j in range(i + 1, things.size()):
			var d: Vector3 = centres[j] - centres[i]
			if d.length() < things[i].size + things[j].size:
				var touch := Touch.new()
				touch.a = things[i]
				touch.b = things[j]
				touch.way = d.normalized()
				touch.group = things[i].name + " " + things[j].name
				touch.frame = Basis(touch.way, touch.way.cross(Vector3.UP), Vector3.UP)
				found.append(touch)
	for _round in 4:
		for touch in found:
			touch.push()
	var deepest := {}
	for touch in found:
		if not deepest.has(touch.group) or touch.given.x > deepest[touch.group].given.x:
			deepest[touch.group] = touch


class Thing:
	var name := ""
	var at := Vector3.ZERO
	var speed := Vector3(0.1, 0.2, 0.3)
	var axes := Basis.IDENTITY
	var size := 0.7


class Touch:
	var a: Thing
	var b: Thing
	var way: Vector3
	var group: String
	var frame: Basis
	var given: Vector3

	func push() -> void:
		var miss := (b.speed - a.speed) * frame
		var all := given - 0.2 * miss
		if all.x < 0.0 or Vector2(all.y, all.z).length() > 0.5 * all.x:
			all = Vector3(maxf(all.x, 0.0), 0.0, 0.0)
		var more := frame * (all - given)
		given = all
		a.speed -= 0.001 * more
		b.speed += 0.001 * more


## A step in a bent field, by the midpoint.
static func _move(x: Vector3, u: Vector3, seconds: float) -> Array:
	var f := _field(x)
	var half := x + 0.5 * seconds * u
	var g := _field(half)
	var pull := Vector3(g[0], g[1], 0.5 * (f[2] + g[2]))
	return [x + seconds * (u + 0.5 * seconds * pull), (u + seconds * pull).limit_length(1.0)]


static func _field(x: Vector3) -> PackedFloat64Array:
	var r := sqrt(x.x * x.x + x.y * x.y + 1.0)
	var bend := cos(clampf(r - 1.0, 0.0, 1.0))
	var k := -bend / (r * r)
	return PackedFloat64Array([k * x.x, k * x.y, -sin(x.z) / r])
