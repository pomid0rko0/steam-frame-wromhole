## Read the embedded metadata without executing the game. Run in an empty project so that
## a missing entry cannot fall back to a build.json in the checkout. The export test can
## also ask for the names of its own resources at specific paths.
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
	if args.size() == 2 and args[1] == "--json":
		print("metadata: ", JSON.stringify(build))
		quit()
		return
	print("build: ", build.commit, " ", build.get("source_commit", "-"))
	for path in args.slice(1):
		if ResourceLoader.exists("res://" + path):
			print("resource: ", path, " ", ResourceLoader.load("res://" + path).resource_name)
	quit()
