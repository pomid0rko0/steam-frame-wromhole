extends "res://tests/shader_programs.gd"
## tools/adreno_stats.sh --paths[=name]: the ordinary floor shader, compiled once per path of a
## pixel's ray (floor_paths.json). Leave unlisted decisions dynamic, including the near-lens test
## for a straight ray and the floor distance when tracing a body.
##   godot --path . --render-thread safe -s res://tests/floor_paths.gd [-- name]

const PATHS: Dictionary = preload("res://tests/floor_paths.json").data


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 1 or (args.size() == 1 and not PATHS.has(args[0])):
		printerr("unknown floor path '", " ".join(args), "'. Choose from ", ", ".join(PATHS.keys()))
		quit(2)
		return
	super()


func _sections() -> Array:
	var args := OS.get_cmdline_user_args()
	var out := []
	for name: String in (PATHS.keys() if args.is_empty() else Array(args)):
		var code := "shader_type spatial;\n"
		var force: Dictionary = PATHS[name].force
		for key: String in force:
			code += "#define %s(test) %s\n" % [key, "true" if force[key] else "false"]
		out.append([name, code + "#include \"res://shaders/floor.gdshaderinc\"\n", [main.renderer.floor_mats[0]]])
	return out


func _compute() -> void:
	pass
