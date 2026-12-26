"""Shared by the scenes that show off shattering, forces and particles."""
from kit import *


def odd(i):
    """Uneven numbers from 0 to 1 that are the same on every run."""
    v = sin(i * 78.233 + 1.7) * 43758.5453
    return v - floor(v)


def smooth_line(points, steps=8):
    """A smooth line through these points."""
    out = []
    for i in range(len(points) - 1):
        a, b, c, d = points[max(0, i - 1)], points[i], points[i + 1], points[min(len(points) - 1, i + 2)]
        for k in range(steps):
            t = k / steps
            out.append(tuple(.5 * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - s) * t * t + (3 * q - p - 3 * r + s) * t ** 3) for p, q, r, s in zip(a, b, c, d)))
    return out + [points[-1]]


def centered(w, h, d, bevel=0.0):
    """A box about its own middle, for things that turn."""
    return box(w, h, d, bevel).bend(lambda x, y, z: (x, y - h / 2, z))


def obstacles(s, names, friction=.5):
    """What falling pieces and particles land on."""
    s.tool("object_physics", action="apply", objects=names, kind="obstacle", friction=friction)


def picture_at(s, frame):
    """Take the pictures at a frame where things move."""
    first = s._render
    def render(*args):
        tool, settings = first(*args)
        return tool, {**settings, "frame": frame}
    s._render = render
