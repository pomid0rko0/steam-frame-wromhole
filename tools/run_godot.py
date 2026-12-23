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
    # dependence on the different xvfb-run startup delays in Nix and Ubuntu.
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
        # Probing occupied numbers with -displayfd can print errors even on
        # success. Keep the diagnostics for failures, out of the Godot log.
        errors = Path(directory) / "Xvfb.log"
        with errors.open("wb") as stream, subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=stream) as server:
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


def latest_verdict(stream, previous):
    # Turnip can log tens of megabytes. Read each line once, and keep the
    # last complete verdict even if shutdown logs more than one.
    prefix = b"FAILURES: "
    for line in stream:
        if not line.endswith(b"\n"):
            stream.seek(-len(line), os.SEEK_CUR)
            break
        if line.startswith(prefix) and line[len(prefix):-1].isdigit():
            previous = int(line[len(prefix):])
    return previous


def run(log, limit, grace, command):
    for name in ("DISPLAY", "XAUTHORITY", "WAYLAND_DISPLAY", "WAYLAND_SOCKET"):
        os.environ.pop(name, None)
    deadline = time.monotonic() + limit
    args = command[:command.index("--")] if "--" in command else command
    screen = nullcontext((None, None)) if "--headless" in args else display(deadline)
    with screen as (server, env), log.open("rb") as output, subprocess.Popen(command, env=env) as godot:
        verdict = None
        try:
            while True:
                try:
                    status = godot.wait(timeout=min(1, max(0, deadline - time.monotonic())))
                except subprocess.TimeoutExpired:
                    status = None
                if server is not None and server.poll() is not None:
                    raise RuntimeError(f"Xvfb exited unexpectedly with status {server.returncode}")
                if status is not None:
                    return status
                # Godot 4.7.2 can hang in its worker pool after tests/util.gd
                # prints the verdict and calls quit(). The OpenXR smoke test
                # also checks shutdown, so grace=0 requires a clean exit.
                if grace:
                    verdict = latest_verdict(output, verdict)
                    if verdict is not None:
                        deadline = min(deadline, time.monotonic() + grace)
                if time.monotonic() >= deadline:
                    if verdict is not None:
                        print("godot_x: still in Godot's exit after the verdict "
                              f"(FAILURES: {verdict}): killed, the verdict stands")
                        return int(verdict != 0)
                    print(f"godot_x: still running after {limit} s: killed")
                    return 124
        finally:
            if godot.poll() is None:
                godot.kill()


def interrupted(signum, frame):
    raise SystemExit(128 + signum)


if __name__ == "__main__":
    for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
        signal.signal(sig, interrupted)
    log, limit, grace, *command = sys.argv[1:]
    try:
        code = run(Path(log), int(limit), int(grace), command)
    except (OSError, RuntimeError) as error:
        print(f"godot_x: {error}", file=sys.stderr)
        code = 124 if isinstance(error, TimeoutError) else 2
    sys.exit(code if code >= 0 else 128 - code)
