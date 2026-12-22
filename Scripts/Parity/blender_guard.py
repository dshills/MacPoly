"""End a crashing Blender with the signal number as its exit code.

Without this, macOS shows a crash dialog to whoever is using the machine.
A caller must treat any nonzero exit, including 4, 6, 8, 10 and 11, as failed.
"""
import ctypes

libc = ctypes.CDLL(None)
libc.signal.argtypes = [ctypes.c_int, ctypes.c_void_p]
libc.signal.restype = ctypes.c_void_p
for number in (4, 6, 8, 10, 11):
    libc.signal(number, ctypes.cast(libc._exit, ctypes.c_void_p))
