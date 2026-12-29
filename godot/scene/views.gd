extends XRInterfaceExtension
## The stereo input of the existing XR viewport. Registered after the headset so that
## _pre_render sees both live eyes after OpenXR's late tracking update. During control
## Godot reads the recorded views directly here, including IPD, cant and projection.
## Switch between frames so a wait, draw and submission always use the same interface.
## The headset stays initialized. No virtual movement is submitted to the wearer.
## Off Godot's list, nobody polls the headset, and neither its wear sensor nor its pose
## (wear.gd) would change until the release. listen() puts it back for single frames.

const Frame := preload("res://scene/frame.gd")
const LISTEN_MS := 250    # the longest a wearer waits for the picture, plus a frame
var xr: XRInterface
var foveation: Foveation
var _frame: Frame
var _size: Vector2i
var _near: float
var _far: float
var _source: Frame
var _eyes: Array[Transform3D]
var _head: Transform3D
var listening := false     # this frame is the headset's (listen)
var _listened := 0
var _hushed := false


func _get_name() -> StringName:
	return &"WormholeViews"


func _get_capabilities() -> int:
	return XRInterface.XR_STEREO | XRInterface.XR_VR


func _is_initialized() -> bool:
	return true


func take(live: Frame) -> void:
	select(live)
	XRServer.primary_interface = self
	XRServer.remove_interface(xr)
	foveation.xr = self
	# OpenXR no longer paces the main loop, including while waiting for a client.
	Engine.max_fps = ceili(maxf(Engine.physics_ticks_per_second, live.hz))


func release() -> void:
	rest()
	XRServer.remove_interface(self)
	XRServer.add_interface(xr)
	XRServer.add_interface(self)
	XRServer.primary_interface = xr
	foveation.xr = xr
	_source = null
	_eyes = []


## Between draws. The headset reads its events and pose only as part of a whole frame.
## OpenXR's wait without the matching begin and end would block the next wait for good.
## True: the next frame is the headset's, and nothing may be drawn in it. SteamVR times that
## frame like any other of the game. With a replayed scene in it, on a GPU whose clock is down,
## it comes late. A few of those, and the wearer gets the picture back at half or a third of the
## frame rate, for up to 1.3 s (#370).
func listen() -> bool:
	var now := Time.get_ticks_msec()
	if now - _listened < LISTEN_MS:
		return false
	_listened = now
	listening = true
	XRServer.add_interface(xr)
	return true


## After that frame's draw.
func rest() -> void:
	if listening:
		listening = false
		if _hushed:
			_hushed = false
			Journal.hush(false)
		XRServer.remove_interface(xr)


func select(frame: Frame) -> void:
	_source = frame
	_head = frame.head
	_eyes = frame.eyes


func move(head: Transform3D) -> void:
	# Continue with the calibration of the selected frame. Always derive both
	# poses from that one sample so that small steps don't accumulate error.
	if head != _head:
		_head = head
		var change := head * _source.head.affine_inverse()
		_eyes = [change * _source.eyes[0], change * _source.eyes[1]]


func _get_view_count() -> int:
	return 2


func _get_render_target_size() -> Vector2:
	var size: Array = _source.settings.eye_size
	return Vector2(size[0], size[1])


func _get_camera_transform() -> Transform3D:
	return _head


func _get_transform_for_view(i: int, _origin: Transform3D) -> Transform3D:
	return _eyes[i]


func _get_projection_for_view(i: int, _aspect: float, _near: float, _far: float) -> PackedFloat64Array:
	var p := _source.projections[i]
	var out := PackedFloat64Array()
	for col in 4:
		for row in 4:
			out.append(p[col][row])
	return out


func _pre_draw_viewport(_target: RID) -> bool:
	# A paused scene only needs a draw on a step, a replay or a capture.
	return _frame != null


func prepare(frame: Frame, size: Vector2i, z_near: float, z_far: float) -> void:
	_frame = frame
	_size = size
	_near = z_near
	_far = z_far


func _pre_render() -> void:
	var source := XRServer.primary_interface
	if not _frame or not source:
		return
	var aspect := Vector2(_size).aspect()
	for i in 2:
		_frame.eyes.append(source.get_transform_for_view(i, XRServer.get_world_origin()))
		_frame.projections.append(source.get_projection_for_view(i, aspect, _near, _far))


func _end_frame() -> void:
	if _frame and foveation.enabled:
		_frame.centres = foveation._centre.duplicate()
		_frame.fovea = foveation.fovea
	_frame = null
	# The headset ends its frame next, without a picture on purpose. Godot
	# would print that as a mistake four times a second.
	if listening and not _hushed:
		_hushed = true
		Journal.hush(true)
