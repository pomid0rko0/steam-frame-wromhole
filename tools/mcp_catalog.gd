extends SceneTree
## Freeze exactly the public schema for clients without Godot. After importing godot/:
## nix develop -c godot --headless --xr-mode off --path godot -s "$PWD/tools/mcp_catalog.gd" -- "$PWD/tools/mcp_catalog.json"

const Tools := preload("res://scene/tools.gd")
const Peer := preload("res://scene/peer.gd")


func _initialize() -> void:
	var file := FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.WRITE)
	if not file:
		quit(1)
		return
	file.store_line('{')
	file.store_line('  "_generated": "tools/mcp_catalog.gd from godot/scene/tools.gd and peer.gd",')
	file.store_line('  "versions": ' + JSON.stringify(Peer.VERSIONS) + ',')
	file.store_line('  "tools": [')
	var tools := Tools.list().values()
	for i in tools.size():
		file.store_line('    ' + JSON.stringify(tools[i], "", false) + (',' if i + 1 < tools.size() else ''))
	file.store_line('  ]')
	file.store_line('}')
	quit()
