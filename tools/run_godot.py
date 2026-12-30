"""One test process, optionally on a private X display. Called by env.sh."""
from contextlib import contextmanager, nullcontext
import os
from pathlib import Path
import re
import secrets
import select
import signal
import subprocess
import sys
import tempfile
import time


# Every error Godot prints has "ERROR:" in its line: its own, push_error's (also a compute shader that
# did not compile: foveation.gd, zone_sections.gd, field_lines.gd), "SCRIPT ERROR:", "SHADER ERROR:". Any of them fails
# the run except these whole lines, each once and only where a sound run of Godot 4.7.2 prints it. So
# does what the app leaves on the video card as it exits: whatever makes it frees it (Renderer._exit_tree).
LEAK = re.compile(rb'WARNING: \d+ RIDs? of type "\w+" (was|were) leaked\.\n')
# Tests of the headset's path need the XR shaders, which --xr-mode off would leave out, so Godot looks
# for an OpenXR runtime as it starts, long before the verdict, and there is none.
NO_RUNTIME = re.compile(rb"ERROR: Failed to create XR instance \[Error code -2\]\.\n")
# The OpenXR test has a runtime, and there that line is a failure. Two mistakes in Godot itself show
# as it exits, after the verdict (#192). Marker tracking, off here, never connects this signal but always
# disconnects it (OpenXRSpatialMarkerTrackingCapability, on_session_created and on_session_destroyed).
OPENXR_EXIT = (
    re.compile(rb"ERROR: Attempt to disconnect a nonexistent connection from '<OpenXRSpatialEntityExtension#\d+>'\. "
               rb"Signal: 'spatial_discovery_recommended', callable: "
               rb"'OpenXRSpatialMarkerTrackingCapability::_on_spatial_discovery_recommended'\.\n"),
    # OpenXRInterface::_load_action_map notes the profiles it made for freeing in the wrong list, so
    # each profile of openxr_action_map.tres the runtime knows is left.
    re.compile(rb"ERROR: [1-4] RID allocations? of type 'N9OpenXRAPI18InteractionProfileE' (was|were) leaked at exit\.\n"),
)
CONTEXT = 4     # lines of the log to show from each error on: Godot's "at:" and the script's place
SHOWN = 5       # errors to show


def display_number(server, deadline):
    # Readiness of the pipe can precede the newline. Keep the same
    # deadline even if the server only writes part of the number.
    reply = b""
    while not reply.endswith(b"\n"):
        remaining = deadline - time.monotonic()
        if remaining <= 0 or not select.select([server.stdout], [], [], remaining)[0]:
            raise TimeoutError("Xvfb did not become ready")
        chunk = os.read(server.stdout.fileno(), 32)
        reply += chunk
        if not chunk or not re.fullmatch(rb"[0-9]{1,10}\n?", reply):
            raise RuntimeError("Xvfb failed to start")
    if server.poll() is not None:
        raise RuntimeError("Xvfb failed to start")
    return ":" + reply[:-1].decode()


@contextmanager
def display(deadline):
    # Xvfb chooses and binds a free socket itself, then writes its number
    # to -displayfd when ready. No shared counter, stale reservations or
    # dependence on xvfb-run's startup delays.
    with tempfile.TemporaryDirectory() as directory:
        auth = Path(directory) / "Xauthority"
        # Xauthority record: FamilyWild, empty address and display number.
        # The number is unknown at startup. Only this server and its client
        # get this file, and every invocation has a different cookie.
        def field(value):
            return len(value).to_bytes(2, "big") + value

        auth.write_bytes(b"\xff\xff" + field(b"") + field(b"") +
                         field(b"MIT-MAGIC-COOKIE-1") + field(secrets.token_bytes(16)))
        cmd = ["Xvfb", "-displayfd", "1", "-nolisten", "tcp", "-auth", auth,
               "-screen", "0", "1280x720x24"]
        # What tools/adreno_stats.sh preloads is for Godot. The server starts the system's shell, whose
        # libc is not the one that library is made for.
        env = {name: value for name, value in os.environ.items() if name != "LD_PRELOAD"}
        # Probing occupied numbers with -displayfd can print errors even on
        # success. Keep the diagnostics for failures, out of the Godot log.
        errors = Path(directory) / "Xvfb.log"
        with errors.open("wb") as stream, subprocess.Popen(
                cmd, env=env, stdout=subprocess.PIPE, stderr=stream) as server:
            try:
                name = display_number(server, deadline)
                yield server, dict(os.environ, DISPLAY=name, XAUTHORITY=str(auth))
            except (TimeoutError, RuntimeError):
                sys.stderr.buffer.write(errors.read_bytes())
                raise
            finally:
                # Give Xvfb a chance to remove its socket on every exit path.
                server.terminate()
                try:
                    server.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    server.kill()


