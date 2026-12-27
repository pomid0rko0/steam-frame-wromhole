## Read a build's label and the names of the resources at the given paths as Godot itself finds
## them, without executing the game: test_export.sh checks the exports with it, and frame_build.py's
## own reader. Run in an empty project so that a missing entry cannot fall back to a build.json in
## the checkout.
extends SceneTree


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not ProjectSettings.load_resource_pack(args[0]) or not FileAccess.file_exists("res://build.json"):
		printerr("cannot read build.json from ", args[0])
		quit(1)
		return
	var build: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://build.json"))
	if not (build is Dictionary and build.get("commit") is String):
		printerr("invalid build.json in ", args[0])
		quit(1)
		return
	print("metadata: ", JSON.stringify(build))
	print("build: ", build.commit, " ", build.get("source_commit", "-"))
	for path in args.slice(1):
		if ResourceLoader.exists("res://" + path):
			print("resource: ", path, " ", ResourceLoader.load("res://" + path).resource_name)
	quit()
