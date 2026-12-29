extends SceneTree
## tools/adreno_stats.sh: hands the driver every shader of the app, one at a time, and says in the
## log whose programs it is compiling: each shaders/*.gdshader, drawn by the app's own materials and
## meshes for both eyes (tests/fake_hmd.gd), then the compute programs. floor_paths.gd does it with
## other shaders.
##   godot --path . --render-thread safe -s res://tests/shader_programs.gd
## A section of the log is "compiling <shader>", the compiler's lines, then "compiled <shader>: "
## with what was asked for: "<n> ubershader, <m> specialised", or the compute programs in order.
## tools/adreno_stats.py checks that exactly those came out, and that the compiler complained of
## wrong_index alone (WRONG_INDEX).
##
## Godot compiles in a pool of threads. Two compiling at once mix their lines, and nothing in the
## compiler's lines names the shader. So _freeze occupies every thread but one, which then takes
## the tasks in the order they were queued: a shader's generic "ubershader" programs when its
## material changes, the one specialised for the scene when it is drawn. A task queued after them
## runs once they are done, however slow the machine is. A separate render thread would take the
## thread left and hang the run: adreno_stats.sh renders on the main one.

const U := preload("res://tests/util.gd")
const SHADERS := "res://shaders/"
## A section of its own: check_grid.gdshader with this at the start of fragment(). The compiler gets it
## wrong (tools/ir3_wrong_index.patch): there are four registers for what the branches go by. The fifth
## comparison is made at its branch, where the index in the address register is already the other one:
## it is balls[k.y].x that is compared with 4.
const WRONG_INDEX := """
	ivec2 k = ivec2(FRAGCOORD.xy) % 3;
	float x = balls[k.x].x;
	if (x > 0.0 && balls[k.y].y > 0.0) discard;
	if (x > 1.0) discard;
	if (x > 2.0) discard;
	if (x > 3.0) discard;
	if (x > 4.0) discard;
"""

var main: Main
var hmd
var sections: Array = []        # [name, code, the app's materials that draw it] still to compile
var kept: Array[Shader] = []    # the ones compiled: a material must not lose its shader
var line_instances: Array[RID] = []   # the field lines', one a material (_freeze)
var asked := Vector2i.ZERO      # programs asked for (_asked) by the end of the last section
var before := Vector2i.ZERO     # and by the frame before
var drawing := false            # sections[0] is on the materials
var release := Semaphore.new()  # the occupied threads wait for it


func _initialize() -> void:
	hmd = U.headset()
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.show_check = true      # its shaders too
	root.add_child(main)


func _process(_delta: float) -> bool:
	if main == null:
		return true             # floor_paths.gd refused its argument
	if main.process_mode != Node.PROCESS_MODE_DISABLED:
		# the app's first frames draw what it warms up, then hide it again
		if main.warm > Main.WARM_FOVEATION.size() and main.renderer._warm == 0:
			_freeze()
			sections = _sections()
		return false
	RenderingServer.force_sync()
	var now := _asked()
	var settled := now == before
	before = now
	if not settled:
		return false
	WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(func() -> void: pass))
	if drawing:
		var n := now - asked
		var name: String = sections.pop_front()[0]
		print("compiled %s: %d ubershader, %d specialised" % [name, n.x, n.y])
		U.check("the app draws " + name, n.y > 0)
	asked = now
	drawing = not sections.is_empty()
	if not drawing:
		_compute()
		for i in OS.get_processor_count():
			release.post()
		for inst in line_instances:
			RenderingServer.free_rid(inst)
		U.finish(self, hmd)
		return true
	print("compiling ", sections[0][0])
	# Godot compiles each Shader once, and the app's own are compiled by now
	var sh := Shader.new()
	sh.code = sections[0][1]
	kept.append(sh)
	for m: ShaderMaterial in sections[0][2]:
		m.shader = sh
	before = Vector2i(-1, -1)       # a frame has to draw it first
	return false


