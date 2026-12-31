extends SceneTree
## What a tile of texels takes from nine rays changes nothing in the picture, nor in the light's way each texel holds for what is drawn over it
## (foveation.gdshaderinc: PROBE and FILL). Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/floor_tiles_test.gd [-- seed [cases [only]]]
## Random shapes of the throat, heights of its centre, places in and round the curved zone, ways to look and toys strewn in the flat
## universes, by their seed, with foveation and without. Both eyes' pictures and ways are the ones of Foveation.Shows.ALONE, where every texel's own
## ray looks, and searches for the floor in the zone wherever its turn does not rule that out, and where every tile is asked for all the bodies past the zone (NEAR).
## In a quarter of the cases a part of each picture is hidden, as the lenses do it, by a black mesh like the runtime's (OpenXRVisibilityMask): the tiles wholly
## under it are left out (Foveation.set_hidden; ALONE leaves none out), and next to it nothing may be missing.

const U := preload("res://tests/util.gd")
const CASES := 80
const SIZE := 480                          # an eye's pixels across
const WAIT := 4                            # frames until a picture shows what was set
const SPECK := 0.1                         # a pixel this far off shows something else
const SPECKS := 2                          # pixels so in a picture, at most: none in 640 pictures of other seeds, but an edge finer than a
                                           # pixel (the sun's) may round to the other side
# And of that against the one with the rings of bodies worked out texel by texel, in the app's throat (_own): the edge of a crate that ends in a texel four at once make up to a
# fifth fainter, a body they lose is gone; and a texel half of which a body covers may be as far off as that or as what is behind it
const SPECK_OWN := 0.25
const WAYS_OWN := 20

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var case := -1
var cases := CASES
var only := -1                             # this case alone
var frames := 0
var mask := MeshInstance3D.new()           # the hidden part, drawn before all else, as Godot draws the runtime's
var left_out := {}                         # by the foveation: texels of the pictures with it that no pass wrote, though a ray a texel does, and all it writes
const UNWRITTEN := -1.0                    # no way: what the texels are cleared to before each picture
const WAY := 0.01                          # a way this share of it off: the floor could come before a body that stands on it, or a body show through it
const HAZE := 70.0                         # m: look.gdshaderinc's LOOK_HAZE, by which the floor and so its place is lost to sight
const STRIDE := 5                          # of the texels across, those whose ways are compared: every place in a tile comes up
var shown: Array[Image] = []
var ways: Array[PackedFloat32Array] = []
var name := ""
var worst := 0
var worst_way := 0
var worst_own := 0                          # and those of the rings by fours
var worst_way_own := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	rng.seed = int(args[0]) if not args.is_empty() else 1
	if args.size() > 1:
		cases = int(args[1])
	if args.size() > 2:
		only = int(args[2])
	hmd = U.headset(0, 0.0, Vector2i(SIZE, SIZE))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	root.add_child(main)
	# Godot's own way to draw it (openxr_visibility_mask_extension.cpp), black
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


func _unit4(n: Vector3) -> Vector4:
	var a := WormholeSpace._normal_to(n)
	var b := n.cross(a)
	var u := Vector3(rng.randfn(), rng.randfn(), rng.randfn())
	return Vector4(u.x, 0, 0, 0) + Vector4(0, a.x, a.y, a.z) * u.y + Vector4(0, b.x, b.y, b.z) * u.z


## Whether it is the app's throat, whatever its length. There the picture of Foveation.Shows.ALONE is compared with the one of SINGLES, where the bodies' rings are
## worked out for each texel by itself too, not for four at once: how light turns from one of them to the next is taken by a law that holds by the photon sphere
## of such a throat, but by that of one as thin as an arm with a bend as wide as a house only next to it.
func _own() -> bool:
	return main.space.fillet == Main.FILLET


