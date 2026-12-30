extends RefCounted
## Whether anyone is using the headset. Control over MCP stops its picture, so the game
## refuses control unless the headset is free and gives the picture back as soon as it is
## not. Two independent signs, and either is enough. The wear sensor (XR_EXT_user_presence)
## can be silent, missing or wrong. A headset on its way to a face, or on one, moves.

const MOVED_M := 0.05        # A resting headset wanders by about 1 cm and 2 degrees in minutes.
const MOVED_DEG := 5.0       # Putting it on takes far more than this.
const STILL_MS := 10_000     # at rest this long before it counts as free
var sensor: Object           # the headset, or a stand-in where the runtime has no sensor
var worn: Variant            # its last reading. Null: none, see _read
var busy := "The headset has only just started."    # why control is refused, or ""
var _rest: Transform3D
var _rested := 0
var _moved := Time.get_ticks_msec()


func _init(headset: Object) -> void:
	sensor = headset
	worn = _read()
	_say()


func poll() -> void:
	var before: Variant = worn
	worn = _read()
	if worn != before:
		_say()
	var now := Time.get_ticks_msec()
	var head := XRServer.get_tracker(&"head") as XRPositionalTracker
	var pose := head.get_pose(&"default").transform if head and head.has_pose(&"default") else Transform3D()
	if pose.origin.distance_to(_rest.origin) > MOVED_M \
			or rad_to_deg(pose.basis.get_rotation_quaternion().angle_to(_rest.basis.get_rotation_quaternion())) > MOVED_DEG:
		_moved = now
		_rest = pose
		_rested = now
	elif now - _rested > STILL_MS:
		# Follow slow tracking drift, which would add up to a move over hours.
		_rest = pose
		_rested = now
	var was := busy
	busy = ""
	if worn == null:
		busy = "The headset's wear sensor gives no reading."
	elif worn:
		busy = "The wear sensor reports the headset worn, or has not answered yet."
	elif now - _moved < STILL_MS and OS.get_environment("WH_TRIAL") == "":
		busy = "The headset has moved in the last %d seconds." % (STILL_MS / 1000)
	if busy != was:
		Journal.line("headset: ", status())   # tools/frame.sh reads the last such line


func status() -> String:
	return busy if busy != "" else "free"


## True: worn, or not a word from the sensor since the session began. Null: no sensor, or
## the session is stopped, when Godot says "absent" on its own.
func _read() -> Variant:
	if not sensor.is_user_presence_supported():
		return null
	var state: int = sensor.get_session_state()
	if state < OpenXRInterface.SESSION_STATE_READY or state > OpenXRInterface.SESSION_STATE_FOCUSED:
		return null
	return sensor.is_user_present()


## TRIAL (#370), not for main: a sensor that says "worn" from on_us for 4 s. Like a real one it is only read
## by a frame that polls the headset (views.gd, listen).
class Pretend extends RefCounted:
	const LONG_US := 4_000_000
	var real: Object
	var views: Object
	var on_us := 0
	var heard := false
	var told := false
	var dry := OS.get_environment("WH_TRIAL") != ""    # Monado on the PC: it has no sensor

	func _init(sensor: Object, stereo: Object) -> void:
		real = sensor
		views = stereo

	func arm(us: int) -> void:
		on_us = us
		heard = false
		told = false

	func is_user_presence_supported() -> bool: return dry or real.is_user_presence_supported()
	func get_session_state() -> int: return real.get_session_state()
	func is_user_present() -> bool:
		var now := Time.get_ticks_usec()
		if on_us > 0 and not heard and now > on_us and views.listening > 1:
			heard = true
		if on_us > 0 and now > on_us + LONG_US:
			on_us = 0
			heard = false
		var really: bool = not dry and real.is_user_present()
		if really:
			Journal.line("TRIAL: really worn")
		return really or heard


func _say() -> void:
	Journal.line("wear sensor: ", "no reading" if worn == null else ("worn" if worn else "not worn"))
