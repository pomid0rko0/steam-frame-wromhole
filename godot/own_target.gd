class_name OwnTarget
extends XRInterfaceExtension
## The headset's own eyes, drawn into the viewport's texture instead of the runtime's images: Godot gives
## a script no way to read those. The render pass stays the one the headset gets, unlike with an effect
## on the headset's camera. While this is the primary interface the runtime gets no pictures:
## only with nobody in the headset (PixelWatch). scene/views.gd draws recorded frames the same way.
##
## The eyes stay in the head as they were at the first picture, and go with it where it is moved. SteamVR, given no pictures, moves both frusta up and down
## by a hundredth of the picture, every other frame for a while: the lenses' hidden area with them, a black
## shape at the picture's edge that the game's own frames never have.

var headset: XRInterface
var _eyes := {}                 # view -> its place in the head
var _frusta := {}               # [view, near, far] -> its projection


func _init(source: XRInterface = null) -> void:
	headset = source


func _get_name() -> StringName:
	return &"OwnTarget"


func _get_capabilities() -> int:
	return XRInterface.XR_STEREO | XRInterface.XR_VR


func _is_initialized() -> bool:
	return headset != null


func _initialize() -> bool:
	return headset != null


func _get_tracking_status() -> XRInterface.TrackingStatus:
	return XRInterface.XR_NORMAL_TRACKING


func _get_render_target_size() -> Vector2:
	return headset.get_render_target_size()


func _get_view_count() -> int:
	return headset.get_view_count()


func _get_camera_transform() -> Transform3D:
	return _head()


func _get_transform_for_view(view: int, origin: Transform3D) -> Transform3D:
	if not _eyes.has(view):
		_eyes[view] = _head().affine_inverse() * headset.get_transform_for_view(view, Transform3D.IDENTITY)
	return origin * _head() * _eyes[view]


# in the room, as headset gives the eyes
static func _head() -> Transform3D:
	var tracker := XRServer.get_tracker(&"head") as XRPositionalTracker
	return tracker.get_pose(&"default").get_adjusted_transform()


func _get_projection_for_view(view: int, aspect: float, near: float, far: float) -> PackedFloat64Array:
	var key := [view, near, far]
	if not _frusta.has(key):
		_frusta[key] = headset.get_projection_for_view(view, aspect, near, far)
	var p: Projection = _frusta[key]
	var out := PackedFloat64Array()
	for c in 4:
		for r in 4:
			out.append(p[c][r])
	return out


func _pre_draw_viewport(_render_target: RID) -> bool:
	return true
