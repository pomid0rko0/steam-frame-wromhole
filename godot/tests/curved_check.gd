extends SceneTree
## Stereo where light is bent by the wormhole, where there is no Godot geometry to compare with: the
## simulated headset (util.gd's case 1: canted eyes, asymmetric frusta, a turned and displaced
## head) stands or flies at a place of PLACES with red balls and green cubes round the head and at
## fixed places of the space (WORLD: in the throat, on its far side, in universe B, behind the
## mouth: seen through the lens and in the zone, every image), and each eye's picture is saved with
## what tools/compare/curved.py needs to trace that eye's rays itself, independently of the shaders:
## the head as the renderer got it, each eye's pose and frustum, the bodies. The scene's static
## objects are hidden: the traced rays don't know them, and a reddish one would count as a ball.
## With fov, foveation (foveation.gd, the menu's default level) draws the background and what is
## seen through the lens, and a ball crosses the edge of the zone's disc in the picture from the start
## (EDGE_BALL): drawn by its mesh outside the disc and by the filtered texture inside it, it must not
## part there. tools/compare/curved.py then works out the same texels (the json's fovea).
## Then the same place with everything the player can have shown on top: the floor coloured by gravity,
## the field lines with their arrows, the scene's objects and a hand's beam, for tools/compare/view.py.
##   godot --path . -s res://tests/curved_check.gd -- out_prefix place [fov]
## Writes out_prefix_app_left.png, _right.png and out_prefix.json, then the same for out_prefix-view.

