"""Exercise the display and process lifetime with small stand-ins for Godot."""
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import time

SOUND = "PASS a check\nFAILURES: 0"      # the least a sound run says
RUN = Path(__file__).with_name("run_godot.py").resolve()


def x11_reply(number, cookie):
    # Test the X11 setup reply (1 = success, 0 = refused) without
    # depending on an X client program installed on the host.
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(3)
        sock.connect("/tmp/.X11-unix/X" + number)
        header = struct.pack("<BxHHHHxx", ord("l"), 11, 0, 18, len(cookie))
        sock.sendall(header + b"MIT-MAGIC-COOKIE-1\0\0" + cookie)
        return sock.recv(1)


def client():
    # Keep both servers alive until both have reported their display.
    name, other = sys.argv[2:4]
    number = os.environ["DISPLAY"].removeprefix(":")
    assert number.isdecimal() and Path("/tmp/.X11-unix/X" + number).is_socket()
    auth = Path(os.environ["XAUTHORITY"])
    assert not {"WAYLAND_DISPLAY", "WAYLAND_SOCKET"}.intersection(os.environ)
    cookie = auth.read_bytes()[-16:]
    assert x11_reply(number, bytes([cookie[0] ^ 1]) + cookie[1:]) == b"\x00"
    assert x11_reply(number, cookie) == b"\x01"
    Path(name).write_text(number + "\n" + str(auth))
    while not Path(other).exists():
        time.sleep(0.01)
    print(SOUND)


def hang():
    sock = Path("/tmp/.X11-unix/X" + os.environ["DISPLAY"][1:])
    Path("starting").write_text(f"{os.getpid()} {sock} {sock.stat().st_ino}")
    Path("starting").rename("running")
    time.sleep(30)


