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

# Pack the ABI fields independently of the reader. Async alone and
# predicted/throttled frames must not turn into reprojection events.
client.stats = lambda buf, n: vr.struct.pack_into("<I", buf, 0, 14)
client.buf = C.create_string_buffer(192 * vr.HISTORY)


def timings(buf, count):
    for i, flags in enumerate((0x114, 0x05, 0x0e, 3)):
        vr.struct.pack_into("<6Id", buf, i * 192, 192, i, 1, 0, 0, flags, 1.0)
    return 4


client.timings = timings
assert [r[-1] for _, r in client.sample()] == [0, 1, 10, 3]

history = {i: (mark(i), 1, 0, 0, 0) for i in range(300)}
times = [mark(i) + 71_112 for i in range(16, 272)]
assert vr.align(times, history) == 16
# After an MCP pause SteamVR can leave a zero in the record just before
# the first live submission, or give it a later ready time than that draw.
# Neither is a usable lower bound. Keep the same check at the other end.
for i, invalid in ((15, 0), (15, mark(16)), (15, mark(16) + 4278), (272, mark(271))):
    broken = {**history, i: (invalid, 1, 0, 0, 0)}
    must_fail(lambda: vr.align(times, broken), "compositor time")
    assert vr.align(times[1:-1], broken) == 17
# A frame nobody saw may come without a ready time, alone or in a row. The rest still matches,
# and a lost submission right beside it is still noticed.
for lost in ([120], [120, 121], [17], [270]):
    unseen = {**history, **{i: (0, 0, 0, 0, 0) for i in lost}}
    assert vr.align(times, unseen) == 16
    j = lost[0] - 16
    must_fail(lambda: vr.align(times[:j+3]+times[j+4:] if j < 128 else times[:j-4]+times[j-3:], unseen), "unique submission")
# Such a frame was often submitted much too late, right before the next one.
for lost, late in (([120], 6000), ([120, 121], 5000)):
    unseen = {**history, **{i: (0, 0, 0, 0, 0) for i in lost}}
    slow = [t + late * (i + 16 in lost) for i, t in enumerate(times)]
    assert vr.align(slow, unseen) == 16
    must_fail(lambda: vr.align(slow, history), "unique submission")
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
    flags = {31: 1, 32: 2, 44: 8, 45: 3}
    # 33 was never shown and has no ready time
    return [(1000+i, (0 if i == 33 else mark(i), *events.get(i, (1, 0, 0)), flags.get(i, 0)))
            for i in range(end-vr.HISTORY, end)]


print("steam_ready", flush=True)
result = vr.read(sys.stdin.buffer, sample)
assert result["first"] == 1000
assert [e[1] for e in result["events"]] == [1031, 1032, 1033, 1044, 1045, 1160, 1255]
print("steam_frames " + json.dumps(result))
