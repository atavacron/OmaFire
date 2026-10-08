"""Print the events libinput itself produces for one evdev node (no compositor needed).

    python3 li-events.py /dev/input/event3 60
"""
import ctypes, ctypes.util, os, select, struct, sys, time

li = ctypes.CDLL(ctypes.util.find_library("input") or "libinput.so.10")
libc = ctypes.CDLL(None, use_errno=True)

OPEN = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_void_p)
CLOSE = ctypes.CFUNCTYPE(None, ctypes.c_int, ctypes.c_void_p)
LOG = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_void_p)


class Iface(ctypes.Structure):
    _fields_ = [("open_restricted", OPEN), ("close_restricted", CLOSE)]


def _open(path, flags, _):
    fd = libc.open(path, flags)
    return fd if fd >= 0 else -ctypes.get_errno()


def _close(fd, _):
    os.close(fd)


iface = Iface(OPEN(_open), CLOSE(_close))
for name, res, args in (
    ("libinput_path_create_context", ctypes.c_void_p, [ctypes.POINTER(Iface), ctypes.c_void_p]),
    ("libinput_path_add_device", ctypes.c_void_p, [ctypes.c_void_p, ctypes.c_char_p]),
    ("libinput_get_fd", ctypes.c_int, [ctypes.c_void_p]),
    ("libinput_dispatch", ctypes.c_int, [ctypes.c_void_p]),
    ("libinput_get_event", ctypes.c_void_p, [ctypes.c_void_p]),
    ("libinput_event_get_type", ctypes.c_int, [ctypes.c_void_p]),
    ("libinput_event_destroy", None, [ctypes.c_void_p]),
    ("libinput_event_get_tablet_tool_event", ctypes.c_void_p, [ctypes.c_void_p]),
    ("libinput_event_tablet_tool_get_x_transformed", ctypes.c_double, [ctypes.c_void_p, ctypes.c_uint32]),
    ("libinput_event_tablet_tool_get_y_transformed", ctypes.c_double, [ctypes.c_void_p, ctypes.c_uint32]),
    ("libinput_event_tablet_tool_get_proximity_state", ctypes.c_int, [ctypes.c_void_p]),
    ("libinput_event_tablet_tool_get_tip_state", ctypes.c_int, [ctypes.c_void_p]),
    ("libinput_log_set_priority", None, [ctypes.c_void_p, ctypes.c_int]),
    ("libinput_event_tablet_tool_get_x", ctypes.c_double, [ctypes.c_void_p]),
    ("libinput_event_tablet_tool_get_y", ctypes.c_double, [ctypes.c_void_p]),
):
    f = getattr(li, name)
    f.restype, f.argtypes = res, args

ctx = li.libinput_path_create_context(ctypes.byref(iface), None)
li.libinput_log_set_priority(ctx, 10)  # debug, printed to stderr by the default handler
if not li.libinput_path_add_device(ctx, sys.argv[1].encode()):
    sys.exit(f"libinput refused {sys.argv[1]}")

NAMES = {1: "DEVICE_ADDED", 2: "DEVICE_REMOVED", 600: "TOOL_AXIS", 601: "TOOL_PROXIMITY",
         602: "TOOL_TIP", 603: "TOOL_BUTTON", 400: "POINTER_MOTION", 402: "POINTER_ABS",
         403: "POINTER_BUTTON", 500: "TOUCH_DOWN"}
counts, shown = {}, 0
fd = li.libinput_get_fd(ctx)
raw = os.open(sys.argv[1], os.O_RDONLY | os.O_NONBLOCK)
rng = {0: [None, None], 1: [None, None]}
end = time.time() + float(sys.argv[2])
while time.time() < end:
    select.select([fd, raw], [], [], 0.5)
    try:
        data = os.read(raw, 24 * 256)
    except BlockingIOError:
        data = b""
    for i in range(0, len(data) - 23, 24):
        _, _, t, c, v = struct.unpack("qqHHi", data[i:i + 24])
        if t == 3 and c in rng:
            lo, hi = rng[c]
            rng[c] = [v if lo is None else min(lo, v), v if hi is None else max(hi, v)]
    li.libinput_dispatch(ctx)
    while ev := li.libinput_get_event(ctx):
        t = li.libinput_event_get_type(ev)
        n = NAMES.get(t, str(t))
        counts[n] = counts.get(n, 0) + 1
        if t >= 600 and t <= 603 and shown < 12:
            te = li.libinput_event_get_tablet_tool_event(ev)
            print(n, f"x={li.libinput_event_tablet_tool_get_x_transformed(te, 2000):.0f}",
                  f"y={li.libinput_event_tablet_tool_get_y_transformed(te, 1200):.0f}",
                  f"prox={li.libinput_event_tablet_tool_get_proximity_state(te)}",
                  f"tip={li.libinput_event_tablet_tool_get_tip_state(te)}",
                  f"mm=({li.libinput_event_tablet_tool_get_x(te):.1f},{li.libinput_event_tablet_tool_get_y(te):.1f})",
                  flush=True)
            shown += 1
        li.libinput_event_destroy(ev)
print("counts:", counts, "raw ABS_X range:", rng[0], "raw ABS_Y range:", rng[1])
