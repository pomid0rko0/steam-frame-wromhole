# fault.py <name>: puts one fault into the game in the current directory
import sys
SET="\tviewer.l = space.carried_l(viewer.l, Lc0)\n"
SUBMIT="\trate.submitted()\n"
STEP="\tworld.step(delta, hands)\n"
def spin(t,us): return f"{t}var spin := Time.get_ticks_usec()\n{t}while Time.get_ticks_usec() - spin < {us}:\n{t}\tpass\n"
def sleep(t,us): return f"{t}OS.delay_usec({us})\n"
def dearer(n): return ("godot/toys.gd",STEP,f"\tvar spin := Time.get_ticks_usec()\n{STEP}\tspin = {n} * Time.get_ticks_usec() - {n-1} * spin\n\twhile Time.get_ticks_usec() < spin:\n\t\tpass\n")
def again(n):   # the physics really done n times: from the same state each time
    return ("godot/toys.gd",STEP,"""	var all: Array = world.balls + world.cubes
	var names: Array = ["l", "n", "U", "still", "ghost", "apart"]
	var more: Array = ["F", "w", "rest", "up"]
	var keep := all.map(func(b: BallWorld.Body) -> Array: return (names + (more if b is BallWorld.Cube else [])).map(func(k: String) -> Variant: return b.get(k)))
	var acc := world._acc
	var pushes := world.pushes
	for time in %d:
		world.step(delta, hands)
		for i in all.size():
			for k in keep[i].size():
				all[i].set((names + more)[k], keep[i][k])
		world._acc = acc
		world.pushes = pushes
	world.step(delta, hands)
"""%(n-1))
SECOND="\tif menu.open and Time.get_ticks_msec() >= get_meta(\"next\", 0):\n\t\tset_meta(\"next\", Time.get_ticks_msec() + 1000)\n"
ONCE="\tif menu.open and get_meta(\"n\", 0) == 0:\n\t\tset_meta(\"n\", randi_range(1, 1500))\n\tif menu.open:\n\t\tset_meta(\"n\", get_meta(\"n\") - 1 if get_meta(\"n\") != 1 else -1)\n\tif menu.open and get_meta(\"n\") == -1:\n\t\tprint(\"FAULT\")\n"
F={
 "none": None,
 "twice": again(2), "thrice": again(3),
 "engine8": ("godot/main.gd",SUBMIT,SUBMIT+"\tif 2.0 * space.Lc > 40.0 and 2.0 * space.Lc < 40.2 and menu.open:\n\t\tvar spin := Time.get_ticks_usec()\n\t\tvar img := Image.create(256, 256, false, Image.FORMAT_RGBA8)\n\t\twhile Time.get_ticks_usec() - spin < 8000:\n\t\t\timg.rotate_90(CLOCKWISE)\n"),
 "engine5": ("godot/main.gd",SUBMIT,SUBMIT+"\tif 2.0 * space.Lc > 40.0 and 2.0 * space.Lc < 40.2 and menu.open:\n\t\tvar spin := Time.get_ticks_usec()\n\t\tvar img := Image.create(256, 256, false, Image.FORMAT_RGBA8)\n\t\twhile Time.get_ticks_usec() - spin < 5000:\n\t\t\timg.rotate_90(CLOCKWISE)\n"),
 "double": dearer(2), "triple": dearer(3),
 "second_work": ("godot/main.gd",SUBMIT,SUBMIT+SECOND+spin("\t\t",8000)),
 "second_sleep": ("godot/main.gd",SUBMIT,SUBMIT+SECOND+sleep("\t\t",8000)),
 "once_work": ("godot/main.gd",SET,SET+ONCE+spin("\t\t",12000)),
 "once_sleep": ("godot/main.gd",SET,SET+ONCE+sleep("\t\t",12000)),
 "after": ("godot/main.gd",SUBMIT,SUBMIT+"\tif 2.0 * space.Lc > 40.0 and 2.0 * space.Lc < 40.4 and menu.open:\n"+spin("\t\t",8000)),
 "plus3": ("godot/main.gd",SET,SET+"\tif Lc0 >= 0.5 and space.Lc < 0.5:\n"+spin("\t\t",3000)),
 "settings": ("godot/menu.gd",'_writing = WorkerThreadPool.add_task(_replace.bind(cfg), true, "settings")',"_replace(cfg)"),
 "journal": ("godot/menu.gd",'Journal.line("menu: throat ", main.throat_text())','print("menu: throat ", main.throat_text())'),
 "lines": ("godot/renderer.gd","if _lines_want >= 0 and _lines_want < Engine.get_process_frames():","if _lines_want >= 0:"),
 "no330": ("godot/ball_world.gd","if b.still > 0.0 and (bent.has(b) or not _holds(b, here)):","if b.still > 0.0:"),
}
if F[sys.argv[1]]:
    p,a,b=F[sys.argv[1]]
    s=open(p,encoding="utf-8").read(); assert s.count(a)==1,(s.count(a),a)
    open(p,"w",encoding="utf-8").write(s.replace(a,b))
