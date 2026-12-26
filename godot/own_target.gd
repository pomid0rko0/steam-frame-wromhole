class_name OwnTarget
extends XRInterfaceExtension
## The headset's own eyes, drawn into the viewport's texture instead of the runtime's images: Godot gives
## a script no way to read those. The render pass stays the one the headset gets, unlike with an effect
## on the headset's camera. While this is the primary interface the runtime gets no pictures:
## only with nobody in the headset (PixelWatch).

var headset: XRInterface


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
	return headset.get_camera_transform()


func _get_transform_for_view(view: int, origin: Transform3D) -> Transform3D:
	return headset.get_transform_for_view(view, origin)


func _get_projection_for_view(view: int, aspect: float, near: float, far: float) -> PackedFloat64Array:
	var p := headset.get_projection_for_view(view, aspect, near, far)
	var out := PackedFloat64Array()
	for c in 4:
		for r in 4:
			out.append(p[c][r])
	return out


func _pre_draw_viewport(_render_target: RID) -> bool:
	return true