func _arrange() -> void:
	var sp := main.space
	# half of them the app's own throat, at any length the menu gives; the others from one as thin as an arm to one as wide as a house, their bends as wide
	var radius := Main.THROAT_RADIUS
	var fillet := Main.FILLET
	if rng.randf() < 0.5:
		radius = exp(rng.randf_range(log(0.05), log(8.0)))
		fillet = exp(rng.randf_range(log(0.2), log(16.0)))
	var length := exp(rng.randf_range(log(0.5), log(WormholeSpace.LENGTH_MAX))) if rng.randf() < 0.8 else 0.0
	sp.set_profile(radius, 0.5 * length + fillet, fillet)
	sp.lift = rng.randf_range(-1.0, 1.0) * sp.Rout
	main.renderer.upload_space()
	main.renderer._lens_statics()
	main.menu.visible = false
	main.hold = true
	main.set_gravity_view(rng.randi_range(0, 1))
	main.foveation.set_level([0, 1, 5][rng.randi_range(0, 2)])
	main.foveation.probe_room = [0, 1 << 24][rng.randi_range(0, 1)]
	_mask(rng.randf_range(0.6, 1.1) if case % 4 == 3 else 0.0)
	var l := 0.0
	var n := Vector3.ZERO
	# as long as it takes: under the floor no eye is ever (Viewer.keep_head_up), and the rays are not made for one. Over a throat that is nearly all under
	# the floor few places are left
	while true:
		l = rng.randf_range(-1.0, 1.0)
		l = signf(l) * (absf(l) * (sp.L + 2.0) if rng.randf() < 0.5 else minf(absf(l) * 3.0, sp.L))
		n = Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		if sp.height(l, n) > 0.1:
			break
	var f := WormholeSpace.orthonormalize([_unit4(n), _unit4(n), _unit4(n)])
	# toys near the throat, half of them right by the zone, down to a texel wide
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	for i in rng.randi_range(0, 8):
		var at := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized() * (sp.Rout + 0.05 + 4.5 * rng.randf() ** 2)
		pos.append(Vector4(at.x, at.y, at.z, sp.h * (1.0 if rng.randf() < 0.5 else -1.0)))
		col.append(Vector4(rng.randf(), rng.randf(), rng.randf(), exp(rng.randf_range(log(0.02), log(0.4)))))
	main.renderer.set_objects(pos, col)
	if mask.get_parent() == null:
		main.camera.add_child(mask)
	main.viewer.fly_at(l, n, f, main.camera.transform.origin.y)
	main._face_head()
	name = "case %d: throat %s, lift %.3f, the head at l %.3f, foveation %d, probes from %d tiles" % [case, [sp.rho0, 2.0 * sp.Lc, sp.fillet], sp.lift, l,
			main.foveation.level, main.foveation.probe_room]


func _next() -> void:
	frames = 0
	case += 1
	while case < cases:
		_arrange()
		if only < 0 or case == only:
			return
		case += 1


func _eyes() -> Array[Image]:
	var out: Array[Image] = []
	for i in 2:
		var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), i)
		img.convert(Image.FORMAT_RGB8)
		out.append(img)
	return out


## Hides all but a circle of each picture, reach metres round a point a metre ahead of the eye (0: nothing), off the middle to the nose as the lenses do. Not all round:
## a part of the ring may be missing, and there all has to be seen
func _mask(reach: float) -> void:
	var at := PackedVector3Array()
	var tris := PackedInt32Array()
	const N := 24
	var many := rng.randi_range(N / 2, N)
	for v in 2 if reach > 0.0 else 0:
		var first := at.size()
		var middle := Vector2(0.1 if v == 1 else -0.1, 0.05)
		for i in N:
			var out := Vector2.from_angle(TAU * i / N)
			for r: Vector2 in [middle + reach * out, middle + 4.0 * out]:
				at.append(Vector3(r.x, r.y, v))
			if i >= many:
				continue
			var j := (i + 1) % N
			for k: int in [2 * i, 2 * i + 1, 2 * j, 2 * j, 2 * i + 1, 2 * j + 1]:
				tris.append(first + k)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = at
	arrays[Mesh.ARRAY_INDEX] = tris
	mask.visible = reach > 0.0
	var m := ArrayMesh.new()
	if reach > 0.0:
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mask.mesh = m
	# as the app takes the runtime's
	main.vis_mask = mask
	main._take_vis_mask()


## Each eye's texels (Foveation._tex), four floats each, the way last
func _ways() -> Array[PackedFloat32Array]:
	var fov := main.foveation
	var out: Array[PackedFloat32Array] = []
	for i in 2:
		var img := Image.create_from_data(fov._n.x, fov._n.y, false, Image.FORMAT_RGBAH, RenderingServer.get_rendering_device().texture_get_data(fov._tex, i))
		img.convert(Image.FORMAT_RGBAF)
		out.append(img.get_data().to_float32_array())
	return out


func _clear() -> void:
	RenderingServer.get_rendering_device().texture_clear(main.foveation._tex, Color(0.0, 0.0, 0.0, UNWRITTEN), 0, 1, 0, 2)


