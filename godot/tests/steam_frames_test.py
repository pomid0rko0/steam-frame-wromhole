"""An overlapping SteamVR history for steam_frames_test.gd. No real OpenVR."""
import ctypes as C
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import steam_frames as vr


def mark(i):
    # Different clock, same varying submission intervals as Godot, with jitter.
    return 40_000_000 + 6944*i + (113*i*i) % 1093 + (17*i) % 23


def must_fail(f, message):
    try:
        f()
    except ValueError as exc:
        assert message in str(exc), exc
    else:
        raise AssertionError(message)


# A different scene takes focus. Fail before reading any of its poses.
client = vr.Compositor.__new__(vr.Compositor)
client.pid = 14
client.totals = C.create_string_buffer(112)
client.stats = lambda buf, n: vr.struct.pack_into("<I", buf, 0, 15)
must_fail(lambda: list(client.sample()), "different process")

history = {i: (mark(i), 1, 0, 0) for i in range(300)}
times = [mark(i) + 71_112 for i in range(16, 272)]
assert vr.align(times, history) == 16
must_fail(lambda: vr.align(times[:60] + times[59:], history), "duplicate")
plain = {i: (6944*i, 1, 0, 0) for i in history}
must_fail(lambda: vr.align([6944*i for i in range(1, 257)], plain), "ambiguous")
# No single mapping works on both sides of the break.
shifted = times[:100] + [-times[101]] + times[102:]
must_fail(lambda: vr.align(shifted, history), "consistent")
# A single loss in a tail does not move the median of a whole passage.
for i in [3, 251]:
    must_fail(lambda: vr.align(times[:i]+times[i+1:], history), "unique submission")
del history[104]
must_fail(lambda: vr.align(times, history), "missing")

# The last event is still in the pipeline when the end packet arrives.
events = {3: (1, 9, 0), 31: (2, 0, 1), 32: (2, 2, 0), 33: (0, 0, 0),
          138: (1, 8, 0), 160: (1, 0, 1), 255: (2, 0, 0)}
ends = iter([*range(30, 256, 32), 255, 272])


def sample():
    end = next(ends)
    return [(1000+i, (mark(i), *events.get(i, (1, 0, 0))))
            for i in range(end-vr.HISTORY, end)]


print("steam_ready", flush=True)
result = vr.read(sys.stdin.buffer, sample)
assert result["first"] == 1000
assert [e[1] for e in result["events"]] == [1031, 1032, 1033, 1160, 1255]
print("steam_frames " + json.dumps(result))
