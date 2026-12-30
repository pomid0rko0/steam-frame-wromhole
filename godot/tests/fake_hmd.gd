extends XRInterfaceExtension
## A simulated headset for tests: Godot's real multiview path with eyes we choose, including
## what a real headset may do and the "Native mobile" interface never does: canted (rotated)
## eyes, frusta of any shape (Native mobile's are off-centre only sideways, by its lens model) and
## an arbitrary head pose.

var head := Transform3D.IDENTITY       # head pose in the play space (the XROrigin)
var eyes: Array[Transform3D] = []      # each eye relative to the head
var frusta: Array[Vector4] = []        # tan of the half-angles: left, right, bottom, top
var size := Vector2i(1000, 1100)
var tracker: XRPositionalTracker
var gaze := Vector3.ZERO               # where the eyes look, in the head's space; zero: no eye tracking
var eyes_tracker: XRPositionalTracker  # main.gaze's, while gaze is set
var ready_ok := false
var sensor: Variant = true             # what the wear sensor would answer; null: there is none
var session := OpenXRInterface.SESSION_STATE_FOCUSED
var shows := true                      # false: a hidden session. The game goes on, the eyes are not drawn
var at_end := Callable()               # called where OpenXR submits the frame
var _worn := true                      # its last answer: as in OpenXR, it only arrives in _process


func setup(head_pose: Transform3D, ipd: float, cant_deg: float, left_frustum: Vector4) -> void:
	head = head_pose
	var c := deg_to_rad(cant_deg)
	# canted outward: the left eye turns left (+yaw), the right eye turns right
	eyes = [Transform3D(Basis(Vector3.UP, c), Vector3(-0.5 * ipd, 0.0, 0.0)),
			Transform3D(Basis(Vector3.UP, -c), Vector3(0.5 * ipd, 0.0, 0.0))]
	# the right eye's frustum mirrors the left one
	frusta = [left_frustum, Vector4(-left_frustum.y, -left_frustum.x, left_frustum.z, left_frustum.w)]


func _get_name() -> StringName:
	return &"FakeHMD"


func _get_capabilities() -> int:
	return XRInterface.XR_STEREO | XRInterface.XR_VR


func _is_initialized() -> bool:
	return ready_ok


func _initialize() -> bool:
	tracker = XRPositionalTracker.new()
	tracker.type = XRServer.TRACKER_HEAD
	tracker.name = &"head"
	XRServer.add_tracker(tracker)
	_publish()
	ready_ok = true
	return true


func _uninitialize() -> void:
	ready_ok = false
	if eyes_tracker:
		XRServer.remove_tracker(eyes_tracker)
		eyes_tracker = null


func _get_tracking_status() -> XRInterface.TrackingStatus:
	return XRInterface.XR_NORMAL_TRACKING


func _get_render_target_size() -> Vector2:
	return Vector2(size)


func _get_view_count() -> int:
	return 2


func _get_camera_transform() -> Transform3D:
	return XRServer.world_origin * head


func _get_transform_for_view(view: int, origin_transform: Transform3D) -> Transform3D:
	return origin_transform * head * eyes[view]


func _get_projection_for_view(view: int, _aspect: float, z_near: float, z_far: float) -> PackedFloat64Array:
	var f: Vector4 = frusta[view]
	var p := Projection.create_frustum(f.x * z_near, f.y * z_near, f.z * z_near, f.w * z_near, z_near, z_far)
	var out := PackedFloat64Array()
	for c in 4:
		for r in 4:
			out.append(p[c][r])
	return out


func _process() -> void:
	_publish()
	_worn = sensor != false


func is_user_presence_supported() -> bool:
	return sensor != null


func is_user_present() -> bool:
	return _worn


func get_session_state() -> int:
	return session


func _pre_draw_viewport(_render_target: RID) -> bool:
	return shows


## Paces the game as OpenXR does (FrameRate): then the toys' physics runs as the frame is submitted, before the menu and the hands of
## the next one, and not after them as on a desktop (Main._drawn). A test in the desktop's order says nothing of what
## the headset shows as the throat or the toys change.
func _end_frame() -> void:
	for n in (Engine.get_main_loop() as SceneTree).root.get_children():
		var main := n as Main
		if main and main.rate and main.rate.trace.current and main.rate.trace.current.paced_ns == 0:
			main.rate.trace.current.paced_ns = roundi(1e9 * main.get_process_delta_time())
	if at_end.is_valid():
		at_end.call()


func _publish() -> void:
	tracker.set_pose(&"default", head, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	if gaze != Vector3.ZERO:
		if eyes_tracker == null:
			eyes_tracker = XRPositionalTracker.new()
			eyes_tracker.name = &"/user/eyes_ext"
			XRServer.add_tracker(eyes_tracker)
		var look := Transform3D(Basis.looking_at(gaze), Vector3.ZERO)
		eyes_tracker.set_pose(&"eye_gaze_pose", head * look, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