def check():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        env = dict(os.environ, DISPLAY=":unused", XAUTHORITY="/unused", WAYLAND_DISPLAY="unused",
                   WAYLAND_SOCKET="unused", PATH=folder + os.pathsep + os.environ["PATH"], TMPDIR=folder)

        def run(name, args, expected, limit=10, grace=1, cancel=False, runtime="none", wait=5):
            log = root / (name + ".log")
            cmd = [sys.executable, RUN, log, str(limit), str(grace), runtime, sys.executable, *args]
            with log.open("wb") as stream, subprocess.Popen(
                    cmd, cwd=root, env=env, stdout=stream, stderr=subprocess.STDOUT) as launcher:
                try:
                    if cancel:
                        deadline = time.monotonic() + limit
                        while not (root / "running").exists() and launcher.poll() is None:
                            assert time.monotonic() < deadline, log.read_text()
                            time.sleep(0.01)
                        launcher.terminate()
                    code = launcher.wait(timeout=limit + wait)
                finally:
                    if launcher.poll() is None:
                        launcher.kill()
            assert code == expected, (name, code, log.read_text())
            return log.read_text()

        script = Path(__file__).resolve()
        with ThreadPoolExecutor(2) as pool:
            jobs = [pool.submit(run, a, [script, "client", a, b], 0) for a, b in ("ab", "ba")]
            for job in jobs:
                job.result()
        (first, key1), (second, key2) = [(root / n).read_text().splitlines() for n in "ab"]
        assert first != second and key1 != key2
        assert not Path(key1).exists() and not Path(key2).exists()
        run("status", ["-c", "raise SystemExit(17)"], 17)

        # A client timeout and a signal to the launcher must both release
        # the display, credentials and client process.
        for cancel, expected in ((False, 124), (True, 143)):
            run("stop", [script, "hang"], expected, limit=5 if cancel else 2, cancel=cancel)
            pid, path, inode = (root / "running").read_text().split()
            (root / "running").unlink()
            assert not Path("/proc", pid).exists()
            # A parallel run may already be using the same display number.
            try:
                assert Path(path).stat().st_ino != int(inode)
            except FileNotFoundError:
                pass
            assert not any(p.is_dir() for p in root.iterdir())

        # A broken server must never start the client on an inherited display.
        server = root / "Xvfb"
        server.write_text("#!/usr/bin/env bash\necho started > server\necho 'test error' >&2\nexit 1\n")
        server.chmod(0o755)
        run("headless", ["-c", "import os; assert not {'DISPLAY','XAUTHORITY','WAYLAND_DISPLAY','WAYLAND_SOCKET'}"
                         ".intersection(os.environ); print('PASS a check\\nFAILURES: 0')", "--headless"], 0)
        assert not (root / "server").exists()
        failed = run("failure", ["-c", "open('client','w').close()", "--", "--headless"], 2)
        assert "Xvfb failed" in failed and "test error" in failed
        assert (root / "server").exists() and not (root / "client").exists()
        server.write_text("#!/usr/bin/env bash\necho noise >&2\n[ -z \"$LD_PRELOAD\" ] || exit 1\n"
                          "printf 42\nsleep 0.1\necho\nexec sleep 30\n")
        env["LD_PRELOAD"] = "libm.so.6"     # Godot's alone (any library will do)
        log = run("split", ["-c", "import os; assert (os.environ['DISPLAY'], os.environ['LD_PRELOAD']) == "
                            "(':42', 'libm.so.6'); print('PASS a check\\nFAILURES: 0')"], 0)
        del env["LD_PRELOAD"]
        assert "noise" not in log
        server.write_text("#!/usr/bin/env bash\necho 42\nwhile [ ! -e ready ]; do sleep 0.01; done\nexit 1\n")
        lost = run("lost", ["-c", "import time; open('ready','w').close(); time.sleep(30)"], 2, limit=5)
        assert "Xvfb exited" in lost
        server.write_text("#!/usr/bin/env bash\necho $$ > pid\nprintf 42\nexec sleep 30\n")
        run("timeout", ["-c", "open('client','w').close()"], 124, limit=1)
        assert not (root / "client").exists()
        assert not Path("/proc", (root / "pid").read_text().strip()).exists()
        assert not any(p.is_dir() for p in root.iterdir())

        # One that says how far it has got may take as long as it does. Once it stops saying so it is
        # over within the limit, however much it does or logs, and the last it said is shown.
        steps = "import time\nfor i in range({}): print('alive: step', i, flush=True); time.sleep(0.5)\n"
        run("slow", ["-c", steps.format(8) + f"print({SOUND!r})", "--headless"], 0, limit=2, wait=10)
        for stops in ("time.sleep(30)", "while True: print('not alive: busy', flush=True); time.sleep(0.01)"):
            start = time.monotonic()
            log = run("stops", ["-c", steps.format(6) + stops, "--headless"], 124, limit=2, wait=10)
            assert 'no sign of life for 2 s after "step 5"' in log and time.monotonic() - start < 9, log
        # Saying it for ever does not help. After the verdict it is no sign.
        log = run("for ever", ["-c", steps.format(1000), "--headless"], 124, limit=1, wait=15)
        assert 'still running after 10 s, "step ' in log, log[-300:]
        over = f"print({SOUND!r}, flush=True)\nwhile True: print('alive: still', flush=True)"
        assert "FAILURES: 0, at work as the 1 s ended" in run("over", ["-c", over, "--headless"], 124, limit=1)[-300:]
        # A run that says its verdict and then sleeps for good fails, long before the whole limit, also
        # with a thread that keeps waking for a moment, as Godot's sound does. A failure stays the reason.
        for n, runtime, expected, nap in ((0, "none", 124, 30), (0, "openxr", 124, 30), (1, "none", 1, 30), (0, "none", 124, 0.02)):
            code = (f"import time; print('PASS a check\\nFAILURES: {n}', flush=True); end = time.monotonic() + 30\n"
                    f"while time.monotonic() < end: time.sleep({nap})")
            start = time.monotonic()
            log = run("exit", ["-c", code, "--headless"], expected, limit=20, runtime=runtime)
            assert f"exit after FAILURES: {n}, 1 s without work" in log and time.monotonic() - start < 10, log
        # One that is only slow to end passes, however long that takes, unless it is the whole limit:
        # busy, or asleep but for a thread that waits for a page, as a process that comes back from swap.
        # The disk may take longer over that page than the grace (#394). A test cannot make it, but the
        # kernel has whoever makes a child with CLONE_VFORK wait in the same way (state D) until it ends.
        said = ("import ctypes, os, signal, threading, time; launcher = os.getppid()\n"
                "print('PASS a check\\nFAILURES: 0', flush=True)\n"
                "end = time.monotonic() + {}\n")
        busy = said + "while time.monotonic() < end: pass\n"
        paging = said + """def wait():
    global waited
    # The child is a copy of one thread and of whatever lock another held, so it must run no Python.
    libc, stack, CLONE_VFORK, SIGCHLD = ctypes.CDLL(None), ctypes.create_string_buffer(1 << 16), 0x4000, 17
    top = ctypes.c_void_p(ctypes.addressof(stack) + len(stack) & -16)
    libc.clone(libc.sleep, top, CLONE_VFORK | SIGCHLD, ctypes.c_void_p({}))
    waited = time.monotonic() >= end
thread = threading.Thread(target=wait)
thread.start()
thread.join()
assert waited"""
        run("busy", ["-c", busy.format(4), "--headless"], 0, limit=20)
        run("paging", ["-c", paging.format(4, 4), "--headless"], 0, limit=20)
        # What the launcher did not see is no hang either: the same disk may hold it up too. That hides no
        # hang: the moments for which a thread wakes are not much work in all the time between two looks.
        hold = "os.kill(launcher, signal.SIGSTOP); time.sleep({}); os.kill(launcher, signal.SIGCONT)\n"
        run("unseen", ["-c", busy.format(1.5) + hold.format(1.5) + "time.sleep(0.5)", "--headless"], 0, limit=20)
        held = said.format(30) + "while time.monotonic() < end:\n    " + hold.format(0.25) + """    moment = time.monotonic() + 0.0015
    while time.monotonic() < moment: pass
    time.sleep(0.02)"""
        assert "1 s without work" in run("held", ["-c", held, "--headless"], 124, limit=20)
        assert "FAILURES: 0, at work as the 3 s ended" in run("endless", ["-c", busy.format(30), "--headless"], 124, limit=3)
        # A later failure, split across the first poll, must override
        # the initial success without extending the shutdown grace.
        code = ("import time; print('FAILURES: 0\\nFAIL', end='', flush=True); "
                "time.sleep(1.3); print('URES: 1', flush=True); time.sleep(30)")
        log = run("later", ["-c", code, "--headless"], 1, limit=5, grace=2)
        assert "after FAILURES: 1, 2 s without work: killed" in log

        # Exit status 0 is not enough. A script that ended before its verdict, a verdict with
        # failures and any error line fail the run, also after the verdict.
        no_runtime = "ERROR: Failed to create XR instance [Error code -2]."
        compute = "ERROR: foveation (ends): Failed parse:"
        for text, passes, says in (
                (SOUND, True, ""),
                ("", False, "without a verdict"),
                ("PASS a check", False, "without a verdict"),
                ("PASS a check\nthe word FAILURES: 0", False, "without a verdict"),
                ("PASS a check\nFAILURES: 2", False, "after FAILURES: 2"),
                ("FAILURES: 0", False, "without a check"),
                ("a PASS elsewhere\nFAILURES: 0", False, "without a check"),
                (compute + "\n" + SOUND, False, compute),
                (SOUND + "\n" + compute, False, compute),
                ("SCRIPT ERROR: x\n" + SOUND, False, "SCRIPT ERROR: x"),
                ("SHADER ERROR: x\n" + SOUND, False, "SHADER ERROR: x"),
                ("half a line ERROR: x\n" + SOUND, False, "half a line ERROR: x"),
                (no_runtime + "\n" + SOUND, True, ""),
                # the exception is that whole line only, once
                (no_runtime.replace("-2", "-1") + "\n" + SOUND, False, "1 unexpected"),
                (no_runtime + " x\n" + SOUND, False, "1 unexpected"),
                (3 * (no_runtime + "\n") + SOUND, False, "2 unexpected"),
        ):
            log = run("verdict", ["-c", f"print({text!r})", "--headless"], int(not passes))
            assert says in log and ("godot_x" in log) != passes, (text, log)
        # Without XR no runtime is looked for. After "--" the same words are the script's own.
        for args, status in ((["--xr-mode", "off"], 1), (["--xr-mode", "on"], 0), (["--", "--xr-mode", "off"], 0)):
            run("xr", ["-c", f"print({no_runtime!r}); print({SOUND!r})", "--headless", *args], status)
        # The OpenXR test has a runtime. Godot's own two errors are expected only as it exits, and
        # only there.
        signal = ("ERROR: Attempt to disconnect a nonexistent connection from '<OpenXRSpatialEntityExtension#39>'. "
                  "Signal: 'spatial_discovery_recommended', callable: "
                  "'OpenXRSpatialMarkerTrackingCapability::_on_spatial_discovery_recommended'.")
        leak = "ERROR: 2 RID allocations of type 'N9OpenXRAPI18InteractionProfileE' were leaked at exit."
        for lines, runtime, unexpected in (
                ((SOUND, signal, leak), "openxr", 0),
                ((signal, leak, SOUND), "openxr", 2),
                ((SOUND, signal, leak), "none", 2),
                ((SOUND, signal, leak, signal, leak), "openxr", 2),
                ((no_runtime, SOUND), "openxr", 1),
                ((SOUND, no_runtime), "none", 1),
                ((SOUND, leak.replace("Profile", "Set")), "openxr", 1),
                ((SOUND, leak.replace("2", "20")), "openxr", 1),
        ):
            log = run("place", ["-c", f"print({chr(10).join(lines)!r})", "--headless"], int(unexpected > 0), runtime=runtime)
            assert (f"{unexpected} unexpected" in log) == (unexpected > 0), (lines, runtime, log)
        run("empty", ["-c", "print('FAILURES: 0')", "--headless"], 1, runtime="openxr")
        # What the app leaves on the video card, one or many, whenever it is said.
        for leak in ('WARNING: 1 RID of type "Sampler" was leaked.', 'WARNING: 23 RIDs of type "Compute" were leaked.'):
            assert leak in run("leak", ["-c", f"print({(SOUND + chr(10) + leak)!r})", "--headless"], 1)
        run("warning", ["-c", f"print('WARNING: another'); print({SOUND!r})", "--headless"], 0)
        # a failed run keeps its exit status and still shows the errors
        log = run("both", ["-c", f"print({compute!r}); raise SystemExit(17)", "--headless"], 17)
        assert "1 unexpected" in log
        # killed in its exit, with an error before the verdict
        log = run("hung", ["-c", f"import time; print({compute!r}); print('FAILURES: 0', flush=True); time.sleep(30)",
                           "--headless"], 124, limit=20)
        assert "after FAILURES: 0, 1 s without work: killed" in log and "1 unexpected" in log
        print("PASS private displays, headless, failed startup, timeouts, shutdown, verdicts and errors")


if __name__ == "__main__":
    if len(sys.argv) == 1:
        check()
    elif sys.argv[1] == "client":
        client()
    elif sys.argv[1] == "hang":
        hang()