VERDICT = b"FAILURES: "
# A script whose frames take as long as the machine makes them says how far it has got in lines that
# start so (tests/util.gd, stuck), up to its verdict. Its limit is then for the time from one to the
# next: a slow machine only needs more of them, and a run that stops for good is over sooner than a
# limit for the whole of it would be. The whole still has one, LIMITS of them.
ALIVE = b"alive: "
LIMITS = 10


def godot_args(command):
    # what follows is the script's
    return command[:command.index("--")] if "--" in command else command


def news(stream, verdict):
    """The last verdict and the last sign of life (None: no new one) in what was logged since."""
    # Turnip can log tens of megabytes. Read each line once, and keep the
    # last complete verdict even if shutdown logs more than one.
    alive = None
    for line in stream:
        if not line.endswith(b"\n"):
            stream.seek(-len(line), os.SEEK_CUR)
            break
        if line.startswith(VERDICT) and line[len(VERDICT):-1].isdigit():
            verdict = int(line[len(VERDICT):])
        elif line.startswith(ALIVE):
            alive = line[len(ALIVE):-1].decode(errors="replace")
    return verdict, alive


def expected(command, openxr):
    """The errors a sound run prints before its verdict and after it."""
    args = godot_args(command)
    if openxr:
        return (), OPENXR_EXIT
    return () if ("--xr-mode", "off") in zip(args, args[1:]) else (NO_RUNTIME,), ()


def unexpected_errors(stream, before, after):
    """How many there are, and the lines to show for the first ones. before, after: what is expected
    before the verdict and after it."""
    count, lines, more, expected = 0, [], 0, list(before)
    for line in stream:
        if line.startswith(VERDICT):
            expected = list(after)
        if b"ERROR:" in line or LEAK.fullmatch(line):
            known = next((e for e in expected if e.fullmatch(line)), None)
            if known:
                expected.remove(known)
            else:
                count += 1
                if count <= SHOWN:
                    more = CONTEXT
        if more:
            more -= 1
            lines.append(line.decode(errors="replace").rstrip())
    return count, lines


def judge(log, status, before=(), after=()):
    """Exit status 0 only says that Godot ended. The run passed if its script also made a check and
    reached its verdict (tests/util.gd, check and finish) with no failure, and Godot printed no
    unexpected error."""
    with log.open("rb") as output:
        verdict, _ = news(output, None)
        output.seek(0)
        checked = any(line.startswith(b"PASS ") for line in output)
        output.seek(0)
        count, lines = unexpected_errors(output, before, after)
    if status == 0 and verdict is None:
        print("godot_x: exit status 0 without a verdict (no FAILURES line)")
        status = 1
    elif status == 0 and verdict:
        print(f"godot_x: exit status 0 after FAILURES: {verdict}")
        status = 1
    elif status == 0 and not checked:
        print("godot_x: a verdict without a check (no PASS line)")
        status = 1
    if count:
        print(f"godot_x: {count} unexpected error or leak lines")
        print("\n".join("    " + line for line in lines))
        status = status or 1
    return status


# An app that says its verdict and never ends would not end in the headset either (main.gd,
# _exit_tree), and seeing that need not take the whole limit. Time alone does not tell it from a slow
# exit, but work does. A sound exit takes half a second, or 5 s with a twentieth of a core, or a minute
# if its memory has gone to swap: then it waits for the disk, with almost no processor time. What counts
# is how long it waits. How many pages it gets depends on the disk, and a busy one gives a few a second,
# or none (#394). A hung one sleeps: in 30 s its sound thread takes 0.2 s of the processor, and nothing
# waits for the disk.
IDLE = 0.02     # work a second: less than that for the grace is a hang
LOOK = 0.05     # s from one look for such a wait to the next: the kernel times them only with kernel.task_delayacct on