const U := preload("res://tests/util.gd")
# [the feet's place on universe A's floor (chart x, y), the direction they face (chart x, y),
# flights from there (main.viewer: off the floor, then each a geodesic along the head's x right, y
# up, -z ahead, the room's axes carried along), a turn of the room to the right after, in degrees,
# the head's pitch in degrees (util.gd's headset), and the throat's cylinder's length if not the
# video's, then height, throat radius and bend radius if changed; the app starts with that length and height
# kept in its settings, as the headset does: tests/start_test.gd has the running app come to them]:
# standing at the start looking up at the mouth; level with the throat's
# centre 9 m out; at the curved zone's edge; in A's fillet; in the throat looking along it and
# sideways; out in universe B looking back at the mouth; far off, a control; under the mouth looking
# up into it; on a throat of LONG (the bodies of the space carried with it, as stretching
# it carries them: WormholeSpace.carried_l), where a body's images after many turns round the throat
# are many pixels wide: in it sideways, at the start; on one of MID, in A's
# fillet looking in; and on one with no cylinder (h = R, the menu's shortest), in the
# throat looking along it into B, the flight shorter by what the cylinder was. Then through the cut from A and inside,
# over the buried centre, on a fillet, at each tangency and right at zero.
# Vary the profile itself: tangency by a wider bend, the floor through
# a wide cylinder, above a narrow one, and on a large mouth, as large as the scene's objects stand out of the zone of
# (tests/zone_test.gd: nothing draws what of one is in it). Then stooping over the hole the floor
# leaves of a throat whose centre is under it, where the floor hides bodies that are over it (PIT_BALLS).
# Then looking out of a low throat into B from the very edge of the curved zone, the left eye out of it and the right
# one in it: to one the scene's objects are meshes, to the other what its rays meet (issue #350).
# Then at a length where gravity outside is within a few millionths of 1 g, the floor through the zone: the line of 1 g is there twice, and where
# it is can't be told by how much gravity changes from a pixel to the next (issue #400).
# Then with the whole curved zone under the floor, where only the field lines tell of it (issue #401).
# Last, a throat of 63.13 m, where one of a ball's thin rings was most of a pixel off (issue #288).
# LONG is nearly the menu's longest, and no whole number: the shapes of an 80 m throat are float32 numbers, so
# what others lose to rounding is not seen on it (issue #252).
const LONG := 79.37
const MID := 40.0
const PLACES := [[Vector2(10.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 15.0],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0)], 0.0, 0.0],
		[Vector2(9.0, 0.3), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -4.6)], 0.0, -5.0],
		[Vector2(9.0, 0.3), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -5.6)], 0.0, -5.0],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -9.0)], 0.0, -10.0],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -9.0)], 90.0, -10.0],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -21.0)], 180.0, 0.0],
		[Vector2(24.0, 9.0), Vector2(1.0, 0.3), [], 0.0, -10.0],
		# (fine at the outer edge of what each eye sees, where a body's far images are thinner than foveation's texels)
		[Vector2(0.6, 0.4), Vector2(-1.0, 0.0), [], 0.0, 75.0, {"fine": {"bodies": Vector4(-1.142, -0.209, -0.583, 0.373)}}],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -21.0)], 90.0, -10.0, LONG],
		[Vector2(10.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 15.0, LONG],
		[Vector2(9.0, 0.3), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -5.6)], 0.0, -5.0, MID],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -6.0)], 0.0, -10.0, 0.0],
		[Vector2(10.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 0.0, Main.LENGTH, 1.0],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 0.3, 0.0), Vector3(0.0, 0.0, -9.0)], 0.0, -10.0, Main.LENGTH, 1.0],
		[Vector2(8.0, 1.0), Vector2(-1.0, 0.0), [], 0.0, -5.0, Main.LENGTH, -2.0],
		[Vector2(7.0, 0.5), Vector2(-1.0, 0.0), [], 0.0, 10.0, Main.LENGTH, 3.5],
		[Vector2(8.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 0.0, Main.LENGTH, 3.0],
		[Vector2(6.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, -20.0, Main.LENGTH, -3.0],
		[Vector2(8.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 10.0, Main.LENGTH, 4.0],
		[Vector2(6.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, -20.0, Main.LENGTH, -4.0],
		[Vector2(3.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, -25.0, Main.LENGTH, 0.0],
		[Vector2(10.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 12.0, Main.LENGTH, Main.LIFT, 3.0, 2.0],
		[Vector2(6.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, -12.0, Main.LENGTH, 2.0, 4.0, 0.5],
		[Vector2(7.0, 0.5), Vector2(-1.0, 0.0), [], 0.0, -15.0, Main.LENGTH, -2.0, 1.5, 3.5],
		[Vector2(14.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, 5.0, Main.LENGTH, 4.5, 5.0, 3.5],
		[Vector2(3.4, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, -0.9, 0.0)], 0.0, -45.0, Main.LENGTH, -2.5],
		[Vector2(9.0, 0.0), Vector2(-1.0, 0.0), [Vector3(0.0, 1.5, 0.0), Vector3(0.0, 0.0, -28.0486)], 45.0, -10.0, 20.19, 1.5],
		[Vector2(8.0, 0.0), Vector2(-1.0, 0.0), [], 0.0, -15.0, 2.513, 2.9],
		[Vector2(6.0, 0.3), Vector2(-1.0, 0.0), [], 0.0, 0.0, Main.LENGTH, -5.64],
		[Vector2(9.0, 0.3), Vector2(-1.0, 0.0), [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, -5.6)], 0.0, -5.0, 63.13]]
# the head's l at each less half the cylinder it asks for (_asked_length), m: on what side of the
# curved zone and the throat its picture is taken. Every flight starts in A, so up to the cylinder's
# far end this is the same on a throat of any length (places 0 and 10, 3 and 11)
const HEAD_FROM_END := [8.166, 6.571, 1.982, 0.959, -2.384, -2.384, -12.580, 23.441, 1.144, -12.534, 8.166, 0.959, 0.473,
		7.583, -2.617, 6.360, 4.868, 5.710, 5.071, 5.952, 5.710, 0.000, 8.736, 2.306, 8.340, 11.316, 2.172, -21.760, 5.692, 6.902, 0.959]
# What is not to be seen in the other picture (_view), for the left eye and the right: the comparison would pass a
# picture with nothing to compare, so all else must be in it (tools/compare/view.py). Where the floor closes the
# throat or the way round it, the lines' images round it end on the floor.
const AGAIN := ["lines round the throat"]
const UNSEEN := {4: [["cubes"], []], 7: [["objects", "lines", "lines round the throat", "balls", "cubes"], ["objects", "lines", "lines round the throat", "balls", "cubes"]],
		9: [["lines"], []], 12: [["lines round the throat", "cubes"], ["lines round the throat", "cubes"]], 13: [AGAIN, AGAIN],
		14: [AGAIN, AGAIN], 15: [AGAIN, AGAIN], 18: [AGAIN, AGAIN], 20: [AGAIN, AGAIN], 21: [AGAIN, AGAIN], 24: [AGAIN, AGAIN], 25: [AGAIN, AGAIN], 26: [AGAIN, AGAIN],
		27: [["lines", "lines round the throat"], ["lines", "lines round the throat"]], 29: [AGAIN, AGAIN]}
# Nor are these seen with foveation: thinner than its texels (of a picture so small they are three times the headset's)
const UNSEEN_COARSE := {23: [AGAIN, AGAIN], 28: [AGAIN, AGAIN]}
# What is wrong in the other picture without foveation until the app is mended, one of view.py's lines through something by the
# place, and how many pixels of it each eye has: that must be found there, no more of it, and nothing else. Now nothing.
const KNOWN := {}
# After them, all the bodies the game can have at once in the zone: "scene" is one of BenchAngles' crowd scenes, by its
# place among them, "gaze" where the eyes look in the head's space, if not where they do in that scene. Where either
# eye does not see all, "unseen" is what bodies it does not in the first picture (both see both kinds at every place
# above), "unseen_in_view" what of all there is in the other, as UNSEEN has it.
# In the first pieces of a cube's far images were missing, at no place above, and the eyes look at them: a few pixels
# wide, they are lost in foveation's texels a third of the picture away. In the second the eyes are in the bend at
# the end of the long throat, side by side aslant to it, and the right one looks along its edge, where there are many
# images to a pixel: turned by a fiftieth of a pixel it shows other bodies and another sky. A step from the head to the
# eye that was only nearly right turned it so, and the places above all passed: in the throat's cylinder, where nothing
# bends, such a step is right, and at the others it was nearer, or nothing there shows it (issue #323). In the third a ball level
# with the eyes had a slit across it, where the images after many turns meet (issue #322): a pixel wide, in the first picture with foveation. The other one there shows that direction too, with
# the lines' band across it: in so long a throat nearly all of the lines is thinner than a texel of a small picture, so it is a fine one.
const CROWDS := [{"scene": 101, "gaze": Vector3(-0.332, 0.520, -0.787)},
		{"scene": 111, "unseen": [["cubes"], []], "unseen_in_view": [["lines round the throat", "balls", "cubes"], []]},
		{"scene": 140, "unseen_in_view": [["lines"], ["lines"]], "fine": {"view": Vector4(-0.33, 0.84, -1.13, 0.04)},
			"unseen_fine": [["objects", "lines", "cubes"], ["objects", "lines", "cubes"]]}]
# After those, places as the app recorded them (MCP's state) with the headset on and the field lines shown: the throat's length and height, the feet's l, n and
# axes (Viewer's), the head in the room and each eye there (place, quaternion), the eyes' frusta. "from_end", "unseen" and "unseen_in_view" as above.
# First right under the mouth of a throat 20 m long, then in it, where the lines' flat pieces filled half of the picture with wedges, others in each eye (issue #79).
# The second has the right eye 2 mm off the lines' surface and the left one 6 cm: a line passes through the head and covers the left eye.
const FRUSTA := [Vector4(-1.660494, 1.216700, -1.722841, 1.175514), Vector4(-1.208289, 1.665984, -1.727236, 1.167948)]
const RECORDED := [
		{"length": 19.80275, "lift": 3.26, "l": -10.7459262, "n": Vector3(0.0049658, 0.2120890, -0.9772377),
			"axes": [Vector4(-0.10124067, -0.92352569, 0.36246216, 0.07397197), Vector4(0.96033865, 0.00637826, 0.27241477, 0.05915440), Vector4(0.25980774, -0.38345143, -0.86569607, -0.18982975)],
			"head": [Vector3(0.0387614, 1.2686533, -0.3732181), Quaternion(0.1554742, -0.0764542, -0.0472631, 0.9837422)],
			"eyes": [[Vector3(0.0074191, 1.2723825, -0.3775625), Quaternion(0.1554728, -0.0765408, -0.0472270, 0.9837374)],
				[Vector3(0.0700829, 1.2649481, -0.3689060), Quaternion(0.1554728, -0.0765408, -0.0472270, 0.9837374)]],
			"gaze": Vector3(-0.1023, -0.2711, -0.9571), "head_l": -9.53671},
		{"length": 19.80275, "lift": 0.98, "l": -5.4134844, "n": Vector3(-0.0101605, -0.9450850, -0.3266667),
			"axes": [Vector4(0.93623519, -0.35135370, 0.00377738, 0.0), Vector4(0.0, -0.00351177, -0.32664779, 0.94513965), Vector4(-0.35137400, -0.93618107, 0.01006482, 0.0)],
			"head": [Vector3(0.0241362, 1.2323227, -0.4097816), Quaternion(-0.0814382, -0.0488032, -0.0301003, 0.9950277)],
			"eyes": [[Vector3(-0.0075020, 1.2339777, -0.4130223), Quaternion(-0.0814691, -0.0487484, -0.0301110, 0.9950275)],
				[Vector3(0.0557740, 1.2306668, -0.4065307), Quaternion(-0.0814691, -0.0487484, -0.0301110, 0.9950275)]],
			"gaze": Vector3(0.1882, 0.0181, -0.9820), "head_l": -5.41348,
			"unseen_in_view": [["objects", "lines round the throat", "the beam", "balls", "cubes"], []]}]
# The pictures are 640 pixels a side, the crowds' 800: at 640 the pieces missing were too thin to tell from an outline's own
# tolerance. Foveation's texels are then some times as wide as in the headset, and hide what is finer. So with foveation a place may have one of its
# pictures ("bodies", the first, or "view", the other) show about half as much across, by pixels as fine as the headset's: "fine", the left eye's frustum in it
# (the tangents to the left, right, bottom and top), and "unseen_fine", what is not in that one. The right eye's is the other way round: Godot's camera between the eyes is turned by
# their outer edges, and the app takes the gaze, which is the head's, by that camera.
const FINE_PIXEL := 1.5e-3      # the headset's is 1.33e-3, FRUSTA's 2.88 across by 2160 pixels: wider by an eighth at most
# A body's colour is in one channel, a ball's red, a cube's green: by that the judge knows them. No body may come out white, for of
# that a darker eye takes nothing off (issue #348): the light on one is up to 1.45 of its linear colour (look.gdshaderinc's
# look_body: the sky, the sun and the rim), and this is 0.67 of white.
const SHADE := 0.84
# bodies in the head's coordinates (x right, y up, -z forward): balls [place, radius], cubes
# [place, half size, turn (euler)]; one ball and one cube near the eyes
const BALLS := [[Vector3(0.0, -0.1, -0.45), 0.12], [Vector3(-0.7, 0.2, -1.6), 0.25], [Vector3(0.9, -0.6, -2.2), 0.3]]
const CUBES := [[Vector3(0.35, 0.15, -0.6), 0.1, Vector3(0.4, 0.6, 0.1)], [Vector3(-0.4, -0.5, -2.6), 0.28, Vector3(-0.2, 0.9, 0.3)]]
# bodies at points (l, n) of the space: balls [l, n, radius], cubes [l, n, half size, a turn about
# n's tangent plane]: on the throat's far side from the start, in it near its top, in B's fillet,
# out in B through the throat from the start, out in A behind the mouth
const WORLD_BALLS := [[0.3, Vector3(-1.0, 0.05, 0.1), 0.4], [1.5, Vector3(0.1, -0.2, 1.0), 0.3],
		[-9.0, Vector3(1.0, 0.25, -0.35), 0.45]]
const PIT := 26                 # the place with these instead
const PIT_BALLS := [[-4.6, Vector3(0.35, -0.1, 0.93), 0.25], [1.0, Vector3(0.25, 0.25, 1.0), 0.25], [-4.6, Vector3(0.0, -0.5, 0.85), 0.25], [-1.0, Vector3(0.25, 0.0, 1.0), 0.25]]
# with fov: out in A behind the mouth across the edge of the zone's disc in the picture from the
# start (part of it seen straight, part through the lens); its images near the photon sphere, thin
# rings, are left to the places without
const EDGE_BALL := [11.62, Vector3(-6.64, 7.2, 2.26), 1.2]
const WORLD_CUBES := [[-3.0, Vector3(0.3, 1.0, 0.2), 0.3, 0.5], [7.5, Vector3(-1.0, 0.35, 0.15), 0.4, 0.3]]
# and on the line through the head and the throat's centre, where a body's images close into rings:
# [m toward the centre from the head (l less), radius or half size, a turn about that line]
const AXIS_BALL := [1.1, 0.1, 0.0]
const AXIS_CUBE := [0.7, 0.12, 0.4]
# and next to one eye's line through the throat's centre (its axis: there the space's curve takes a
# cube's edge back round the axis, and a section cuts it twice), and with a corner on it (as issue
# #147's: a section of two parts, the mesh's axis turned off the corner): [the eye (0 left, 1 right),
# m toward the centre from the eye, half size, the cube's edge across the axis (0) or its corner (1)
# toward it, how far from the axis (negative: the axis through the cube)].
const NEAR_AXIS_CUBES := [[0, 1.7, 0.2, 0, 0.003], [1, 2.4, 0.15, 1, -0.003], [0, 2.6, 0.2, 1, 0.0]]

# and in the other picture balls out in the flat universes on either side of the field lines' surface
# (x = 0), so that from most places some line is behind one: [universe, from the throat's centre
# (R^4's x, y, z), radius]
const LINE_BALLS := [[1.0, Vector3(0.6, 4.7, -0.7), 0.4], [1.0, Vector3(-0.6, -4.7, -0.7), 0.4],
		[-1.0, Vector3(0.6, -4.7, -0.7), 0.4], [-1.0, Vector3(-0.6, 4.7, -0.7), 0.4]]
# round the head there, at the places with the throat lowered: the floor hides most of the others from them
const VIEW_BALLS := [[Vector3(-0.7, 0.2, -1.6), 0.25], [Vector3(0.9, -0.6, -2.2), 0.3]]
const VIEW_CUBES := [[Vector3(-0.4, -0.25, -2.6), 0.28, Vector3(-0.2, 0.9, 0.3)]]
const PIT_VIEW_BALLS := [[Vector3(-0.5, 0.45, -1.2), 0.15]]
const PIT_VIEW_CUBES := [[Vector3(0.1, 0.9, -1.5), 0.12, Vector3(-0.2, 0.9, 0.3)]]
# the hand's beam in the other picture: from where (the head's coordinates), which way, in steps
const BEAM_FROM := Vector3(0.25, -0.3, -0.5)
const BEAM_ALONG := Vector3(-0.12, 0.12, -1.0)
const PIT_BEAM := Vector3(-0.12, 0.9, -1.0)    # over the hole, not into the floor under the hand
const BEAM_STEP := 0.25         # m
const BEAM_STEPS := 24
const SETTLE := 6               # frames drawn with that picture's state before it is saved

var main: Main
var hmd
var frames := 0
var place: Array
var asked := {}                 # what there is to it by name (the line of CROWDS or RECORDED)
var crowd := {}                 # the scene of CROWDS, if it is one
var whole: Array[Vector4] = []  # the eyes' frusta in a picture that is not fine
var recorded := {}              # the one of RECORDED, if it is one
var angles := BenchAngles.new()


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var k := int(args[1])
	if k < PLACES.size():
		place = PLACES[k].duplicate()
		if place.back() is Dictionary:
			asked = place.pop_back()
	elif k >= PLACES.size() + CROWDS.size():
		recorded = RECORDED[k - PLACES.size() - CROWDS.size()]
		asked = recorded
	else:
		var scenes := angles.plan.filter(func(p: Dictionary) -> bool: return p.group == "crowd")
		asked = CROWDS[k - PLACES.size()]
		crowd = scenes[asked.scene]
	hmd = U.headset(1, 0.0, Vector2i(800, 800)) if crowd or recorded else U.headset(1, place[4], Vector2i(640, 640))
	if recorded:
		_wear(recorded)
	U.keep_throat(_asked_length(), _asked_lift())
	whole = hmd.frusta.duplicate()
	_look("bodies")
	main = load("res://main.tscn").instantiate() as Main
	if place.size() > 7:
		main.space.set_profile(place[7], 0.5 * place[5] + place[8], place[8])
	main.xr_name = "FakeHMD"
	main.show_check = false
	main.toys.enabled = false            # this test draws its own
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	if frames == 3:
		main.menu.visible = false
		main.renderer.show_scene(false)
		if crowd:
			angles._place(main, crowd)
			var gaze: Vector3 = asked.get("gaze", angles.direction).normalized()
			hmd.gaze = gaze
			main.hold = true
			# (a held scene does not follow the eyes: Main._process)
			main.gaze_dir = hmd.gaze
			main.gaze_lost = -INF
			var l: float = main.viewer.head(hmd.head.origin.y)[0]
			U.check("the head at its place", absf(l - crowd.l) < 0.01, "l %.3f, expected %.3f" % [l, crowd.l])
			return false
		if recorded:
			main.hold = true
			main.viewer.l = recorded.l
			main.viewer.n = (recorded.n as Vector3).normalized()
			main.viewer.frame = WormholeSpace.orthonormalize(recorded.axes)
			main.gaze_dir = hmd.gaze
			main.gaze_lost = -INF
			var l: float = main.viewer.head(hmd.head.origin.y)[0]
			U.check("the head at its place", absf(l - recorded.head_l) < 0.001, "l %.4f, recorded %.4f" % [l, recorded.head_l])
			return false
		main.place(Vector3(place[0].x, place[0].y, 0.0), Vector3(place[1].x, place[1].y, 0.0))
		var v: Viewer = main.viewer
		var fwd := main._head_forward_xz()
		for d: Vector3 in place[2]:
			v.take_off()
			v.move(WormholeSpace.combine(v.frame, Vector3(-d.x * fwd.y - d.z * fwd.x, d.y, d.x * fwd.x - d.z * fwd.y)))
		v.turn(deg_to_rad(place[3]))
		if not place[2].is_empty():
			var hp := v.head(hmd.head.origin.y)
			print("flying: the head at l %.2f, %.2f m over the floor" % [hp[0], main.space.height(hp[0], hp[1])])
		main.hold = true
		var at: float = v.head(hmd.head.origin.y)[0]
		var want: float = 0.5 * _asked_length() + HEAD_FROM_END[int(OS.get_cmdline_user_args()[1])]
		U.check("the head at its place", absf(at - want) < 0.01, "l %.3f, expected %.3f" % [at, want])
		U.check("started with the throat kept", is_equal_approx(2.0 * main.space.Lc, _asked_length()) and main.space.lift == _asked_lift(), main.throat_text())
	if frames == 5:
		_bodies()
	if frames == 6 and _fov():
		# after main's first frames, which set each kind of foveation in turn
		main.foveation.set_level(Menu.DEFAULT_FOVEATION)
		print("foveation ", main.foveation.level)
	elif frames == 6:
		main.foveation.probe_room = 0       # as in the headset's picture, that is so much larger
	if frames == 14:
		U.check("foveation as asked", (main.foveation.level > 0) == _fov() and main.foveation.fovea.size() == 8,
				"level %d" % main.foveation.level)
		var prefix: String = OS.get_cmdline_user_args()[0]
		U.save_eyes(main, prefix, "app")
		_dump(prefix + ".json")
		print("saved place ", asked if asked else place)
		_view()
	if frames == 14 + SETTLE:
		var prefix: String = OS.get_cmdline_user_args()[0] + "-view"
		U.check("the gravity view with its lines", main.renderer.gravity_view == 2 and (main.foveation.level > 0) == _fov())
		U.save_eyes(main, prefix, "app")
		_dump(prefix + ".json", true)
		U.finish(self, hmd)
		return true
	return false


## The other picture from the same place: the floor coloured by gravity, the field lines, the scene's
## objects, a hand's beam, and only the bodies that stand in the space, to hide some of it. With the throat
## lowered some round the head too (VIEW_BALLS).
func _view() -> void:
	_look("view")
	var sp: WormholeSpace = main.space
	_objects = [PackedVector4Array(), PackedVector4Array(), PackedVector4Array(), PackedVector4Array(), PackedVector4Array()]
	if PLACES.find(place) == PIT:
		_head_bodies(_objects, PIT_VIEW_BALLS, PIT_VIEW_CUBES)
	elif place.size() > 6:
		_head_bodies(_objects, VIEW_BALLS, VIEW_CUBES)
	_world_bodies(_objects)
	for b: Array in LINE_BALLS:
		var P: Vector3 = b[1]
		_objects[0].append(sp.embed(b[0] * (P.length() - sp.Rout + sp.L), P.normalized()))
		_objects[1].append(_ball(b[2]))
	main.renderer.set_objects(_objects[0], _objects[1], _objects[2], _objects[3], _objects[4])
	main.renderer.show_scene(true)
	main.set_gravity_view(2)
	var head: Transform3D = hmd.head
	var g := _walk(sp, main._head_pose, head.basis * BEAM_FROM)
	var d: Vector3 = head.basis * (PIT_BEAM if PLACES.find(place) == PIT else BEAM_ALONG).normalized()
	var T := WormholeSpace.combine(g[2], d)
	var pts := PackedVector4Array()
	var radii := PackedFloat32Array()
	for i in BEAM_STEPS + 1:
		var q := sp.geodesic(g[0], g[1], T, BEAM_STEP * i, []) if i > 0 else g
		pts.append(sp.embed(q[0], q[1]))
		radii.append(Hands.BEAM_RADIUS + Hands.BEAM_GROW * BEAM_STEP * i)
	_beam = [pts, radii]
	main.renderer.set_beam(1, pts, radii, Color(1.0, 0.0, 1.0))


## Has the eyes see as much as this picture shows: all, or what it has of its own ("fine").
func _look(picture: String) -> void:
	hmd.frusta = whole.duplicate()
	if not _fine(picture):
		return
	var f: Vector4 = asked.fine[picture]
	hmd.frusta = [f, Vector4(-f.y, -f.x, f.z, f.w)] as Array[Vector4]
	U.check("a fine picture's pixels are as fine as the headset's", maxf(f.y - f.x, f.w - f.z) <= FINE_PIXEL * hmd.size.x + 1e-4, str(f))


func _fine(picture: String) -> bool:
	return _fov() and asked.get("fine", {}).has(picture)


## The length of the throat's cylinder at this place, m: what the place asks for, not what the space
## has, or a throat left at another length would move the head's expected place along with the head.
func _asked_length() -> float:
	return place[5] if place.size() > 5 else recorded.get("length", Main.LENGTH)


func _asked_lift() -> float:
	return place[6] if place.size() > 6 else recorded.get("lift", Main.LIFT)


## The headset as it was worn (RECORDED): the head, each eye on it and the eyes' frusta.
func _wear(at: Dictionary) -> void:
	hmd.head = Transform3D(Basis((at.head[1] as Quaternion).normalized()), at.head[0])
	for v in 2:
		hmd.eyes[v] = hmd.head.affine_inverse() * Transform3D(Basis((at.eyes[v][1] as Quaternion).normalized()), at.eyes[v][0])
		hmd.frusta[v] = FRUSTA[v]
	hmd.gaze = (at.gaze as Vector3).normalized()


## The bodies round the head, on its axis and next to it, then those that stand in the space.
func _bodies() -> void:
	var sp: WormholeSpace = main.space
	var hp: Array = main._head_pose
	var head: Transform3D = hmd.head
	_objects = [PackedVector4Array(), PackedVector4Array(), PackedVector4Array(), PackedVector4Array(), PackedVector4Array()]
	if not crowd:
		_head_bodies(_objects, BALLS, CUBES)
	var pos: PackedVector4Array = _objects[0]
	var col: PackedVector4Array = _objects[1]
	var cpos: PackedVector4Array = _objects[2]
	var axes: PackedVector4Array = _objects[3]
	var ccol: PackedVector4Array = _objects[4]
	if crowd:
		for b: Array in angles.bodies.balls:
			pos.append(b[0])
			col.append(_ball(b[1].w))
		for c: Array in angles.bodies.cubes:
			cpos.append(c[0])
			axes.append_array([c[1], c[2]])
			ccol.append(_cube(c[3].w))
		_submit(pos, col, cpos, axes, ccol)
		return
	# on the axis, a little off it (the line still through them)
	var hl: float = hp[0]
	var hn: Vector3 = hp[1]
	var side := signf(hl)
	var off := _normal_to(hn) * 0.02
	var ab := sp.embed(hl - side * AXIS_BALL[0], (hn + off).normalized())
	pos.append(ab)
	col.append(_ball(AXIS_BALL[1]))
	var al: float = hl - side * AXIS_CUBE[0]
	var an := (hn - off).normalized()
	var ae1 := _normal_to(an)
	var ae2 := an.cross(ae1)
	var aa: float = AXIS_CUBE[2]
	axes.append(sp.embed_vector(al, an, Vector4(0.0, cos(aa) * ae1.x + sin(aa) * ae2.x, cos(aa) * ae1.y + sin(aa) * ae2.y, cos(aa) * ae1.z + sin(aa) * ae2.z)).normalized())
	axes.append(sp.embed_vector(al, an, Vector4(0.6, 0.8 * (-sin(aa) * ae1.x + cos(aa) * ae2.x), 0.8 * (-sin(aa) * ae1.y + cos(aa) * ae2.y), 0.8 * (-sin(aa) * ae1.z + cos(aa) * ae2.z))).normalized())
	cpos.append(sp.embed(al, an))
	ccol.append(_cube(AXIS_CUBE[1]))
	for c: Array in NEAR_AXIS_CUBES:
		_near_axis_cube(sp, hp, head, c, cpos, axes, ccol)
	_objects = [pos, col, cpos, axes, ccol]
	_world_bodies(_objects)
	_submit(_objects[0], _objects[1], _objects[2], _objects[3], _objects[4])


## Bodies at their places round the head, after those in out (set_objects' arguments): walk from the head along
## the play-space offset, carrying the play-space axes (the head as main has it now).
func _head_bodies(out: Array, balls: Array, cubes: Array) -> void:
	var sp: WormholeSpace = main.space
	var hp: Array = main._head_pose
	var head: Transform3D = hmd.head
	for b: Array in balls:
		var g := _walk(sp, hp, head.basis * b[0])
		out[0].append(sp.embed(g[0], g[1]))
		out[1].append(_ball(b[1]))
	for c: Array in cubes:
		var turn: Basis = head.basis * Basis.from_euler(c[2])
		var g := _walk(sp, hp, head.basis * c[0])
		out[2].append(sp.embed(g[0], g[1]))
		for ax in [turn.x, turn.y]:
			var A: Vector4 = ax.x * g[2][0] + ax.y * g[2][1] + ax.z * g[2][2]
			out[3].append(sp.embed_vector(g[0], g[1], A).normalized())
		out[4].append(_cube(c[1]))


## The bodies at points of the space, after those in out (set_objects' arguments): they stand where
## they would on the video's throat stretched to this one.
func _world_bodies(out: Array) -> void:
	var sp: WormholeSpace = main.space
	var pos: PackedVector4Array = out[0]
	var col: PackedVector4Array = out[1]
	var cpos: PackedVector4Array = out[2]
	var axes: PackedVector4Array = out[3]
	var ccol: PackedVector4Array = out[4]
	var lc0 := 0.5 * main.LENGTH
	for b: Array in PIT_BALLS if PLACES.find(place) == PIT else WORLD_BALLS + ([EDGE_BALL] if _fov() else []):
		pos.append(sp.embed(sp.carried_l(b[0], lc0), (b[1] as Vector3).normalized()))
		col.append(_ball(b[2]))
	for c: Array in WORLD_CUBES:
		var n: Vector3 = (c[1] as Vector3).normalized()
		var cl := sp.carried_l(c[0], lc0)
		var C := sp.embed(cl, n)
		var e1 := _normal_to(n)
		var e2 := n.cross(e1)
		var a: float = c[3]
		for ax in [cos(a) * e1 + sin(a) * e2, -sin(a) * e1 + cos(a) * e2]:
			axes.append(sp.embed_vector(cl, n, Vector4(0.0, ax.x, ax.y, ax.z)).normalized())
		cpos.append(C)
		ccol.append(_cube(c[2]))
	out.assign([pos, col, cpos, axes, ccol])


func _submit(pos: PackedVector4Array, col: PackedVector4Array, cpos: PackedVector4Array, axes: PackedVector4Array,
		ccol: PackedVector4Array) -> void:
	main.toys.enabled = false
	main.renderer.set_objects(pos, col, cpos, axes, ccol)
	U.check("all bodies in the ray reference were submitted", main.renderer.bodies.size() == pos.size() + cpos.size())
	_objects = [pos, col, cpos, axes, ccol]


var _objects := []              # set_objects' arguments
var _beam := []                 # the beam's points and radii


static func _fov() -> bool:
	return OS.get_cmdline_user_args().has("fov")


## A cube next to eye c[0]'s axis (NEAR_AXIS_CUBES): its centre c[1] toward the throat's centre from
## the eye, moved off the axis so that its edge across the axis (c[3] 0: the edge along the first
## axis, the other two at 45 degrees to the axis) or its corner (1: the body diagonal across it)
## is c[4] from it.
func _near_axis_cube(sp: WormholeSpace, hp: Array, head: Transform3D, c: Array, cpos: PackedVector4Array,
		axes: PackedVector4Array, ccol: PackedVector4Array) -> void:
	var eye := _walk(sp, hp, head.basis * (hmd.eyes[c[0]] as Transform3D).origin)
	var el: float = eye[0]
	var en: Vector3 = eye[1]
	var side := signf(el)
	var half: float = c[2]
	var al: float = el - side * float(c[1])
	var reach: float = half * (sqrt(2.0) if c[3] == 0 else sqrt(3.0))
	var e1 := _normal_to(en)
	var nc := (en * cos((reach + c[4]) / sp.r(al)) + e1 * sin((reach + c[4]) / sp.r(al))).normalized()
	# at the centre: along l, away from the axis, across both
	var a := (e1 - e1.dot(nc) * nc).normalized()
	var b := nc.cross(a)
	var L := Vector4(1.0, 0.0, 0.0, 0.0)
	var A := Vector4(0.0, a.x, a.y, a.z)
	var B := Vector4(0.0, b.x, b.y, b.z)
	var ax: Array
	if c[3] == 0:
		ax = [B, (L + A) / sqrt(2.0)]           # the edge along B at -half (both others): toward -A
	else:
		# three axes whose sum is along A: the corner at -half (all three) toward -A
		ax = []
		for k in 2:
			var ph := TAU * k / 3.0
			ax.append(A / sqrt(3.0) + sqrt(2.0 / 3.0) * (cos(ph) * L + sin(ph) * B))
	for x: Vector4 in ax:
		axes.append(sp.embed_vector(al, nc, x).normalized())
	cpos.append(sp.embed(al, nc))
	ccol.append(_cube(half))


## A ball's colour and radius, a cube's colour and half size, as set_objects takes them.
static func _ball(radius: float) -> Vector4:
	return Vector4(SHADE, 0.0, 0.0, radius)


static func _cube(half: float) -> Vector4:
	return Vector4(0.0, SHADE, 0.0, half)


static func _rgb(colour: Vector4) -> Array:
	return [colour.x, colour.y, colour.z]


static func _normal_to(n: Vector3) -> Vector3:
	return (Vector3(0.0, 0.0, 1.0) if absf(n.z) < 0.9 else Vector3(1.0, 0.0, 0.0)).cross(n).normalized()


static func _walk(sp: WormholeSpace, hp: Array, d: Vector3) -> Array:
	var f: Array = hp[2]
	var T: Vector4 = d.x * f[0] + d.y * f[1] + d.z * f[2]
	return sp.geodesic(hp[0], hp[1], T / T.length(), T.length(), f)


func _dump(path: String, view := false) -> void:
	var d := U.rays(main, hmd)
	# which of them the zone's rays look for: where a body shows by the pixel, where by foveation's texel
	d.zone = []
	for i in _objects[0].size():
		d.zone.append(main.renderer.ball_in_zone(_objects[0][i], _objects[1][i].w))
		d.balls.append({"c": U.v4(_objects[0][i]), "r": _objects[1][i].w, "colour": _rgb(_objects[1][i])})
	for i in _objects[2].size():
		d.zone.append(main.renderer.cube_in_zone(_objects[2][i], _objects[3][2 * i], _objects[3][2 * i + 1], _objects[4][i].w))
		d.cubes.append({"c": U.v4(_objects[2][i]), "e1": U.v4(_objects[3][2 * i]), "e2": U.v4(_objects[3][2 * i + 1]),
				"half": _objects[4][i].w, "colour": _rgb(_objects[4][i])})
	if view:
		d.view = U.seen(main)
		var k := int(OS.get_cmdline_user_args()[1])
		d.view.unseen = asked.unseen_fine if _fine("view") else asked.get("unseen_in_view", UNSEEN_COARSE[k] if _fov() and k in UNSEEN_COARSE else UNSEEN.get(k, [[], []]))
		d.view.known = {} if _fov() else KNOWN.get(k, {})
		d.view.beam = {"points": Array(_beam[0]).map(U.v4), "radii": Array(_beam[1])}
	else:
		d.unseen = asked.get("unseen_fine", [[], []]) if _fine("bodies") else asked.get("unseen", [[], []])
	U.save_json(d, path)
