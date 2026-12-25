#!/usr/bin/env python3
"""Compares two builds of the macpoly tool by the time and the picture of path traced scenes.
usage: compare_renders.py OLD NEW OUT SAMPLES RUNS LONG_SAMPLES SCENE...
The builds take turns and the fastest of RUNS counts. Each picture is held against a long render by OLD, and `long` is NEW's long render.
SIZE=1920x1080 changes the size from 480x270."""
import json, os, struct, subprocess, sys, zlib
old, new, out = sys.argv[1:4]
spp, runs, ref = map(int, sys.argv[4:7])
width, height = os.environ.get('SIZE', '480x270').split('x')
os.makedirs(out, exist_ok=True)
env = {k: os.environ[k] for k in ('HOME', 'PATH', 'TMPDIR') if k in os.environ}
def pixels(path):
    """Rows of a PNG with 8 bits per channel, as one list of r, g, b values per pixel, and its size."""
    d = open(path, 'rb').read(); at, z = 8, b''
    while at < len(d):
        n, kind = struct.unpack('>I4s', d[at:at + 8]); body = d[at + 8:at + 8 + n]; at += n + 12
        if kind == b'IHDR': w, h, depth, color, _, _, lace = struct.unpack('>IIBBBBB', body)
        if kind == b'IDAT': z += body
    assert depth == 8 and color in (2, 6) and not lace
    b = 4 if color == 6 else 3; raw = zlib.decompress(z); row = bytearray(w * b); res = []
    for y in range(h):
        s = y * (w * b + 1); f = raw[s]; cur = bytearray(raw[s + 1:s + 1 + w * b])
        for i in range(w * b):
            l = cur[i - b] if i >= b else 0; u = row[i]; c = row[i - b] if i >= b else 0
            if f == 1: cur[i] = (cur[i] + l) & 255
            elif f == 2: cur[i] = (cur[i] + u) & 255
            elif f == 3: cur[i] = (cur[i] + (l + u) // 2) & 255
            elif f == 4:
                p = l + u - c; pa, pb, pc = abs(p - l), abs(p - u), abs(p - c)
                cur[i] = (cur[i] + (l if pa <= pb and pa <= pc else u if pb <= pc else c)) & 255
        res += [(cur[i], cur[i + 1], cur[i + 2]) for i in range(0, w * b, b)]; row = cur
    return res, w, h
def draw(tool, scene, name, tag, n):
    png = f'{out}/{name}-{tag}.png'
    r = subprocess.run([tool, 'render', scene, '--frame', '1', '--engine', 'pathtracer', '--width', width, '--height', height,
                        '--spp', str(n), '--output', png, '--overwrite', '--json'], env=env, capture_output=True, text=True)
    if r.returncode: raise RuntimeError(f'{name} {tag} failed: {r.stdout[-300:]} {r.stderr[-300:]}')
    return json.loads(r.stdout)['result']['elapsedSeconds'], png
def compare(p, q):
    (a, w, h), (b, _, _) = p, q
    n = len(a); ma = sum(map(sum, a)); mb = sum(map(sum, b))
    err = sum((x - y) ** 2 for u, v in zip(a, b) for x, y in zip(u, v)) / (3 * n)
    ga = [sum(v) / 3 for v in a]; gb = [sum(v) / 3 for v in b]; total = k = 0; worst = 1
    for y in range(0, h - 7, 4):
        for x in range(0, w - 7, 4):
            A = [v for j in range(8) for v in ga[(y + j) * w + x:(y + j) * w + x + 8]]
            B = [v for j in range(8) for v in gb[(y + j) * w + x:(y + j) * w + x + 8]]
            u, v = sum(A) / 64, sum(B) / 64
            va = sum(i * i for i in A) / 64 - u * u; vb = sum(i * i for i in B) / 64 - v * v; c = sum(i * j for i, j in zip(A, B)) / 64 - u * v
            s = (2 * u * v + 6.5) * (2 * c + 58.5) / ((u * u + v * v + 6.5) * (va + vb + 58.5)); total += s; k += 1
    return {'mean': round(ma / max(mb, 1), 4), 'rmse': round(err ** .5, 2), 'ssim': round(total / k, 4)}
for scene in sys.argv[7:]:
    name = os.path.basename(scene.rstrip('/')).split('.')[0]
    try:
        truth = pixels(draw(old, scene, name, 'truth', ref)[1]); times = {'old': [], 'new': []}; pic = {}
        for _ in range(runs):
            for tag, tool in (('old', old), ('new', new)):
                t, pic[tag] = draw(tool, scene, name, tag, spp); times[tag].append(t)
        long_s, long_png = draw(new, scene, name, 'long', ref)
        res = {'scene': name, 'old_s': round(min(times['old']), 3), 'new_s': round(min(times['new']), 3)}
        for tag, png in (('old', pic['old']), ('new', pic['new']), ('long', long_png)): res[tag] = compare(pixels(png), truth)
        res['load'] = round(os.getloadavg()[0], 1)
        open(f'{out}/{name}.json', 'w').write(json.dumps(res)); print(json.dumps(res), flush=True)
    except Exception as e: print(name, 'FAILED', e, flush=True)
