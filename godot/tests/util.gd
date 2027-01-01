extends RefCounted
## What the test scripts share. A test's checks print "PASS <name>  <detail>" or "FAIL <name>
## <detail>", and it ends with "FAILURES: n" and exit status 1 on any (tools/test.sh shows the FAIL
## lines). Also: keys, the simulated headset and controllers, both eyes' pictures, Godot's own red
## geometry for the stereo tests to compare the renderer with.
## In a test script main._ready has not run during _initialize (set main's fields there) and has
## by the first _process; each frame the test's _process runs before main's.

const FakeHmd := preload("res://tests/fake_hmd.gd")
const HEAD_0 := Vector3(0.0, 1.6, 0.0)               # headset case 0: the head in the room
const FRUSTUM_0 := Vector4(-1.0, 1.0, -1.1, 1.1)     # its frusta (tangents: left, right, bottom, top)
const IPD := 0.064
const FRAME := "/interaction_profiles/valve/frame_controller_valve"
const GENERIC := "/interaction_profiles/khr/generic_controller"
const TOUCH := "/interaction_profiles/oculus/touch_controller"
# Keep the expected paths independent of the action map (README.md, «Как добавить действие OpenXR»).
# A single unsupported binding can cost the whole profile, e.g. grip_surface/pose on Touch in Monado.
const L := "/user/hand/left/"
const R := "/user/hand/right/"
const POSES := {"aim_pose": [L + "input/aim/pose", R + "input/aim/pose"],
	"grip_pose": [L + "input/grip/pose", R + "input/grip/pose"]}
const STICKS := {"trigger": [L + "input/trigger/value", R + "input/trigger/value"],
	"grip": [L + "input/squeeze/value", R + "input/squeeze/value"],
	"primary": [L + "input/thumbstick", R + "input/thumbstick"],
	"primary_click": [L + "input/thumbstick/click", R + "input/thumbstick/click"],
	"haptic": [L + "output/haptic", R + "output/haptic"]}
const BINDINGS := {
	FRAME: {
		"menu_button": [L + "input/view/click", R + "input/menu/click"],
		"ax_button": [R + "input/a/click"],
		"by_button": [R + "input/b/click"],
		"dpad_up": [L + "input/dpad_up/click"],
		"dpad_down": [L + "input/dpad_down/click"],
		"dpad_left": [L + "input/dpad_left/click"],
		"dpad_right": [L + "input/dpad_right/click"],
		"bumper": [L + "input/bumper/click", R + "input/bumper/click"],
	},
	GENERIC: {
		"ax_button": [L + "input/primary/click", R + "input/primary/click"],
		"by_button": [L + "input/secondary/click", R + "input/secondary/click"],
	},
	TOUCH: {
		"menu_button": [L + "input/menu/click"],
		"ax_button": [L + "input/x/click", R + "input/a/click"],
		"by_button": [L + "input/y/click", R + "input/b/click"],
	},
	"/interaction_profiles/ext/eye_gaze_interaction": {
		"eye_gaze_pose": ["/user/eyes_ext/input/gaze_ext/pose"],
	},
}

static var fails := 0


static func check(name: String, ok: bool, detail := "") -> bool:
	print(("PASS " if ok else "FAIL ") + name + ("  " + detail if detail != "" else ""))
	if not ok:
		fails += 1
	return ok


static var _place := ""
static var _since := 0

## For a test whose frames take as long as the machine makes them: whether it is stuck, by its frames.
## First in every _process, before any return and before what may fail there, or it could go on for
## ever. n: how many frames there have been; place: the step it is at. Stuck: more than `same` frames
## at one step, or `whole` in all, when the steps go round and round. Says that the test is alive once
## in a second of Monado's frames: when they stop coming, tools/run_godot.py ends the run.
static func stuck(n: int, place: String, same: int, whole: int) -> bool:
	if place != _place:
		_place = place
		_since = n
	if n % 20 == 0:
		print("alive: frame %d, %s" % [n, place])
	return (n - _since > same or n > whole) and not check("the test gets to its end", false,
			"%d frames in all, %d of them here: %s" % [n, n - _since, place])


## The larger error of two, for a loop's worst one. NaN counts as the largest and stays: maxf drops it,
## and a check that the worst is small would pass on a result that is no number.
static func worst(a: float, b: float) -> float:
	return a if is_nan(a) or a >= b else b


