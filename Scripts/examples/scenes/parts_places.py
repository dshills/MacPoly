"""Places with real surfaces: MacPoly's own materials at the size a scene needs, and pictures drawn from shapes.

The materials in the asset library are drawn by arithmetic (Sources/PolyGeometry/src/pg_synth*.cpp), 2048 pixels wide.
That is too much for an example of at most 10 MB, so the same code draws them smaller here."""
import ctypes
import hashlib
import struct
import subprocess
import zlib

from core import ROOT
from kit import *

SYNTH = ROOT / "Sources/PolyGeometry"
CACHE = ROOT / ".build/example-pictures"


class _Info(ctypes.Structure):
    _fields_ = [("name", ctypes.c_char_p), ("size", ctypes.c_double), ("placement", ctypes.c_uint32), ("count", ctypes.c_uint32), ("along", ctypes.c_uint32)]


class _Bytes(ctypes.Structure):
    _fields_ = [("data", ctypes.POINTER(ctypes.c_uint8)), ("size", ctypes.c_size_t)]


def _digest(*parts):
    return hashlib.sha256("|".join(map(str, parts)).encode()).hexdigest()[:16]


_library = None


def _kernel():
    """The drawing code, compiled once for each state of its sources."""
    global _library
    if _library is None:
        sources = sorted((SYNTH / "src").glob("pg_synth*.cpp")) + [SYNTH / "src/pg_jpeg.cpp"]
        state = _digest(*(f.read_text() for f in [*sources, *sorted((SYNTH / "src").glob("pg_synth*.hpp"))]))
        CACHE.mkdir(parents=True, exist_ok=True)
        built = CACHE / f"synth-{state}.dylib"
        if not built.exists():
            part = built.with_suffix(".part")
            subprocess.run(["/usr/bin/xcrun", "clang++", "-O2", "-std=c++20", "-dynamiclib", "-I", str(SYNTH / "include"), "-I", str(SYNTH / "src"),
                            *map(str, sources), "-o", str(part)], check=True)
            part.rename(built)
        _library = ctypes.CDLL(str(built))
        _library.pg_synth_count.restype = ctypes.c_uint32
        _library.pg_jpeg_write.argtypes = [ctypes.c_char_p, ctypes.c_uint32, ctypes.c_uint32, ctypes.c_float, ctypes.POINTER(_Bytes)]
        _library.state = state
    return _library


def surface(kind, pixels, quality=86):
    """The three pictures of one of MacPoly's materials as JPEG files, and how they lie on a surface: (color, finish, relief), info."""
    kernel, info = _kernel(), _Info()
    for index in range(kernel.pg_synth_count()):
        kernel.pg_synth_info(index, ctypes.byref(info))
        if info.name.decode() == kind:
            break
    else:
        raise ValueError(f"no material is called {kind}")
    files = [CACHE / f"{kind}-{pixels}-{part}-{_digest(kernel.state, quality)}.jpg" for part in ("color", "finish", "relief")]
    if not all(f.exists() for f in files):
        pictures = [ctypes.create_string_buffer(pixels * pixels * 4) for _ in files]
        if kernel.pg_synth_make(index, pixels, *pictures):
            raise RuntimeError(f"{kind} could not be drawn")
        for file, picture in zip(files, pictures):
            made = _Bytes()
            if kernel.pg_jpeg_write(picture, pixels, pixels, quality, ctypes.byref(made)):
                raise RuntimeError(f"{file.name} could not be written")
            file.write_bytes(ctypes.string_at(made.data, made.size))
    return files, info


def real(s, name, kind, pixels=1024, tint=(1, 1, 1), rough=1.0, relief=1.0, size=None, matte=None, **more):
    """One of MacPoly's own materials at its true size. Several materials can share the same pictures in other tints.
    With `matte` it has that roughness everywhere, for polished stone that has weathered."""
    files, info = surface(kind, pixels)
    s.material(name, tint, *((rough, 1) if matte is None else (matte, 0)), **more)
    drawn = s.__dict__.setdefault("drawn", set())
    for file, part, channel in zip(files, ("Color", "Finish", "Relief"), ("baseColor", "metallicRoughness", "normal")):
        if matte is not None and part == "Finish": continue
        title = f"{kind} {part}"
        if title not in drawn:
            s.tool("image_add", name=title, path=str(file))
            drawn.add(title)
        texture(s, name, title, channel)
    if relief != 1:
        s.tool("build_steps", label="Look", steps=[{"op": "material.set", "materialID": name, "settings": {"normalScale": relief}}])
    s.tool("material_real_size", material=name, action="set", meters=size or round(info.size, 4), spread=["repeat", "scatter", "boards", "rows"][info.placement],
           count=max(1, info.count), along=max(1, info.along))
    return name


