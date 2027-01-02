class_name Foveation
extends CompositorEffect
## Compute the background before the opaque pass into a texture that the floor's quad samples
## (floor_sample.gdshader): the full-resolution meshes keep their ordinary depth test, and whatever else is drawn asks
## the texture what is in front of it (behind.gdshaderinc). Its texels are the picture's pixels, or with foveation coarser away from
## the gaze. And for the bodies in the curved zone the cells of their pictures (zone_passes.gdshaderinc). The compute shader and the quad share each
## eye's warp through a texture to avoid sampling with the previous frame's gaze.
## See docs/geometry.md, «Фовеация» for the mapping and tools/compare/fovea.py for the check.

# by level (1 weak .. 5 strongest; 0 is off: a texel a pixel everywhere): [r0, the r where a texel spans 2 pixels], in shares
# of half the picture's width
const LEVELS := [[0.30, 0.83], [0.25, 0.65], [0.22, 0.48], [0.175, 0.372], [0.123, 0.255]]
const GAZE_SLACK := 0.03            # share of half the picture's width
const MARGIN := 2                   # texels round the picture's warp: the filter reads one beyond it
const XT_N := int(LAYOUT.GEO_XN)
# foveation.gdshaderinc's (_build gives it them): the spans of its CLEAR's rows, the rows that fill a tile, its lists of tiles
const CLEAR_BINS := 512
const FILL_ROWS := 8
const LISTS := 13
const THIN := 10                    # from here on the tiles with bodies past the zone, two words each, after the eight lists of a word
# its windows (WINDOWS): planes of rays that meet a thing, rows of b, for two eyes the bodies and the suns
const WINDOW_OFF := 24
const WINDOW_B := 16
const WINDOWS := Vector2i(WINDOW_OFF, 2 * (Renderer.LENS_MAX + 2) * WINDOW_B)
# what the lenses hide (set_hidden): squares across and down, and how far to the side the outer ones reach a metre ahead (61 degrees, the picture 60)
const HIDDEN_SIDE := 96
const HIDDEN_REACH := 1.8
static var hides_within := 6.0     # a body hides what is behind it from an eye within so many of its halves (_by_eye): past that that is some tiles, and to find them costs as much
const FRAME_MOVED := 2e-3          # m a metre ahead: an eye's picture that far off is another one (a frame's rounding is a thousandth of that)
# the GPU timestamps of these passes (RenderingDevice.capture_timestamp): before them, after the
# tiles' first rays, after the whole texture, after the bodies in the zone; and after each of the bodies'
# passes, this and its name: what each costs (frame_rate.gd, bench.gd)
const TS_BEGIN := "foveation begin"
const TS_BODIES := "foveation bodies"
const TS_PROBE := "foveation probe"
const TS_END := "foveation end"
const TS_PASS := "zone pass "
const LENS_BYTES := (5 * Renderer.LENS_MAX + 1) * 16   # four rows per body, cull groups, counts
const ZONE_BYTES := (int(LAYOUT.ZONE_BODY) * Renderer.BODY_SLOTS + 1) * 16  # the bodies in the zone: their rows, counts
const ROOM_ASKED := 144               # frames between two askings whether all the bodies' cells had room
const ZONE_BINS := int(LAYOUT.ZONE_BINS)
const WALLS_BYTES := 2 * (ZONE_BINS + 2) * int(LAYOUT.WALL_ROUND) * int(LAYOUT.WALL_ACROSS) * 4
const LAYOUT: Dictionary = preload("res://inputs.json").data.layout

var level := 0                      # 0: off, else LEVELS' index + 1
var show := false                   # the coarse texels tinted by their size
# What the tests ask for: the picture; of the bodies in the zone every cell, none left out; a ray for every texel, none taken from a tile's first; so for the bodies' rings too; then
# instead of the colours where each texel's pixel is, or blue where its ray goes through the curved zone and black elsewhere
enum Shows {PICTURE, CELLS, ALONE, SINGLES, PLACES, LENS}
var shows := Shows.PICTURE
# The tiles of 8 x 8 texels there are, both eyes', from which on SORT has wide ones probed, and those whose rays need no search for the floor in the zone.
# Such a ray is so cheap that in a small texture the probes, and the passes that wait for them, take longer than all of its rays. The headset's has 19602
# under the strongest foveation (there they cost more than they save), 34322 (not measured), 48672 (they save a seventh), 69938 (not measured) and 89888 (a quarter)
# under the weaker ones and 146882 without. A test's small picture has it set, or the headset's way at these would go unseen.
var probe_room := 28000
## The room for the stretches of the bodies' ways (for the tests: less)
var way_room := int(LAYOUT.WAY_ROOM)
var worked_out := Callable()        # tests: called on the render thread when the bodies' ways are worked out ("ways"), when it is known which places of theirs to ask about ("cut"), and when what the drawing reads of them is ("cells")
var gravity := false                # the gravity view's floor (foveation.gdshaderinc's GRAVITY)
var lines := false                  # and its field lines over that (FieldLines): one may be before a body
var sample_mats: Array[ShaderMaterial] = []   # the ones that read the texture (fov_sample.gdshaderinc)
var eyes: SpaceEyes                 # its rows are this frame's: it runs before this
var xr: XRInterface                 # the picture's size; on the desktop (none) target's
var target: Viewport
var gaze_on := false                # the eyes tracked (set_gaze)
var fovea := PackedFloat32Array()   # the last frame's warp, each eye: g's pixel (x, y), r0, m (the tests)
var fov_tex := Texture2DArrayRD.new()
var warp_tex := Texture2DRD.new()
var cells_tex := Texture2DRD.new()  # the bodies' cells, for zone_bodies.gdshaderinc, and the ways they are of
var middles_tex := Texture2DRD.new()      # and the middles of their faces (its middles_img)
var ways_tex := Texture2DRD.new()
var halves_tex := Texture2DRD.new()
var line_tex := Texture2DArrayRD.new()
var line_cover: RID                 # line_tex's, rg32f, a layer per eye: what FieldLines draws into each texel (field_lines.gdshaderinc's line_img)

## An eye sees another part of the plane ahead than at the last time, or it is the first: what the lenses hide of it may be another too (set_hidden).
signal picture_moved

