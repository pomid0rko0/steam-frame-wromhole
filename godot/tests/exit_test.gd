extends SceneTree
## The app ends its process although low-priority work still waits for a worker thread, as pipelines do
## after a new view (Main._exit_tree): here far more of it than runs at once, queued by a node that
## leaves the tree just before Main. The verdict cannot say how it went: without Main's wait this run
## never ends, and it fails for that (tools/run_godot.py), as it does for a resource left behind.
##   godot --path . --resolution 160x90 -s res://tests/exit_test.gd

const U := preload("res://tests/util.gd")

var main: Main
var frames := 0


class Late extends Node:
	func _exit_tree() -> void:
		for i in 4 * OS.get_processor_count():
			WorkerThreadPool.add_task(OS.delay_msec.bind(20))


func _initialize() -> void:
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "none"
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	if frames < 10:
		return false
	# foveation and the arrows make the rest of what there is to free
	main.foveation.set_level(5)
	main.set_gravity_view(2)
	if frames < 14:
		return false
	main.add_child(Late.new())
	U.check("work is queued as the app exits", main.get_child(-1) is Late)
	U.finish(self)
	return true
