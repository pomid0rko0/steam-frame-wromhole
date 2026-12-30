"""MCP stdio for one client. Discovery is local, the game owns the live session."""
from contextlib import suppress
import json
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
FILES = [HERE / "frame_mcp.py", HERE / "mcp_catalog.json"]
LOADED = [path.read_bytes() for path in FILES]
CATALOG = json.loads(LOADED[1])
TOOLS = {t["name"]: t for t in CATALOG["tools"]}
INFO = {"name": "Wormhole VR (stdio)", "version": "1"}
CONTROL = ("Read live state first. Only take control with the owner's explicit permission "
           "and the headset unworn. Recheck both after a disconnect. Release when done.")


def error(code, message):
    return {"error": {"code": code, "message": message}}


def shape(schema):
    """Without the texts. Rewording one must not cut every other checkout off from the scene."""
    if isinstance(schema, dict):
        return {key: shape(value) for key, value in schema.items() if key != "description"}
    return [shape(value) for value in schema] if isinstance(schema, list) else schema


def alike(ours, game):
    return shape(ours["inputSchema"]) == shape(game.get("inputSchema")) and ours["annotations"] == game.get("annotations")


def before(first, second):
    """Whether one revision comes before another, or is the same. Not if this checkout does not know one of them."""
    try:
        return subprocess.run(["git", "-C", HERE, "merge-base", "--is-ancestor", first, second],
                              stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
    except OSError:
        return False    # no git here


def outdated(name, game, build):
    """Which of the three is out of date when a tool is not the game's: this process, which holds the files it was started with
    and has told the client about them, the checkout with those files, or the game."""
    updated = LOADED != [path.read_bytes() for path in FILES]
    try:
        tools = {t["name"]: t for t in json.loads(FILES[1].read_bytes())["tools"]}
    except ValueError:
        tools = {}      # being updated, or in conflict
    restart = "Restart the MCP server wormhole in your client or open a new chat."
    if updated and name in tools and alike(tools[name], game):
        return (f"{name} is out of date in this MCP server process: the client started it before {HERE} was updated. "
                f"The files there now match the game, build {build}. {restart}")
    commit = build.removesuffix("+")    # built with changes on top
    order = before(commit, "HEAD"), before("HEAD", commit)
    if order == (True, False):
        advice = "The game is the older one: run a build of this checkout or a later one (tools/frame.sh run <build>)."
    elif order == (False, True):
        advice = "The checkout is the older one: update it."
    else:
        advice = "Run a build of this checkout (tools/frame.sh run <build>) or open a chat in a checkout of the game's revision."
    return f"{name} differs between the game, build {build}, and the checkout this MCP server runs from, {HERE.parent}. {advice}" \
        + (f" {restart}" if updated or order == (False, True) else "")


def failed(message):
    return {"result": {"isError": True, "content": [{"type": "text", "text": message}]}}


def encode(data):
    return (json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n").encode()


def timed_out(signum, frame):
    raise TimeoutError("Timed out waiting for the Frame or the game's Scene MCP server")


class Scene:
    def __init__(self):
        self.version = None
        self.ssh = None
        self.seen = False
        self.control = False
        self.serial = 0

    def close(self):
        self.seen = False
        self.control = False
        if not self.ssh:
            return ""
        ssh, self.ssh = self.ssh, None
        # A failed flush leaves the bytes in Python's buffer. Popen closes
        # stdin (and tries to flush again) on exit, even with SSH already gone.
        with suppress(BrokenPipeError), ssh:
            ssh.kill()
        with self.diagnostics as log:
            log.seek(0)
            return log.read().decode(errors="replace").strip()[-2000:]

    def send(self, message):
        self.ssh.stdin.write(encode({"jsonrpc": "2.0", **message}))
        self.ssh.stdin.flush()

    def request(self, method, params):
        # Use our own IDs. Godot parses JSON numbers as doubles, and the client's
        # ID may be a large integer or coincide with one of our handshake IDs.
        self.serial += 1
        self.send({"method": method, "params": params, "id": self.serial})
        # A long step/replay must not retain control once the client closes
        # stdin. Watch for hangup even in the middle of an image response.
        poll = select.poll()
        poll.register(self.ssh.stdout, select.POLLIN)
        if self.control or params.get("name") == "take_control":
            poll.register(sys.stdin, 0)
        line = bytearray()
        while not line.endswith(b"\n"):
            if any(fd == sys.stdin.fileno() for fd, _ in poll.poll()):
                raise SystemExit
            data = self.ssh.stdout.read1(262144)
            if not data:
                raise ConnectionError("Scene MCP connection closed")
            line.extend(data)
        reply = json.loads(line)
        if not (isinstance(reply, dict) and reply.get("jsonrpc") == "2.0"
                and reply.get("id") == self.serial
                and ("result" in reply) != ("error" in reply)
                and isinstance(reply.get("result", reply.get("error")), dict)):
            raise ValueError("Invalid Scene MCP response")
        return reply

    def connect(self):
        # A file keeps verbose SSH diagnostics out of the protocol and cannot
        # block the channel while the client is reading two full-size PNGs.
        self.diagnostics = tempfile.TemporaryFile()
        self.ssh = subprocess.Popen([HERE / "frame.sh", "--mcp-transport"],
                                    stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                    stderr=self.diagnostics)
        signal.alarm(10)
        hello = self.request("initialize", {"protocolVersion": self.version, "capabilities": {},
                                            "clientInfo": INFO}).get("result", {})
        if hello.get("protocolVersion") != self.version:
            raise ValueError("Incompatible Scene MCP protocol")
        self.build = str(hello.get("serverInfo", {}).get("version"))
        self.send({"method": "notifications/initialized"})
        listing = self.request("tools/list", {}).get("result", {})
        tools = listing.get("tools")
        if not isinstance(tools, list) or not all(isinstance(t, dict) and isinstance(t.get("name"), str)
                                                  for t in tools):
            raise ValueError("Invalid Scene MCP tool list")
        self.tools = {t["name"]: t for t in tools}

    def call(self, params):
        name = params.get("name")
        if not isinstance(name, str) or name not in TOOLS:
            return error(-32602, "Unknown tool")
        args = params.get("arguments", {})
        if not isinstance(args, dict):
            return error(-32602, "Expected named arguments")
        writing = not TOOLS[name]["annotations"]["readOnlyHint"]
        if name == "take_control" and not self.seen:
            return failed("No live state on this connection. " + CONTROL)
        if writing and name != "take_control" and not self.control:
            return failed("This connection needs take_control first. " + CONTROL)

        # Only the current state can be fetched again after losing an established
        # stream. A frame index may mean something else in the next process, and
        # a command whose reply was lost may already have taken effect.
        live = name == "state" and not args
        retry = live and self.ssh is not None
        while True:
            try:
                if not self.ssh:
                    self.connect()
                tool = self.tools.get(name, {})
                if not alike(TOOLS[name], tool):
                    raise ValueError(outdated(name, tool, self.build))
                # Leave room for setup and cleanup within Codex's 180 s tool timeout.
                signal.alarm(165 if name in ("replay", "step", "save_episode", "play_episode") else 20)
                reply = self.request("tools/call", params)
                if "result" in reply and not reply["result"].get("isError"):
                    if live:
                        self.seen = True
                    if name in ("take_control", "release"):
                        self.control = name == "take_control"
                return reply
            except (OSError, ValueError) as exc:
                signal.alarm(0)
                detail = self.close()
                reason = f"{exc}: {detail}" if detail else str(exc)
                if retry and isinstance(exc, ConnectionError):
                    retry = False
                    continue
                if "open failed: connect failed: Connection refused" in reason:
                    reason += ("\nNo scene server. Retry state once the regular OpenXR game is ready. "
                               "The one-eye --check build has no server.")
                if writing:
                    reason += "\nCommand not repeated. Verify control with state before wearing the headset. " + CONTROL
                return failed(reason)
            finally:
                signal.alarm(0)

    def handle(self, method, params):
        if not isinstance(params, dict):
            return error(-32602, "Expected named parameters")
        if method == "initialize":
            version = params.get("protocolVersion")
            if not isinstance(version, str):
                return error(-32602, "Missing protocolVersion")
            self.close()
            versions = CATALOG["versions"]
            self.version = version if version in versions else versions[0]
            return {"result": {"protocolVersion": self.version, "capabilities": {"tools": {}},
                               "serverInfo": INFO, "instructions": CONTROL}}
        if method == "ping":
            return {"result": {}}
        if method not in ("tools/list", "tools/call"):
            return error(-32601, "Method not found")
        if not self.version:
            return error(-32600, "Initialize first")
        if method == "tools/list":
            return {"result": {"tools": CATALOG["tools"]}}
        return self.call(params)


def respond(scene, line):
    try:
        req = json.loads(line)
    except ValueError:
        return {"id": None, **error(-32700, "Invalid JSON")}
    if not (isinstance(req, dict) and req.get("jsonrpc") == "2.0"
            and isinstance(req.get("method"), str)):
        return {"id": None, **error(-32600, "Invalid request")}
    if "id" not in req:
        return  # Notifications never invoke tools.
    if type(req["id"]) not in (str, int):
        return {"id": None, **error(-32600, "Expected string or integer ID")}
    return {**scene.handle(req["method"], req.get("params", {})), "id": req["id"]}


def main():
    signal.signal(signal.SIGALRM, timed_out)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    scene = Scene()
    try:
        for line in sys.stdin.buffer:
            reply = respond(scene, line)
            if reply:
                sys.stdout.buffer.write(encode({"jsonrpc": "2.0", **reply}))
                sys.stdout.buffer.flush()
    finally:
        scene.close()


if __name__ == "__main__":
    main()