var _rd: RenderingDevice
var _shaders := {}                  # by _build's names -> RID
var _pipes := {}
var _sets := {}
var _ubo: RID
var _ends: RID                      # the ends of each eye's rows of the way out, as their pass writes them, and as the others read them
var _ends_in: RID
var _tex: RID                       # the colours, rgba16f, a layer per eye
var _xt: RID                        # what is the same for all of an eye's rays, by their angle (foveation.gdshaderinc's xt_img): XT_N x 6, rgba32f
var _warp: RID                      # a row per eye: (g, c), (r0, m, the texels across, down), (the picture's pixels across, down)
var _sampler: RID
var _tab: RID                       # the sweep table's RD texture
var _lens: RID                      # the lens list (lens.gdshaderinc), a uniform buffer
var _n := Vector2i.ZERO             # texels across and down
var _tiles := 0                     # tiles of 8 x 8 texels, both eyes'
var _size := Vector2i.ZERO          # the picture's pixels it was made for
var _r0 := 0.0                      # pixels
var _m := 1.0                       # per pixel
var _space := PackedVector4Array([Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO])   # WormholeSpace.numbers
var _tabx := Vector4.ZERO           # the sweep table's axes
var _gravtab: RID                   # gravity on the fillet
var _grav: Texture2D                # its texture: no material has it, so nothing else keeps it
var _lens_bytes := PackedByteArray()   # the lens list as the buffer takes it; empty: sent
var _lens_cull := PackedVector4Array()  # and its bodies, four to four rows: their x, y, z and reaches
var _gaze := Vector3.FORWARD        # where the eyes look, in the head's space
var _recentre := true               # each eye's g where it looks at the next frame, slack or not
var _tell := false                  # the log's line at the next frame
var _centre: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]   # each eye's g before rounding (render thread)
var _cut: RID                       # the tiles by what is to be done with them (foveation.gdshaderinc's Tiles)
var _behind: RID                    # that and what is behind a body next to the eye (its ZoneBehind), as worked out
var _behind_in: RID                 # and as SORT, NEAR and LINE_TILES take it
var _behind_old := true             # it has more than what the lenses hide, or not that
var _hidden: RID                    # what the lenses never show (foveation.gdshaderinc's Hidden)
var _frames: Array[PackedVector2Array] = []   # each eye's picture: its corners' rays, a metre ahead (picture_moved)
var _hidden_bits := PackedByteArray()  # as the buffer takes it; empty: sent
var _groups: RID                    # its lists' dispatches (_stage)
var _windows: RID                   # which rays meet each thing past the zone, for either eye (foveation.gdshaderinc's windows)
var _fills: RID                     # and what fills those that show one smooth thing (its Fills)
var _zone: RID                      # the bodies in the zone (zone_passes.gdshaderinc's ZoneBodies)
var _rays: RID                      # the rays' ways (its ZoneRays)
var _nears: RID                     # where they come near the bodies (its ZoneNears)
var _zone_cut: RID                  # those with places to ask about (its ZoneCut)
var _zone_held: RID                 # and those of a body by the eyes (its ZoneHeld)
var _near_ways: RID                 # how three rays of each go there (its ZoneWays),
var _walls: RID                     # where they surely come into a body (its ZoneWalls)
var _ways: RID                      # and by those any, two textures (its ways_img, halves_img)
var _halves: RID
var _cells: RID                     # and what that shows (its cells_img)
var _middles: RID                   # and the middles of the faces, by the walls (its middles_img)
var _cells_n: RID                   # of so many cells (its ZoneCount)
var _room_asked := 0                # frames until that is asked how many had room (_room_told)
var _room_said := false
var _cells_cmd: Array[RID] = []     # the draw commands of each list of them (set_cells)
var _stamp := 0                     # the frame's, 1 .. 2^20: what a cell of an older one has not
var _zone_bytes := PackedByteArray()   # the bodies as the buffer takes them; empty: sent
var _zone_n := 0                    # how many
var _zone_at := PackedVector4Array()    # where (but how far along w) and how large, for _by_eye
var _mutex := Mutex.new()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE


## The throat's tables: g_tabx and g_tab (WormholeSpace.sweep_table), g_gravtab (gravity_table).
func set_tables(tabx: Vector4, tab: Texture2D, grav: Texture2D) -> void:
	_mutex.lock()
	_tabx = tabx
	_tab = RenderingServer.texture_get_rd_texture(tab.get_rid())
	_grav = grav
	_gravtab = RenderingServer.texture_get_rd_texture(grav.get_rid())
	_sets.clear()
	_mutex.unlock()


## Its numbers (WormholeSpace.numbers).
func set_space(numbers: PackedVector4Array) -> void:
	_mutex.lock()
	_space = numbers
	_mutex.unlock()


## What the lenses never show of the two pictures: the arrays of OpenXRVisibilityMask's mesh, triangles of points (x, y) a metre ahead of the eye z,
## empty for none. SORT leaves out the tiles that are all in there, nothing shows them: a ninth of all without foveation,
## fewer the coarser the texels. A square counts if it is hidden or out of the picture and so are all round it, so what is taken for hidden never
## reaches what is seen.
func set_hidden(mesh: Array) -> void:
	_mutex.lock()
	var frames := _frames.duplicate()
	_mutex.unlock()
	var bits := PackedInt32Array()
	bits.resize(2 * HIDDEN_SIDE * HIDDEN_SIDE / 32)
	var points: PackedVector3Array = mesh[Mesh.ARRAY_VERTEX] if not mesh.is_empty() else PackedVector3Array()
	var corners: PackedInt32Array = mesh[Mesh.ARRAY_INDEX] if not mesh.is_empty() else PackedInt32Array()
	for v in frames.size() if not corners.is_empty() else 0:
		var picture := PackedVector2Array()
		for i in [0, 1, 2, 2, 3, 0]:
			picture.append(_square(frames[v][i]))
		var tris := PackedVector2Array()
		for i in corners:
			if int(points[i].z) == v:
				tris.append(_square(Vector2(points[i].x, points[i].y)))
		_hide_squares(picture, tris, bits, v * HIDDEN_SIDE * HIDDEN_SIDE)
	_mutex.lock()
	_hidden_bits = bits.to_byte_array()
	_mutex.unlock()


## Where a point of the plane a metre ahead is, in squares from the first one's corner.
static func _square(at: Vector2) -> Vector2:
	return (at / HIDDEN_REACH * 0.5 + Vector2(0.5, 0.5)) * HIDDEN_SIDE


