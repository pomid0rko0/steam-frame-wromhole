class_name Bench
extends Node
## See README.md, «Замер скорости» and «Отдельные замеры» for the modes and results.
## A pose includes head roll because it changes how pixels fall into GPU workgroups.
## Keep toys still and place the tour's test bodies relative to the throat so each
## run sees the same geometry, including the expensive views through the mouth.
##
## Compare variants in both orders to spread thermal and clock drift evenly. Use a
## lower rate for the comparison because one late frame can put SteamVR at half rate
## and inflate the GPU cost of the following variant too. At that rate only a held clock
## (GpuClock) keeps the light variants comparable. The tour runs at the clock play gets.

const RateMeter := preload("res://rate_meter.gd")
const ASKED := "user://bench_at_start"   # one-shot request from tools/frame.sh for an unworn headset (_ready)
# Where a pose is (_put): START, standing at main.START_POS facing the wormhole; Vector3(x, y, side),
# standing on universe side's floor at chart (x, y), facing the point under the throat's centre;
# a float, the head at that l on the axis through the throat's centre (Main.ON_AXIS: at the centre's height
# over the floor, facing the throat at l > 0 and away from it at l < 0). Degrees to the right and up are
# from there, and the head is HEAD over the floor, whichever way the headset lies and however high
# (main.place_head). Distances are in metres for the initial profile. In a throat of another length a place on
# the axis is as far from the mouth on its side (_spot). So the tour flies from one to another by l: by the
# numbers here it would leap from mouth to mouth at 0 (issue #373).
const MOUTH := 4.0 + PI / 2.0
const START := INF
const HEAD := 1.6               # m: standing
const UNDER_A := Vector3(2.5, 0.0, 1.0)     # on A's floor under the mouth, the head just below the curved zone
const UNDER_A_IN := Vector3(0.5, 0.0, 1.0)  # right under the throat's centre: the head in the curved zone
const UNDER_B := Vector3(-2.5, 0.0, -1.0)   # on B's floor under its mouth
const ON_BEND := Vector3(3.2, 0.0, 1.0)     # with the centre FLOOR_ABOVE the floor on A's fillet, the throat a step ahead
# m: a long throat's cylinder, nearly the menu's longest, and no whole number: float32 holds the shape
# of an 80 m throat as it is, and what is dear only where it rounds would not be timed (issue #252)
const LONG := 79.37
# the floor in the curved zone: across the fillets, through the throat at a height to stand in it,
# and over the throat's centre
const FLOOR_FILLET := 3.5
const FLOOR_THROAT := 1.6
const FLOOR_ABOVE := -1.5
const FLOOR_LOW := 1.0
# Where the owner's frames were late on 27 December 2026 (issue #319), on the floor in the curved zone and
# just out of it: [where, degrees right, up, the throat's height, the head over the feet]. A longer throat
# has the same floor by its mouths.
const LOW_POSES := [
	[Vector3(2.81, 0.0, 1.0), 5.0, -26.0, -2.04, 1.17],
	[Vector3(-5.38, 0.0, -1.0), 9.0, -15.0, 0.8, 1.22],
]
const LOW_SECS := 8.0
const PLACES := [   # the comparison's poses: [where, degrees to the right, degrees up, the throat's cylinder's length if not Main.LENGTH, its height if not Main.LIFT,
	# whether the toys of IN_THROAT lie in it]
	[START, 0.0, 0.0],      # the mouth over the floor ahead
	[UNDER_A, 0.0, 60.0],   # looking up into the mouth
	[UNDER_A_IN, 0.0, 80.0],
	[6.2, 0.0, 0.0],        # flying just outside the curved zone: the wormhole fills the view
	[6.2, 60.0, 0.0],
	[5.0, 0.0, 0.0],        # inside, at the edge: every ray starts in the curved zone
	[5.0, 90.0, 0.0],
	[5.0, 180.0, 0.0],      # facing away
	[5.0, 0.0, -35.0],      # down at the floor
	[0.0, 0.0, 0.0],        # in the throat, looking along it
	[0.0, 90.0, 0.0],       # in the throat, looking sideways round it
	[-5.0, 180.0, 0.0],     # world B, at the edge, facing the throat (boxes where A has pillars)
	[-6.2, 180.0, 0.0],     # world B, just outside the curved zone, facing the throat
	[UNDER_B, 0.0, 60.0],   # on B's floor, looking up into its mouth
	[0.0, 90.0, 0.0, LONG],  # in the middle of a long throat, looking sideways round it
	[-0.5, 90.0, 0.0, LONG], # 5 m in from its mouth B, sideways: the throat's ball 55 m along, its tail across the view
	[0.0, 0.0, 0.0, LONG],   # and along it
	[START, 0.0, 0.0, LONG], # the start, the long throat's mouth ahead
	[5.0, 0.0, 0.0, LONG],   # inside at its edge, facing the throat: the field lines through the mouth all round
	# most rays here meet the floor in the curved zone
	[START, 0.0, 0.0, Main.LENGTH, FLOOR_FILLET],
	[START, 0.0, 0.0, Main.LENGTH, FLOOR_THROAT],
	[5.0, 0.0, -35.0, Main.LENGTH, FLOOR_FILLET],
	[5.0, 0.0, -20.0, Main.LENGTH, FLOOR_THROAT],
	[0.0, 90.0, -35.0, Main.LENGTH, FLOOR_THROAT],
	[ON_BEND, 0.0, -20.0, Main.LENGTH, FLOOR_ABOVE],
	[0.0, 0.0, -20.0, LONG, FLOOR_THROAT],
	# where the owner stood without foveation on 30 December 2026, his toys round him (issue #184)
	[-0.2, 90.0, -10.0, Main.LENGTH, FLOOR_LOW, true],
]
# The toys a wearer brought into a lowered throat, on its floor: [m along the cylinder from its middle, degrees round the vertical
# axis from the head on the axis, radius or half size (Hands' new toys)], balls, then cubes
const IN_THROAT := [[[0.9, 35.0, 0.2], [-1.4, -50.0, 0.2]],
		[[-0.6, 60.0, 0.15], [0.4, -30.0, 0.15], [1.8, 80.0, 0.15], [-2.2, 25.0, 0.15], [2.6, -70.0, 0.15], [-1.0, -100.0, 0.15]]]
const RATE := 72.0
const RATE_WAIT := 6.0          # s for the headset to follow a rate request
const PREPARE := 2.0            # s for each of _preparations
const TOUR_RATE := 144.0
const TOUR_AT := [START, UNDER_A, 8.0, 6.2, 5.0, 4.0, 2.5, 0.0, -2.5, -5.0, -6.2, UNDER_B]   # sweeping round
const TOUR_FLY := 12.0          # the tour's flight from here along the axis, through the throat to -6.2
const TOUR_PITCH := [-60.0, -30.0, 0.0, 30.0, 60.0]
const SWEEP := 2.0              # s for a row: 180 degrees
const TOUR_RECOVER := 1.5       # s at the start before each place, not counted
const NOD_PERIOD := 3.0         # s: the tour's nods
const TILT_PERIOD := 2.0        # s: its tilts (roll)
# the comparison's variants, each what it changes from the first (Setup's defaults: without foveation,
# the tail drawn with its strips, timed at every place): foveation (its level,
# Foveation.set_level), near (the cube before the eyes), throat (the bodies in the throat), hands
# (two balls of a hand's size before the chest: HAND_BALLS), tail (Renderer.tail_shown), strips
# (Renderer.tail_strips: else one band from the first copy past the meshes'), lines (the gravity view
# with the field lines, Renderer.GRAVITY_VIEWS' last; else the menu's), long (at the long throat's
# places only); the first is the reference the others are compared with
const VARIANTS := [{"label": "plain"},
	{"label": "foveation weak", "foveation": 1},
	{"label": "foveation medium", "foveation": 2},
	{"label": "foveation strong", "foveation": 3},
	{"label": "foveation stronger", "foveation": 4},
	{"label": "foveation strongest", "foveation": 5},
	{"label": "the same with the hands' balls", "foveation": 5, "hands": true},
	{"label": "a cube at the eyes", "near": true},
	{"label": "a ball and a cube in the throat", "throat": true},
	{"label": "the same without the tail", "throat": true, "tail": false},
	{"label": "the same, the tail without strips", "throat": true, "strips": false},
	{"label": "a ball and a cube in the throat, foveation strongest", "foveation": 5, "throat": true, "long": true},
	{"label": "the same without the tail, foveation strongest", "foveation": 5, "throat": true, "tail": false, "long": true},
	{"label": "the field lines, foveation strongest", "foveation": 5, "lines": true, "long": true},
	{"label": "all at once: the hands' balls, the ball and the cube in the throat, the cube at the eyes, foveation strongest",
			"foveation": 5, "hands": true, "throat": true, "near": true, "long": true}]
