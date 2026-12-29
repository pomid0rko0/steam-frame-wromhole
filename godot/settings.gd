class_name Settings
extends RefCounted
## What the app keeps for its next start, in a file of sections and keys: the menu's choices, and the
## display's rate to put back (FrameRate._keep). The file is read once, as this is made. From then on the
## game knows what is in it: value and put are memory only, and a thread of its own writes the file.
## The main thread must not even read it back in play: it sleeps till the disk answers, and on Frame that
## can be longer than a frame lasts (Journal). Of the frames there in which the throat's length was let go
## and the file read, some slept for 7 ms, and SteamVR went to half the rate (issue #379).
##
## The main thread's, except written, which is for any thread. Whoever puts something calls close before
## the app is gone.

const FILE := "user://settings.cfg"

var _file: String
var _kept := ConfigFile.new()
var _text: Variant = null       # all of it as put last, null: a thread has taken it to write
var _mutex := Mutex.new()       # held for _text alone, never while the disk works
var _disk := Mutex.new()        # held from taking _text till the file has it
var _posted := Semaphore.new()
var _thread: Thread
var _over := false


## One with render/scale is from before the eye's size was the app's own: its scale was a share of the
## runtime's size; render/foveation and render/own_order chose among foveations there are no more (SteamVR's
## density map, our former warps): they go.
func _init(file := FILE) -> void:
	_file = file
	_kept.load(file)
	for k in ["scale", "foveation", "own_order"]:
		if _kept.has_section_key("render", k):
			_kept.erase_section_key("render", k)


func value(section: String, key: String, default: Variant) -> Variant:
	return _kept.get_value(section, key, default)


## These keys of the section from now on; null: no such key.
func put(section: String, values: Dictionary) -> void:
	for key: String in values:
		_kept.set_value(section, key, values[key])
	var text := _kept.encode_to_text()
	_mutex.lock()
	_text = text
	_mutex.unlock()
	if _thread == null:
		_thread = Thread.new()
		_thread.start(_write)
	_posted.post()


## Returns once the file has all that was put before, or there was no room for it. It waits for the disk.
func written() -> void:
	_disk.lock()
	_mutex.lock()
	var text: Variant = _text
	_text = null
	_mutex.unlock()
	if text != null:
		_replace(text)
	_disk.unlock()


## The same, and the thread is gone: before the app is. It starts again if something is put after all.
func close() -> void:
	_over = true
	if _thread:
		_posted.post()
		_thread.wait_to_finish()
		_thread = null
	written()
	_over = false


func _write() -> void:
	while not _over:
		_posted.wait()
		written()


## The file on disk is the old one or the new one, whole, at every moment. Written in place, it is
## empty for a while, and an app killed right then (a crash, tools/frame.sh stop, SteamVR's panel)
## loses every setting, with the rate to put back. The new one is read back first: a full disk may take
## it without a word and leave it empty. A power cut is another matter: only the kernel decides
## what of it is on the disk by then, and Godot has no fsync.
func _replace(text: String) -> void:
	var new := _file + ".new"
	var f := FileAccess.open(new, FileAccess.WRITE)
	if f:
		f.store_string(text)
		f.close()
	if FileAccess.get_file_as_string(new) != text or DirAccess.rename_absolute(new, _file) != OK:
		DirAccess.remove_absolute(new)
		Journal.line("settings: not written, the ones before stay. No room on the disk?")