## The bits from first on of the squares out of the picture or in one of the triangles tris.
static func _hide_squares(picture: PackedVector2Array, tris: PackedVector2Array, bits: PackedInt32Array, first: int) -> void:
	var side := HIDDEN_SIDE + 1
	var on := PackedByteArray()        # a square's corner is hidden, row by row
	on.resize(side * side)
	on.fill(1)
	_fill(picture, on, 0)
	_fill(tris, on, 1)
	# a square's four corners and those of all round it: four in a row, then four such rows
	var rows := PackedByteArray()
	rows.resize(side * side)
	for y in side:
		var k := y * side
		for x in HIDDEN_SIDE:
			rows[k + x] = on[k + maxi(x - 1, 0)] & on[k + x] & on[k + x + 1] & on[k + mini(x + 2, HIDDEN_SIDE)]
	for y in HIDDEN_SIDE:
		var a := maxi(y - 1, 0) * side
		var b := y * side
		var c := b + side
		var d := mini(y + 2, HIDDEN_SIDE) * side
		for x in HIDDEN_SIDE:
			if rows[a + x] & rows[b + x] & rows[c + x] & rows[d + x]:
				var n := first + y * HIDDEN_SIDE + x
				bits[n >> 5] |= 1 << (n & 31)


## Sets the squares' corners in the triangles to value.
static func _fill(tris: PackedVector2Array, on: PackedByteArray, value: int) -> void:
	var side := HIDDEN_SIDE + 1
	for k in range(0, tris.size(), 3):
		var t := [tris[k], tris[k + 1], tris[k + 2]]
		var low := minf(minf(t[0].y, t[1].y), t[2].y)
		var high := maxf(maxf(t[0].y, t[1].y), t[2].y)
		for y in range(maxi(ceili(low), 0), mini(floori(high), side - 1) + 1):
			var from := INF
			var to := -INF
			for e in 3:
				var a: Vector2 = t[e]
				var b: Vector2 = t[(e + 1) % 3]
				if minf(a.y, b.y) <= y and maxf(a.y, b.y) >= y:
					var x: float = a.x if a.y == b.y else lerpf(a.x, b.x, (y - a.y) / (b.y - a.y))
					from = minf(from, x if a.y != b.y else minf(a.x, b.x))
					to = maxf(to, x if a.y != b.y else maxf(a.x, b.x))
			for x in range(maxi(ceili(from - 1e-3), 0), mini(floori(to + 1e-3), side - 1) + 1):
				on[y * side + x] = value


## The lens list as Renderer has it: lens_body's rows, lens_cull's and lens_n.
func set_lens(rows: PackedVector4Array, cull: PackedVector4Array, counts: Vector2) -> void:
	# PackedVector4Array already has the shader's vec4 stride (four floats).
	var bytes := rows.to_byte_array()
	bytes.append_array(cull.to_byte_array())
	bytes.append_array(PackedFloat32Array([counts.x, counts.y, 0.0, 0.0]).to_byte_array())
	_mutex.lock()
	_lens_bytes = bytes
	_lens_cull = cull.slice(0, 4 * ceili((counts.x + counts.y) / 4.0))
	_mutex.unlock()


## The bodies in the zone: rows as ZoneBodies takes them, (balls, cubes).
func set_zone(rows: PackedVector4Array, counts: Vector2i) -> void:
	var bytes := rows.to_byte_array()
	bytes.append_array(PackedInt32Array([counts.x, counts.y, 0, 0]).to_byte_array())
	var at := PackedVector4Array()
	for i in counts.x + counts.y:
		var C := rows[int(LAYOUT.ZONE_BODY) * i]
		at.append(Vector4(C.x, C.y, C.z, absf(rows[int(LAYOUT.ZONE_BODY) * i + 1].x)))
	_mutex.lock()
	_zone_bytes = bytes
	_zone_n = counts.x + counts.y
	_zone_at = at
	_mutex.unlock()


## Each frame: where the eyes look, a direction in the head's space (the XR camera's); on: tracked.
func set_gaze(dir: Vector3, on: bool) -> void:
	gaze_on = on
	_mutex.lock()
	_gaze = dir
	_mutex.unlock()


## Gaze alone does not determine the warp. Resume at the unrounded centres
## so the next gaze sample sees the same slack. Called on the render thread.
func restore_centres(centres: Array[Vector2]) -> void:
	_centre.assign(centres)
	_recentre = false


## The level: 0 off, 1.. LEVELS'.
func set_level(p_level: int) -> void:
	level = clampi(p_level, 0, LEVELS.size())
	resize()


## The picture's size changed (Menu.set_eye, the desktop's window), or the level: the warp follows, and the texture is
## made again if its size changes.
func resize() -> void:
	if RenderingServer.get_rendering_device() == null:
		return                      # --headless: nothing is drawn
	var size := Vector2i.ONE
	if xr:
		size = Vector2i(xr.get_render_target_size())
	elif target:
		size = Vector2i(target.get_visible_rect().size)
	var half := 0.5 * size.x
	_mutex.lock()
	_r0 = 1e6                       # no picture reaches it: a texel a pixel
	_m = 1.0
	if level > 0:
		var lv: Array = LEVELS[level - 1]
		_r0 = lv[0] * half
		_m = sqrt(3.0) / ((lv[1] - lv[0]) * half)
	_recentre = true
	_tell = true
	_mutex.unlock()
	# Concavity makes a centred gaze the widest case. Keep one allocation as the gaze moves.
	var n := Vector2i(ceili(2.0 * warp(0.5 * size.x)), ceili(2.0 * warp(0.5 * size.y))) + Vector2i.ONE * (2 * MARGIN + 2)
	if n != _n:
		_make(n)
	_size = size


## F: a pixel r pixels from where the eye looks is F(r) texels from its texel.
func warp(r: float) -> float:
	return r if r <= _r0 else _r0 + asinh(_m * (r - _r0)) / _m