# the bodies in the throat: [share of the cylinder's half length along l from its middle, angle
# round the throat from the head's way forward, radius or half size]: a ball on A's side, a cube on
# B's, both in view from inside the cylinder looking round it and from out at the mouth
const THROAT_BALL := [0.45, 0.6, 0.3]
const THROAT_CUBE := [-0.7, 1.4, 0.25]
const THROAT_COLOR := Color(0.9, 0.4, 0.3)
# the toys lying on the floor of a lowered throat: [kind, m into the cylinder from the viewer's end of it,
# radians off the way to the viewer round the vertical axis, radius or half size]
const LYING := [["ball", 0.7, -0.25, 0.25], ["ball", 4.5, 0.3, 0.35], ["cube", 2.0, 0.2, 0.3], ["cube", 7.0, -0.15, 0.25]]
# the cube before the eyes: [m ahead of the head, half size]: 20 cm, its near face 30 cm away, as if
# held, the floor and the sky all round it (one filling the view would be the cheapest frame there
# is: its pixels only shade)
const NEAR_CUBE := [0.4, 0.1]
# the hands' balls (the variant's, not the tracked hands', which a run with the eyes closed seldom has
# in view): [m ahead of the head, m to its right (each side), m up, radius], as hands hold out
const HAND_BALLS := [0.35, 0.2, -0.3, 0.04]
const NEAR_COLOR := Color(0.55, 0.6, 0.95)

# Trial, not for main: what the tour is instead (own3.gd)
const Own := preload("res://own3.gd")
const OWN_SECS := 3.0
const OWN_TURN := 24.0          # s all the way round
var own := OS.has_feature("arm64") and OS.has_feature("template")


func _own_tour() -> Array[Step]:
	var out: Array[Step] = []
	for p: Dictionary in Own.POSES.slice(0, 3):
		for turn in ["none", ""]:
			out.append(_own_step(p, turn, 0.0, 0.0, OWN_SECS, "own: pose %s, %s" % [p.name, "no cube in the hand" if turn else "as it was"]))
	var d: Dictionary = Own.POSES[3]
	out.append(_own_step(d, "none", 0.0, 0.0, OWN_SECS, "own: pose D, no cube in the hand"))
	for away: float in [0.38, 0.34, 0.3, 0.27, 0.2]:
		for at: Array in [["edges", 0.0, "a face"], ["edges", 45.0, "an edge"], ["corners", 35.264, "a corner"]]:
			out.append(_own_step(d, at[0], at[1], at[1], OWN_SECS, "own: pose D, the cube's centre %.0f cm away, %s toward the head" % [100.0 * away, at[2]], away))
	for at: Array in [["ball15", 0.27, "a ball of 15 cm, its centre 27 cm away"], ["ball15", 0.2, "a ball of 15 cm, its centre 20 cm away"], ["ball25", 0.27, "a ball of 25 cm, its centre 27 cm away"],
			["two", 0.27, "two cubes, 27 cm away either"], ["crowd", 0.27, "the cube 27 cm away before fourteen bodies a metre off"], ["behind", 0.27, "those fourteen alone"],
			["lines", 0.27, "the cube 27 cm away, with the field lines"], ["none", 0.0, "no cube, with the field lines"]]:
		out.append(_own_step(d, at[0], 0.0, 0.0, OWN_SECS, "own: pose D, " + at[2], at[1]))
	for turn in ["edges", "corners"]:
		out.append(_own_step(d, turn, 0.0, 360.0, OWN_TURN, "own: pose D, the cube's centre 27 cm away, all the way round through its %s" % turn, 0.27))
	return out


func _own_step(p: Dictionary, turn: String, from: float, to: float, secs: float, what: String, away := 0.0) -> Step:
	var st := _st(p.l, p.l, from, to, 0.0, secs, what, true)
	st.length = p.length
	st.lift = p.lift
	st.own = {"pose": p, "turn": turn, "away": away}
	return st


var main: Main
var menu: Menu                  # the result goes there; the eye's size
var warm := 0.3                 # s after each switch, not timed
var time := 0.8                 # s timed per segment
var tour_scale := 1.0           # the tour's durations, scaled (tests)
var running := false
var quit_after := false         # asked by ASKED: the app quits when it is done
var asked: Variant = null       # what ASKED said, till the headset shows the app (start_if_asked)
var phase := ""                 # settling, rate, prepare, segments, recorder, tour, presentations, angles
var angles: BenchAngles          # optional fixed views with controlled gaze and bodies
var laps := 0                    # of the tour without the comparison, each at Main.LENGTH and at LONG
var play: BenchPlay              # those laps are the ordinary game with scripted input
var _next := ""                 # the phase after a rate request
var variants: Array[Setup] = []   # this run's (start)
# the cube before the eyes is drawn (extras); set, the toys are drawn anew (_draw_toys)
var near := false:
	set(v):
		near = v
		_draw_toys()
# the hands' balls are drawn (extras), likewise
var hand_balls := false:
	set(v):
		hand_balls = v
		_draw_toys()
# the bodies in the throat are drawn (extras), likewise
var throat := false:
	set(v):
		throat = v
		_draw_toys()
# and stand where the space has them, round the axis (the tour), not round the head (the comparison)
var throat_fixed := false:
	set(v):
		throat_fixed = v
		_draw_toys()
# instead of those two, toys lie on the lowered throat's floor (LYING), likewise
var lying := false:
	set(v):
		lying = v
		_draw_toys()
var saved_lift := Main.LIFT     # the throat before the check, which has its own (put_scene)
var saved_length := Main.LENGTH
var saved_gravity := 0          # the gravity view before (the field lines' variant sets its own)
var plan: Array[Vector2i] = []  # segments: (place index, variant index)
var step := -1                  # the segment or tour step running
var phase_t := 0.0
var gpu_ms: Array = []          # this segment's frames
var part_ms: Array = []         # and their GPU time by part (FrameRate.PARTS), as read
var segment_start := 0          # discard late queries from the preceding pose
var zone_ms: Array = []         # and their zone's passes' (ZoneSections.TS_PASS), as read
var clock_lo := 0
var clock_hi := 0
var results: Array = []         # per place: per variant, the segments' GPU ms (the median frame:
                                # a hitch of the system does not move it)
var part_results: Array = []    # the same by part: per place, per variant, per segment its medians
var zone_results: Array = []    # the zone's passes': per place, per variant, per segment {pass: median}
var _zone_counts: Array[Vector2i] = []   # per place: the balls and cubes in the zone with the cube there
var tour: Array[Step] = []      # the tour's steps (_make_tour)
var steam := SteamFrames.new()
var clock := GpuClock.new()     # held while the comparison runs
var report: BenchReport          # new for each requested rate
var meter := RateMeter.new()    # fed by main.rate each frame
var counting := false
var tour_t := 0.0               # s since the tour began counting (the "tf" lines' time)
# the pose now: where (START, a floor's point as in PLACES, or the head's l on the axis; BenchPlay's: the feet's
# l), degrees right, up, roll, the l's _part. Its place is named from this alone: by the time a line is written the throat may have
# another length (issue #360)
var pose: Array = [START, 0.0, 0.0, 0.0, ""]
var saved_pose: Array
var saved_toys: Array = []      # the toys before (start): their balls, cubes, throw's and drop's delays
var preparing: Array[Vector2i] = []   # left to run untimed before the first segment: as plan
var verdict := ""               # the comparison's line


