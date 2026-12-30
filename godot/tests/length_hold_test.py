"""Tells another process how many instructions its main thread has run, for length_hold_test.gd:
  python3 -IB length_hold_test.py <pid>
The processor counts them as the thread runs. A script of Godot's can't ask the kernel for that count, so this does. It says
"counting", and whether with what the kernel does for that thread, or why it can't. Then it answers each byte it reads with
the count so far, 8 bytes, 0 if the processor does not count or has ever stopped.
"""
import ctypes
import os
import platform
import struct
import sys

# linux/perf_event.h
PERF_EVENT_OPEN = {"x86_64": 298, "aarch64": 241}
HARDWARE, INSTRUCTIONS, SIZE = 0, 1, 112
PINNED = 1 << 2                 # the counter is never lent to another count, or the reads after that are empty
NO_KERNEL, NO_HYPERVISOR = 1 << 5, 1 << 6
CLOSE_ON_EXEC = 8


def opened(pid, leave_out):
    attr = struct.pack("=IIQQQQQ", HARDWARE, SIZE, INSTRUCTIONS, 0, 0, 0, PINNED | NO_HYPERVISOR | leave_out)
    libc = ctypes.CDLL(None, use_errno=True)
    counter = libc.syscall(PERF_EVENT_OPEN[platform.machine()], attr.ljust(SIZE, b"\0"), pid, -1, -1, CLOSE_ON_EXEC)
    if counter < 0:
        raise OSError(ctypes.get_errno(), os.strerror(ctypes.get_errno()))
    return counter


def main(pid):
    try:
        try:
            counter, whose = opened(pid, 0), "with the kernel's"
        except PermissionError:     # kernel.perf_event_paranoid is above 1
            counter, whose = opened(pid, NO_KERNEL), "without the kernel's"
    except OSError as error:
        counter = os.open(os.devnull, os.O_RDONLY)
        print("this machine does not let them be counted:", error.strerror, flush=True)
    else:
        print("counting,", whose, flush=True)
    while os.read(0, 1):
        os.write(1, os.read(counter, 8) or bytes(8))


main(int(sys.argv[1]))