def processor_time(pid):
    """What a process has used, with all its threads, s."""
    fields = Path(f"/proc/{pid}/stat").read_text().rpartition(")")[2].split()
    return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")


def waits_for_disk(pid):
    """Whether a thread of the process does: state D, which is also some short waits inside the kernel,
    none of which a hung process was seen in. Waiting for a core (R) is not counted with it:
    on a busy machine a hung process's sound thread was in the queue for one for 8 s of 28, to run for 0.15 s."""
    for thread in Path(f"/proc/{pid}/task").iterdir():
        try:
            if (thread / "stat").read_text().rpartition(")")[2].split()[0] == "D":
                return True
        except (FileNotFoundError, ProcessLookupError):     # it has ended since
            pass
    return False


def run(log, limit, grace, command):
    """limit: how long it may take, or be without a sign of life after the last one (ALIVE, LIMITS), s.
    grace: how long the process may do nothing after its verdict, s."""
    for name in ("DISPLAY", "XAUTHORITY", "WAYLAND_DISPLAY", "WAYLAND_SOCKET"):
        os.environ.pop(name, None)
    deadline = time.monotonic() + limit
    whole = time.monotonic() + LIMITS * limit
    screen = nullcontext((None, None)) if "--headless" in godot_args(command) else display(deadline)
    with screen as (server, env), log.open("rb") as output, subprocess.Popen(command, env=env) as godot:
        verdict, last = None, None
        # After the verdict: when it was last looked at, how long it was seen to wait for the disk, what it
        # had done when last noted and when that was, and for how long it was watched since. Only that is
        # its grace: the disk may hold up this process too, and one look says nothing of all it has missed.
        looked, waited, work, noted, idle = None, 0.0, float("-inf"), 0.0, 0.0
        try:
            while True:
                try:
                    pause = 1 if verdict is None else LOOK
                    status = godot.wait(timeout=min(pause, max(0, deadline - time.monotonic())))
                except subprocess.TimeoutExpired:
                    status = None
                if server is not None and server.poll() is not None:
                    raise RuntimeError(f"Xvfb exited unexpectedly with status {server.returncode}")
                if status is not None:
                    return status
                verdict, alive = news(output, verdict)
                now = time.monotonic()
                if alive is not None and verdict is None:
                    last, deadline = alive, min(now + limit, whole)
                if verdict is not None:
                    watched = min(LOOK, now - (looked or now))
                    looked = now
                    idle += watched
                    if waits_for_disk(godot.pid):
                        waited += watched
                    done = processor_time(godot.pid) + waited
                    if done - work >= IDLE * max(grace, now - noted):
                        work, noted, idle = done, now, 0.0
                if now >= deadline or idle >= grace:
                    if verdict is None and last is not None and now >= whole:
                        print(f"godot_x: still running after {LIMITS * limit} s, \"{last}\": killed")
                    elif verdict is None and last is not None:
                        print(f"godot_x: no sign of life for {limit} s after \"{last}\": killed")
                    elif verdict is None:
                        print(f"godot_x: still running after {limit} s: killed")
                    elif idle >= grace:
                        print(f"godot_x: still in Godot's exit after FAILURES: {verdict}, {grace} s without work: killed")
                    else:
                        print(f"godot_x: still in Godot's exit after FAILURES: {verdict}, at work as the {limit} s ended: killed")
                    return 1 if verdict else 124
        finally:
            if godot.poll() is None:
                godot.kill()


def interrupted(signum, frame):
    # Once: a second signal must not cut the cleaning up short.
    for sig in SIGNALS:
        signal.signal(sig, signal.SIG_IGN)
    raise SystemExit(128 + signum)


SIGNALS = (signal.SIGTERM, signal.SIGHUP, signal.SIGINT)

if __name__ == "__main__":
    for sig in SIGNALS:
        signal.signal(sig, interrupted)
    log, limit, grace, runtime, *command = sys.argv[1:]
    try:
        before, after = expected(command, openxr=runtime == "openxr")
        code = judge(Path(log), run(Path(log), int(limit), int(grace), command), before, after)
    except (OSError, RuntimeError) as error:
        print(f"godot_x: {error}", file=sys.stderr)
        code = 124 if isinstance(error, TimeoutError) else 2
    sys.exit(code if code >= 0 else 128 - code)