## Take the request with this start, whatever becomes of it: left there, a start that ended before the
## headset showed it would have the next one, the wearer's, time itself and quit.
## Before the menu sets the level and builds the compute programs. Only an explicit request
## on startup gets the instrumented ones, and that run quits when it finishes.
func _ready() -> void:
	if FileAccess.file_exists(ASKED):
		asked = FileAccess.get_file_as_string(ASKED)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(ASKED))
		main.foveation.count_copies = asked == "--copies"


## What this check draws besides the toys (main.draw_toys, Toys.draw): {"balls": [[centre (R^4),
## (colour, radius)]...], "cubes": [[centre, two axes (R^4), (colour, half size)]...]}: the cube
## before the eyes while near (the comparison's variant, the tour's last rows), the ball and the cube
## in the throat while throat: round the head's way forward, or with throat_fixed round the axis
## (n = +x, the tour's places on it), toward +y, which the tour's sweeps to the right look along.
## hp: the head as main has it ([l, n, frame]), basis: the head's in the play space.
func extras(hp: Array, basis: Basis) -> Dictionary:
	if angles:
		return angles.bodies
	if own and laps and phase == "tour":
		return Own.bodies(main.space, tour[step].own.pose, tour[step].own.turn, pose[1], tour[step].own.away)
	var out := {"balls": [], "cubes": []}
	if near:
		out.cubes.append(_near_cube(hp, basis))
	if hand_balls:
		var f: Array = hp[2]
		for side in [-1.0, 1.0]:
			var v: Vector3 = basis * Vector3(side * HAND_BALLS[1], HAND_BALLS[2], -HAND_BALLS[0])
			var T: Vector4 = v.x * f[0] + v.y * f[1] + v.z * f[2]
			var g: Array = main.space.geodesic(hp[0], hp[1], T.normalized(), v.length(), [])
			out.balls.append([main.space.embed(g[0], g[1]), Vector4(THROAT_COLOR.r, THROAT_COLOR.g, THROAT_COLOR.b, HAND_BALLS[3])])
	if lying:
		_lying(out)
	elif throat:
		var sp: WormholeSpace = main.space
		var f: Array = hp[2]
		var fwd := -basis.z
		var T: Vector4 = fwd.x * f[0] + fwd.y * f[1] + fwd.z * f[2]
		var n0: Vector3 = hp[1]
		var t := Vector3(T.y, T.z, T.w)
		if throat_fixed:
			n0 = Vector3(1.0, 0.0, 0.0)
			t = Vector3(0.0, 1.0, 0.0)
		t -= t.dot(n0) * n0
		if t.length() < 1e-3:
			t = (Vector3(0.0, 0.0, 1.0) if absf(n0.z) < 0.9 else Vector3(1.0, 0.0, 0.0)).cross(n0)
		t = t.normalized()
		var half := maxf(sp.Lc, 0.5)
		for k in 2:
			var d: Array = THROAT_BALL if k == 0 else THROAT_CUBE
			var l: float = d[0] * half
			var n: Vector3 = (cos(d[1]) * n0 + sin(d[1]) * t).normalized()
			var C := sp.embed(l, n)
			if k == 0:
				out.balls.append([C, Vector4(THROAT_COLOR.r, THROAT_COLOR.g, THROAT_COLOR.b, d[2])])
			else:
				var a1 := n.cross(t).normalized()
				var e1 := sp.embed_vector(l, n, Vector4(0.0, a1.x, a1.y, a1.z)).normalized()
				var e2 := sp.embed_vector(l, n, Vector4(0.6, 0.8 * t.x, 0.8 * t.y, 0.8 * t.z)).normalized()
				e2 = (e2 - e2.dot(e1) * e1).normalized()
				out.cubes.append([C, e1, e2, Vector4(NEAR_COLOR.r, NEAR_COLOR.g, NEAR_COLOR.b, d[2])])
	return out


func _lying(out: Dictionary) -> void:
	var sp: WormholeSpace = main.space
	var side := -1.0 if main.viewer.l < 0.0 else 1.0
	var way := atan2(main.viewer.n.y, main.viewer.n.x)
	for d: Array in LYING:
		var n := Vector3(cos(way + d[2]), sin(way + d[2]), 0.0)
		var f := sp.to_floor(side * (sp.Lc - d[1]), n)
		var axes := sp.floor_frame(side, f[0], f[1])
		var at := sp.geodesic(f[0], f[1], axes[2], d[3], axes)
		var C := sp.embed(at[0], at[1])
		if d[0] == "ball":
			out.balls.append([C, Vector4(THROAT_COLOR.r, THROAT_COLOR.g, THROAT_COLOR.b, d[3])])
		else:
			var e1 := sp.embed_vector(at[0], at[1], at[2][0]).normalized()
			var e2 := sp.embed_vector(at[0], at[1], at[2][1])
			e2 = (e2 - e2.dot(e1) * e1).normalized()
			out.cubes.append([C, e1, e2, Vector4(NEAR_COLOR.r, NEAR_COLOR.g, NEAR_COLOR.b, d[3])])


func _near_cube(hp: Array, basis: Basis) -> Array:
	var f: Array = hp[2]
	var fwd := -basis.z
	var T: Vector4 = fwd.x * f[0] + fwd.y * f[1] + fwd.z * f[2]
	var right: Vector4 = basis.x.x * f[0] + basis.x.y * f[1] + basis.x.z * f[2]
	var up: Vector4 = basis.y.x * f[0] + basis.y.y * f[1] + basis.y.z * f[2]
	var sp: WormholeSpace = main.space
	var g := sp.geodesic(hp[0], hp[1], T.normalized(), NEAR_CUBE[0], [right, up])
	var e1: Vector4 = sp.embed_vector(g[0], g[1], g[2][0]).normalized()
	var e2: Vector4 = sp.embed_vector(g[0], g[1], g[2][1])
	e2 = (e2 - e2.dot(e1) * e1).normalized()
	return [sp.embed(g[0], g[1]), e1, e2, Vector4(NEAR_COLOR.r, NEAR_COLOR.g, NEAR_COLOR.b, NEAR_CUBE[1])]