## Programs asked for so far, whether compiled yet or not: (ubershader, specialised). An ubershader
## missing until the draw needs it would come after the specialised one and take its name:
## uncounted (PIPELINE_COMPILATIONS_DRAW), it is one too many in the log.
func _asked() -> Vector2i:
	return Vector2i(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION))


## The app stands still with everything it can draw in view, so that a shader's programs are all
## asked for in its own section and no others are.
func _freeze() -> void:
	main.process_mode = Node.PROCESS_MODE_DISABLED
	main.menu.visible = false
	var r := main.renderer
	for inst in r._zone_inst + [r._line_inst]:
		RenderingServer.instance_set_visible(inst, true)
	# the floor's quad has one of these at a time
	for m: ShaderMaterial in r.floor_mats + [r.floor_sample_mat]:
		var quad: MeshInstance3D = r.floor_quad.duplicate()
		quad.material_override = m
		r.add_child(quad)
	# and so have the beams and the field lines, for foveation off and on
	for m: ShaderMaterial in r.beam_mats:
		var beam: MeshInstance3D = r.beams[0].duplicate()
		beam.material_override = m
		r.beams[0].get_parent().add_child(beam)
	for m: ShaderMaterial in r.arrow_mats:
		var lines := RenderingServer.instance_create2(r._line_mm, r.get_world_3d().scenario)
		RenderingServer.instance_set_custom_aabb(lines, AABB(Vector3.ONE * -1e4, Vector3.ONE * 2e4))
		RenderingServer.instance_geometry_set_cast_shadows_setting(lines, RenderingServer.SHADOW_CASTING_SETTING_OFF)
		RenderingServer.instance_geometry_set_material_override(lines, m.get_rid())
		line_instances.append(lines)
	for n: GeometryInstance3D in main.find_children("*", "GeometryInstance3D", true, false):
		if n.material_override is ShaderMaterial:
			n.visible = true
	for i in OS.get_processor_count() - 1:      # the pool has a thread per processor
		WorkerThreadPool.add_task(release.wait, true)


func _sections() -> Array:
	var materials: Array = main.renderer.materials()
	for n: GeometryInstance3D in main.find_children("*", "GeometryInstance3D", true, false):
		if n.material_override is ShaderMaterial:
			materials.append(n.material_override)
	var files := Array(ResourceLoader.list_directory(SHADERS))
	files.sort()
	var out := []
	for file: String in files:
		if file.get_extension() == "gdshader":
			var sh: Shader = load(SHADERS + file)
			out.append([file, sh.code, materials.filter(func(m: ShaderMaterial) -> bool: return m.shader == sh)])
	var grid: Array = out.filter(func(s: Array) -> bool: return s[0] == "check_grid.gdshader")[0]
	out.append(["wrong_index", grid[1].replace("void fragment() {", "void fragment() {" + WRONG_INDEX), grid[2]])
	return out


## The compute programs, built the way the app builds them.
func _compute() -> void:
	for own: CompositorEffect in main.camera.compositor.compositor_effects.filter(func(e: CompositorEffect) -> bool: return e.has_method("_build")):
		var effect = own.get_script().new()
		var name: String = effect.get_script().resource_path.get_file()
		print("compiling ", name)
		effect._rd = RenderingServer.get_rendering_device()
		effect._build()
		U.check("%s builds them all" % name, effect._ubo.is_valid())     # it stops at the first that fails
		print("compiled %s: %s" % [name, " ".join(effect._pipes.keys())])
		effect.release()
	# the check of the picture in flight (BenchPixels): a wrong index there told of bodies missing that were not
	for watch: CompositorEffect in [VertexWatch.new(), PixelWatch.new()]:
		var name: String = watch.get_script().resource_path.get_file()
		print("compiling ", name)
		U.check("%s builds them all" % name, watch._build())
		print("compiled %s: %s" % [name, " ".join(watch._pipes.keys())])