static func length_row(main: Node) -> Menu.Row:
	for row: Menu.Row in main.menu.rows:
		if row.key == "length":
			return row
	return null


## Every toy there may be, in the throat, its centre lift metres high, and the menu open at the row of its length.
## Held there (the D-pad of the left hand), it makes the heaviest frames of the game (issues #336, #375).
static func fill_throat(main: Node, lift: float) -> void:
	main.menu.set_open(false)
	main.set_length(Main.LENGTH)
	main.set_lift(lift)
	var sp: WormholeSpace = main.space
	var world: BallWorld = main.toys.world
	world.balls.clear()
	world.cubes.clear()
	var floored := absf(sp.lift) < sp.rho0      # the floor cuts the throat: they lie on it
	var low := func(angle: float) -> Vector3:
		var z := -sp.lift / sp.rho0 - 0.02      # settle brings it up from there
		return Vector3(sqrt(1.0 - z * z) * cos(angle), sqrt(1.0 - z * z) * sin(angle), z)
	for i in BallWorld.MAX_BALLS:
		var n: Vector3 = low.call(0.3 * i) if floored else Vector3(0.75, 0.1 * i - 0.35, 0.66).normalized()
		var ball := world.add((0.7 - 0.2 * i) * sp.Lc, n, Vector4.ZERO, 0.3, Color.RED)
		if floored:
			world.settle(ball)
	for i in BallWorld.MAX_CUBES:
		var n: Vector3 = low.call(0.3 * (i + 0.5)) if floored else Vector3(0.6, 0.5 - 0.2 * i, 0.62).normalized()
		var e := n.cross(Vector3(0.0, 0.0, 1.0)).normalized()
		var g := n.cross(e)
		var cube := world.add_cube((0.28 * i - 0.7) * sp.Lc, n, Vector4.ZERO,
				[Vector4(0.0, e.x, e.y, e.z), Vector4(0.0, g.x, g.y, g.z), Vector4(1.0, 0.0, 0.0, 0.0)], Vector3.ZERO, 0.25, Color.GREEN)
		if floored:
			world.settle(cube)
	main.menu.set_open(true)
	main.menu.select("length")


## What the app's next start will find in its settings.
static func kept(main: Main, section: String, key: String, default: Variant) -> Variant:
	main.settings.written()
	return Settings.new().value(section, key, default)


## The settings with the throat as a wearer left it, for the next start of the app (Menu._slid).
static func keep_throat(length: float, lift: float) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("throat", "length", length)
	cfg.set_value("throat", "lift", lift)
	cfg.save(Settings.FILE)


## The throat m metres long, as the wearer makes it so: by the menu's row, A first, then the stick.
## Set past the menu, a later slide of the row could start from another length than the test thinks.
static func set_length(main: Node, m: float) -> void:
	var row := length_row(main)
	row.act()
	var by := log((m + Menu.LENGTH_PAD) / (Main.LENGTH + Menu.LENGTH_PAD)) / Menu.LENGTH_RATE
	if by != 0.0:
		row.slide(int(signf(by)), absf(by) + 1e-9)    # a hair on: at 0 and LENGTH_MAX it stops exactly there
	var now: float = 2.0 * main.space.Lc
	if absf(now - m) > 1e-4:
		check("the menu's row takes the throat to %.1f m" % m, false, "it is %.4f m" % now)


## The last line and the exit status.
static func finish(tree: SceneTree, hmd: XRInterface = null, trackers: Array = []) -> void:
	print("FAILURES: ", fails)
	unplug(hmd, trackers)
	tree.quit(1 if fails > 0 else 0)


## What the kernel says of this thread: the line of that file that begins so. (Read whole, such a file is
## empty: its size is 0.)
static func kernel(file: String, begins: String) -> String:
	var f := FileAccess.open("/proc/thread-self/" + file, FileAccess.READ)
	while f:
		var line := f.get_line()
		if line.begins_with(begins) or line == "":
			return line.trim_prefix(begins)
	return ""


## Take down a simulated headset and controller trackers: left up at exit, they abort Godot, and the
## exit status would say nothing.
static func unplug(hmd: XRInterface, trackers: Array) -> void:
	for t: XRTracker in trackers:
		XRServer.remove_tracker(t)
	if hmd:
		XRServer.primary_interface = null
		hmd.uninitialize()
		XRServer.remove_interface(hmd)


