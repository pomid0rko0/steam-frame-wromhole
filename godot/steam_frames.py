"""Steam Frame only. Read the running game's compositor history, without submitting frames.

The two clocks have different origins. Match the *intervals* between submissions
(Godot frame_post_draw, SteamVR's NewFrameReady), never a display prediction.
Timestamps from Godot are negative during recovery, positive for each tour pose.
"""
import ctypes as C
import itertools
import json
from statistics import median
import struct
import sys
import time

# The arm64 record layout and the function slots below belong to the same OpenVR ABI.
# Compositor_FrameTiming in the C header (oldest frame first in the history)
# https://github.com/ValveSoftware/openvr/blob/89a78f2224fae83a99334ee87609be92daed17f1/headers/openvr_capi.h#L2589-L2618
FRAME = struct.Struct("<6Id16f80xIIf4x")
HISTORY = 128
PACKET = struct.Struct("<32q")   # one atomic write from SteamFrames, well below a pipe buffer


class Compositor:
    def __init__(self, path, pid):
        self.pid = pid
        self.vr = C.CDLL(path)
        error = C.c_int()
        # VRApplication_Background does not start or keep SteamVR running.
        self.vr.VR_InitInternal(C.byref(error), 3)
        if error.value:
            raise RuntimeError(f"OpenVR background client unavailable ({error.value})")
        try:
            self.vr.VR_GetGenericInterface.restype = C.POINTER(C.c_void_p)
            api = self.vr.VR_GetGenericInterface(b"FnTable:IVRCompositor_029", C.byref(error))
            if not api or error.value:
                raise RuntimeError(f"IVRCompositor_029 unavailable ({error.value})")
            # GetFrameTimings and GetCumulativeStats in IVRCompositor_029
            # https://github.com/ValveSoftware/openvr/blob/89a78f2224fae83a99334ee87609be92daed17f1/headers/openvr_capi.h#L3187-L3202
            self.timings = C.CFUNCTYPE(C.c_uint32, C.c_void_p, C.c_uint32)(api[11])
            self.stats = C.CFUNCTYPE(None, C.c_void_p, C.c_uint32)(api[13])
        except Exception:
            self.close()
            raise
        self.buf = C.create_string_buffer(HISTORY * FRAME.size)
        self.totals = C.create_string_buffer(112)  # Compositor_CumulativeStats

    def close(self):
        self.vr.VR_ShutdownInternal()

    def sample(self):
        # Cumulative counters include startup and rate switches. Use them only
        # to verify ownership, never as the tour's counters.
        self.stats(self.totals, len(self.totals))
        if struct.unpack_from("<I", self.totals)[0] != self.pid:
            raise ValueError("the compositor is tracking a different process")
        struct.pack_into("<I", self.buf, 0, FRAME.size)
        n = self.timings(self.buf, HISTORY)
        if not 0 < n <= HISTORY:
            raise ValueError("no SteamVR frame history")
        for i in range(n):
            row = FRAME.unpack_from(self.buf, i * FRAME.size)
            size, index, presents, other_vsync, dropped, flags, base = row[:7]
            if size != FRAME.size:
                raise ValueError("unexpected compositor timing layout")
            ready_us = round(base * 1e6 + row[19] * 1e3)
            # Keep CPU/GPU reasons and motion smoothing. The async bit marks a mode,
            # even on a fresh frame (flag definitions in README.md, «Замер скорости»).
            yield index, (ready_us, presents, dropped, other_vsync, flags & 0x0B)


