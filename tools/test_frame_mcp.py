"""Run tools/frame.sh mcp as a client would. Only SSH and the game are stand-ins."""
from contextlib import contextmanager
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
CATALOG = json.loads((HERE / "mcp_catalog.json").read_text())
GAME = Path("game")
EVENTS = Path("events")
CHECKOUT = Path("checkout")    # which the client's server runs from: its own, so that it can be updated meanwhile


def ssh():
    def record(event):
        with EVENTS.open("a") as out:
            print(event, file=out)

    assert sys.argv[-1] == "test.invalid"
    if sys.argv[1] == "-G":
        record("resolve")
        print("hostname test.invalid\nport 22")
        return
    assert sys.argv[-4:] == ["-W", "127.0.0.1:47653", "--", "test.invalid"]
    build = GAME.read_text()
    record("connect " + build)
    if build in ("key", "offline"):
        print("Host key verification failed." if build == "key" else
              "channel 0: open failed: connect failed: Connection refused", file=sys.stderr)
        sys.exit(255)

    controlled = False
    initialized = False
    for line in sys.stdin:
        if GAME.read_text() != build:
            return  # The old SSH process still existed at the time of the request.
        req = json.loads(line)
        method = req["method"]
        if method == "initialize":
            version = req["params"]["protocolVersion"]
            assert version in CATALOG["versions"]
            result = {"protocolVersion": version, "serverInfo": {"name": "Wormhole VR", "version": build.partition(" ")[0]},
                      "capabilities": {"tools": {}}}
        elif method == "notifications/initialized":
            initialized = True
            continue
        elif method == "tools/list":
            assert initialized
            result = {"tools": CATALOG["tools"] if build != "broken" else [None]}
            if build == "old":
                next(t for t in result["tools"] if t["name"] == "state")["inputSchema"] = {}
            if build.endswith(" with a new parameter"):
                parameter(next(t for t in result["tools"] if t["name"] == "state"))
            if build == "reworded":
                next(t for t in result["tools"] if t["name"] == "state")["inputSchema"]["properties"]["frame"]["description"] = "?"
        else:
            assert initialized and method == "tools/call"
            name = req["params"]["name"]
            record(build + " " + name)
            if name == "take_control":
                controlled = True
            elif name == "release":
                controlled = False
            if build == "drop" and name == "step":
                return  # Command executed. No reply reached the client.
            if build == "busy" and name == "step":
                sys.stdin.read()  # A long step. No answer before the client closes.
                return
            if name in ("step", "replay", "save_episode", "play_episode"):
                assert controlled
            result = {"content": [{"type": "text", "text": json.dumps({"build": build, "controlled": controlled})}]}
            if name == "eyes":
                result["content"].extend([{"type": "image", "mimeType": "image/png",
                                           "data": "A" * 200000}] * 2)
        finished = build == "finished" and method == "tools/call"
        if finished:
            os.close(0)  # Next write will fail even if the SSH process has not exited.
        print(json.dumps({"jsonrpc": "2.0", "id": req["id"], "result": result}), flush=True)
        if finished:
            return


def parameter(tool):
    tool["inputSchema"]["properties"]["new"] = {"type": "boolean", "description": "?"}