## A key press or release, as the desktop's input: seen from the next frame on, or at once with
## flush (for a test that calls main._process itself).
static func key(code: Key, down: bool, flush := false) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = down
	Input.parse_input_event(ev)
	if flush:
		Input.flush_buffered_events()


## The simulated headset (fake_hmd.gd, or hmd: an instance of a script that extends it), made the
## primary interface. case 0: the head straight up at HEAD_0, parallel eyes IPD apart, symmetric
## frusta FRUSTUM_0; 1: the head turned, pitched (pitch, degrees), rolled and displaced, the eyes
## canted outward, asymmetric frusta. size: each eye's pixels (zero: fake_hmd.gd's).
static func headset(case := 0, pitch := -12.0, size := Vector2i.ZERO, hmd: XRInterface = null) -> XRInterface:
	if hmd == null:
		hmd = FakeHmd.new()
	if size != Vector2i.ZERO:
		hmd.size = size
	if case == 0:
		hmd.setup(Transform3D(Basis.IDENTITY, HEAD_0), IPD, 0.0, FRUSTUM_0)
	else:
		var b := Basis.from_euler(Vector3(deg_to_rad(pitch), deg_to_rad(30.0), deg_to_rad(8.0)))
		hmd.setup(Transform3D(b, Vector3(0.35, 1.5, -0.25)), IPD, 10.0, Vector4(-1.2, 0.9, -1.15, 1.0))
	XRServer.add_interface(hmd)
	hmd.initialize()
	XRServer.primary_interface = hmd
	return hmd


const LENS_PARTS := 24          # of the ring that lenses_hide hides


## What the lenses never show of the pictures: a black mesh like the runtime's (OpenXRVisibilityMask), drawn before all else as Godot draws that
## one (openxr_visibility_mask_extension.cpp). For the camera to hold; lenses_hide says what it hides.
static func lens_mask() -> MeshInstance3D:
	var mask := MeshInstance3D.new()
	var black := Shader.new()
	black.code = """shader_type spatial;
render_mode unshaded, shadows_disabled, cull_disabled, fog_disabled;
void vertex() {
	POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	if (int(VERTEX.z) == VIEW_INDEX) {
		POSITION = PROJECTION_MATRIX * vec4(vec3(VERTEX.xy, -1.0) + EYE_OFFSET, 1.0);
		POSITION = vec4(POSITION.xy / POSITION.w, 1.0, 1.0);
	}
}
void fragment() { ALBEDO = vec3(0.0); }"""
	var mat := ShaderMaterial.new()
	mat.shader = black
	mask.material_override = mat
	mask.custom_aabb = AABB(Vector3.ONE * -1e3, Vector3.ONE * 2e3)
	return mask


## Hides all but a circle of each picture, reach metres round a point a metre ahead of the eye, most by the nose as the lenses do; only so many of
## LENS_PARTS of the ring round it. 0: nothing, the mask is as it was but not drawn.
static func lenses_hide(main: Main, mask: MeshInstance3D, reach: float, parts := LENS_PARTS) -> void:
	var at := PackedVector3Array()
	var tris := PackedInt32Array()
	for v in 2:
		var first := at.size()
		var middle := Vector2(0.1 if v == 1 else -0.1, 0.05)
		for i in LENS_PARTS:
			var out := Vector2.from_angle(TAU * i / LENS_PARTS)
			for r: Vector2 in [middle + reach * out, middle + 4.0 * out]:
				at.append(Vector3(r.x, r.y, v))
			if i >= parts:
				continue
			var j := (i + 1) % LENS_PARTS
			for k: int in [2 * i, 2 * i + 1, 2 * j, 2 * j, 2 * i + 1, 2 * j + 1]:
				tris.append(first + k)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = at
	arrays[Mesh.ARRAY_INDEX] = tris
	mask.visible = reach > 0.0
	if mask.visible:
		var m := ArrayMesh.new()
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mask.mesh = m
	# as the app takes the runtime's
	main.vis_mask = mask
	main._take_vis_mask()


