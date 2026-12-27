extends SceneTree
## #77: toy cubes in their own colours, the eye's axis (the line through it and the throat's centre) within
## 0.01 rad of a corner, an edge's middle or the centre of the cube. godot ... -s <this> -- out_dir seed frames
var main
var rng := RandomNumberGenerator.new()
var frames := 0
var n := 0
var total := 0
var dir := ""
var raw: FileAccess
var pending := {}
const COLORS := [Color(0.93, 0.93, 0.88), Color(0.95, 0.45, 0.55), Color(0.35, 0.8, 0.75), Color(0.95, 0.7, 0.3), Color(0.55, 0.6, 0.95), Color(0.6, 0.85, 0.35)]

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	dir = a[0]
	rng.seed = int(a[1])
	total = int(a[2])
	main = load("res://main.tscn").instantiate()
	main.xr_name = "none"
	main.show_check = false
	main.toys.enabled = false
	root.add_child(main)

func _process(_d: float) -> bool:
	frames += 1
	if frames == 2:
		main.menu.visible = false
		main.camera.position = Vector3(0.0, 1.6, 0.0)
		main.hold = true
		raw = FileAccess.open(dir + "/raw.rgb", FileAccess.WRITE)
	if frames < 8:
		if frames >= 2:
			pose()
		return false
	if not pending.is_empty():
		var img := root.get_texture().get_image()
		img.convert(Image.FORMAT_RGB8)
		raw.store_buffer(img.get_data())
		print("pic %d %s" % [n, pending])
	if n >= total:
		quit(0)
		return true
	pose()
	n += 1
	return false

func pose() -> void:
	var sp = main.space
	var l := rng.randf_range(-7.0, 7.0)
	var side := 1.0 if rng.randf() < 0.5 else -1.0
	# looking along the axis, toward the cube
	main.place_on_axis(l, 0.0 if side < 0.0 else 180.0, rng.randf_range(-12, 12), rng.randf_range(-20, 20))
	var hp: Array = main.viewer.head(main.camera.position.y)
	var half: float = [0.1, 0.15, 0.25, 0.3][rng.randi() % 4]
	var way := rng.randf_range(half * 1.8 + 0.1, 4.0)
	var gl: float = hp[0] + side * way
	var R := Basis.from_euler(Vector3(rng.randf_range(-3, 3), rng.randf_range(-1.5, 1.5), rng.randf_range(-3, 3)))
	# which point of the cube is on the axis: a corner, an edge's middle, the centre
	var kind := rng.randi() % 3
	var pt := Vector3([-1, 1][rng.randi() % 2], [-1, 1][rng.randi() % 2], [-1, 1][rng.randi() % 2]) * half
	if kind == 1:
		pt.x = rng.randf_range(-0.9, 0.9) * half
	if kind == 2:
		pt = Vector3.ZERO
	var n0: Vector3 = hp[1]
	var e1 := (Vector3(0, 0, 1) if absf(n0.z) < 0.9 else Vector3(1, 0, 0)).cross(n0).normalized()
	var e2 := n0.cross(e1)
	var off := R * pt                       # (along l, e1, e2)
	var err := Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * 0.01 * way
	var r: float = sp.r(gl)
	var nc := (n0 + (-off.y + err.x) / r * e1 + (-off.z + err.y) / r * e2).normalized()
	var C: Vector4 = sp.embed(gl, nc)
	var axes := PackedVector4Array()
	for c in [R.x, R.y]:
		var u: Vector3 = c.y * e1 + c.z * e2
		u -= u.dot(nc) * nc
		axes.append(sp.embed_vector(gl, nc, Vector4(c.x, u.x, u.y, u.z)).normalized())
	axes[1] = (axes[1] - axes[1].dot(axes[0]) * axes[0]).normalized()
	var k: Color = COLORS[rng.randi() % 6]
	main.toys.enabled = false
	if OS.get_cmdline_user_args().has("bg"):
		main.renderer.set_objects(PackedVector4Array(), PackedVector4Array())
		pending = {"bg": 1}
		return
	main.renderer.set_objects(PackedVector4Array(), PackedVector4Array(), PackedVector4Array([C]), axes, PackedVector4Array([Vector4(k.r, k.g, k.b, half)]))
	pending = {"l": hp[0], "way": side * way, "half": half, "kind": kind}
