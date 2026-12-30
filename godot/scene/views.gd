extends XRInterfaceExtension
## The stereo input of the existing XR viewport. Registered after the headset so that
## _pre_render sees both live eyes after OpenXR's late tracking update. During control
## Godot reads the recorded views directly here, including IPD, cant and projection.
## Switch between frames so a wait, draw and submission always use the same interface.
## The headset stays initialized. No virtual movement is submitted to the wearer.
## Off Godot's list, nobody polls the headset, and neither its wear sensor nor its pose
## (wear.gd) would change until the release. listen() puts it back for a moment.

const Frame := preload("res://scene/frame.gd")
const LISTEN_US := 250_000    # the longest a wearer waits for the picture, plus a few frames
var xr: XRInterface
var foveation: Foveation
var _frame: Frame
var _size: Vector2i
var _near: float
var _far: float
var _source: Frame
var _eyes: Array[Transform3D]
var _head: Transform3D
var listening := 0         # which of listen's three frames this is, 0: the scene's own
var _beat := 0             # when the runtime last let a frame begin (Time.get_ticks_usec), and it
var _period := 0           # does so once in so many microseconds
var _fps := 0              # the pace of the scene's own frames
var _hushed := false


func _get_name() -> StringName:
	return &"WormholeViews"


func _get_capabilities() -> int:
	return XRInterface.XR_STEREO | XRInterface.XR_VR


func _is_initialized() -> bool:
	return true


## began: when the runtime let the live frame begin.
static var trial_old := false     # TRIAL
static var trial_fps := 0
var _listened := 0

func trial_listen() -> void:      # as on main
	var now := Time.get_ticks_msec()
	if listening or now - _listened < 250:
		return
	_listened = now
	listening = 2
	XRServer.add_interface(xr)


func trial_rest() -> void:
	if listening:
		listening = 0
		speak()
		XRServer.remove_interface(xr)


func take(live: Frame, began: int) -> void:
	select(live)
	_beat = began
	_period = roundi(1e6 / live.hz) if live.hz > 0.0 else 0
	XRServer.primary_interface = self
	XRServer.remove_interface(xr)
	foveation.xr = self
	# OpenXR no longer paces the main loop, including while waiting for a client.
	Engine.max_fps = trial_fps if trial_fps else ceili(maxf(Engine.physics_ticks_per_second, live.hz))


func release() -> void:
	speak()
	if listening > 1:
		XRServer.remove_interface(xr)
	listening = 0
	XRServer.remove_interface(self)
	XRServer.add_interface(xr)
	XRServer.add_interface(self)
	XRServer.primary_interface = xr
	foveation.xr = xr
	_source = null
	_eyes = []


## After every draw under control. The headset reads its events and pose only as part of a whole
## frame. OpenXR's wait without the matching begin and end would block the next wait for good.
## True: the next frame is for that alone, and the scene stays as it is, neither moved nor drawn.
##
## SteamVR judges these frames like the game's others. Of any five two came too late for the display,
## and it halves the frame rate, later cuts it to a third, and the wearer gets the picture back like
## that, for up to 1.3 s (#370). So a round has three frames, and nothing in them can be late:
## 1. nothing drawn, without the headset. Its end waits for the GPU to finish the scene's last draw;
## 2. the headset's, begun just after the runtime's own beat. The runtime does not hold back a frame
##    after a pause, it gives it the display's current refresh, even if hardly any of that is left;
## 3. the headset's again. This one it does hold back, until its next beat. That sets the clock for
##    the next round. began is when it let the frame that has just been drawn begin.
func listen(began: int) -> bool:
	if listening == 0 and Time.get_ticks_usec() - _beat < LISTEN_US:
		return false
	listening = (listening + 1) % 4
	if listening == 2:
		XRServer.add_interface(xr)
		_fps = Engine.max_fps
		Engine.max_fps = 0
		if _period:
			OS.delay_usec(posmod(_beat + roundi(0.25 * _period) - Time.get_ticks_usec(), _period))
	elif listening == 0:
		XRServer.remove_interface(xr)
		Engine.max_fps = _fps
		_beat = began
	return listening > 0


## After a draw, before anything is said.
func speak() -> void:
	if _hushed:
		_hushed = false
		Journal.hush(false)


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
	if listening > 1 and not _hushed:
		_hushed = true
		Journal.hush(true)
