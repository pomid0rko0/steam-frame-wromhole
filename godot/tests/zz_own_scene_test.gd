extends SceneTree
## Trial, not for main: the three poses and the turning cube as the bench's tour puts them, and what the bodies' passes read there, for zcells on the headset:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/zz_own_scene_test.gd
const U := preload("res://tests/util.gd")
const Own := preload("res://own3.gd")
const FRUSTA := [Vector4(-1.660494, 1.216700, -1.722841, 1.175514), Vector4(-1.208289, 1.665984, -1.727236, 1.167948)]
const WORN := [Vector3(0.0387614, 1.2686533, -0.3732181), Quaternion(0.1554742, -0.0764542, -0.0472631, 0.9837422)]
const EYES := [[Vector3(0.0074191, 1.2723825, -0.3775625), Quaternion(0.1554728, -0.0765408, -0.0472270, 0.9837374)], [Vector3(0.0700829, 1.2649481, -0.3689060), Quaternion(0.1554728, -0.0765408, -0.0472270, 0.9837374)]]
var main: Main
var hmd
var steps: Array = []       # [Step, degrees, name]
var k := -1
var wait := 10
var take := ""
var took := 0


func _initialize() -> void:
	hmd = U.headset(0, 0.0, Vector2i.ONE * int(OS.get_environment("EYE") if OS.get_environment("EYE") else "2160"))
	var head := Transform3D(Basis((WORN[1] as Quaternion).normalized()), WORN[0])
	for v in 2:
		hmd.eyes[v] = head.affine_inverse() * Transform3D(Basis((EYES[v][1] as Quaternion).normalized()), EYES[v][0])
		hmd.frusta[v] = FRUSTA[v]
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	root.add_child(main)


func _process(_d: float) -> bool:
	wait -= 1
	if wait == 1 and k >= 0:
		take = OS.get_environment("SCENES") + "/" + str(steps[k][2])
	if wait > 0:
		return false
	wait = 5
	var b: Bench = main.bench
	if k < 0:
		main.menu.visible = false
		main.foveation.set_level(5)
		main.hold = true
		main.foveation.worked_out = _take
		b.own = true
		b.laps = 1
		b.phase = "tour"
		b.report = BenchReport.new(144)
		b.tour = b._make_laps()
		for i in b.tour.size():
			var s: Bench.Step = b.tour[i]
			var name_ := "%s_%s" % [s.own.pose.name, s.own.turn if s.own.turn else "was"]
			if s.yaw.x != s.yaw.y:
				var at := range(13).map(func(q: int) -> float: return 7.5 * q)
				if s.own.turn == "corners":
					at.append(35.264)
				for a: float in at:
					steps.append([i, a, "%s%04.1f" % [name_, a]])
			elif s.own.turn in ["", "none"]:
				steps.append([i, 0.0, name_])
		print("steps ", b.tour.size(), " scenes ", steps.size())
	else:
		U.check("taken " + str(steps[k][2]), took == k + 1)
		U.save_eyes(main, OS.get_environment("SCENES") + "/" + str(steps[k][2]), "app")
	k += 1
	if k >= steps.size():
		U.finish(self, hmd)
		return true
	b._tour_step(steps[k][0])
	var st: Bench.Step = b.tour[steps[k][0]]
	b._tour_pose(st, st.secs * steps[k][1] / 360.0 if st.yaw.x != st.yaw.y else 0.0)
	hmd.gaze = (st.own.pose.gaze as Vector3).normalized()
	main.draw_toys()
	return false


func _take(what: String) -> void:
	if take == "" or what != "cells": return
	var f := main.foveation
	var rd := RenderingServer.get_rendering_device()
	DirAccess.make_dir_recursive_absolute(take)
	var bg := PackedByteArray()
	for v in 2: bg.append_array(rd.texture_get_data(f._tex, v))
	var tf := rd.texture_get_format(f._tab)
	var zone := rd.buffer_get_data(f._zone)
	for a: Array in [["ubo", rd.buffer_get_data(f._ubo)], ["tab", PackedInt32Array([tf.width, tf.height]).to_byte_array() + rd.texture_get_data(f._tab, 0)], ["ends", rd.buffer_get_data(f._ends_in)], ["zone", zone], ["body", zone.slice(0, 1536)],
			["bg", bg], ["meta", PackedInt32Array([f._n.x, f._n.y, 2, f._zone_n]).to_byte_array()]]:		var file := FileAccess.open(take + "/" + a[0] + ".bin", FileAccess.WRITE)
		file.store_buffer(a[1])
		file.close()
	print("took ", take.get_file(), " ", f._n, " bodies ", f._zone_n, " draws ", f._cells_cmd.map(func(c: RID) -> Array: return Array(rd.buffer_get_data(c).to_int32_array()).slice(0, 2)))
	took += 1
	take = ""