## A controller tracker with the app's inputs at rest.
static func controller(tracker_name: StringName) -> XRControllerTracker:
	var t := XRControllerTracker.new()
	t.name = tracker_name
	t.profile = GENERIC
	t.set_input(&"primary", Vector2.ZERO)
	t.set_input(&"trigger", 0.0)
	t.set_input(&"grip", 0.0)
	for b in [&"primary_click", &"ax_button", &"by_button", &"menu_button", &"dpad_up", &"dpad_down",
			&"dpad_left", &"dpad_right", &"bumper"]:
		t.set_input(b, false)
	XRServer.add_tracker(t)
	return t


## The bindings a profile should have: its own (BINDINGS) and, on a controller, the poses, sticks,
## triggers, grips and haptics.
static func bindings(path: String) -> Dictionary:
	var want: Dictionary = BINDINGS[path].duplicate()
	if path != "/interaction_profiles/ext/eye_gaze_interaction":
		want.merge(POSES)
		want.merge(STICKS)
	return want


## openxr_action_map.tres has exactly these profiles, and in each exactly the bindings above.
static func check_bindings() -> void:
	var am: OpenXRActionMap = load("res://openxr_action_map.tres")
	check("action map: these profiles only", am.get_interaction_profile_count() == BINDINGS.size(),
			"%d profiles" % am.get_interaction_profile_count())
	for path: String in BINDINGS:
		var profile := am.find_interaction_profile(path)
		if profile == null:
			check("action map has " + path, false, "no such profile")
			continue
		var have := {}
		for i in profile.get_binding_count():
			var b := profile.get_binding(i)
			have[b.action.resource_name] = have.get(b.action.resource_name, []) + [b.binding_path]
		var want := bindings(path)
		var actions := want.duplicate()
		actions.merge(have)
		for action: String in actions:
			var h: Array = have.get(action, [])
			var w: Array = want.get(action, []).duplicate()     # BINDINGS' own are read-only
			h.sort()
			w.sort()
			check("%s: %s" % [path.get_file(), action], h == w, "bound to %s, expected %s" % [h, w])


## A picture for a comparison to judge. Not written, it could be an older run's.
static func save(img: Image, path: String) -> void:
	var error := img.save_png(path)
	check("saved " + path.get_file(), error == OK, "" if error == OK else error_string(error))


## A stand-in for SteamVR with this rate for the app (0: none), in the folder it returns: its settings
## file and a vrcmd. "value" is the rate it has in memory, "log" what it was asked for, "lib" and "preload"
## the library path and preload vrcmd was given. With a file "broken" there vrcmd fails, with "slow" it
## takes the seconds in it first.
static func fake_steamvr(app: String, hz: float) -> String:
	var dir := ProjectSettings.globalize_path("user://fake_steamvr")
	DirAccess.make_dir_recursive_absolute(dir + FrameRate.VRSETTINGS.get_base_dir())
	steamvr_file(app, hz)
	store(dir + "/value", "%.0f" % hz)
	store(dir + "/log", "")
	store(dir + "/vrcmd", "#!/bin/sh\nd=$(dirname \"$0\")\n[ ! -e \"$d/slow\" ] || sleep \"$(cat \"$d/slow\")\"\n[ ! -e \"$d/broken\" ] || exit 1\n"
			+ "echo \"$LD_LIBRARY_PATH\" > \"$d/lib\"\necho \"$LD_PRELOAD\" > \"$d/preload\"\n"
			+ "case $1 in --settings-float) [ \"$(cat \"$d/value\")\" = 0 ] || echo \"$2=$(cat \"$d/value\").000000\"; exit ;;\n"
			+ "--set-settings-float) ;; *) exit 2 ;; esac\necho \"$2 $3\" >> \"$d/log\"\necho \"$3\" > \"$d/value\"\n")
	OS.execute("chmod", ["+x", dir + "/vrcmd"])
	return dir


## Its settings file, which the real one writes when it likes: vrcmd above leaves it as it was.
static func steamvr_file(app: String, hz: float) -> void:
	store(ProjectSettings.globalize_path("user://fake_steamvr") + FrameRate.VRSETTINGS,
			JSON.stringify({"steam.app." + app: {FrameRate.SETTING: hz} if hz > 0.0 else {}, "steamvr": {}}))


## r finds that stand-in, as on the Frame when the app starts from the Steam library.
static func from_steam(r: FrameRate, app: String) -> void:
	var home := OS.get_environment("HOME")
	var dir := ProjectSettings.globalize_path("user://fake_steamvr")
	OS.set_environment("SteamAppId", app)
	OS.set_environment("HOME", dir)
	r.vrcmd = dir + "/vrcmd"
	r.find_app_setting()
	OS.set_environment("HOME", home)     # user:// may follow HOME