def texture(s, material, picture, channel="baseColor", wrap="repeat"):
    s.tool("build_steps", label="Look", steps=[{"op": "material.texture", "materialID": material, "channel": channel, "imageID": picture, "settings": {"wrap": wrap}}])


def painted(s, name, width, height, color, alpha=False):
    """A picture from a function of (u, v), both from 0 to 1 and v from the top. Colors are linear."""
    rows = [bytearray() for _ in range(height)]
    for y, row in enumerate(rows):
        for x in range(width):
            c = color((x + .5) / width, (y + .5) / height)
            row += bytes(_srgb(v) for v in c[:3])
            if alpha: row.append(round(255 * clamp(c[3])))
    return _picture(s, name, width, height, rows, alpha)


def _srgb(v):
    v = clamp(v)
    return round(255 * (12.92 * v if v <= .0031308 else 1.055 * v ** (1 / 2.4) - .055))


def _picture(s, name, width, height, rows, alpha=False):
    def part(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    # Each row holds the difference to the row above, which packs far better.
    packed, before = bytearray(), bytes(len(rows[0]))
    for row in rows:
        packed.append(2)
        packed += bytes((a - b) & 255 for a, b in zip(row, before))
        before = row
    CACHE.mkdir(parents=True, exist_ok=True)
    file = CACHE / f"{s.name}-{name.replace(' ', '-')}.png"
    file.write_bytes(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6 if alpha else 2, 0, 0, 0))
                     + part(b"IDAT", zlib.compress(bytes(packed), 9)) + part(b"IEND", b""))
    s.tool("image_add", name=name, path=str(file))
    return name


class Pen:
    """Fills shapes in two colors with smooth edges. x runs around from 0 to `wide`, y runs up from 0 to `high`, in meters."""

    def __init__(self, width, height, wide, high):
        self.width, self.height, self.wide, self.high = width, height, wide, high
        self.lines = [bytearray(width * 2) for _ in range(height * 4)]  # 2 x 4 points for each pixel

    def fill(self, *outlines, value=1):
        """Shapes given as lists of points. Where outlines lie inside each other they cut holes."""
        across, up = 2 * self.width / self.wide, 4 * self.height / self.high
        edges = []
        for outline in outlines:
            points = [(x * across, (self.high - y) * up) for x, y in outline]
            edges += [(a, b) if a[1] < b[1] else (b, a) for a, b in zip(points, points[1:] + points[:1]) if a[1] != b[1]]
        if not edges: return
        first, last = floor(min(a[1] for a, _ in edges)), floor(max(b[1] for _, b in edges))
        for y in range(max(0, first), min(len(self.lines) - 1, last) + 1):
            level = y + .5
            hits = sorted(a[0] + (b[0] - a[0]) * (level - a[1]) / (b[1] - a[1]) for a, b in edges if a[1] <= level < b[1])
            line, n = self.lines[y], self.width * 2
            for start, end in zip(hits[::2], hits[1::2]):
                i, j = round(start), round(end)
                # Shapes may reach around the back.
                for shift in (-n, 0, n):
                    from_, to = max(0, i + shift), min(n, j + shift)
                    if to > from_: line[from_:to] = bytes([value]) * (to - from_)

    def stroke(self, points, width, value=1, closed=False):
        """A line of even or changing width. `width` is one number or one for each point."""
        if closed: points = points + points[:1]
        widths = width if isinstance(width, (list, tuple)) else [width] * len(points)
        for (a, b), (v, w) in zip(zip(points, points[1:]), zip(widths, widths[1:])):
            dx, dy = b[0] - a[0], b[1] - a[1]
            far = hypot(dx, dy) or 1
            nx, ny = -dy / far / 2, dx / far / 2
            self.fill([(a[0] + nx * v, a[1] + ny * v), (b[0] + nx * w, b[1] + ny * w), (b[0] - nx * w, b[1] - ny * w), (a[0] - nx * v, a[1] - ny * v)], value=value)
            self.dot(a, v / 2, value)
        self.dot(points[-1], widths[-1] / 2, value)

    def dot(self, at, radius, value=1, sides=20):
        self.fill([(at[0] + radius * cos(tau * k / sides), at[1] + radius * sin(tau * k / sides)) for k in range(sides)], value=value)

    def picture(self, s, name, ground, paint):
        """Saves it with `paint` over `ground`, both linear colors."""
        shades = [bytes(_srgb(v) for v in mix(ground, paint, k / 8)) for k in range(9)]
        rows = []
        for y in range(self.height):
            a, b, c, d = self.lines[y * 4:y * 4 + 4]
            total = [sum(v) for v in zip(a, b, c, d)]
            rows.append(bytearray(b"".join([shades[total[x] + total[x + 1]] for x in range(0, len(total), 2)])))
        return _picture(s, name, self.width, self.height, rows)
