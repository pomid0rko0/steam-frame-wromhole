extends SceneTree
## What a tile of texels takes from nine rays changes nothing in the picture, nor in what each texel holds for what is drawn over it, the light's way and the field lines before that
## (foveation.gdshaderinc: PROBE and FILL), and no tile that shows a field line is taken for one without (field_lines.gdshaderinc: LINE_TILES). Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/floor_tiles_test.gd [-- seed [cases [only]]]
## Random shapes of the throat, heights of its centre, up to 40 m over the floor and under it, places in and round the curved zone, a third of them all but in the field lines' plane, ways to look and toys strewn in the flat
## universes, by their seed, with foveation and without. Both eyes' pictures and ways are the ones of Foveation.Shows.ALONE, where every texel's own
## ray looks, and searches for the floor in the zone wherever its turn does not rule that out, where every tile is asked for all the bodies past the zone (NEAR),
## and the field lines are looked for in every tile.
## In a quarter of the cases a part of each picture is hidden, as the lenses do it, by a black mesh like the runtime's (OpenXRVisibilityMask): the tiles wholly
## under it are left out (Foveation.set_hidden; ALONE leaves none out), and next to it nothing may be missing.

const U := preload("res://tests/util.gd")
const CASES := 80
# And those that other seeds found, by where rng stood, and apart if it had a say: the field lines' squares were left out where a tile has the throat's middle, at its edge and beside it (3 and 1 m), in a throat 7 m wide
# with a bend of 24 cm; an arm-thin one had no field; one has a line past the picture's edge, over texels that no ray writes; one the ring of light in the next tile;
# and three have the head on the floor by the lines' plane, with the throat's middle 9, 9 and 43 m under it, where a tile's corners do not agree which way round the light comes;
# one has the line on the axis in a tile whose corners all are under the centre, in a throat of 8 cm; and one a throat as
# narrow from 22 m, all within a tile. A third number: with a hidden part
const FOUND: Array[Array] = [[3158136088454095064], [6332458561664114172], [-3868577609398324083], [-4723882359865033826], [-4672353013365679813], [-1293867932801120736],
		[-8639280352915460111, -3161076771826304589], [7780685364240356352, -3059581927445700958], [-929121771553017370, 7333110269365247299],
		[5250241631265432691, 8461142219371294564, 1], [-9025143024577144092, 2715600187067760884]]
# Not yet among them: 8395661252704771454, a throat of 0.25 m with a bend of 10 m. By its middle there are lines where none should be, with any choice of tiles: the field itself is wrong where
# the bend is 17 times as wide as the throat and more (issue #424)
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
var apart := RandomNumberGenerator.new()   # for the heights further than the zone is wide and the heads by the lines' plane: with it FOUND's cases stay what they were
var case := -1
var cases := CASES + FOUND.size()
var only := -1                             # this case alone
var frames := 0
var mask := MeshInstance3D.new()           # the hidden part, drawn before all else, as Godot draws the runtime's
var left_out := {}                         # by the foveation: texels of the pictures with it that no pass wrote, though a ray a texel does, and all it writes
const UNWRITTEN := 0.0                     # no way: what the texels are cleared to before each picture. No field line is drawn over it, being further
const WAY := 0.01                          # a way this share of it off: the floor could come before a body that stands on it, or a body show through it
const HAZE := 70.0                         # m: look.gdshaderinc's LOOK_HAZE, by which the floor and so its place is lost to sight
const STRIDE := 5                          # of the texels across, those whose ways are compared: every place in a tile comes up
var shown: Array[Image] = []
var ways: Array[Array] = []                # _ways
var name := ""
var worst := 0
var worst_way := 0
var past_edge := Vector2i.ZERO             # texels past the pictures' edges, not compared, and those compared
var worst_own := 0                          # and those of the rings by fours
var worst_way_own := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	rng.seed = int(args[0]) if not args.is_empty() else 1
	apart.seed = rng.seed
	if args.size() > 1:
		cases = mini(int(args[1]), cases)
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
	var asked := case < CASES or FOUND[case - CASES].size() > 1
	var far := asked and apart.randf() < 0.4
	var beside := asked and apart.randf() < 0.33
	if far:
		sp.lift = exp(apart.randf_range(log(sp.Rout), log(sp.Rout + 40.0))) * (1.0 if apart.randf() < 0.5 else -1.0)
	main.renderer.upload_space()
	main.renderer._lens_statics()
	main.menu.visible = false
	main.hold = true
	main.set_gravity_view(rng.randi_range(0, 2))
	main.foveation.set_level([0, 1, 5][rng.randi_range(0, 2)])
	main.foveation.probe_room = [0, 1 << 24][rng.randi_range(0, 1)]
	_mask(rng.randf_range(0.6, 1.1) if (case % 4 == 3 if case < CASES else FOUND[case - CASES].size() > 2) else 0.0)
	var l := 0.0
	var n := Vector3.ZERO
	# as long as it takes: under the floor no eye is ever (Viewer.keep_head_up), and the rays are not made for one. Over a throat that is nearly all under
	# the floor few places are left
	while not far:
		l = rng.randf_range(-1.0, 1.0)
		l = signf(l) * (absf(l) * (sp.L + 2.0) if rng.randf() < 0.5 else minf(absf(l) * 3.0, sp.L))
		n = Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		if beside:
			n.x = apart.randfn() * 0.05 / sp.r(l)
			n = n.normalized()
		if sp.height(l, n) > 0.1:
			break
	if far:
		# somewhere on the floor of either universe
		var at := Vector3(apart.randfn() * (0.05 if beside else 5.0), apart.randf_range(-8.0, 8.0), 1.6 - sp.lift)
		if at.length() < sp.Rout + 0.1:
			at.y = sp.Rout + 2.0
		l = (sp.L + at.length() - sp.Rout) * (1.0 if apart.randf() < 0.5 else -1.0)
		n = at.normalized()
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
	name = "case %d: throat %s, lift %.3f, the head at l %.3f, foveation %d, gravity view %d, probes from %d tiles" % [case, [sp.rho0, 2.0 * sp.Lc, sp.fillet], sp.lift, l,
			main.foveation.level, main.renderer.gravity_view, main.foveation.probe_room]


