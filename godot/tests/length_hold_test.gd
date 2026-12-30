extends SceneTree
## A stub of the trial's (own.py), not to be merged.
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/length_hold_test.gd
const U := preload("res://tests/util.gd")
func _initialize() -> void:
	U.check("nothing: the scripted play is another in this trial", true)
	U.finish(self)