## The tour's steps, in a throat with a cylinder of that length.
func _make_tour(length: float) -> Array[Step]:
	var t: Array[Step] = []
	for at: Variant in TOUR_AT:
		for i in TOUR_PITCH.size():
			var y0 := 0.0 if i % 2 == 0 else 180.0
			t.append(_st(at, at, y0, 180.0 - y0, TOUR_PITCH[i], SWEEP,
					"{at}, %.0f deg up, sweeping round" % TOUR_PITCH[i], i == 0))
	t.append(_st(TOUR_FLY, -6.2, 0.0, 720.0, 0.0, 15.0, "flying along the axis through the throat, turning and nodding", true, 30.0))
	t.append(_st(-6.2, TOUR_FLY, 180.0, -540.0, 0.0, 15.0, "flying back, turning, nodding and tilting", true, 30.0, 20.0))
	for l in [6.2, 5.0, 0.0]:
		t.append(_st(l, l, 0.0, 360.0, 0.0, 4.0, "{at}, turning round (yaw)", true))
		t.append(_st(l, l, 0.0, 0.0, 0.0, 6.0, "{at}, nodding 60 deg (pitch)", false, 60.0))
		t.append(_st(l, l, 0.0, 0.0, 0.0, 4.0, "{at}, tilting 30 deg (roll)", false, 0.0, 30.0))
	# the worst case: a cube right before the eyes, in the throat and at the curved zone's edge
	for l in [6.2, 5.0, 4.0, 0.0, -5.0]:
		var st := _st(l, l, 0.0, 360.0, 0.0, 4.0, "{at}, a cube at the eyes, turning round and nodding", true, 40.0)
		st.near = true
		t.append(st)
	# the floor in the curved zone: from the start, along the axis through the throat, and the worst
	# case again. Over the throat's centre the axis is under the floor: stand on it
	for lift: float in [FLOOR_FILLET, FLOOR_THROAT, FLOOR_ABOVE]:
		var steps: Array[Step] = []
		for up in [-30.0, 0.0]:
			steps.append(_st(START, START, 0.0, 180.0, up, SWEEP, "{at}, %.0f deg up, sweeping round" % up, up < 0.0))
		var stands: Array = [ON_BEND]
		if lift > 0.0:
			steps.append(_st(TOUR_FLY, -6.2, 0.0, 360.0, -10.0, 8.0, "flying along the axis through the throat, turning and nodding", true, 30.0))
			stands = [5.0, 0.0]
		for at: Variant in stands:
			var st := _st(at, at, 0.0, 360.0, -10.0, 4.0, "{at}, a cube at the eyes, turning round and nodding", true, 40.0)
			st.near = true
			steps.append(st)
		for st in steps:
			st.lift = lift
			st.what += ", the centre %.1f m over the floor" % lift
		t.append_array(steps)
	# the hands before the chest and toys on the floor ahead, the head hardly moving
	for p: Array in LOW_POSES:
		var st := _st(p[0], p[0], p[1] - 3.0, p[1] + 3.0, p[2], LOW_SECS,
				"{at}, looking into the throat with toys on its floor, the centre %.1f m over the floor" % p[3], true, 3.0)
		st.lift = p[3]
		st.head = p[4]
		st.lying = true
		t.append(st)
	for st in t:
		st.length = length
	return t


## Laps without the comparison: each at the video's length and at LONG, back to the start first.
func _make_laps() -> Array[Step]:
	var out: Array[Step] = []
	if own and not play:
		return _own_tour()
	for lap in laps:
		for length: float in [Main.LENGTH, LONG]:
			if not play:
				out.append_array(_make_tour(length))
				continue
			for d in play.steps():
				var st := _st(START, START, 0.0, 0.0, 0.0, d.secs, d.what, d.get("from_start", false))
				st.play = d
				st.length = length
				out.append(st)
	return out


## The toys go to the renderer again at once, after a change of what is drawn or of the space: main drew them
## before this node's _process, and the frame a variant or a step starts in must have them right.
func _draw_toys() -> void:
	if main and main.toys.enabled:
		main.draw_toys()


## The scene of a place or a step but for the head (_put): the throat, and the toys at rest where the reset lays them out in
## it. Laid out anew each time, for a throat that changes pushes those it finds out of its way (BallWorld.shifted), and nothing
## brings them back: kept from place to place, they lay by all the places before, and two builds that went round in
## another order timed other scenes (issue #384). The old ones leave before the throat changes: at first they are the wearer's, whom
## _finish puts back where they were.
func put_scene(length: float, lift: float) -> void:
	var toys: Toys = main.toys
	toys.world.reset()
	main.set_length(length)
	main.set_lift(lift)
	if toys.enabled:
		if not (own and laps and not play):
			toys.spawn()
		toys.launch_in = -1.0
		toys.drop_in = -1.0


## The toys of IN_THROAT, at rest, and no others.
func lay_in_throat() -> void:
	main.toys.world.reset()
	var sp: WormholeSpace = main.space
	for kind in 2:
		for i in IN_THROAT[kind].size():
			var at: Array = IN_THROAT[kind][i]
			var down := -sp.lift / sp.r(at[0])
			var across := sqrt(1.0 - down * down)
			var n := Vector3(across * cos(deg_to_rad(at[1])), across * sin(deg_to_rad(at[1])), down)
			var axes := sp.floor_frame(1.0, at[0], n)
			var p := sp.geodesic(at[0], n, axes[2], at[2], axes)
			if kind == 0:
				main.toys.world.settle(main.toys.world.add(p[0], p[1], Vector4.ZERO, at[2], Toys.BALL_COLORS[i]))
			else:
				main.toys.world.settle(main.toys.world.add_cube(p[0], p[1], Vector4.ZERO, p[2], Vector3.ZERO, at[2], Toys.CUBE_COLORS[i]))


## A place of PLACES.
func _put_place(place: Array) -> void:
	put_scene(_length_of(place), _lift_of(place))
	if toys_laid(place) and main.toys.enabled:
		lay_in_throat()
	_draw_toys()
	_put(_spot(place[0]), place[1], place[2])


## Whether the toys of IN_THROAT lie there instead of the reset's.
static func toys_laid(place: Array) -> bool:
	return place.size() > 5 and place[5]


static func _length_of(place: Array) -> float:
	return place[3] if place.size() > 3 else Main.LENGTH


static func _lift_of(place: Array) -> float:
	return place[4] if place.size() > 4 else Main.LIFT


## The viewer at a pose (where: PLACES' top, on the axis the l itself: _spot), turned yaw degrees right, the
## view pitch degrees up and roll degrees about the line of sight.
func _put(where: Variant, yaw: float, pitch: float, roll := 0.0, height := HEAD) -> void:
	if play:
		# Only ever back to the start, on the feet: the game goes on, and place_head's tilted room is for a still scene.
		play.step = {}
		main.place(main.START_POS, main.START_FORWARD)
		return
	if where is float and not is_inf(where):
		main.place_head(where, Vector3.RIGHT, Main.ON_AXIS, yaw, pitch, roll)
		pose = [where, yaw, pitch, roll, _part(where)]
		return
	var stand: Vector3 = Vector3(main.START_POS.x, main.START_POS.y, 1.0) if where is float else where
	var xy := Vector2(stand.x, stand.y)
	var fwd: Vector3 = main.START_FORWARD if where is float else -Vector3(xy.x, xy.y, 0.0).normalized()
	main.viewer.stand_at(stand.z, xy, Vector3.BACK.cross(-fwd), -fwd)
	var hp := main.viewer.head(height)
	main.place_head(hp[0], hp[1], hp[2], yaw, pitch, roll)
	pose = [where, yaw, pitch, roll, ""]


## A pose's place (pose[0]) in words, for the log.
static func _name(at: Variant) -> String:
	if at is float:
		return "the start" if is_inf(at) else "on the axis at l %.1f m" % at
	var v: Vector3 = at
	return "on %s's floor at (%.1f, %.1f)" % ["A" if v.z > 0.0 else "B", v.x, v.y]


## The part of the wormhole at l, for the menu.
func _part(l: float) -> String:
	return "снаружи у края" if absf(l) >= main.space.L else ("на краю зоны" if absf(l) >= main.space.Lc else "в горле")


## The l of a pose's place: the head's on the axis, the feet's standing (the "tf" lines).
func _l(at: Variant) -> float:
	if at is float and not is_inf(at):
		return at
	var v: Vector3 = Vector3(main.START_POS.x, main.START_POS.y, 1.0) if at is float else at
	return main.space.point_from_chart(v.z, Vector3(v.x, v.y, 0.0))[0]


## The l of a place on the axis (PLACES' top): as far from the mouth on its side as from the video's.
func _axis_l(p: float) -> float:
	return 0.0 if p == 0.0 else signf(p) * maxf(absf(p) + main.space.L - MOUTH, 0.0)


## Where a place (PLACES' top) is in this throat: one on the axis, its l.
func _spot(p: Variant) -> Variant:
	return _axis_l(p) if p is float and not is_inf(p) else p


