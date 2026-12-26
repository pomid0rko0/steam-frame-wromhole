class_name PixelLab
extends RefCounted
## What this GPU makes of vertices whose numbers are not numbers (issue #77, this branch only): a grid of
## squares a metre ahead, one vertex of it spoiled a way at a time (CASES), in red over the scene. For each
## the watch's counts and a picture.

const FRAMES := 30
const SETTLE := 14
# [what, the vertex shader's line where k is the spoiled vertex, the fragment's]
const CASES := [
	["whole grid, nothing spoiled", "", ""],
	["position nan", "if (k) POSITION = vec4(bad);", ""],
	["position xy nan", "if (k) POSITION.xy = vec2(bad);", ""],
	["position w nan", "if (k) POSITION.w = bad;", ""],
	["position inf", "if (k) POSITION = vec4(1.0 / zero);", ""],
	["position xy 1e30", "if (k) POSITION.xy = vec2(1e25 * 1e5);", ""],
	["position fine, varying nan", "if (k) v = vec4(bad);", "ALBEDO = vec3(1.0, 0.0, 0.0) * v.x;"],
	["position and varying nan", "if (k) { POSITION = vec4(bad); v = vec4(bad); }", "ALBEDO = vec3(1.0, 0.0, 0.0) * v.x;"],
	["position and varying nan, dropped by comparison", "if (k) { POSITION = vec4(bad); v = vec4(bad); }", "if (!(dot(v, v) > 1e-12)) discard; ALBEDO = vec3(1.0, 0.0, 0.0) * v.x;"],
	["position and varying nan, dropped by bits", "if (k) { POSITION = vec4(bad); v = vec4(bad); }", "if ((floatBitsToUint(v.x) & 0x7f800000u) == 0x7f800000u) discard; ALBEDO = vec3(1.0, 0.0, 0.0) * v.x;"],
	["varying nan, dropped by comparison", "if (k) v = vec4(bad);", "if (!(dot(v, v) > 1e-12)) discard; ALBEDO = vec3(1.0, 0.0, 0.0) * v.x;"],
	["near and all dropped", "POSITION.xy *= 1.5; POSITION.z = 0.99 * POSITION.w;", "if (v.x > 0.5) discard;"],
	["near and dropped by a colour that is no number", "POSITION.xy *= 1.5; POSITION.z = 0.99 * POSITION.w; v = vec4(bad);", "if ((floatBitsToUint(v.x) & 0x7f800000u) == 0x7f800000u) discard;"],
	["every position nan", "POSITION = vec4(bad); v = vec4(bad);", "ALBEDO = vec3(1.0, 0.0, 0.0) * v.x;"],
	["every position nan, dropped by comparison", "POSITION = vec4(bad); v = vec4(bad);", "if (!(dot(v, v) > 1e-12)) discard; ALBEDO = vec3(1.0, 0.0, 0.0) * v.x;"],
]
const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled;
uniform float below = -1.0;
uniform float zero = 0.0;
varying vec4 v;
void vertex() {
	float bad = sqrt(below);
	bool k = VERTEX_ID == 40;
	v = vec4(1.0);
	POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * MODEL_MATRIX * vec4(VERTEX, 1.0) + vec4(EYE_OFFSET, 0.0));
	%s
}
void fragment() {
	ALBEDO = vec3(1.0, 0.0, 0.0);
	%s
}
"""

var watch: PixelWatch
var _camera: Camera3D
var _mesh: MeshInstance3D
var _case := -1
var _frame := 0
var _most := [0, 0, 0, 0]


func _init(w: PixelWatch, camera: Camera3D) -> void:
	watch = w
	_camera = camera


## A frame: true when the cases are over.
func step() -> bool:
	if _case < 0 or _frame == FRAMES:
		if _case >= 0:
			print("lab: %s: most in a picture [black left, right, undrawn left, right] %s" % [CASES[_case][0], _most])
			_mesh.queue_free()
		_case += 1
		if _case == CASES.size():
			watch.enough = 1
			return true
		_frame = 0
		_most = [0, 0, 0, 0]
		_mesh = MeshInstance3D.new()
		var grid := PlaneMesh.new()
		grid.size = Vector2(0.5, 0.5)
		grid.subdivide_width = 8
		grid.subdivide_depth = 8
		grid.orientation = PlaneMesh.FACE_Z
		_mesh.mesh = grid
		var mat := ShaderMaterial.new()
		mat.shader = Shader.new()
		mat.shader.code = SHADER % [CASES[_case][1], CASES[_case][2]]
		_mesh.material_override = mat
		_mesh.extra_cull_margin = 16384.0
		_mesh.position = Vector3(0.0, 0.0, -1.0)
		_camera.add_child(_mesh)
	watch.id = -1000 - _case
	watch.enough = 0 if _frame > SETTLE else 1 << 30
	_frame += 1
	return false


func report(n: PackedInt32Array) -> void:
	if n[PixelWatch.ID] != -1000 - _case or _frame <= SETTLE:
		return
	for i in 4:
		_most[i] = maxi(_most[i], n[PixelWatch.BLACK_L + i])


func picture(number: int, pair: Array[Image]) -> void:
	var c := -1000 - number
	if c < 0 or c >= CASES.size():
		return
	pair[0].resize(pair[0].get_width() / 2, pair[0].get_height() / 2, Image.INTERPOLATE_NEAREST)
	print("lab: picture %d left %s" % [c, Marshalls.raw_to_base64(pair[0].save_png_to_buffer())])
