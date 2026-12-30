extends SceneTree
## The in-headset stereo check scene (check_scene.gd) through the simulated headset
## (tests/fake_hmd.gd), one case of it in one run: the case walks its frames once (below), then
## draws its pictures one after another, each SETTLE frames after its state is set, and saves each
## eye's as <dir>/<prefix>_<mode>_left.png and _right.png. A picture is the same as the case's
## run with that picture alone (the state it needs set from its fourth frame on) gives.
##   godot --path . --resolution 640x360 --fixed-fps 60 -s res://tests/multiview_check.gd -- dir case group...
## group: prefix[+plain][+gravity|+arrows][+fov]:mode[,mode...], its pictures in that order; the
## plain groups' last (the balls and the cube taken away are not put back).
## Modes: "app" hides Godot's green overlay, "zones" is "app" with foveation's coarse texels tinted
## (Foveation.show), "probe" with Foveation.Shows.PLACES (each floor pixel blue, red by how far from its
## place it took its colour: floor_sample.gdshader), "lens" is "app" with blue where the floor's quad draws
## what comes through the curved zone (Foveation.Shows.LENS: the app's images of the balls
## and the cube there have no green, tools/compare/check_scene.py leaves them out), "floor" shows
## only its floor lines, "domain" fills the area where it may draw floor lines, "balls" shows only
## its ball grids, "cube" only the cube's edges, "both" all of it. Comparing them shows whether
## green lands exactly on the renderer's white lines, red balls and magenta cube.
## case 0 and 1: util.gd's headset; 2: as 1, then the head walks and turns in the room for ten
## frames (HEAD_STEP each) before the capture; 3: as 1, then the left stick walks forward and right
## (keys W, D), the right stick snaps right (key E), and after a switch to smooth turns (Tab) turns
## left while walking forward (Q, W; KEYS): the overlay must follow the world; 4: as 1, without
## gravity in flight, then flies up (Space) and forward (W), and in the air snaps right (E), pitches
## down (K) and rolls right (L) about the head, and hovers there (KEYS_4); 5: as 1, flying 1 m up
## with the room's axes pitched 20 degrees and rolled 15 (as a flight through the curved zone leaves
## them). Run with --fixed-fps 60, so every run walks and turns the same; nothing moves once it has.
## plain: without the renderer's balls and cube; only the floor lines can be compared then.
## gravity, arrows: the gravity views "floor" and "floor and field lines" (Renderer.GRAVITY_VIEWS: the
## floor coloured by gravity, also the field lines with their arrows).
## fov: foveated rendering on (foveation.gd) at FOV_LEVELS[case], in case 1 with the eyes tracked
## looking off the middle (FOV_GAZE: tracked through the whole run if a group has fov; without
## foveation nothing reads the gaze). With mode "app" what the picture is worked out by goes into
## <dir>/<prefix>.json, for tools/compare/floor.py, and in it each eye's fovea (Foveation.fovea: [g's
## pixel x, y, r0, m]), for check_scene.py and fovea.py.

const U := preload("res://tests/util.gd")
# the overlay's nodes each mode shows (CheckScene.show_only)
const SHOWN := {"app": [], "zones": [], "probe": [], "lens": [], "floor": ["Grid"], "domain": ["Grid"], "balls": ["Ball"], "cube": ["Cube"],
		"both": ["Grid", "Ball", "Cube"]}
# case 2: the head's step in the room each frame
const HEAD_STEP := Transform3D(Basis(Vector3.UP, deg_to_rad(-3.5)), Vector3(0.04, 0.0, -0.05))
# case 3: [frame, key, down]
const KEYS := [[5, KEY_W, true], [5, KEY_D, true], [15, KEY_W, false], [15, KEY_D, false],
		[16, KEY_E, true], [18, KEY_E, false], [19, KEY_TAB, true], [20, KEY_TAB, false],
		[21, KEY_Q, true], [21, KEY_W, true], [31, KEY_Q, false], [31, KEY_W, false]]
# fov: the level by case (Foveation.LEVELS' index + 1: in case 0 a fovea round the picture's middle
# that reaches the floor's lines, the strongest's there is sky and the throat), and where the eyes
# look in case 1 (the head's space)
const FOV_LEVELS := [3, 5, 5, 1, 5, 5]
const FOV_GAZE := Vector3(0.25, 0.15, -1.0)
const KEYS_4 := [[5, KEY_SPACE, true], [5, KEY_W, true], [15, KEY_W, false], [16, KEY_E, true], [18, KEY_E, false],
		[19, KEY_K, true], [21, KEY_K, false], [22, KEY_L, true], [24, KEY_L, false], [25, KEY_SPACE, false]]
# Where each case ends: the feet (chart), standing or flying, and the room's x axis in R^4, which every
# turn and tilt moves. Change these with KEYS, HEAD_STEP, the speeds or the start.
const ARRIVED := [[Vector3(10.0, 0.0, 0.0), true, Vector4(0.0, 0.0, 1.0, 0.0)],
		[Vector3(10.0, 0.0, 0.0), true, Vector4(0.447, 0.1, 0.866, 0.2)],
		[Vector3(10.192, 0.574, 0.0), true, Vector4(0.492, 0.059, 0.841, 0.216)],
		[Vector3(9.592, 0.269, 0.0), true, Vector4(0.644, 0.136, 0.691, 0.298)],
		[Vector3(9.451, -0.794, 1.632), false, Vector4(0.897, 0.096, 0.396, 0.175)],
		[Vector3(10.0, 0.0, 1.0), false, Vector4(0.493, 0.089, 0.837, 0.223)]]
