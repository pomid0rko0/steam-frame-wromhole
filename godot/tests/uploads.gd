extends SceneTree
## What the app works out on the CPU for its shaders, for each throat given (radius, half length,
## fillet, m), as the running app has it: the uniforms and the sweep table read back from its
## materials, and gravity. From one throat to the next as the app goes: only the length changes, as
## in the menu (main.set_length), else a new shape (Renderer.upload_space). ref/app.py runs this and
## the checks in ref/ take the numbers from here, so a fault in them cannot hide behind a copy made
## by the reference. Here only: every material and compute pass has the same. Exit status 1 if not.
##   godot --path . --headless --xr-mode off -s res://tests/uploads.gd -- out.json 3,5,1 3,1,1...

const U := preload("res://tests/util.gd")
const NAMES := ["g_space", "g_tabx", "g_tab"]   # geo_uniforms.gdshaderinc's, of the space
const FLOOR := 40                   # m along the floor its gravity is sampled over

var main: Main


func _initialize() -> void:
	main = load("res://main.tscn").instantiate() as Main
	main.toys.enabled = false
	main.xr_name = "none"
	root.add_child(main)


func _process(_delta: float) -> bool:
	var args := OS.get_cmdline_user_args()
	var out := []
	var sp := main.space
	for arg in args.slice(1):
		var p := arg.split_floats(",")
		if p[0] == sp.rho0 and p[2] == sp.fillet and minf(p[1], sp.h) >= sp.fillet:
			main.set_length(2.0 * (p[1] - p[2]))
		else:
			sp.set_profile(p[0], p[1], p[2])
			main.renderer.upload_space()
		out.append(_throat(arg))
	var file := FileAccess.open(args[0], FileAccess.WRITE)
	file.store_string(JSON.stringify(out, "", true, true))
	file.close()
	U.finish(self)
	return true


func _throat(name: String) -> Dictionary:
	var sp := main.space
	var got := {}
	var other := []                 # who has something else
	for m in main.renderer.materials():
		for k: String in NAMES:
			var v: Variant = m.get_shader_parameter(k)
			if not got.has(k):
				got[k] = v
			if v == null or v != got[k]:
				other.append("%s in %s" % [k, m.shader.resource_path.get_file()])
	var a: Vector4 = got.g_space[0]
	var b: Vector4 = got.g_space[1]
	var x: Vector4 = got.g_tabx
	for fx in [main.renderer.foveation, main.renderer.zone_sections]:
		if fx._space != got.g_space or fx._tabx != x:
			other.append(fx.get_script().resource_path.get_file())
	U.check("%s: every material and pass has the same space" % name, other.is_empty(), ", ".join(other))
	var tab: Image = (got.g_tab as Texture2D).get_image()
	U.check("%s: the table keeps float32" % name, tab.get_format() == Image.FORMAT_RGBAF, "image format %d" % tab.get_format())
	# gravity at every node of its table and halfway between, over the zone and 3 m beyond, on either side
	var field := PackedFloat64Array()
	var d := 0.5 * (sp.L - sp.Lc) / WormholeSpace.GRAV_NODES
	for side in [1.0, -1.0]:
		for i in range(-ceili(sp.Lc / d), 2 * WormholeSpace.GRAV_NODES + ceili(3.0 / d) + 1):
			var l: float = side * maxf(sp.Lc + i * d, 0.0)
			field.append(l)
			field.append_array(sp.gravity_f(l))
	var under := PackedFloat64Array()
	for i in 4 * FLOOR + 1:
		under.append_array([0.25 * i, sp.floor_gravity(0.25 * i)])
	var grav := sp.gravity_table()
	U.check("%s: gravity's table keeps float32" % name, grav.get_format() == Image.FORMAT_RGBAF, "image format %d" % grav.get_format())
	return {"near": Main.NEAR, "g_prof": [a.x, a.y, a.z, a.w], "g_prof2": [b.x, b.y, b.z, b.w],
			"g_tabx": [x.x, x.y, x.z, x.w], "g_lift": got.g_space[2].x, "g_beta": got.g_space[2].y,
			"g_grav": U.v4(got.g_space[3]), "g_gravtab": _b64(grav.get_data()),
			"g_tab": {"size": [tab.get_width(), tab.get_height()], "data": _b64(tab.get_data())},
			"gravity": _b64(field.to_byte_array()), "floor": _b64(under.to_byte_array())}


static func _b64(bytes: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(bytes)