func _make(n: Vector2i) -> void:
	if _rd == null:
		_rd = RenderingServer.get_rendering_device()
		_build()
	fov_tex.texture_rd_rid = RID()
	warp_tex.texture_rd_rid = RID()
	line_tex.texture_rd_rid = RID()
	_mutex.lock()
	for r in [_tex, _warp, line_cover]:
		if r.is_valid() and _rd.texture_is_valid(r):
			_rd.free_rid(r)
	for r in [_cut, _fills]:
		if r.is_valid():
			_rd.free_rid(r)
	var tiles := 2 * ceili(n.x / 8.0) * ceili(n.y / 8.0)
	_cut = _rd.storage_buffer_create(4 * (4 * LISTS + (8 + 2 * 3) * tiles))
	_fills = _rd.storage_buffer_create(16 * FILL_ROWS * tiles)
	_n = n
	_tiles = tiles
	var f := RDTextureFormat.new()
	f.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	f.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	f.width = n.x
	f.height = n.y
	f.array_layers = 2
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	f.usage_bits |= RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT     # tests/floor_tiles_test.gd reads them and clears the first
	_tex = _rd.texture_create(f, RDTextureView.new())
	f.format = RenderingDevice.DATA_FORMAT_R32G32_SFLOAT
	line_cover = _rd.texture_create(f, RDTextureView.new())
	var w := RDTextureFormat.new()
	w.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	w.width = 3
	w.height = 2
	w.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	var row := [0.0, 0.0, MARGIN, MARGIN, _r0, _m, n.x, n.y, 1.0, 1.0, 0.0, 0.0]
	_warp = _rd.texture_create(w, RDTextureView.new(), [PackedFloat32Array(row + row).to_byte_array()])
	_sets.clear()
	_mutex.unlock()
	fov_tex.texture_rd_rid = _tex
	warp_tex.texture_rd_rid = _warp
	line_tex.texture_rd_rid = line_cover
	for m in sample_mats:
		m.set_shader_parameter("fov_tex", fov_tex)
		m.set_shader_parameter("fov_warp", warp_tex)
		m.set_shader_parameter("line_tex", line_tex)


## Everything this made on the GPU, as the app exits: nothing else frees it. It draws nothing after.
func release() -> void:
	enabled = false
	for t in [fov_tex, warp_tex, line_tex, cells_tex, middles_tex, ways_tex, halves_tex]:
		t.texture_rd_rid = RID()        # each has a texture of its own (RenderingServer's) over ours
	RenderingServer.call_on_render_thread(_free)


func _free() -> void:
	if _rd == null:
		return
	_mutex.lock()
	# a shader takes its pipelines and uniform sets with it
	for r: RID in _shaders.values() + [_ubo, _ends, _ends_in, _tex, line_cover, _xt, _warp, _sampler, _lens, _hidden, _behind, _behind_in, _cut, _groups, _fills, _windows,
			_zone, _rays, _nears, _zone_cut, _zone_held, _near_ways, _walls, _ways, _halves, _cells, _middles, _cells_n]:
		if r.is_valid():
			_rd.free_rid(r)
	_shaders.clear()
	_pipes.clear()
	_sets.clear()
	_tex = RID()
	_mutex.unlock()


## foveation.gdshaderinc's names for what this has.
static func _names() -> String:
	var out := "#define CLEAR_BINS %d\n#define FILL_ROWS %d\n#define LISTS %d\n#define HIDDEN_SIDE %d\n#define HIDDEN_REACH %.3f\n#define WINDOW_OFF %d\n#define WINDOW_B %d\n#define SUNS %d\n" % [CLEAR_BINS, FILL_ROWS, LISTS, HIDDEN_SIDE, HIDDEN_REACH, WINDOW_OFF, WINDOW_B, Renderer.LENS_MAX]
	for what: String in Shows:
		out += "#define %s %.1f\n" % [what, Shows[what]]
	return out


## What foveation.gdshaderinc has before its first pass, for a pass of another effect over the texture: the bindings, the eyes and the warp, with inc for
## the geometry and the look.
static func pass_head(inc: String) -> String:
	var body: String = (load("res://shaders/foveation.gdshaderinc") as ShaderInclude).code
	return _names() + (preload("res://shaders/layout.gdshaderinc") as ShaderInclude).code + "\n" + body.get_slice("\n#ifdef ENDS\nlayout(local_size", 0).replace("#include_geo_and_look", inc)