# frames drawn with a picture's state before it is saved (U.save_eyes takes the last one drawn)
const SETTLE := 2

var main: Main
var hmd
var frames := 0
var dir: String
var case := 0
var walked := 24                # the frame the case has walked its way by, and its pictures begin
var shots: Array = []           # [prefix, mode, plain, gravity view, fov], the plain ones last
var shot := -1                  # the one drawn now
var due := 0                    # the frame it is saved at
var plain := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	dir = args[0]
	case = int(args[1])
	var later := []
	for group in args.slice(2):
		var g: PackedStringArray = group.split(":")
		var v: PackedStringArray = g[0].split("+")
		for mode in g[1].split(","):
			if not SHOWN.has(mode):
				printerr("multiview_check.gd: no mode ", mode)
				quit(2)
				return
			var s := [v[0], mode, v.has("plain"), 1 if v.has("gravity") else (2 if v.has("arrows") else 0), v.has("fov")]
			(later if s[2] else shots).append(s)
	shots.append_array(later)
	hmd = U.headset(mini(case, 1), -25.0)
	if case == 1 and shots.any(func(s: Array) -> bool: return s[4]):
		hmd.gaze = FOV_GAZE.normalized()
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.show_check = true
	if case == 3 or case == 4:
		main.smooth_turn = false
		walked = 34
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	if frames == 3:
		# then back at the start, turned to the head's yaw: the view should face the throat
		main.place(main.START_POS, main.START_FORWARD)
		main.set_fall(false)
		if case == 5:
			var v: Viewer = main.viewer
			v.take_off()
			v.move(WormholeSpace.combine(v.frame, Vector3(0.0, 1.0, 0.0)))
			v.frame = Viewer.tilt(v.frame, deg_to_rad(20.0), deg_to_rad(15.0), main._head_forward_xz())
			main._update_chart_map()
	if frames == 4:
		main.menu.visible = false        # it follows the head: in every view
	if case == 2 and frames >= 5 and frames < 15:
		hmd.head = HEAD_STEP * hmd.head
	if case == 3 or case == 4:
		for k in KEYS if case == 3 else KEYS_4:
			if k[0] == frames:
				U.key(k[1], k[2])
	if frames == walked:
		_arrived()
	if frames == due:
		var s: Array = shots[shot]
		U.save_eyes(main, dir.path_join(s[0]), s[1])
		if s[1] == "app":
			_dump(dir.path_join(s[0]))
		print("saved ", s[0], " ", s[1])
		if shot == shots.size() - 1:
			U.finish(self, hmd)
			return true
	if frames == walked or frames == due:
		shot += 1
		_show(shots[shot])
		due = frames + SETTLE
	return false


## The case got where it was sent. Left at the start, its pictures would agree just as well.
func _arrived() -> void:
	var v: Viewer = main.viewer
	var feet := main.space.chart_position(v.l, v.n)
	var want: Array = ARRIVED[case]
	U.check("case %d walked, flew and turned its way" % case, feet.distance_to(want[0]) < 0.01
			and v.standing == want[1] and (v.frame[0] as Vector4).distance_to(want[2]) < 0.01,
			"%s, %s, %s" % [feet, "standing" if v.standing else "flying", v.frame[0]])


## What the picture is worked out by (tools/compare/floor.py; its fovea for fovea.py too), with the balls and
## the cube (CheckScene's): what shows them is left out there.
func _dump(prefix: String) -> void:
	var d := U.rays(main, hmd)
	var yaw := CheckScene.CUBE_YAW
	for b: Array in main.renderer.bodies:
		if b[0] == "ball":
			d.balls.append({"c": U.v4(b[1]), "r": b[2]})
		else:
			d.cubes.append({"c": U.v4(b[1]), "half": b[2], "e1": [cos(yaw), sin(yaw), 0.0, 0.0], "e2": [-sin(yaw), cos(yaw), 0.0, 0.0]})
	d.view = U.seen(main)
	U.save_json(d, prefix + ".json")


## What picture s draws: each setting a picture can differ in, set to its.
func _show(s: Array) -> void:
	var mode: String = s[1]
	if s[2] and not plain:
		main.renderer.set_objects(PackedVector4Array(), PackedVector4Array())
		plain = true
	if s[3] != main.renderer.gravity_view:
		main.set_gravity_view(s[3])
	var level: int = FOV_LEVELS[case] if s[4] else 0
	if level != main.foveation.level:
		main.foveation.set_level(level)
		print("foveation ", main.foveation.level)
	if main.renderer.gravity_view != s[3] or (main.foveation.level > 0) != s[4]:
		U.check("%s %s: its gravity view and foveation" % [s[0], mode], false)
	# as in the headset's picture, that is so much larger: only the strongest foveation's texture is a small one there
	main.foveation.probe_room = 1 << 24 if level == Foveation.LEVELS.size() else 0
	main.foveation.show = mode == "zones"
	main.foveation.shows = {"probe": Foveation.Shows.PLACES, "lens": Foveation.Shows.LENS}.get(mode, Foveation.Shows.PICTURE)
	main.renderer.floor_mat.set_shader_parameter("fov_probe", mode == "probe")
	CheckScene.show_only(main.overlay, SHOWN[mode])
	main.overlay.get_node("Grid").material_override.set_shader_parameter("solid", mode == "domain")
