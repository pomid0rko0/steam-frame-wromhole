extends SceneTree
## The agent must get the same frame and correct eye. The source of truth here is the
## multiview target read back directly (a simulated headset permits that, OpenXR does not).
## Changing poses, canted eyes, asymmetric frusta. Compare each layer with its own image
## and the other eye's. Run by tools/test_stereo.sh.
## A capture must cost the frames little: memory taken in advance, a small part read per draw.
const U := preload("res://tests/util.gd")
const Eyes := preload("res://scene/eyes.gd")
const Frame := preload("res://scene/frame.gd")
var asked: Array[int] = []    # the frames of the requests
var eyes: Eyes
var hmd
var main: Main
var count := 0
var expected := {}
var shots := {}
var deadline_ms := 0
var memory: Array[RID] = []
var shot: Eyes.Shot
var seen := 0
var most := 0    # bytes within one draw
var waiting := 0    # parts at most, with the worker held up
var held := false


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(320, 352))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


func _process(_delta: float) -> bool:
	count += 1
	if count == 2:
		main.menu.visible = false
		eyes = Eyes.new(main.xr_view)
		main.add_child(eyes)
		# As scene/mcp.gd does.
		RenderingServer.frame_post_draw.connect(eyes.pull)
		eyes.tree_exiting.connect(eyes.release)
	if not eyes:
		return false
	eyes.fit(main.xr_view.size)
	if eyes._shot and eyes._shot != shot:
		shot = eyes._shot
		seen = 0
	if shot:
		most = maxi(most, shot.asked - seen)
		seen = shot.asked
		waiting = maxi(waiting, shot.parts.size())
	if count == 11:
		memory = [eyes._pair, eyes._buffer]
		U.check("capture ready before first use, no readback", memory.all(func(r): return r.is_valid()) and eyes._copy_pipe.is_valid()
				and eyes._pair_size == hmd.size and _idle() and not shot)
	# A second request drops an unfinished first one.
	if (count == 12 and asked.is_empty()) or (count >= 45 and asked.size() == 1 and (shots.size() == 1 or Time.get_ticks_msec() >= deadline_ms)):
		main.foveation.set_level(4 if asked else 0)
		if asked and eyes._task < 0:
			# The worker is busy elsewhere for a while. The parts must not pile up meanwhile.
			eyes._task = WorkerThreadPool.add_task(OS.delay_msec.bind(1000))
			held = true
		asked.append(count)
		# Views fills the eyes of a frame while it is drawn.
		var frame_drawn := Frame.new()
		frame_drawn.eyes = [Transform3D(), Transform3D()]
		eyes.request(0, frame_drawn, _captured.bind(count))
		# --fixed-fps can simulate many frames before the PNG worker runs.
		# Allow real time for the response, as in scene/mcp.gd's capture timeout.
		deadline_ms = Time.get_ticks_msec() + 10_000
	var frame := count - 1
	if frame in asked:
		U.check("ordinary draws copy nothing", _idle())
		expected[frame] = []
		for i in 2:
			var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), i)
			img.convert(Image.FORMAT_RGB8)
			expected[frame].append(img)
		hmd.head.basis = Basis(Vector3.UP, -0.5)
	# Compare only after both reference draws. The first reply can arrive
	# after the pose change, so match by request frame, never by arrival order.
	if asked.size() == 2 and frame >= asked[1] and ((shots.size() == 2 and not eyes._shot) or Time.get_ticks_msec() >= deadline_ms):
		for f: int in asked:
			if U.check("snapshot of frame %d arrived" % f, shots.has(f)):
				_check(shots[f].pair, shots[f].error, expected[f], f)
		var whole: int = 2 * hmd.size.y * (3 * hmd.size.x + 1)
		U.check("a small part of the pair per draw, in the same memory", memory == [eyes._pair, eyes._buffer]
				and most == 262144 and shot.asked == whole, "up to %d of %d bytes" % [most, whole])
		U.check("... which holds nothing once the pair is ready", shot.parts.is_empty() and not eyes._shot)
		U.check("the reading waits for a slow worker", held and waiting in [2, 3], "%d of 4 parts at most" % waiting)
		_noise()
		U.finish(self, hmd)
		return true
	return false