## How long a step takes, s: as long as it says, or as play needs for its way at full stick if that is longer.
func _secs(s: Step) -> float:
	return maxf(s.secs, absf(_l(_spot(s.at[1])) - _l(_spot(s.at[0]))) / Main.FLY_SPEED * tour_scale)


## Between two spots of a step: along the axis if both are on it, else the first.
static func _between(a: Variant, b: Variant, k: float) -> Variant:
	if a is float and b is float and not is_inf(a) and not is_inf(b):
		return lerpf(a, b, k)
	return a


func _st(at0: Variant, at1: Variant, y0: float, y1: float, p: float, secs: float, what: String,
		recover := false, nod := 0.0, roll := 0.0) -> Step:
	var st := Step.new()
	st.at = [at0, at1]
	st.yaw = Vector2(y0, y1)
	st.pitch = p
	st.nod = nod
	st.roll = roll
	st.secs = secs * tour_scale
	st.recover = recover
	st.what = what
	return st


## The check if this start was asked for it, once, the app quitting after it.
func start_if_asked() -> void:
	if running or asked == null:
		return
	var mode: String = asked
	asked = null
	if mode in ["--angles", "--copies"] or mode.begins_with("--angles="):
		if not main.toys.enabled:
			push_error("The angle comparison needs the ordinary build with toys.")
			get_tree().quit(1)
			return
		angles = BenchAngles.new()
		if mode.begins_with("--angles=") and not angles.select_cases(mode.trim_prefix("--angles=")):
			push_error("Expected comma-separated step numbers from the forward pass of --angles.")
			get_tree().quit(1)
			return
	elif mode.begins_with("--tour=") or mode.begins_with("--play="):
		laps = maxi(1, mode.get_slice("=", 1).to_int())
		if mode.begins_with("--play="):
			play = BenchPlay.new(main)
	quit_after = true
	Journal.line("bench: asked for by %s: the app quits after it" % ProjectSettings.globalize_path(ASKED))
	start()


func start() -> void:
	if running:
		return
	running = true
	variants.clear()
	for f in VARIANTS:
		variants.append(Setup.new(f))
	saved_pose = main.get_pose()
	var toys: Toys = main.toys
	saved_toys = [toys.world.balls.duplicate(), toys.world.cubes.duplicate(), toys.launch_in, toys.drop_in]
	saved_lift = main.chosen_lift()
	saved_length = 2.0 * main.space.Lc
	saved_gravity = main.renderer.gravity_view
	main.hold = true
	_put_place(PLACES[0])       # till the display follows
	menu.set_eye(1.0)       # the menu keeps the size chosen (menu.render_scale)
	if angles:
		Journal.line("bench: start, fixed angles", ", counting copies only" if main.foveation.count_copies else "")
		_show("замер углов, глаза закрыты")
		_rate(TOUR_RATE, "angles")
		return
	verdict = ""
	if laps:
		tour = _make_laps()
		Journal.line("bench: start, %d laps of %s" % [laps, "the ordinary game" if play else "the tour"])
		_show("замер: %s, глаза закрыты" % ("игра" if play else "облёт"))
		_rate(RATE if own and laps == 2 and not play else TOUR_RATE, "recorder")
		return
	var order: Array = range(variants.size())
	if variants.size() > 1:
		var back := order.duplicate()
		back.reverse()
		order += back
	plan.clear()
	results.clear()
	part_results.clear()
	zone_results.clear()
	_zone_counts.clear()
	tour = _make_tour(Main.LENGTH)
	for i in PLACES.size():
		var r := []
		var pr := []
		var zr := []
		for v in variants:
			r.append([])
			pr.append([])
			zr.append([])
		results.append(r)
		part_results.append(pr)
		zone_results.append(zr)
		_zone_counts.append(Vector2i.ZERO)
		for v: int in order:
			if not variants[v].long or _long(PLACES[i]):
				plan.append(Vector2i(i, v))
	step = -1
	preparing = _preparations()
	var names := []
	for i in variants.size():
		names.append("%d = %s" % [i + 1, variants[i].label])
	Journal.line("bench: start, %s; %d places, %.1f s timed per segment; gravity view %s"
			% [", ".join(names), PLACES.size(), time, Renderer.GRAVITY_VIEWS[main.renderer.gravity_view]])
	var tour_s := 0.0
	for s in tour:
		tour_s += _secs(s) + (TOUR_RECOVER * tour_scale if s.recover else 0.0)
	var total := plan.size() * (warm + time) + preparing.size() * PREPARE + (tour_s if _headset() else 0.0)
	_show("замер: закрой глаза, не двигай головой, ~%d мин" % ceili(total / 60.0))
	if _headset():
		clock.hold(main.rate.gpu_clock)     # the variants' preparing gives it time
	_rate(RATE, "prepare")


## Ask for a rate (the headset only), then go on to the next phase.
func _rate(hz: float, next: String) -> void:
	report = BenchReport.new(roundi(hz))
	phase_t = 0.0
	_next = next
	var rate: FrameRate = main.rate
	if _headset() and roundi(rate.rate) == report.requested and not rate.settled():
		phase = "settling"      # still there from the last check, but SteamVR is on its way to the wearer's rate
	elif _headset() and roundi(rate.rate) != report.requested:
		rate.borrow(hz)
		phase = "rate"
	else:
		_enter(next)


func _enter(p: String) -> void:
	phase = p
	phase_t = 0.0
	if p == "angles":
		angles.begin(self)
	elif p == "prepare":
		_prepare()
	elif p == "recorder":
		# Starting OpenVR can outlast the compositor history and even the
		# recovery. Keep rendering here until it can observe the first draw.
		steam = SteamFrames.new()
		steam.start(main.rate.xr)
	elif p == "tour":
		if play:
			play.start()
		else:
			throat_fixed = true
			throat = true
		Journal.line("tour: start at %.0f Hz (requested %d), foveation %d, %d steps, %s; \"tf\" lines: s, l m (the head's on the axis, the feet's standing), deg right, deg up, deg roll, refreshes between OpenXR predictions, then timing of the draw at the start of the interval (FrameTrace)"
				% [main.rate.rate, report.requested, main.foveation.level, tour.size(),
				"the ordinary game by script" if play else "the ball and the cube held in the throat"])
		tour_t = 0.0
		_tour_step(0)


func _process(delta: float) -> void:
	var put_back := clock.outcome()     # also after a stop
	if put_back != "":
		Journal.line("bench: GPU clock ", put_back)
	if not running:
		return
	phase_t += delta
	match phase:
		"settling":
			if main.rate.settled():
				_rate(report.requested, _next)
		"rate":
			if roundi(main.rate.rate) == report.requested:
				_enter(_next)
			elif phase_t >= RATE_WAIT:
				report.timed_out = true
				Journal.line("bench: rate switch timed out, requested %d Hz, measured %.1f Hz" % [report.requested, main.rate.rate])
				_enter(_next)
		"prepare":
			if phase_t >= PREPARE:
				preparing.pop_front()
				if not preparing.is_empty():
					_prepare()
				else:
					phase = "segments"
					if _headset():
						Journal.line("bench: GPU clock ", clock.answer())
					_begin(0)
		"segments":
			_segment()
		"recorder":
			if steam.poll(phase_t >= RATE_WAIT):
				_enter("tour")
		"tour":
			_tour(delta)
		"presentations":
			if steam.poll(phase_t >= RATE_WAIT) and not main.rate.trace.pending():
				_toured()
		"angles":
			if angles.advance(self, delta):
				phase = "angle_results"
	if phase == "angle_results" and not main.rate.trace.pending():
		if angles.step == angles.plan.size():
			Journal.line("angles: done %d steps" % angles.step)
		angles = null
		_finish("")


# ---------------------------------------------------------------- the comparison