## The compute pipelines: what is the same for all of an eye's rays; the tiles' passes, the colours plain or by gravity; the bodies in the zone.
func _build() -> void:
	var shared := _names()
	var defs := {"ends": "#define ENDS\n", "table": "#define TABLE\n", "clear": "#define CLEAR\n", "sort": "#define SORT\n",
			"probe": "#define PROBE\n", "rays": "#define RAYS\n", "fill": "#define FILL\n", "near": "#define NEAR\n", "windows": "#define WINDOWS\n", "rings": "#define BODIES\n#define RINGS\n", "bodies": "#define BODIES\n",
			"rings_single": "#define BODIES\n#define RINGS\n#define SINGLE\n",
			"zone_rays": "#define ZONE_RAYS\n", "zone_near": "#define ZONE_NEAR\n", "zone_ways": "#define ZONE_WAYS\n", "zone_places_cubes": "#define ZONE_PLACES\n#define ZONE_OF_CUBES\n", "zone_places_balls": "#define ZONE_PLACES\n", "zone_walls": "#define ZONE_WALLS\n", "zone_hides": "#define ZONE_HIDES\n", "zone_cut": "#define ZONE_CUT\n", "zone_cells": "#define ZONE_CELLS\n"}
	for kind: String in ["probe", "rays"]:
		defs[kind + "_floor"] = defs[kind] + "#define FLOOR_IN_ZONE\n"
	defs.rays_may = defs.rays + "#define FLOOR_MAY\n"
	for kind: String in ["rays", "rays_may", "rays_floor", "fill"]:
		defs["gravity_" + kind] = defs[kind] + "#define GRAVITY\n"
	for kind: String in defs:
		if not _compile(kind, defs[kind] + shared):
			return
		if not kind.begins_with("zone_") and ("rays" in kind or "fill" in kind or "rings" in kind or kind == "bodies"):
			# with show and what the tests ask for (the shader's MARKS): made now, or turning them on would stop a frame. And over all the tiles (its ALL)
			var on: Array[RDPipelineSpecializationConstant] = [RDPipelineSpecializationConstant.new(), RDPipelineSpecializationConstant.new()]
			for k in 2:
				on[k].constant_id = k
				on[k].value = true
			_pipes[kind + "_marks"] = _rd.compute_pipeline_create(_shaders[kind], [on[0]])
			if kind.ends_with("rays"):
				_pipes[kind + "_all"] = _rd.compute_pipeline_create(_shaders[kind], [on[1]])
				_pipes[kind + "_all_marks"] = _rd.compute_pipeline_create(_shaders[kind], on)
	var s := RDSamplerState.new()
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	s.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler = _rd.sampler_create(s)
	_ubo = _rd.uniform_buffer_create(480)
	_ends = _rd.storage_buffer_create(96)
	_ends_in = _rd.uniform_buffer_create(96)
	_groups = _rd.storage_buffer_create(16 * LISTS, PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
	_lens = _rd.uniform_buffer_create(LENS_BYTES)
	_hidden = _rd.uniform_buffer_create(2 * HIDDEN_SIDE * HIDDEN_SIDE / 8)
	_rd.buffer_clear(_hidden, 0, 2 * HIDDEN_SIDE * HIDDEN_SIDE / 8)
	_behind = _rd.storage_buffer_create(2 * HIDDEN_SIDE * HIDDEN_SIDE / 8)
	_behind_in = _rd.uniform_buffer_create(2 * HIDDEN_SIDE * HIDDEN_SIDE / 8)
	var x := RDTextureFormat.new()
	x.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	x.width = XT_N
	x.height = 6
	x.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	_xt = _rd.texture_create(x, RDTextureView.new())
	x.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	x.array_layers = 3
	x.width = WINDOWS.x
	x.height = WINDOWS.y
	x.usage_bits |= RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	_windows = _rd.texture_create(x, RDTextureView.new())
	# (WINDOWS writes the rows of the things there are, and a sample in a thing's last row takes the next one too, nought of it: of a row nobody has written that may be no number)
	_rd.texture_clear(_windows, Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 3)
	_zone = _rd.storage_buffer_create(ZONE_BYTES)
	_rays = _rd.storage_buffer_create(2 * 3 * ZONE_BINS * int(LAYOUT.ZONE_RAY) * 16)
	_nears = _rd.storage_buffer_create(16 + 32 * int(LAYOUT.WAY_ROOM), PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
	_zone_held = _rd.storage_buffer_create(32 + 8 * int(LAYOUT.WAY_ROOM), PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
	_zone_cut = _rd.storage_buffer_create(16 + 16 * int(LAYOUT.ZONE_RUNS) * int(LAYOUT.WAY_ROOM), PackedByteArray(), RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
	_cells_n = _rd.storage_buffer_create(64)
	_rd.buffer_clear(_cells_n, 0, 64)
	_near_ways = _rd.storage_buffer_create(int(LAYOUT.ZONE_WAYS_ROWS) * 16 * int(LAYOUT.WAY_ROOM))
	_walls = _rd.storage_buffer_create(WALLS_BYTES)
	var rows := int(LAYOUT.WAY_ROOM) / int(LAYOUT.ZONE_ROW)
	_ways = _table(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, Vector2i(int(LAYOUT.ZONE_WAY) * int(LAYOUT.ZONE_ROW), rows))
	_halves = _table(RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, Vector2i(int(LAYOUT.ZONE_WAY_HALF) * int(LAYOUT.ZONE_ROW), rows))
	_cells = _table(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, Vector2i(int(LAYOUT.CELL_ROW), int(LAYOUT.CELL_ROOM) / int(LAYOUT.CELL_ROW)))
	# (the memory may be that of another game's cells: started again in one process, it would draw those with its frames' stamps)
	_rd.texture_clear(_cells, Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)
	_middles = _table(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, Vector2i(int(LAYOUT.CELL_ROW), 4 * int(LAYOUT.MIDDLE_ROOM) / int(LAYOUT.CELL_ROW)))
	_rd.texture_clear(_middles, Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)
	ways_tex.texture_rd_rid = _ways
	halves_tex.texture_rd_rid = _halves
	cells_tex.texture_rd_rid = _cells
	middles_tex.texture_rd_rid = _middles


## The texture is there to be drawn over, once this effect has run in a frame (FieldLines).
func ready() -> bool:
	return _tex.is_valid() and _tab.is_valid() and _gravtab.is_valid() and _pipes.has("rings_single") and shows <= Shows.SINGLES


func texels() -> Vector2i:
	return _n


## A texture that the bodies' passes write and their shader reads.
func _table(format: RenderingDevice.DataFormat, size: Vector2i) -> RID:
	var f := RDTextureFormat.new()
	f.format = format
	f.width = size.x
	f.height = size.y
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	return _rd.texture_create(f, RDTextureView.new())


## A program of the compute shader's and its pipeline. false: the shader does not compile.
func _compile(kind: String, defs: String) -> bool:
	var code := func(file: String) -> String: return (load("res://shaders/%s.gdshaderinc" % file) as ShaderInclude).code + "\n"
	var body: String = code.call("foveation")
	var inc: String = code.call("geo") + code.call("look")
	if kind.begins_with("zone_"):
		defs += "#define ZONE_PASS\n"
		var zone: String = code.call("zone_way") + code.call("zone_spans")
		body = body.replace("#include_zone_passes\n", code.call("zone_passes").replace("#include_zone\n", zone))
	else:
		inc += code.call({"clear": "zone_way", "ends": "zone_spans"}.get(kind, "lens"))
	var src := RDShaderSource.new()
	src.source_compute = "#version 450\n#extension GL_KHR_shader_subgroup_ballot : require\n#extension GL_EXT_control_flow_attributes : require\n" + defs + code.call("layout") + body.replace("#include_geo_and_look", inc)
	var spirv := _rd.shader_compile_spirv_from_source(src)
	if spirv.compile_error_compute != "":
		push_error("foveation (%s): %s" % [kind, spirv.compile_error_compute])
		return false
	_shaders[kind] = _rd.shader_create_from_spirv(spirv)
	_pipes[kind] = _rd.compute_pipeline_create(_shaders[kind])
	return true


## How many stretches of ways and cells the bodies had at the most: what has no room is not drawn (but a place without cells: then cells show it), whichever that is, and each eye and frame may lose another. In the menu's throats all have
## room (ref/test_bodies.py); if ever one has not, the log says so, once.
func _room_told(bytes: PackedByteArray) -> void:
	var most := bytes.to_int32_array()
	if _room_said or most.size() < 2 or most[0] <= way_room and most[1] <= int(LAYOUT.CELL_ROOM) / 2:
		return
	_room_said = true
	Journal.line("bodies in the zone: no room for all, parts of them are not drawn: %d stretches of %d, %d cells of %d" % [most[0], way_room, most[1], int(LAYOUT.CELL_ROOM) / 2])


## The draw commands of the meshes of each list of cells and of middles (Renderer.ZONE_SHADERS), whose instances ZONE_CELLS and ZONE_PLACES count.
func set_cells(cmd: Array[RID]) -> void:
	_mutex.lock()
	_cells_cmd = cmd
	for kind in ["zone_cells", "zone_places_cubes", "zone_places_balls"]:
		_sets.erase(kind)
	_mutex.unlock()


func _uniform_set(kind: String) -> RID:
	return uniform_set(kind, _shaders[kind])


## Set 0 of a pass's shader: foveation.gdshaderinc's bindings (FieldLines' passes take them too).
func uniform_set(kind: String, shader: RID) -> RID:
	if _sets.has(kind) and _rd.uniform_set_is_valid(_sets[kind]):
		return _sets[kind]
	var us: Array[RDUniform] = []
	var bindings := range(9)
	if kind in ["sort", "near", "line_tiles"]:
		bindings.append(9)
	elif kind in ["windows", "rings", "rings_single"]:
		bindings.append(10)
	elif kind.begins_with("zone_"):
		bindings.append_array([10, 11, 12, 18])
		if kind in ["zone_rays", "zone_walls", "zone_cut", "zone_cells"] or kind.begins_with("zone_places"):
			bindings.append(20)
		if kind == "zone_near":
			bindings.append(30)
		if kind == "zone_hides":
			bindings.append_array([9, 20, 27])
		if kind == "zone_cut":
			bindings.append_array([13, 14, 17, 29])
		if kind == "zone_cells":
			bindings.append_array([15, 16, 17, 19, 21, 22, 29])
		if kind.begins_with("zone_places"):
			bindings.append_array([17, 23, 24, 25, 26, 28, 30])
	for b: int in bindings:
		var u := RDUniform.new()
		u.binding = b
		match b:
			0:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
				u.add_id(_sampler)
				u.add_id(_tab)
			1:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_lens)
			2:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_ubo)
			3:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER if kind == "ends" else RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_ends if kind == "ends" else _ends_in)
			4:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id(_tex)
			5:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id(_xt)
			6:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
				u.add_id(_sampler)
				u.add_id(_gravtab)
			7:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
				u.add_id(_cut)
			8:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
				u.add_id(_fills)
			9:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
				u.add_id(_behind_in if kind in ["sort", "near", "line_tiles"] else _hidden)
			10 when not kind.begins_with("zone_"):
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE if kind == "windows" else RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
				if kind != "windows":
					u.add_id(_sampler)
				u.add_id(_windows)
			13, 14, 15, 23:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u.add_id({13: _ways, 14: _halves, 15: _cells, 23: _middles}[b])
			_:
				u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
				u.add_id({10: _zone, 11: _rays, 12: _nears, 17: _cells_n, 18: _near_ways, 20: _walls, 27: _behind, 29: _zone_cut, 30: _zone_held}[b] if b < 16 or b in [17, 18, 20, 27, 29, 30] else _cells_cmd[[16, 19, 21, 22, 24, 25, 26, 28].find(b)])
		us.append(u)
	_sets[kind] = _rd.uniform_set_create(us, shader, 0)
	return _sets[kind]


func _render_callback(type: int, render_data: RenderData) -> void:
	if type != EFFECT_CALLBACK_TYPE_PRE_OPAQUE or not _tex.is_valid() or not _tab.is_valid() or not _gravtab.is_valid():
		return
	if not _pipes.has("rings_single") or not _pipes.has("zone_cells"):
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var data := render_data.get_render_scene_data()
	if buffers == null or data == null:
		return
	var views := mini(buffers.get_view_count(), 2)
	var pic := Vector2(buffers.get_internal_size())
	var corr := Projection.create_depth_correction(false)   # PROJECTION_MATRIX as the shaders have it
	_mutex.lock()
	var p := _space.to_byte_array().to_float32_array()
	var lift := _space[2].x
	var asks := lift < _space[1].x    # the floor reaches the zone, or is over it: else no tile asks for CLEAR's rows
	p.append_array([_tabx.x, _tabx.y, _tabx.z, _tabx.w])
	var gaze := _gaze
	var lens := _lens_bytes
	_lens_bytes = PackedByteArray()
	var things := _lens_cull
	var zone := _zone_bytes
	_zone_bytes = PackedByteArray()
	var bodies := 0 if shows > Shows.SINGLES else _zone_n
	var at_zone := _zone_at
	var bits := _hidden_bits
	_hidden_bits = PackedByteArray()
	var r0 := _r0
	var m := _m
	var slack := GAZE_SLACK * 0.5 * _size.x
	var recentre := _recentre
	_recentre = false
	var tell := _tell
	_tell = false
	_mutex.unlock()
	if not lens.is_empty():
		_rd.buffer_update(_lens, 0, lens.size(), lens)
	if not bits.is_empty():
		_rd.buffer_update(_hidden, 0, bits.size(), bits)
		_behind_old = true
	if not zone.is_empty():
		_rd.buffer_update(_zone, 0, zone.size(), zone)
	p.append_array(eyes.rows)
	_stamp = _stamp % (1 << 20) + 1
	var w0 := PackedFloat32Array()
	var w1 := PackedFloat32Array()
	var rows := PackedFloat32Array()
	var used := PackedFloat32Array()
	var frames: Array[PackedVector2Array] = []
	for v in 2:
		var vv := mini(v, views - 1)
		var proj := corr * data.get_view_projection(vv)
		# the ray matrix (foveation.gdshaderinc's ray): only the projection's rows x, y and w matter, whatever the depth's
		var ray := Basis(Vector3(proj.x.x, proj.x.y, proj.x.w), Vector3(proj.y.x, proj.y.y, proj.y.w),
				Vector3(proj.z.x, proj.z.y, proj.z.w)).inverse()
		for c in [ray.x, ray.y, ray.z]:
			p.append_array([c.x, c.y, c.z, 0.0])
		var frame := PackedVector2Array()
		for at: Vector3 in [Vector3(-1, -1, 1), Vector3(1, -1, 1), Vector3(1, 1, 1), Vector3(-1, 1, 1)]:
			var d := ray * at
			frame.append(Vector2(d.x, d.y) / -d.z)
		frames.append(frame)
		p.append_array([0.0, 0.0, 0.0, 1.0])
		# where the eye looks, in pixels from the picture's corner at clip (-1, -1): the gaze's
		# direction (a point at infinity), or the middle if that is not before the eye
		var cg := proj * Vector4(gaze.x, gaze.y, gaze.z, 0.0)
		var at := 0.5 * pic
		if cg.w > 1e-6:
			at = (Vector2(cg.x, cg.y) / cg.w * 0.5 + Vector2(0.5, 0.5)) * pic
		at = at.clamp(Vector2.ZERO, pic)
		# Ignore tracker jitter to keep coarse texels from shimmering in peripheral vision.
		var d := at - _centre[v]
		if recentre:
			_centre[v] = at
		elif d.length() > slack:
			_centre[v] += d * (1.0 - slack / d.length())
		# Align pixel and texel centres in the fovea. An even offset on both axes also
		# preserves the 2 x 2 quads used to filter the floor pattern by its derivatives.
		var g := _centre[v].round().clamp(Vector2.ZERO, pic)
		var c := Vector2(MARGIN + ceilf(_warp_at(g.x, r0, m)), MARGIN + ceilf(_warp_at(g.y, r0, m)))
		c += Vector2(posmod(int(c.x - g.x), 2), posmod(int(c.y - g.y), 2))
		used.append_array([g.x, g.y, r0, m])
		w0.append_array([g.x, g.y, c.x, c.y])
		w1.append_array([r0, m, _n.x, _n.y])
		rows.append_array([g.x, g.y, c.x, c.y, r0, m, _n.x, _n.y, pic.x, pic.y, _stamp, _open(eyes.rows.slice(20 * vv, 20 * vv + 20), lift, things)])
	if _frames.is_empty() or range(8).any(func(k: int) -> bool: return frames[k >> 2][k & 3].distance_to(_frames[k >> 2][k & 3]) > FRAME_MOVED):
		_mutex.lock()
		_frames = frames
		_mutex.unlock()
		picture_moved.emit.call_deferred()
	p.append_array(w0)
	p.append_array(w1)
	p.append_array([pic.x, pic.y, 1.0 if show else 0.0, float(shows)])
	p.append_array([_tiles, probe_room, way_room, _stamp])
	# (with a body so near that most of a tile may be behind it. A field line may be before it: where not, zone_hides knows by the last)
	var hides := bodies > 0 and not _cells_cmd.is_empty() and range(2).any(func(v: int) -> bool: return _by_eye(eyes.rows.slice(20 * v, 20 * v + 20), at_zone, rows[12 * v + 11]))
	p.append_array([rows[11], rows[23], 1.0 if hides else 0.0, 1.0 if lines else 0.0])
	var bytes := p.to_byte_array()
	_rd.buffer_update(_ubo, 0, bytes.size(), bytes)
	# the shader's lists: no groups, no tiles
	var none := PackedInt32Array()
	for l in LISTS:
		none.append_array([0, 1, 1, 0])
	_rd.buffer_update(_cut, 0, 4 * none.size(), none.to_byte_array())
	for cmd in _cells_cmd:
		_rd.buffer_clear(cmd, 4, 4)
	if bodies > 0:
		for listed in [_nears, _zone_cut]:
			_rd.buffer_update(listed, 0, 16, PackedInt32Array([256, 0, 1, 0]).to_byte_array())      # (LIST_ROW groups a row, no rows)
		_rd.buffer_update(_zone_held, 0, 32, PackedInt32Array([256, 0, 1, 0, 256, 0, 1, 0]).to_byte_array())
		_rd.buffer_clear(_cells_n, 0, 24)
		_rd.buffer_clear(_cells_n, 32, 16)
	_rd.texture_update(_warp, 0, rows.to_byte_array())
	fovea = used
	if tell:
		_tell_level(data.get_view_projection(0), pic)
	# a timestamp orders the GPU's work: what was recorded before it runs before it, what after, after
	_rd.capture_timestamp(TS_BEGIN)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes["ends"])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set("ends"), 0)
	_rd.compute_list_dispatch(cl, 1, 1, 1)
	_rd.compute_list_end()
	_rd.buffer_copy(_ends, _ends_in, 0, 0, 96)
	if bodies > 0 and not _cells_cmd.is_empty():
		_zone_pass("zone_rays", Vector3i(ceili(3 * ZONE_BINS / 64.0), views, 1))
		_zone_pass("zone_near", Vector3i(ceili(ZONE_BINS / 64.0), bodies, 5 * views))
		_zone_pass("zone_ways")
		if worked_out.is_valid():
			worked_out.call("ways")
		_zone_pass("zone_places_cubes", Vector3i.ZERO, _zone_held)
		_zone_pass("zone_places_balls", Vector3i.ZERO, _zone_held, 16)
		_zone_pass("zone_walls")
		_zone_pass("zone_cut")
		if worked_out.is_valid():
			worked_out.call("cut")
		_zone_pass("zone_cells", Vector3i.ZERO, _zone_cut)
		if worked_out.is_valid():
			worked_out.call("cells")
		_room_asked -= 1
		if _room_asked <= 0:
			_room_asked = ROOM_ASKED
			_rd.buffer_get_data_async(_cells_n, _room_told, 24, 28)
	# What is behind a body next to the eye is not worked out below
	if hides:
		_rd.buffer_clear(_behind, 0, 2 * HIDDEN_SIDE * HIDDEN_SIDE / 8)
		_zone_pass("zone_hides", Vector3i(ceili(2 * HIDDEN_SIDE * HIDDEN_SIDE / 64.0), 1, 1))
	if hides or _behind_old:
		_rd.buffer_copy(_behind if hides else _hidden, _behind_in, 0, 0, 2 * HIDDEN_SIDE * HIDDEN_SIDE / 8)
		_behind_old = hides
	_rd.capture_timestamp(TS_BODIES)
	cl = _rd.compute_list_begin()
	_dispatch(cl, "table", Vector3i(ceili(XT_N / 64.0), 2 * views, 1))
	if asks:
		_dispatch(cl, "clear", Vector3i(ceili(CLEAR_BINS / 15.0), 1, views))
	_dispatch(cl, "windows", Vector3i(ceili(WINDOWS.x * WINDOWS.y / 64.0), 1, 1))
	_rd.compute_list_end()
	var kind := "gravity_" if gravity else ""
	var marks := "_marks" if show or shows > Shows.SINGLES else ""
	var tiles := Vector3i(ceili(_n.x / 64.0), ceili(_n.y / 64.0), views)
	if asks or _tiles >= probe_room:
		cl = _rd.compute_list_begin()
		_dispatch(cl, "sort", tiles)
		_rd.compute_list_end()
		_stage([[0, "probe"], [1, "probe_floor"]])
		_stage([[2, "probe"], [3, "probe_floor"]])
		_rd.capture_timestamp(TS_PROBE)
		_stage([[4, kind + "rays", 0], [5, kind + "rays", 1], [6, kind + "rays_may"], [8, kind + "fill"], [9, kind + "fill"]], marks)
		_stage([[7, kind + "rays_floor"]], marks)
	else:
		# SORT would put every tile on the one list, but for those the lenses hide, and these few big ones are cheaper to draw than to find
		_rd.capture_timestamp(TS_PROBE)
		cl = _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind + "rays_all" + marks])
		_rd.compute_list_bind_uniform_set(cl, _uniform_set(kind + "rays"), 0)
		for v in views:
			_rd.compute_list_set_push_constant(cl, PackedInt32Array([0, v, 0, 0]).to_byte_array(), 16)
			_rd.compute_list_dispatch(cl, ceili(_n.x / 8.0), ceili(_n.y / 8.0), 1)
		_rd.compute_list_end()
	if shows <= Shows.SINGLES:
		cl = _rd.compute_list_begin()
		_dispatch(cl, "near", tiles)
		_rd.compute_list_end()
		_stage([[THIN, "rings"], [THIN + 1, "rings_single"], [THIN + 2, "bodies"]], marks)
	_rd.capture_timestamp(TS_END)


