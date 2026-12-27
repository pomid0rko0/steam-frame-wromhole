extends SceneTree
## In the headset the desktop window keeps its notice but takes no part in the headset's frames
## (Main._draw_window). A window drawn with every frame ties the headset to the desktop's pace.
##   godot --path . --fixed-fps 60 -s res://tests/window_test.gd

const U := preload("res://tests/util.gd")
const NOTICE := Color(0.05, 0.06, 0.08)
var main: Main
var hmd
var drawn := []          # frames that drew the window


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(320, 352))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	RenderingServer.frame_pre_draw.connect(func() -> void:
		if _mode(root) != RenderingServer.VIEWPORT_UPDATE_DISABLED:
			drawn.append(Engine.get_process_frames()))
	_run()


func _mode(v: Viewport) -> int:
	return RenderingServer.viewport_get_update_mode(v.get_viewport_rid())


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## What stays on screen, drawn or not: the notice's text on its background.
func _notice(size: Vector2i) -> bool:
	var img := root.get_texture().get_image()
	var text := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			if img.get_pixel(x, y).get_luminance() > 0.5:
				text += 1
	var back := img.get_pixel(2, 2)
	return img.get_size() == size and absf(back.g - NOTICE.g) < 1.0 / 255.0 and absf(back.b - NOTICE.b) < 1.0 / 255.0 and text > 200


func _run() -> void:
	await _frames(30)
	U.check("the notice is drawn once", drawn.size() == 1, str(drawn))
	U.check("and stays in the window", _notice(root.size))
	U.check("the headset draws every frame", _mode(main.xr_view) == RenderingServer.VIEWPORT_UPDATE_ALWAYS)
	drawn.clear()
	root.size = Vector2i(900, 600)
	await _frames(30)
	U.check("a resized window gets it again, once", drawn.size() == 1 and _notice(Vector2i(900, 600)), str(drawn))
	drawn.clear()
	main._on_session_visible()
	await _frames(10)
	U.check("the dashboard opened: once more", drawn.size() == 1 and _notice(Vector2i(900, 600)), str(drawn))
	U.finish(self, hmd)