## A stand-in for SteamOS' steamosctl, the file it returns, and for the GPU's devfreq directory, <it>.gpu.
## fixed: the clock SteamOS is set to, MHz; 0: the governor's choice between the limits, a low one.
## Its answers are the Frame's (steamos-manager 26.4): the level "auto" whatever is set, for the clock
## set the one of the moment. A clock set under "auto" changes nothing. Every change is in <it>.log.
## With a file <it>.broken there it fails, with <it>.deaf it says yes and does nothing, with <it>.slow
## it takes the seconds in it.
static func fake_steamosctl(fixed := 0) -> String:
	var ctl := ProjectSettings.globalize_path("user://fake_steamosctl")
	var gpu := ctl + ".gpu"
	DirAccess.make_dir_recursive_absolute(gpu)
	store(gpu + "/available_frequencies", "231000000 500000000 578000000 680000000 903000000\n")
	store(gpu + "/min_freq", "%d000000\n" % (fixed if fixed else 231))
	store(gpu + "/max_freq", "%d000000\n" % (fixed if fixed else 903))
	store(gpu + "/cur_freq", "%d000000\n" % (fixed if fixed else 629))
	store(ctl + ".level", "manual\n" if fixed else "auto\n")
	store(ctl + ".log", "")
	store(ctl, """#!/bin/sh
gpu=$0.gpu
freq() { echo "$2"000000 > "$gpu/new"; mv "$gpu/new" "$gpu/$1_freq"; }
limits() { freq min "$1"; freq max "$2"; freq cur "$3"; }
read -r level < "$0.level"
case $1 in
get-gpu-performance-level) echo 'GPU performance level: auto'; exit ;;
get-manual-gpu-clock-max) echo 'Manual GPU Clock Max: 903'; exit ;;
get-manual-gpu-clock) read -r hz < "$gpu/cur_freq"; echo "Manual GPU Clock: $((hz / 1000000))"; exit ;;
esac
[ ! -e "$0.slow" ] || sleep "$(cat "$0.slow")"
[ ! -e "$0.broken" ] || exit 1
if [ ! -e "$0.deaf" ]; then case "$1 $2" in
'set-gpu-performance-level auto') echo auto > "$0.level"; limits 231 903 629 ;;
'set-gpu-performance-level manual') echo manual > "$0.level"; limits 567 567 567 ;;
set-manual-gpu-clock*) [ "$level" = auto ] || limits "$2" "$2" "$2" ;;
*) exit 2 ;;
esac; fi
echo "$1 $2" >> "$0.log"
""")
	OS.execute("chmod", ["+x", ctl])
	return ctl


## Where that GPU's clock is kept: "231..903" is the governor's range, "903..903" a clock held.
static func gpu_limits(ctl: String) -> String:
	return "%d..%d" % ["min", "max"].map(func(k: String) -> int:
		return FrameRate.read_line(ctl + ".gpu/%s_freq" % k).to_int() / 1_000_000)