def align(stamps, history):
    """Only accept one alignment that holds separately across the entire flight."""
    if len(stamps) < 2 or not history:
        raise ValueError("no paired frame history")
    first = min(history)
    if max(history) - first + 1 != len(history) or len(history) < len(stamps):
        raise ValueError(f"missing SteamVR frames: {len(stamps)} draws, {len(history)} records in {first}..{max(history)}")
    if len(history) - len(stamps) > 2 * HISTORY:
        raise ValueError("different numbers of submissions")
    # Both series include the same small variations in the time to submit
    # a frame. These distinguish adjacent frames even at a constant Hz.
    app = [abs(t) for t in stamps]
    vr = [history[first+i][0] for i in range(len(history))]
    # A frame that came too late to be shown can have no ready time at all. These are the very
    # frames to count, so place such a run between its neighbours. Losing a frame on either
    # side still leaves some draw without a unique partner below.
    unseen = [history[first+i][:2] == (0, 0) for i in range(len(history))]
    between = {}    # the real times around such a frame: all that is known of its own
    for lost, group in itertools.groupby(range(len(vr)), key=lambda j: unseen[j]):
        js = list(group)
        if lost and js[0] > 0 and js[-1] + 1 < len(vr):
            before, after = vr[js[0]-1], vr[js[-1]+1]
            if 0 < before < after:
                for k, j in enumerate(js, 1):
                    vr[j] = before + (after - before) * k // (len(js) + 1)
                    between[j] = before, after
    if any(a >= b for a, b in itertools.pairwise(app)):
        raise ValueError("missing or duplicate drawing times")
    # On matching frames the difference between the two clock readings stays
    # nearly constant. Comparing successive differences instead loses a slow
    # slip (even a wrong alignment can have the same usual frame duration).
    def residual(sample, shift):
        delays = [vr[i + shift] - app[i] for i in sample]
        centre = median(delays)
        return median(abs(d - centre) for d in delays)

    offset = None
    # Check each continuous part separately, not only the best fit over a
    # whole tour. A single missing frame must not shift every later location.
    for measured, group in itertools.groupby(range(len(stamps)), key=lambda i: stamps[i] > 0):
        indices = list(group)
        if not measured:
            continue
        if len(indices) < 3:
            raise ValueError("insufficient submission intervals")
        sample = indices[::max(1, len(indices) // 64)]
        errors = [(residual(sample, k), k)
                  for k in range(len(vr) - len(app) + 1)]
        errors.sort()
        if len(errors) < 2 or errors[0][0] >= errors[1][0]:
            raise ValueError("ambiguous submission times")
        best = errors[0][1]
        if offset is not None and best != offset:
            raise ValueError(f"no consistent frame alignment: {offset} to {best} at draw {indices[0]}")
        offset = best
        # A median alone can hide a lost submission near either end. Require
        # every draw to be closer to its proposed partner than to either
        # neighbour. The limit is the midpoint between actual submissions,
        # not a fixed tolerance chosen for a particular refresh rate.
        origin = median(vr[i + best] - app[i] for i in indices)
        for i in indices:
            j = i + best
            if j == 0 or j+1 >= len(vr):
                raise ValueError("incomplete compositor history at the boundary")
            # On resuming a session even a present record can have a zero
            # or backwards ready time. Midpoints require two real neighbours.
            if not 0 < vr[j-1] < vr[j] < vr[j+1]:
                raise ValueError(f"invalid compositor time around frame {first+j}")
            t = app[i] + origin
            low, high = between.get(j, ((vr[j-1] + vr[j]) / 2, (vr[j] + vr[j+1]) / 2))
            if not low < t < high:
                raise ValueError(f"no unique submission for draw {i}, frame {first+j}")
    if offset is None:
        raise ValueError("no measured frames")
    return first + offset


def report(stamps, history):
    start = align(stamps, history)
    events = []
    starts = []
    measured = 0
    for i, t in enumerate(stamps):
        if t < 0:
            continue
        if not i or stamps[i-1] < 0:
            starts.append([measured, start+i])
        _, presents, dropped, other_vsync, flags = history[start+i]
        if flags or (presents, dropped, other_vsync) != (1, 0, 0):
            events.append([measured, start+i, presents, dropped, other_vsync, flags])
        measured += 1
    return dict(first=start, draws=len(stamps), measured=measured, starts=starts, events=events)


def read(source, sample):
    stamps, history = [], {}
    while True:
        packet = source.read(PACKET.size)
        if len(packet) != PACKET.size:
            raise ValueError("interrupted tour")
        batch = PACKET.unpack(packet)
        history.update(sample())
        if 0 in batch:
            stamps.extend(batch[:batch.index(0)])
            # Let the final submitted image leave the compositor's pipeline.
            # Godot continues rendering outside the measured tour.
            time.sleep(0.15)
            history.update(sample())
            return report(stamps, history)
        stamps.extend(batch)


if __name__ == "__main__":
    try:
        comp = Compositor(sys.argv[1], int(sys.argv[2]))
        try:
            print("steam_ready", flush=True)
            result = read(sys.stdin.buffer, comp.sample)
        finally:
            comp.close()
    except Exception as exc:
        result = dict(error=str(exc))
    print("steam_frames " + json.dumps(result, separators=(",", ":")), flush=True)
