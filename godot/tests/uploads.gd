extends SceneTree
## What the app works out on the CPU for its shaders, for each throat given (radius, half length,
## fillet, m), as the running app has it: the uniforms read back from its materials, and gravity. From
## one throat to the next as the app goes (main.set_shape). ref/app.py runs this and
## the checks in ref/ take the numbers from here, so a fault in them cannot hide behind a copy made
## by the reference. Here only: every material and compute pass has the same. Exit status 1 if not.
##   godot --path . --headless --xr-mode off -s res://tests/uploads.gd -- out.json 3,5,1 3,1,1...

const U := preload("res://tests/util.gd")
const NAMES := ["g_prof", "g_prof2", "g_tabx", "g_lift", "g_beta"]   # geo_uniforms.gdshaderinc's, of the space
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
		main.set_shape(p[0], 2.0 * maxf(p[1] - p[2], 0.0), p[2], sp.lift)
		if p[1] < p[2]:             # a crease: not in the menu
			sp.set_profile(p[0], p[1], p[2])
			main.renderer.space_changed()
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
	var a: Vector4 = got.g_prof
	var b: Vector4 = got.g_prof2
	var x: Vector4 = got.g_tabx
	var space := PackedFloat32Array([a.x, a.y, a.z, a.w, b.x, b.y, b.z, b.w, x.x, x.y, x.z, x.w])
	var fx := main.renderer.foveation
	if fx._space != space or Vector2(fx._floor.x, fx._floor.y) != Vector2(got.g_lift, got.g_beta):
		other.append("foveation.gd")
	U.check("%s: every material and pass has the same space" % name, other.is_empty(), ", ".join(other))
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
	return {"near": Main.NEAR, "g_prof": [a.x, a.y, a.z, a.w], "g_prof2": [b.x, b.y, b.z, b.w],
			"g_tabx": [x.x, x.y, x.z, x.w], "g_lift": got.g_lift, "g_beta": got.g_beta,
			"g_grav": [fx._floor.z, fx._floor.w], "g_gravtab": _b64(sp.gravity_table().to_byte_array()),
			"lines": _b64(main.renderer.field_lines._lines.to_byte_array()),
			"gravity": _b64(field.to_byte_array()), "floor": _b64(under.to_byte_array())}


static func _b64(bytes: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(bytes)
