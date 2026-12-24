extends SceneTree
## tools/adreno_stats.sh --paths[=name]. Compile the ordinary floor include once per
## path. Leave unlisted decisions dynamic, including the near-lens test for a straight
## ray and the floor distance when tracing a body. The compiler prints its statistics
## after "variant <name>". Allow START for the scene, then WAIT for each pipeline:
## Godot specialises it on a separate thread after the first draw.
##   godot --path . --resolution 320x180 -s res://tests/floor_paths.gd [-- name]

const U := preload("res://tests/util.gd")

const START := 4.0
const WAIT := 1.5
const PATHS: Dictionary = preload("res://tests/floor_paths.json").data

var main: Main
var t := 0.0
var vi := -1
var names: Array[String] = []
var shaders: Array[Shader] = []


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 1 or (args.size() == 1 and not PATHS.has(args[0])):
		printerr("unknown floor path '", " ".join(args), "'. Choose from ", ", ".join(PATHS.keys()))
		quit(2)
		return
	names.assign(PATHS.keys() if args.is_empty() else Array(args))
	for name in names:
		var code := "shader_type spatial;\n"
		var force: Dictionary = PATHS[name].force
		for key: String in force:
			code += "#define %s(test) %s\n" % [key, "true" if force[key] else "false"]
		var sh := Shader.new()
		sh.code = code + "#include \"res://shaders/floor.gdshaderinc\"\n"
		shaders.append(sh)
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "none"
	main.toys.demo = false
	root.add_child(main)


func _process(delta: float) -> bool:
	t += delta
	if t < (START if vi == -1 else WAIT):
		return false
	t = 0.0
	if vi == -1:
		main.menu.visible = false
		main.place(Vector3(9.0, 0.0, 0.0), Vector3(-1.0, 0.0, 0.0))
	vi += 1
	if vi >= shaders.size():
		print("variant end")
		U.finish(self)
		return true
	print("variant ", names[vi])
	main.renderer.floor_mats[0].shader = shaders[vi]
	main.renderer.upload_space()        # a material keeps only its shader's uniforms
	return false