## Noise takes more room compressed, and no picture is too small or too large for it. By the bytes of
## the scanlines: the fewest, both sides of 1 KB and of 17 KB, one part and a row more, a piece of the
## answer and a row more, several parts with rows that part in the middle.
func _noise() -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 1
	var noise := PackedByteArray()
	noise.resize(4 * 340_000)
	for i in 340_000:
		noise.encode_u32(4 * i, random.randi())
	for size: Vector2i in [Vector2i(1, 1), Vector2i(1, 2), Vector2i(2, 145), Vector2i(42, 8), Vector2i(64, 70), Vector2i(21, 260),
			Vector2i(33, 167), Vector2i(85, 767), Vector2i(85, 768), Vector2i(85, 1024), Vector2i(85, 1025), Vector2i(701, 640)]:
		var rgb := noise.slice(0, 3 * size.x * size.y)
		var lines := PackedByteArray()
		for y in size.y:
			lines.append(0)    # no filter
			lines.append_array(rgb.slice(3 * size.x * y, 3 * size.x * (y + 1)))
		var own := Eyes.Shot.new()
		own.size = size
		own.done = func(_pair: Array, _error: String) -> void: pass
		var some: Array[PackedByteArray] = []
		for eye in 2:
			for at in range(0, lines.size(), Eyes.PART):
				some.append(lines.slice(at, at + Eyes.PART))
		own.compress(some)
		U.check("noise %s: both eyes" % size, own.pair.size() == 2)
		for eye in own.pair:
			var img := Image.new()
			U.check("noise %s, %d bytes, %d pieces" % [size, lines.size(), eye.png.size()], img.load_png_from_buffer(_png(eye)) == OK
					and img.get_size() == size and img.get_data() == rgb)


func _idle() -> bool:
	return RenderingServer.viewport_get_update_mode(eyes.get_viewport_rid()) == RenderingServer.VIEWPORT_UPDATE_DISABLED


func _captured(pair: Array, error: String, frame: int) -> void:
	if U.check("one response for frame %d" % frame, not shots.has(frame)):
		shots[frame] = {"pair": pair, "error": error}


func _png(eye: Dictionary) -> PackedByteArray:
	var text := PackedByteArray()
	for piece: PackedByteArray in eye.png:
		text.append_array(piece)
	return Marshalls.base64_to_raw(text.get_string_from_ascii())


## What the PNG's compressed chunks hold.
func _scanlines(png: PackedByteArray) -> PackedByteArray:
	var data := PackedByteArray()
	var at := 8
	while at < png.size():
		var n := png[at] << 24 | png[at + 1] << 16 | png[at + 2] << 8 | png[at + 3]
		if png.slice(at + 4, at + 8).get_string_from_ascii() == "IDAT":
			data.append_array(png.slice(at + 8, at + 8 + n))
		at += 12 + n
	return data.decompress(hmd.size.y * (3 * hmd.size.x + 1), FileAccess.COMPRESSION_DEFLATE)


func _check(pair: Array, error: String, reference: Array, frame: int) -> void:
	if not U.check("both eyes returned", pair.size() == 2 and error == "", error):
		return
	for i in 2:
		var got := Image.new()
		var png := _png(pair[i])
		U.check("a PNG by libpng's strict reading", got.load_png_from_buffer(png) == OK and got.get_format() == Image.FORMAT_RGB8)
		var lines := _scanlines(png)
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(lines)
		U.check("digest of eye %d's scanlines" % i, lines.size() == hmd.size.y * (3 * hmd.size.x + 1)
				and digest.finish().hex_encode() == pair[i].pixels_sha256)
		if not U.check("native size", got.get_size() == hmd.size and pair[i].size == [hmd.size.x, hmd.size.y]):
			continue
		var own: Dictionary = reference[i].compute_image_metrics(got, false)
		var other: float = reference[1 - i].compute_image_metrics(got, false).mean
		U.check("eye %d: the correct layer and frame %d" % [i, frame], own.max == 0 and other > own.mean * 4.0,
				"max %d/255, mean %f other %f" % [own.max, own.mean, other])
