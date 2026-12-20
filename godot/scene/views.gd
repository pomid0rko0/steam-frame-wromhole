extends XRInterfaceExtension
## A tracking-only interface registered after the HMD. Godot locates the eyes later than
## _process, just before drawing. Only here do we know the two poses the renderer will use.
## Keep the runtime in charge of both displays, projections, IPD and submission. For a replay
## move the pair as one rigid body to the recorded view and undo that move at frame end.

const Frame := preload("res://scene/frame.gd")
var xr: XRInterface
var foveation: Foveation
var _frame: Frame
var _left: Variant
var _centres: Array
var _origin: Transform3D


func _get_name() -> StringName:
	return &"WormholeViews"


func _get_capabilities() -> int:
	return 0


func _is_initialized() -> bool:
	return true


func prepare(frame: Frame, left: Variant, centres: Array) -> void:
	_frame = frame
	_left = left
	_centres = centres


func _pre_render() -> void:
	_origin = XRServer.get_world_origin()
	var origin := _origin
	if _left != null:
		origin = _left * xr.get_transform_for_view(0, Transform3D.IDENTITY).affine_inverse()
		XRServer.set_world_origin(origin)
	if not _centres.is_empty():
		# The warp follows the gaze with slack. Restoring gaze alone loses that history.
		foveation._centre.assign(_centres)
		foveation._recentre = false
	if _frame:
		var size: Array = _frame.settings.eye_size
		for i in 2:
			_frame.eyes.append(xr.get_transform_for_view(i, origin))
			_frame.projections.append(xr.get_projection_for_view(i, float(size[0]) / maxf(1, size[1]), Main.NEAR, Main.FAR))
		_frame.view_target = _frame.eyes[0] if _left == null else _left


func _end_frame() -> void:
	if _left != null:
		XRServer.set_world_origin(_origin)
	if _frame and foveation.enabled:
		_frame.centres = foveation._centre.duplicate()
		_frame.fovea = foveation.fovea
	_frame = null