## Passes over the tiles that do not wait for each other: [the list each takes, its name, the eye if that has a list of its own]
## (foveation.gdshaderinc's WIDE and on)
func _stage(passes: Array, marks := "") -> void:
	# The passes write the lists' counts for those after them. Godot orders a buffer's use within a compute list by one kind of it alone, so the
	# groups are dispatched by a copy.
	_rd.buffer_copy(_cut, _groups, 0, 0, 16 * LISTS)
	var cl := _rd.compute_list_begin()
	for p: Array in passes:
		_rd.compute_list_bind_compute_pipeline(cl, _pipes[p[1] + marks])
		_rd.compute_list_bind_uniform_set(cl, _uniform_set(p[1]), 0)
		_rd.compute_list_set_push_constant(cl, PackedInt32Array([p[0], p[2] if p.size() > 2 else 0, 0, 0]).to_byte_array(), 16)
		_rd.compute_list_dispatch_indirect(cl, _groups, 16 * p[0])
	_rd.compute_list_end()


func _dispatch(cl: int, pass_: String, groups: Vector3i) -> void:
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[pass_])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set(pass_), 0)
	_rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)


## A pass of the bodies in the zone (zone_passes.gdshaderinc): of so many groups, or of as many as that list says, at that byte of it; by itself for the stretches ZONE_NEAR listed.
func _zone_pass(kind: String, groups := Vector3i.ZERO, listed := _nears, at := 0) -> void:
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, _uniform_set(kind), 0)
	if groups == Vector3i.ZERO:
		_rd.compute_list_dispatch_indirect(cl, listed, at)
	else:
		_rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	_rd.compute_list_end()
	_rd.capture_timestamp(TS_PASS + kind.trim_prefix("zone_"))


