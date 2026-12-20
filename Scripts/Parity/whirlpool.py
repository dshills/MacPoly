"""Original procedural SPZ model for the Gaussian inspector. Uses only the Python standard library."""
from math import cos, sin, pi, log, sqrt
from pathlib import Path
from random import Random
import gzip
import struct
import sys


def generate():
    rng = Random(8128)
    rand, norm = rng.random, rng.gauss
    points = []

    def add(x, y, z, size, tint, alpha, stretch=1, tilt=0):
        # Incline the disk and warp its two outer edges in opposite directions.
        y += 0.038 * x * (x*x + z*z)
        x, y = 0.9689*x - 0.2474*y, 0.2474*x + 0.9689*y
        points.append(((x, y, z), size, tint, alpha, stretch, tilt))

    def mix(a, b, t):
        return tuple(u+(v-u)*min(1, max(0, t)) for u, v in zip(a, b))

    ice = (0.32, 0.72, 1.12)
    ember = (1.17, 0.55, 0.25)
    cream = (1.21, 1.02, 0.74)
    # A broad translucent stellar disk and a much denser central bulge.
    for i in range(4300):
        r, angle = rand()**0.85, 2*pi*rand()
        add(r*cos(angle), norm(0, 0.025), r*sin(angle), 0.012+rand()*0.024,
            mix(ember, (0.18, 0.23, 0.52), r*3), 0.066*(1.1-r), 1.7, -angle)
    for i in range(12500):
        size = 0.052 if i < 9500 else 0.128
        x, y, z = norm(0, size), norm(0, size*0.49), norm(0, size*0.72)
        r = sqrt(x*x+y*y+z*z)
        add(x, y, z, 0.0009+rand()**3*0.006, mix(cream, ember, (r-0.04)*6), 0.15+0.65*rand())

    # Correlated star-forming knots, dark dust filaments and two faint spur arms.
    for i in range(2100):
        r = 0.046+0.975*rand()
        t = 5.8*log(1+5*r) + pi*(i%2) + 0.3
        strength = min(1, (1.08-r)*3)
        spur = i % 6 == 0
        if spur:
            t += 0.94 + 0.3*sin(4*t)
            strength *= 0.55
        x, z = r*cos(t), r*sin(t)
        lane = norm(0, 0.026) + 0.022*sin(t*12) + 0.012*cos(t*25)
        hot = rand() < 0.115
        color = mix(ember, ice, (r-0.1)*3.8)
        if hot:
            color = (1.13, 0.24, 0.4)
        for j in range(44):
            dust = j < 10
            side = lane + (0.046 if dust else 0) + norm(0, 0.009 if dust else 0.024)
            along = norm(0, 0.012 if hot else 0.042)
            px = x+side*cos(t)-along*sin(t)
            pz = z+side*sin(t)+along*cos(t)
            py = norm(0, 0.009 if dust else 0.014) + 0.009*sin(t*7)
            if dust:
                add(px, py+0.016, pz, rand()*0.006+0.002, (0.047, 0.022, 0.07), 0.55*strength, 1.9, -t-pi/2)
            elif j < 14:
                add(px, py, pz, 0.007+rand()*0.011, color, strength*0.104, 1.8, -t-pi/2)
            else:
                star = mix(color, (1.32, 1.32, 1.32), rand()**3)
                add(px, py, pz, 0.00065+rand()**4*0.0034, star, strength*(0.24+rand()*0.76))
    for i in range(7200):
        r = rand()**0.6*1.17
        a = rand()*2*pi
        add(r*cos(a), norm(0, 0.06), r*sin(a), 0.0008+0.0014*rand(), mix(cream, ice, rand()), rand()*0.8)
    # Diffuse outer corona, bright nuclear cluster and sparse foreground stars.
    for i in range(4900):
        scale = 0.145 if i%2 else 0.017
        x, y, z = norm(0, scale), norm(0, 0.67*scale), norm(0, scale)
        add(x, y, z, 0.001+rand()*scale*0.13, cream, 0.021 if i%2 else 0.47)
    for i in range(5700):
        x, y, z = (norm(0, 2.65) for _ in range(3))
        if abs(y) < 1.5 and abs(x) < 1.5 and abs(z) < 1.6:
            continue
        add(x, y, z, 0.0009+rand()**4*0.0035, mix(cream, ice, rand()), rand()**2*0.8)
    rng.shuffle(points)
    position, opacity, dc, scales, rotation = [bytearray() for _ in range(5)]
    def byte(v):
        return min(255, max(0, round(255*v)))
    for xyz, sigma, color, alpha, axis, angle in points:
        for coordinate in xyz:
            position.extend(round(coordinate*65536).to_bytes(3, "little", signed=True))
        opacity.append(byte(alpha))
        dc.extend(byte(0.5+0.15*(c-0.5)*sqrt(4*pi)) for c in color)
        scales.extend(round(16*(log(s)+10)) for s in [sigma*axis, sigma, sigma])
        rotation.extend((128, byte(0.5+0.5*sin((angle+pi/2)%pi/2-pi/4)), 128))
    print(len(points), "splats")
    header = struct.pack("<4sIIBBBB", b"NGSP", 2, len(points), 0, 16, 0, 0)
    return gzip.compress(header + position + opacity + dc + scales + rotation, mtime=0)


if __name__ == "__main__":
    with Path(sys.argv[1]).open("xb") as out:
        out.write(generate())