## What runs untimed before the first segment, or that one would time the compilation of its pipelines:
## each variant at its first place.
func _preparations() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for v in variants.size():
		out.append(Vector2i(range(PLACES.size()).filter(func(i: int) -> bool: return not variants[v].long or _long(PLACES[i]))[0], v))
	return out


func _prepare() -> void:
	phase_t = 0.0
	_put_place(PLACES[preparing[0].x])
	_use(variants[preparing[0].y])


## A place of the long throat (PLACES' fourth).
static func _long(place: Array) -> bool:
	return place.size() > 3 and place[3] == LONG


## A variant's foveation, cube, hands' balls, bodies in the throat and tail.
func _use(v: Setup) -> void:
	near = v.near
	hand_balls = v.hands
	throat = v.throat
	main.renderer.tail_shown = v.tail
	main.renderer.tail_strips = v.strips
	var view := Renderer.GRAVITY_VIEWS.size() - 1 if v.lines else saved_gravity
	if main.renderer.gravity_view != view:
		main.set_gravity_view(view)
	if main.foveation.level != v.foveation:
		main.foveation.set_level(v.foveation)


func _segment() -> void:
	if phase_t < warm:
		return
	if _headset():
		report.observe(meter.rate() if meter.last_time > 0 else 0.0, main.xr_view.size)
	if gpu_ms.is_empty():
		_clock()
	var s := main.rate.measured
	if s and s.sim > segment_start:
		gpu_ms.append(s.gpu_ms)
		part_ms.append(s.parts)
		zone_ms.append(s.zone)
	if phase_t >= warm + time:
		if gpu_ms.is_empty():
			Journal.line("bench: no matched viewport timings at segment ", step)
			_finish("Замер прерван · нет данных GPU", false)
			return
		_clock()
		_end_segment()
		if step + 1 < plan.size():
			_begin(step + 1)
		else:
			_compared()


## The GPU's clock now (read twice a segment: a kernel file each frame is not free).
func _clock() -> void:
	var mhz: int = main.rate.gpu_mhz()
	report.observe_clock(mhz)
	if mhz > 0:
		clock_lo = mhz if clock_lo == 0 else mini(clock_lo, mhz)
		clock_hi = maxi(clock_hi, mhz)


func _begin(i: int) -> void:
	step = i
	var place: Array = PLACES[plan[i].x]
	_put_place(place)
	_use(variants[plan[i].y])
	phase_t = 0.0
	gpu_ms.clear()
	part_ms.clear()
	zone_ms.clear()
	segment_start = Engine.get_process_frames()
	if i == 0 or plan[i].x != plan[i - 1].x:
		clock_lo = 0
		clock_hi = 0
		_show("замер: место %d из %d, глаза закрыты" % [plan[i].x + 1, PLACES.size()])


func _end_segment() -> void:
	var r: Array = results[plan[step].x]
	gpu_ms.sort()
	r[plan[step].y].append(gpu_ms[gpu_ms.size() / 2])
	if near:
		_zone_counts[plan[step].x] = main.renderer.zone_count
	var med := PackedFloat32Array()
	for k in FrameRate.PARTS.size():
		var xs := part_ms.map(func(p: PackedFloat32Array) -> float: return p[k])
		xs.sort()
		med.append(xs[xs.size() / 2] if not xs.is_empty() else 0.0)
	part_results[plan[step].x][plan[step].y].append(med)
	var zmed := {}
	for z: Dictionary in zone_ms:
		for k: String in z:
			zmed[k] = []
	for k: String in zmed:
		var xs := zone_ms.map(func(z: Dictionary) -> float: return z.get(k, 0.0))
		xs.sort()
		zmed[k] = xs[xs.size() / 2]
	zone_results[plan[step].x][plan[step].y].append(zmed)
	var last := step + 1 >= plan.size() or plan[step + 1].x != plan[step].x
	if not last:
		return
	var parts := []
	var segs := []
	for v in variants.size():
		if r[v].is_empty():
			continue
		var s := "%d: %.2f ms" % [v + 1, _mean(r[v])]
		if v > 0:
			s += " (%.3f)" % (_mean(r[v]) / _mean(r[0]))
		parts.append(s)
		segs.append(_list(r[v]))
	Journal.line("bench: %s, %.0f deg right, %.0f deg up, cylinder %.0f m: %s; %.0f Hz, gpu clock %d..%d MHz, segments %s"
			% [_name(pose[0]), pose[1], pose[2], 2.0 * main.space.Lc, ", ".join(parts), main.rate.rate, clock_lo, clock_hi, " ".join(segs)])
	# by part: each variant's mean over its segments of their medians, ms (FrameRate.PARTS)
	var by := []
	for v in variants.size():
		var segs_v: Array = part_results[plan[step].x][v]
		if segs_v.is_empty():
			continue
		var m := []
		for k in FrameRate.PARTS.size():
			m.append("%.2f" % _mean(segs_v.map(func(p: PackedFloat32Array) -> float: return p[k])))
		by.append("%d: %s" % [v + 1, " ".join(m)])
	var zc: Vector2i = _zone_counts[plan[step].x]
	Journal.line("bench parts: %s, %.0f deg right, %.0f deg up (%s): %s; with the cube before the eyes, in the curved zone %d balls, %d cubes"
			% [_name(pose[0]), pose[1], pose[2], ", ".join(FrameRate.PARTS), "; ".join(by), zc.x, zc.y])
	# the zone's nodes, paths and tail by pass (ZoneSections.TS_PASS): each variant's mean over its segments
	var zby := []
	for v in variants.size():
		var segs_z: Array = zone_results[plan[step].x][v]
		var sums := {}
		for z: Dictionary in segs_z:
			for k: String in z:
				sums[k] = sums.get(k, 0.0) + z[k]
		if not sums.is_empty():
			zby.append("%d: %s" % [v + 1, FrameRate.zone_text(sums, segs_z.size())])
	if not zby.is_empty():
		Journal.line("bench zone passes: %s, %.0f deg right, %.0f deg up: %s" % [_name(pose[0]), pose[1], pose[2], "; ".join(zby)])