## From an eye (its row of SpaceEyes) on what the floor's texture shows is all further than this: the floor is as far below it at the
## least, and a way is no shorter than the straight line in R^4 to a body out of the zone (things, _lens_cull).
static func _open(eye: PackedFloat32Array, lift: float, things: PackedVector4Array) -> float:
	var at := eye[16] * Vector3(eye[1], eye[2], eye[3])
	var near := at.z + lift
	for g in range(0, things.size(), 4):
		var x := things[g] - at.x * Vector4.ONE
		var y := things[g + 1] - at.y * Vector4.ONE
		var z := things[g + 2] - at.z * Vector4.ONE
		var reach := things[g + 3] + near * Vector4.ONE
		var nearer := reach * reach - (x * x + y * y + z * z)
		if nearer[nearer.max_axis_index()] > 0.0:
			for k in 4:
				near = minf(near, Vector3(x[k], y[k], z[k]).length() - things[g + 3][k])
	return near


## Whether one of the bodies may be so near an eye that the picture is behind it for many tiles, and before all that the texture shows (open: _open). (By R^4's x, y and z alone: no nearer than that)
static func _by_eye(eye: PackedFloat32Array, bodies: PackedVector4Array, open: float) -> bool:
	var at := eye[16] * Vector3(eye[1], eye[2], eye[3])
	for b in bodies:
		var away := at.distance_to(Vector3(b.x, b.y, b.z))
		if away < hides_within * b.w and away - b.w < open:
			return true
	return false


static func _warp_at(r: float, r0: float, m: float) -> float:
	return r if r <= r0 else r0 + asinh(m * (r - r0)) / m


## The log's line: the level in degrees on this headset, along the first eye's picture's width
## from the middle of its projection (Projection's x scale: a share k of half the width is atan(k /
## scale) off its axis).
func _tell_level(proj: Projection, pic: Vector2) -> void:
	if level == 0:
		Journal.line("foveation: off, the texture %dx%d texels of %dx%d pixels" % [_n.x, _n.y, int(pic.x), int(pic.y)])
		return
	var lv: Array = LEVELS[level - 1]
	var sx := proj.x.x
	var across := rad_to_deg(atan((1.0 + proj.z.x) / sx) + atan((1.0 - proj.z.x) / sx))
	Journal.line("foveation: %s, the fovea %.0f deg round where the eyes look, a texel 2 pixels across %.0f deg from it; the picture %.0f deg and %d pixels across; the texture %dx%d texels of %dx%d pixels"
			% [Menu.FOV_LOG[level], rad_to_deg(atan(lv[0] / sx)), rad_to_deg(atan(lv[1] / sx)), across, int(pic.x),
			_n.x, _n.y, int(pic.x), int(pic.y)])