func _next() -> void:
	frames = 0
	case += 1
	while case < cases:
		if case >= CASES:
			rng.state = FOUND[case - CASES][0]
			apart.state = FOUND[case - CASES][mini(1, FOUND[case - CASES].size() - 1)]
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


func _clear() -> void:
	RenderingServer.get_rendering_device().texture_clear(main.foveation._tex, Color(0.0, 0.0, 0.0, UNWRITTEN), 0, 1, 0, 2)


## Whether a texel of eye i's shows anything of its picture, or the filter reads it next to one that does (foveation.gdshaderinc: fov_texel)
func _seen(i: int, x: int, y: int) -> bool:
	var f := main.foveation.fovea.slice(4 * i, 4 * i + 4)
	var g := Vector2(f[0], f[1])
	var c := Vector2(Foveation.MARGIN + ceilf(Foveation._warp_at(g.x, f[2], f[3])), Foveation.MARGIN + ceilf(Foveation._warp_at(g.y, f[2], f[3])))
	c += Vector2(posmod(int(c.x - g.x), 2), posmod(int(c.y - g.y), 2))
	var q := Vector2(x, y) + Vector2(0.5, 0.5) - c
	var past := maxf(q.length() - f[2], 0.0)
	var at := g + q * ((f[2] + sinh(f[3] * past) / f[3]) / q.length() if past > 0.0 else 1.0)
	var reach := 2.0 * cosh(f[3] * past)
	# (what is nearer to the edge than its last digits say may be either)
	return Rect2(Vector2.ZERO, Vector2(SIZE, SIZE)).grow(reach - 0.01).has_point(at)


## What each eye's texels hold for what is drawn over them (behind.gdshaderinc): their colours and ways, and the field lines'.
func _ways() -> Array[Array]:
	var texels := U.lens_texels(main)
	var out: Array[Array] = []
	for i in 2:
		out.append([texels[i], RenderingServer.get_rendering_device().texture_get_data(main.foveation.line_cover, i).to_float32_array()])
	return out


## How much of texel k the field lines cover, and the way to them.
static func _line(of: Array, k: int) -> Vector2:
	if of[0][4 * k + 3] >= 0.0:
		return Vector2.ZERO
	var way := PackedFloat32Array([of[1][2 * k + 1]])
	return Vector2(way.to_byte_array()[0] / 255.0, way[0])


## Of eye i's picture of a ray a texel (a) and the tiles' (b), of the texels compared: how many ways differ or show another share of a line, how many texels the second did not write, how many
## there are, and how many the first did not write either as they are past the picture's edge. It has to have written all others.
func _ways_off(i: int, a: Array, b: Array) -> Vector4i:
	var n := main.foveation._n
	var out := Vector4i.ZERO
	var lost := 0
	for y in range(0, n.y, STRIDE):
		for x in range(0, n.x, STRIDE):
			var k := y * n.x + x
			var one := absf(a[0][4 * k + 3])
			var two := absf(b[0][4 * k + 3])
			if one == UNWRITTEN:
				out.w += 1
				lost += int(_seen(i, x, y))
				continue
			out.z += 1
			if two == UNWRITTEN:
				out.y += 1
				continue
			var near := minf(one, two)
			var line := _line(a, k)
			var other := _line(b, k)
			out.x += int(one != two and absf(one - two) * exp(-near / HAZE) > WAY * near or absf(line.x - other.x) > SPECK
					or minf(line.x, other.x) > SPECK and absf(line.y - other.y) > WAY * line.y)
	if lost > 0:
		U.check("%s, eye %d" % [name, i], false, "%d of the texels compared not written by a ray each" % lost)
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
		var off := _ways_off(i, whole_ways[i], ways[i])
		# (under the hidden part the texture has the floor and no bodies or lines, or nothing: what is seen next to it the pixels say)
		if mask.visible and what == "":
			off.x = 0
		if off.x > most:
			U.check(who, false, "%d of the texels compared hold another way" % off.x)
		if what != "":
			worst_own = maxi(worst_own, specks)
			worst_way_own = maxi(worst_way_own, off.x)
			continue
		worst = maxi(worst, specks)
		past_edge += Vector2i(off.w, off.z)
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
	if cases > CASES:
		U.check("tiles under the hidden part are left out, whatever the foveation", left_out.size() == 3 and left_out.values().all(func(n: Vector2i) -> bool:
			return n.x > 0.02 * n.y), "texels, of those compared: %s" % left_out)
	U.check("the pictures are those of a ray a texel", true, "%d cases, at most %d pixels and %d ways off; rings by fours, %d and %d; %d texels compared, %d more past the pictures' edges" % [cases,
			worst, worst_way, worst_own, worst_way_own, past_edge.y, past_edge.x])
	U.finish(self, hmd)
	return true