@contextmanager
def client():
    env = dict(os.environ, PATH=f"{Path.cwd()}:{os.environ['PATH']}", WH_FRAME="test.invalid")
    with subprocess.Popen([CHECKOUT / "tools" / "frame.sh", "mcp"], env=env, text=True,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        def request(method, params=None, notify=False, wait=True):
            nonlocal serial
            serial += 1
            id_ = str(serial) if serial % 2 else serial
            msg = {"jsonrpc": "2.0", "method": method, "params": params or {}}
            if not notify:
                msg["id"] = id_
            print(json.dumps(msg), file=process.stdin, flush=True)
            if wait and not notify:
                reply = json.loads(process.stdout.readline())
                assert reply["jsonrpc"] == "2.0" and reply["id"] == id_, reply
                return reply

        serial = 2 ** 54
        try:
            yield request
        finally:
            process.stdin.close()
            try:
                assert process.wait(timeout=3) == 0
            except subprocess.TimeoutExpired:
                process.terminate()
                raise
            assert not process.stdout.read()


def exercise(request):
    def call(name, **args):
        return request("tools/call", {"name": name, "arguments": args})["result"]

    def failure(name, text):
        result = call(name)
        assert result["isError"] and text in result["content"][0]["text"], result

    def data(name, **args):
        result = call(name, **args)
        assert not result.get("isError"), result
        return json.loads(result["content"][0]["text"])

    def state(build, controlled=False):
        reply = data("state")
        assert reply == {"build": build, "controlled": controlled}, reply

    def discover():
        version = CATALOG["versions"][-1]
        assert request("initialize", {"protocolVersion": version})["result"]["protocolVersion"] == version
        request("notifications/initialized", notify=True)
        assert request("tools/list")["result"]["tools"] == CATALOG["tools"]
        assert request("ping")["result"] == {}

    GAME.write_text("offline")
    assert request("tools/list")["error"]["code"] == -32600
    assert request("server/discover")["error"]["code"] == -32601
    discover()
    request("tools/call", {"name": "take_control"}, notify=True)
    assert request("tools/call", {"name": "unknown"})["error"]["code"] == -32602
    failure("take_control", "permission")
    assert not EVENTS.exists()
    failure("state", "--check")
    GAME.write_text("key")
    failure("state", "Host key verification failed")
    assert EVENTS.read_text().splitlines() == ["resolve", "connect offline", "resolve", "connect key"]
    GAME.write_text("broken")
    failure("state", "Invalid Scene MCP tool list")
    GAME.write_text("old")
    failure("state", "differs between the game, build old, and the checkout")
    assert "old state" not in EVENTS.read_text()
    GAME.write_text("reworded")
    state("reworded")

    GAME.write_text("finished")
    state("finished")
    GAME.write_text("one")
    state("one")
    assert len(call("eyes")["content"][2]["data"]) == 200000
    call("take_control")
    state("one", True)
    GAME.write_text("drop")
    state("drop")
    failure("step", "take_control")
    call("take_control")
    failure("step", "not repeated")
    failure("take_control", "permission")
    failure("release", "take_control")
    assert EVENTS.read_text().splitlines().count("connect drop") == 1

    GAME.write_text("two")
    assert data("state", frame=1)["build"] == "two"
    failure("take_control", "permission")  # A historical frame cannot authorize takeover.
    state("two")
    for tool in ("replay", "save_episode", "play_episode"):
        failure(tool, "take_control")
    call("take_control")
    call("step")
    call("save_episode", first=2, last=3)
    call("play_episode", episode="0" * 64, mode="simulate")
    call("release")
    failure("play_episode", "take_control")
    state("two")
    call("take_control")
    discover()  # A new client handshake must also drop any previous control.
    failure("take_control", "permission")
    state("two")
    events = EVENTS.read_text().splitlines()
    assert [s for s in events if s.endswith(" step")] == ["drop step", "two step"], events
    assert events.count("connect one") == 1 and events.count("connect two") == 2, events
    assert "two replay" not in events
    assert events.count("two save_episode") == events.count("two play_episode") == 1

    GAME.write_text("busy")
    state("busy")
    assert data("take_control")["controlled"]
    request("tools/call", {"name": "step"}, wait=False)
    deadline = time.monotonic() + 3
    while "busy step" not in EVENTS.read_text():
        assert time.monotonic() < deadline, "step never reached the game"
        time.sleep(0.01)


def git(*args):
    subprocess.run(["git", "-C", CHECKOUT, "-c", "user.name=test", "-c", "user.email=test@test.invalid",
                    "-c", "commit.gpgsign=false", *args], check=True)


def refuse(request):
    """When the game's tool is another, say which of the three is out of date: the game, the checkout or only this process."""
    def refusal(build):
        GAME.write_text(build + " with a new parameter")
        result = request("tools/call", {"name": "state"})["result"]
        assert result["isError"], result
        text = result["content"][0]["text"]
        assert f"build {build}" in text and str(CHECKOUT.resolve()) in text, text
        return text

    request("initialize", {"protocolVersion": CATALOG["versions"][0]})
    for build, advice in {"earlier": "The game is the older one", "earlier+": "The game is the older one",
                          "later": "The checkout is the older one", "aside": "in a checkout of the game's revision",
                          "same+": "in a checkout of the game's revision", "unknown": "in a checkout of the game's revision"}.items():
        text = refusal(build)
        assert advice in text and "process" not in text, text
        assert ("Restart" in text) == (build == "later"), text
    # The files changed since, but not to the game's.
    (CHECKOUT / "tools" / "mcp_catalog.json").write_text("<<<<<<<")
    text = refusal("earlier")
    assert "The game is the older one" in text and "Restart the MCP server" in text, text
    updated = json.loads(json.dumps(CATALOG))
    parameter(next(t for t in updated["tools"] if t["name"] == "state"))
    (CHECKOUT / "tools" / "mcp_catalog.json").write_text(json.dumps(updated))
    text = refusal("later")
    assert "in this MCP server process" in text and "Restart the MCP server" in text and "older" not in text, text


if __name__ == "__main__":
    if len(sys.argv) > 1:
        ssh()
    else:
        with tempfile.TemporaryDirectory() as tmp:
            os.chdir(tmp)
            script = Path("ssh")
            script.write_text(f'#!/usr/bin/env bash\nexec "{sys.executable}" "{Path(__file__).resolve()}" "$@"\n')
            script.chmod(0o755)
            (CHECKOUT / "tools").mkdir(parents=True)
            for name in ("frame.sh", "frame_mcp.py", "mcp_catalog.json"):
                shutil.copy(HERE / name, CHECKOUT / "tools")
            git("init", "-q")
            for name in ("earlier", "same", "later"):
                git("commit", "-q", "--allow-empty", "-m", name)
                git("tag", name)
            git("checkout", "-q", "--orphan", "other")
            git("commit", "-q", "--allow-empty", "-m", "aside")
            git("tag", "aside")
            git("checkout", "-q", "same")
            with client() as rpc:
                exercise(rpc)
            with client() as rpc:
                refuse(rpc)
        print("PASS offline MCP discovery, late start, reconnect, control lifetime and what is out of date")