## Of a ray a texel's picture of an eye (a) and the tiles' (b), of the texels compared that the first wrote (past the picture's edge the rays write nothing):
## how many ways differ, how many texels the second did not write, how many there are.
func _ways_off(a: PackedFloat32Array, b: PackedFloat32Array) -> Vector3i:
	var n := main.foveation._n
	var out := Vector3i.ZERO
	for y in range(0, n.y, STRIDE):
		for x in range(0, n.x, STRIDE):
			var k := 4 * (y * n.x + x) + 3
			if a[k] == UNWRITTEN:
				continue
			out.z += 1
			if b[k] == UNWRITTEN:
				out.y += 1
				continue
			var near := minf(a[k], b[k])
			out.x += int(a[k] != b[k] and absf(a[k] - b[k]) * exp(-near / HAZE) > WAY * near)
	return out


## What was shown last against these pictures of the same: at most SPECKS pixels more than speck off, and `most` texels that hold another way.
func _compare(whole: Array, whole_ways: Array, what: String, speck: float, most: int) -> void:
	for i in 2:
		var who := "%s, eye %d%s" % [name, i, what]
		var m: Dictionary = whole[i].compute_image_metrics(shown[i], false)
		var specks := 0
		if m.max > speck * 255.0:
			var a: PackedByteArray = whole[i].get_data()
			var b: PackedByteArray = shown[i].get_data()
			for k in range(0, a.size(), 3):
				specks += int(maxi(absi(a[k] - b[k]), maxi(absi(a[k + 1] - b[k + 1]), absi(a[k + 2] - b[k + 2]))) > speck * 255.0)
		if specks > SPECKS:
			var out := OS.get_environment("OUT")
			if out != "":
				U.save(shown[i], "%s/floor_tiles_%d_%d.png" % [out, case, i])
				U.save(whole[i], "%s/floor_tiles_%d_%d_alone.png" % [out, case, i])
			U.check(who, false, "%d pixels show something else, rms %.2f of 255" % [specks, m.root_mean_squared])
		var off := _ways_off(whole_ways[i], ways[i])
		# (under the hidden part the texture has the floor and no bodies, or nothing: what is seen next to it the pixels say)
		if mask.visible and what == "":
			off.x = 0
		if off.x > most:
			U.check(who, false, "%d of the texels compared hold another way" % off.x)
		if what != "":
			worst_own = maxi(worst_own, specks)
			worst_way_own = maxi(worst_way_own, off.x)
			continue
		worst = maxi(worst, specks)
		worst_way = maxi(worst_way, off.x)
		if mask.visible:
			var n: Vector2i = left_out.get(main.foveation.level, Vector2i.ZERO)
			left_out[main.foveation.level] = n + Vector2i(off.y, off.z)
		elif off.y > 0:
			U.check(who, false, "%d of the texels compared not written" % off.y)


func _process(_delta: float) -> bool:
	frames += 1
	if case < 0:
		if frames > 6:
			_next()
		return false
	if frames == 1:
		RenderingServer.call_on_render_thread(_clear)
	if frames < WAIT:
		return false
	frames = 0
	# The picture against the one of every texel's own ray, and in the app's throat that against the one whose rings are worked out texel by texel too
	var eyes := _eyes()
	var their := _ways()
	match main.foveation.shows:
		Foveation.Shows.PICTURE:
			main.foveation.shows = Foveation.Shows.ALONE
			shown = eyes
			ways = their
			return false
		Foveation.Shows.ALONE:
			_compare(eyes, their, "", SPECK, SPECKS)
			if _own():
				main.foveation.shows = Foveation.Shows.SINGLES
				shown = eyes
				ways = their
				return false
		_:
			_compare(eyes, their, ", its rings by fours", SPECK_OWN, WAYS_OWN)
	main.foveation.shows = Foveation.Shows.PICTURE
	_next()
	if case < cases:
		return false
	if cases == CASES:
		U.check("tiles under the hidden part are left out, whatever the foveation", left_out.size() == 3 and left_out.values().all(func(n: Vector2i) -> bool:
			return n.x > 0.02 * n.y), "texels, of those compared: %s" % left_out)
	U.check("the pictures are those of a ray a texel", true, "%d cases, at most %d pixels and %d ways off; rings by fours, %d and %d" % [cases, worst, worst_way, worst_own, worst_way_own])
	U.finish(self, hmd)
	return true