static func store(path: String, s: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(s)
	f.close()


## Both eyes' pictures of the XR view: <prefix>_<mode>_left.png and _right.png.
static func save_eyes(main: Main, prefix: String, mode: String) -> void:
	var rid: RID = main.xr_view.get_texture().get_rid()
	for i in 2:
		var img: Image = RenderingServer.texture_2d_layer_get(rid, i)
		img.convert(Image.FORMAT_RGB8)
		save(img, prefix + "_" + mode + ("_left.png" if i == 0 else "_right.png"))


## What tools/compare/curved.py traces each eye's rays by: the space, the head as the renderer has it, the
## eyes' poses and frusta, where the headset says they look (in the room: with no eye tracking, ahead), the
## foveation; no bodies yet (balls: {c, r}, cubes: {c, e1, e2, half}).
static func rays(main: Main, hmd: XRInterface) -> Dictionary:
	var hp: Array = main._head_pose
	var eyes := []
	for v in 2:
		var t: Transform3D = hmd.head * hmd.eyes[v]
		eyes.append({"basis": [v3(t.basis.x), v3(t.basis.y), v3(t.basis.z)], "origin": v3(t.origin),
				"frustum": v4(hmd.frusta[v])})
	var sp: WormholeSpace = main.space
	return {"profile": [sp.rho0, sp.h, sp.fillet], "lift": sp.lift, "size": [hmd.size.x, hmd.size.y],
		"head": {"l": hp[0], "n": v3(hp[1]), "frame": Array(hp[2]).map(v4), "pos": v3(main.camera.transform.origin)},
		"eyes": eyes, "gaze": v3(hmd.head.basis * (Vector3.FORWARD if hmd.gaze == Vector3.ZERO else hmd.gaze)), "balls": [], "cubes": [],
		"fovea": Array(main.foveation.fovea) if main.foveation.level > 0 else []}


## And what tools/compare/view.py needs of everything else there is to see: the scene's objects as the scene has
## them (not as the renderer sends them: that is what is checked), the floor's look, the field lines if they are shown.
static func seen(main: Main) -> Dictionary:
	var ren: Renderer = main.renderer
	var chunks := Renderer.line_chunks(main.space) if ren.gravity_view == 2 else {"in": [], "data": []}
	var shown: bool = ren.statics[0].visible          # show_scene
	return {"gravity": ren.gravity_view > 0,
		"scene": main.scene if shown else {}, "colours": {"spheres": Renderer.SPHERE_COLORS.map(rgb), "pillars": rgb(Renderer.PILLAR_COLOR),
			"boxes": rgb(Renderer.BOX_COLOR)},
		"lines": {"vertices": Array(chunks["in"]), "data": Array(chunks.data), "steps": Renderer.LINE_STEPS,
			"arrows": Renderer.LINE_ARROWS, "images": Renderer.LINE_IMAGES, "rim": Renderer.ARROW_RIM_COLOR.r,
			"top": Renderer.LINE_TOP, "reach": Renderer.LINE_REACH, "step": Renderer.LINE_STEP, "gap": Renderer.ARROW_GAP,
			"glow": Renderer.ARROW_GLOW, "wide": Renderer.LINE_WIDTH, "edge": Renderer.ARROW_RIM,
			"arrow": [Renderer.ARROW_LENGTH, Renderer.ARROW_HALF]}}


## Each eye's texels as the passes leave them (Foveation._tex), four floats each, how far off what they show is last (of a body in the texture that is below nought)
static func lens_texels(main: Main) -> Array[PackedFloat32Array]:
	var fov := main.foveation
	var out: Array[PackedFloat32Array] = []
	for i in 2:
		var img := Image.create_from_data(fov._n.x, fov._n.y, false, Image.FORMAT_RGBAH, RenderingServer.get_rendering_device().texture_get_data(fov._tex, i))
		img.convert(Image.FORMAT_RGBAF)
		var texels := img.get_data().to_float32_array()
		for k in range(3, texels.size(), 4):
			texels[k] = absf(texels[k])
		out.append(texels)
	return out


static func save_json(d: Dictionary, path: String) -> void:
	FileAccess.open(path, FileAccess.WRITE).store_string(JSON.stringify(d, "\t"))


static func v3(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func v4(v: Vector4) -> Array:
	return [v.x, v.y, v.z, v.w]


static func rgb(c: Color) -> Array:
	return [c.r, c.g, c.b]


## Everything the menu and the line below draw: the visible texts and quads, their colours and places.
static func menu_look(m: Menu) -> Array:
	var out := []
	for part: Node3D in [m.menu, m.strip]:
		for n in part.get_children():
			if n is Label3D and n.is_visible_in_tree():
				out.append(str([n.text, n.modulate, n.position, n.width]))
			elif n is MeshInstance3D and n.is_visible_in_tree():
				out.append(str([n.mesh.get_aabb().size, n.material_override.albedo_color, n.position]))
	out.sort()
	return out


## Godot's own geometry in flat red, drawn over the renderer's (after its opaque pass), for the
## stereo tests to compare silhouettes.
static func red(mesh: Mesh) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.0, 0.0)
	mat.no_depth_test = true
	mat.render_priority = 10
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.material_override = mat
	return m


## A sphere mesh fine enough that its outline is a sphere's within a fraction of a pixel.
static func sphere(radius: float) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = radius
	s.height = 2.0 * radius
	s.radial_segments = 256
	s.rings = 128
	return s