func _compared() -> void:
	clock.let_go()
	_restore()      # the tour runs with the foveation chosen in the menu
	# each variant against the first, averaged over the places (geometric mean)
	var summary := []
	var pcts := []
	for v in range(1, variants.size()):
		summary.append("%s %.3f" % [variants[v].label, _ratio(v, 0)])
		var f := variants[v]
		if f.foveation > 0 and not f.near and not f.throat and not f.hands and not f.long:
			pcts.append("%s %+d%%" % [Menu.FOVEATIONS[variants[v].foveation], roundi(100.0 * (_ratio(v, 0) - 1.0))])
	Journal.line("bench: compared, on average over the places against %s: %s" % [variants[0].label, ", ".join(summary)],
			", " + report.conditions(false) if _headset() else "")
	# for the menu: the slowest place without and with the cube before the eyes, and the foveation
	# and the tail's cost: the most the bodies in the throat cost more with it than without, at a place
	var cube := _variant(true, false, true)
	var bodies := _variant(false, true, true)
	var bare := _variant(false, true, false)
	var one_band := _variant(false, true, true, false)
	var tail_ms := 0.0
	var band_ms := 0.0
	for r in results:
		tail_ms = maxf(tail_ms, _mean(r[bodies]) - _mean(r[bare]))
		band_ms = maxf(band_ms, _mean(r[one_band]) - _mean(r[bare]))
	# and at foveation's strongest (the long throat's places): the most its tail costs there
	var fov_ms := 0.0
	var fov_tail := -1
	var fov_bare := -1
	for v in variants.size():
		var f := variants[v]
		if f.foveation == 5 and f.throat and not f.hands and not f.near:
			if f.tail:
				fov_tail = v
			else:
				fov_bare = v
	if fov_tail >= 0 and fov_bare >= 0:
		for r in results:
			if not r[fov_tail].is_empty() and not r[fov_bare].is_empty():
				fov_ms = maxf(fov_ms, _mean(r[fov_tail]) - _mean(r[fov_bare]))
	var with_hands := -1
	var fov5 := -1
	for v in variants.size():
		var f := variants[v]
		if f.hands and not f.throat and not f.near:
			with_hands = v
		if f.foveation == 5 and not f.near and not f.throat and not f.hands and not f.lines:
			fov5 = v
	# the hands' balls: the most they add at foveation's strongest at a place
	var hands_ms := 0.0
	if with_hands >= 0 and fov5 >= 0:
		for r in results:
			hands_ms = maxf(hands_ms, _mean(r[with_hands]) - _mean(r[fov5]))
	# the field lines: the most they add at foveation's strongest at a place (the long throat's)
	var lines_ms := 0.0
	for v in variants.size():
		if variants[v].lines and fov5 >= 0:
			for r in results:
				if not r[v].is_empty():
					lines_ms = maxf(lines_ms, _mean(r[v]) - _mean(r[fov5]))
	# everything at once at foveation's strongest: its slowest place (the long throat's)
	var all_ms := 0.0
	for v in variants.size():
		var f := variants[v]
		if f.hands and f.throat and f.near:
			all_ms = maxf(all_ms, _worst(v))
	var parts := [
		"Максимум, мс · без фовеации %.1f · с кубом у глаз %.1f · с телами в горле %.1f" \
				% [_worst(0), _worst(cube), _worst(bodies)],
		"хвост, до %.1f мс · без полосок %.1f · при сильнейшей фовеации %.1f" % [tail_ms, band_ms, fov_ms],
		"При ней же, мс · мячи рук до %.1f · силовые линии до %.1f · всё сразу на горле %.0f м %.1f" \
				% [hands_ms, lines_ms, LONG, all_ms],
		"фовеация · " + ", ".join(pcts),
	]
	if _headset():
		parts.push_front("Сравнение GPU · " + report.conditions(true))
	verdict = "\n".join(parts)
	if _headset():
		_show("замер: переключаю на %.0f Гц, глаза закрыты" % TOUR_RATE)
		_rate(TOUR_RATE, "recorder")
	else:
		_finish("")


# ---------------------------------------------------------------- the tour

## The frame timing (main.rate), every frame: while counting, a "tf" line for the frame.
func frame_timing(display_time: int, period: int, expected_hz: float, submitted: FrameTrace.Sample = null) -> void:
	var duplicate := display_time > 0 and display_time == meter.last_time and period > 0
	var span := meter.add(display_time, period, expected_hz)
	# _tour changes the pose later in this step. This one belongs to
	# the draw just completed, as does the submission sent to SteamVR.
	if phase == "tour":
		steam.drawn(submitted.post_us if submitted else 0, submitted.draw if submitted else -1,
				counting, roundi(meter.rate()), step + 1, tour_t, pose)
	if not counting:
		return
	var window: BenchReport.SampleWindow
	if not duplicate:
		if meter.last_time:
			report.observe(meter.rate(), main.xr_view.size)
		if span > 0:
			report.frame(span, tour_t, pose)
			window = report.window
		else:
			report.missing()
	var line := "tf %.3f %.2f %.0f %.0f %.0f %s" % [tour_t, _l(pose[0]), pose[1], pose[2], pose[3],
			str(span) if span > 0 else "?"]
	if submitted:
		submitted.report = log_draw.bind(line, window)
	else:
		log_draw(null, line, window)


static func log_draw(s: FrameTrace.Sample, line: String, window: BenchReport.SampleWindow) -> void:
	Journal.frame(line + " " + (s.text() if s else "draw=?"))
	if window:
		window.complete(s.gpu_ms if s and s.rd >= 0 else -1.0)


func _tour_step(i: int) -> void:
	step = i
	phase_t = 0.0
	near = tour[i].near
	lying = tour[i].lying
	hand_balls = lying
	report.start_step(tour[i].recover)
	counting = not tour[i].recover
	if tour[i].recover:
		# recover at the start
		put_scene(tour[i].length, tour[i].lift)     # first: place_head holds the head to the throat, not to the floor
		_draw_toys()
		_put(START, 0.0, 0.0)
		if own and not play:
			_tour_pose(tour[i], 0.0)      # (recovers there: the step is what comes after the jump)
	if i == 0 or tour[i].length != tour[i - 1].length:
		Journal.line("tour: ", main.throat_text())
	tour[i].secs = _secs(tour[i])       # in the throat it runs in
	if not tour[i].recover:
		# No recovery between adjacent sweeps. Put the next pose now so
		# the interval over this boundary is counted exactly once.
		_tour_pose(tour[i], 0.0)
	_show("замер %.0f Гц: шаг %d из %d, глаза закрыты" % [main.rate.rate, i + 1, tour.size()])


func _tour_pose(s: Step, t: float) -> void:
	if own and not play:
		var p: Dictionary = s.own.pose
		var lines := 2 if s.what.ends_with("with the field lines") else 0
		if main.renderer.gravity_view != lines:
			main.set_gravity_view(lines)
		pose = [p.l, lerpf(s.yaw.x, s.yaw.y, clampf(t / s.secs, 0.0, 1.0)), 0.0, 0.0, ""]
		main.place_head(p.l, (p.n as Vector3).normalized(), p.axes)
		main.gaze_dir = p.gaze
		return
	if play:
		play.step = s.play
		play.t = t
		pose = play.pose()
		pose.append(_part(pose[0]))
		return
	var k := clampf(t / s.secs, 0.0, 1.0)
	_put(_between(_spot(s.at[0]), _spot(s.at[1]), k), lerpf(s.yaw.x, s.yaw.y, k),
			s.pitch + s.nod * sin(TAU * t / (NOD_PERIOD * tour_scale)),
			s.roll * sin(TAU * t / (TILT_PERIOD * tour_scale)), s.head)


func _tour(delta: float) -> void:
	var s := tour[step]
	var t := phase_t - (TOUR_RECOVER * tour_scale if s.recover else 0.0)
	if t < 0.0:
		return
	if not counting:
		_tour_pose(s, t)
		counting = true
		return
	tour_t += delta
	var sec := report.window
	sec.elapsed += delta
	if sec.elapsed >= 1.0 or t >= s.secs:
		sec.label = "tour: step %d, %s, %.0f deg right, %.0f deg up, %.0f deg roll" % [
				step + 1, _name(pose[0]), pose[1], pose[2], pose[3]]
		sec.report()
		report.end_window()
	if t < s.secs:
		_tour_pose(s, t)
		return
	var r := report.steps[step]
	s.what = s.what.format({"at": _name(pose[0])})
	Journal.line("tour: OpenXR step %d, %s: %s%s" % [step + 1, s.what, r.counts(false), _delays(r, false)])
	if step + 1 < tour.size():
		_tour_step(step + 1)
		return
	if steam.finish() or main.rate.trace.pending():
		counting = false
		phase = "presentations"
		phase_t = 0.0
		_put_place(PLACES[0])
		_show("замер: жду данные о кадрах, глаза закрыты")
	else:
		_toured()


func _location(m: BenchReport.Miss, for_menu: bool) -> String:
	var p := m.pose
	if for_menu:
		return "на шаге %d (%.2f с) · %s" % [m.step, m.time, _ru(p)]
	return "step %d at %.3f s, %s, %.0f deg right, %.0f deg up, %.0f deg roll" \
			% [m.step, m.time, _name(p[0]), p[1], p[2], p[3]]


