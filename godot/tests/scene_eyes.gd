extends SceneTree
## The agent must get the same frame and correct eye. The source of truth here is the
## multiview target read back directly (a simulated headset permits that, OpenXR does not).
## Changing poses, canted eyes, asymmetric frusta. Compare each layer with its own image
## and the other eye's. Run by tools/test_stereo.sh.
const U := preload("res://tests/util.gd")
const Eyes := preload("res://scene/eyes.gd")
const FRAMES := [12, 45]
var eyes := Eyes.new()
var hmd
var main: Main
var count := 0
var expected := {}
var shots := {}
var deadline_ms := 0


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(320, 352))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


func _process(_delta: float) -> bool:
	count += 1
	if count == 2:
		main.camera.compositor.compositor_effects = [main.foveation, main.renderer.zone_sections, eyes]
		main.menu.visible = false
	if count == 11:
		U.check("capture ready before first use, no readback", eyes._pipe.is_valid() and not eyes._buffer.is_valid() and not eyes.enabled)
	if count in FRAMES:
		main.foveation.set_level(0 if count == FRAMES[0] else 4)
		eyes.request(0, _captured.bind(count))
		# --fixed-fps can simulate many frames before the PNG worker runs.
		# Allow real time for the response, as in scene/mcp.gd's capture timeout.
		deadline_ms = Time.get_ticks_msec() + 10_000
	var frame := count - 1
	if frame in FRAMES:
		U.check("ordinary draws do not split the render pass", not eyes.enabled)
		expected[frame] = []
		for i in 2:
			var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), i)
			img.convert(Image.FORMAT_RGB8)
			expected[frame].append(img)
		hmd.head.basis = Basis(Vector3.UP, -0.5)
	# Compare only after both reference draws. The first reply can arrive
	# after the pose change, so match by request frame, never by arrival order.
	if frame >= FRAMES[-1] and (shots.size() == FRAMES.size() or Time.get_ticks_msec() >= deadline_ms):
		for f: int in FRAMES:
			if U.check("snapshot of frame %d arrived" % f, shots.has(f)):
				_check(shots[f].pair, shots[f].error, expected[f], f)
		eyes.release()
		U.finish(self, hmd)
		return true
	return false


func _captured(pair: Array, error: String, frame: int) -> void:
	if U.check("one response for frame %d" % frame, not shots.has(frame)):
		shots[frame] = {"pair": pair, "error": error}


func _check(pair: Array, error: String, reference: Array, frame: int) -> void:
	if not U.check("both eyes returned", pair.size() == 2 and error == "", error):
		return
	for i in 2:
		var got := Image.new()
		got.load_png_from_buffer(Marshalls.base64_to_raw(pair[i].png))
		got.convert(Image.FORMAT_RGB8)
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(got.get_data())
		U.check("RGB digest of eye %d" % i, digest.finish().hex_encode() == pair[i].rgb8_sha256)
		if not U.check("native size", got.get_size() == hmd.size and pair[i].size == [hmd.size.x, hmd.size.y]):
			continue
		# The viewport and the capture shader round sRGB to eight bits independently.
		# A mean can hide a bad pixel or reject a correct frame when many values
		# round to adjacent codes. Allow one step in each channel at every pixel.
		var own: Dictionary = reference[i].compute_image_metrics(got, false)
		var other: float = reference[1 - i].compute_image_metrics(got, false).mean
		U.check("eye %d: the correct layer and frame %d" % [i, frame], own.max <= 1 and other > own.mean * 4.0,
				"max %d/255, mean %f other %f" % [own.max, own.mean, other])