func _delays(r: BenchReport.Tally, for_menu: bool) -> String:
	if not r.peak_at:
		return ""
	if not for_menu:
		return ", peak %d within 1 s from %s to step %d at %.3f s, max consecutive misses %d in %s, max consecutive late frames %d from %s" \
				% [r.peak, _location(r.peak_at, false), r.peak_end.step, r.peak_end.time,
				r.gap, _location(r.gap_at, false), r.longest, _location(r.longest_at, false)]
	if r.refreshes - r.frames == 1:
		return " · " + _location(r.peak_at, true)
	var s := "\nПик за 1 с — %d · начало %s" % [r.peak, _location(r.peak_at, true)]
	if r.peak_at.step != r.peak_end.step:
		s += " · конец на шаге %d (%.2f с)" % [r.peak_end.step, r.peak_end.time]
	s += "\nПропусков подряд — %d" % r.gap
	if r.gap_at != r.peak_at:
		s += " (шаг %d, %.2f с)" % [r.gap_at.step, r.gap_at.time]
	s += " · опоздавших кадров подряд — %d" % r.longest
	if r.longest_at != r.peak_at:
		s += " (шаг %d, %.2f с)" % [r.longest_at.step, r.longest_at.time]
	return s


func _tour_summary() -> String:
	var actual := steam.summary(true)
	var estimate := "По оценке OpenXR · " + report.total.counts(true)
	var details := _delays(report.total, true)
	if steam.reason == "":
		var displayed := _delays(steam.tally, true)
		if displayed != details:
			actual += displayed
	return "Облёт · %s\n%s\n%s%s" % [report.conditions(true), actual, estimate, details]


func _toured() -> void:
	var observed := steam.summary(false)
	if steam.reason == "":
		for n in steam.steps:
			var r := steam.steps[n]
			if r.peak or report.steps[n - 1].peak:
				Journal.line("steam: step %d, %s: %s%s" % [n, tour[n - 1].what, r.counts(false), _delays(r, false)])
		observed += _delays(steam.tally, false)
	Journal.line("steam: done, ", observed)
	Journal.line("tour: done, OpenXR predictions, %s: %s%s" \
			% [report.conditions(false), report.total.counts(false), _delays(report.total, false)])
	_finish(_tour_summary())


## A pose in words for the menu.
func _ru(p: Array) -> String:
	var at: Variant = p[0]
	var where := "старт"
	var b := false
	var y := fposmod(p[1], 360.0)    # degrees from the throat
	if at is Vector3:
		where = "на полу под горлом"
		b = (at as Vector3).z < 0.0
	elif not is_inf(at):
		where = "в полёте " + p[4]
		b = at < 0.0
		y = fposmod(p[1] if at >= 0.0 else 180.0 - p[1], 360.0)
	if b:
		where += " (мир B)"
	y = minf(y, 360.0 - y)
	var dir := "на горло" if y < 45.0 else ("от горла" if y > 135.0 else "вбок")
	if p[2] > 20.0:
		dir += " и вверх"
	elif p[2] < -20.0:
		dir += " и вниз"
	return where + ", взгляд " + dir


## From the menu: what is not timed yet stays so, and all goes back as after a whole check.
## The comparison's result stays if it was through.
func stop() -> void:
	if not running:
		return
	angles = null
	steam.stop()
	_finish("Замер остановлен", false)


## whole: ran to its end. tools/frame.sh tells the two apart by the last line.
func _finish(tour_line: String, whole := true) -> void:
	if play:
		play.stop()
		play = null
	laps = 0
	running = false
	counting = false
	phase = ""
	clock.let_go()
	_restore()
	# the toys as they were, in the throat they were in
	var toys: Toys = main.toys
	main.set_length(saved_length)
	main.set_lift(saved_lift)
	if not saved_toys.is_empty():
		toys.world.balls.assign(saved_toys[0])
		toys.world.cubes.assign(saved_toys[1])
		toys.launch_in = saved_toys[2]
		toys.drop_in = saved_toys[3]
	_draw_toys()
	main.hold = false
	main.set_pose(saved_pose)
	menu.set_render_scale(menu.render_scale)
	# also when the display never followed: SteamVR's setting for the app may hold TOUR_RATE now
	main.rate.give_back()
	Journal.line("bench: done" if whole else "bench: stopped")
	var parts := []
	if tour_line != "":
		parts.append(tour_line)
	if verdict != "":
		parts.append(verdict)
	_show("\n".join(parts) if not parts.is_empty() else "замер готов, он в логе")
	if quit_after:
		quit_after = false
		get_tree().quit()


## Variant a's time against b's, averaged over the places (geometric mean).
func _ratio(a: int, b: int) -> float:
	var log_sum := 0.0
	var n := 0
	for r in results:
		if _mean(r[a]) > 0.0 and _mean(r[b]) > 0.0:
			log_sum += log(_mean(r[a]) / _mean(r[b]))
			n += 1
	return exp(log_sum / n) if n > 0 else 1.0


static func _mean(v: Array) -> float:
	var s := 0.0
	for x in v:
		s += x
	return s / v.size() if v.size() > 0 else 0.0


static func _list(v: Array) -> String:
	var parts := []
	for x in v:
		parts.append("%.2f" % x)
	return "[" + ", ".join(parts) + "]"


## No variant: the foveation chosen in the menu, no cube, no bodies in the throat.
func _restore() -> void:
	near = false
	lying = false
	hand_balls = false
	throat_fixed = false
	throat = false
	main.renderer.tail_shown = true
	main.renderer.tail_strips = true
	if main.renderer.gravity_view != saved_gravity:
		main.set_gravity_view(saved_gravity)
	main.foveation.set_level(menu.foveation)


## The first variant without foveation, with this build's tail, timed at every place, with the cube before the eyes, the bodies in the throat, the tail and its strips as asked.
func _variant(p_near: bool, p_throat: bool, p_tail: bool, p_strips := true) -> int:
	for v in variants.size():
		var f := variants[v]
		if f.foveation == 0 and not f.long and not f.hands and f.near == p_near and f.throat == p_throat and f.tail == p_tail and f.strips == p_strips:
			return v
	return 0


## Variant v's slowest place, ms.
func _worst(v: int) -> float:
	var w := 0.0
	for r in results:
		w = maxf(w, _mean(r[v]))
	return w


## A headset whose rate can be asked for and measured (not the desktop, not a test's fake one).
func _headset() -> bool:
	return main.rate.xr != null


func _show(s: String) -> void:
	menu.bench_status(s)


## A way the comparison times this build.
class Setup:
	var label: String
	var foveation: int              # Foveation.set_level's level
	var near: bool                  # the cube before the eyes
	var throat: bool                # the ball and the cube in the throat
	var tail: bool                  # the tail drawn (Renderer.tail_shown)
	var strips: bool                # its strips (Renderer.tail_strips)
	var long: bool                  # timed at the long throat's places only
	var hands: bool                 # the two balls of a hand's size before the chest (HAND_BALLS)
	var lines: bool                 # the gravity view with the field lines

	## From a VARIANTS entry (its top: what each key means), the rest as the first's.
	func _init(d: Dictionary) -> void:
		label = d.label
		foveation = d.get("foveation", 0)
		near = d.get("near", false)
		throat = d.get("throat", false)
		tail = d.get("tail", true)
		strips = d.get("strips", true)
		long = d.get("long", false)
		hands = d.get("hands", false)
		lines = d.get("lines", false)


## A step of the tour: where (PLACES' top; along the axis if both ends are on it) and yaw (degrees
## to the right) from the first to the second over secs, pitch with a nod of that amplitude
## (degrees, NOD_PERIOD), a tilt of roll's (TILT_PERIOD); back to the start first if recover.
class Step:
	var at: Array                   # [from, to]
	var yaw: Vector2
	var pitch: float
	var nod: float
	var roll: float
	var secs: float
	var recover: bool
	var play := {}                  # BenchPlay.steps
	var what: String                # in the log, {at}: where the head was put, known once it ran (_tour)
	var near := false               # the cube before the eyes
	var own := {}                   # trial
	var lying := false              # toys on the throat's floor, the hands' balls before the chest
	var head := HEAD
	# its scene (put_scene), the same as the step's before unless it recovers first
	var length := Main.LENGTH
	var lift := Main.LIFT
