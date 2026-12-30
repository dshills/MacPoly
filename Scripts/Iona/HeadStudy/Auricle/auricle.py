"""Two-view rim fitting on the four Head II portraits. Coordinates in mm.

Use the same camera and expression for each photograph/render comparison.
The drawings are prior-constrained estimates. The photographs do not carry
true dimensions or any reliable information about the hidden ear.
"""
from functools import lru_cache
import json
from pathlib import Path
import sys

import cv2
import numpy as np
from scipy.interpolate import LinearNDInterpolator, PchipInterpolator
from scipy.ndimage import gaussian_filter, gaussian_filter1d, map_coordinates
from scipy.optimize import differential_evolution
from scipy.spatial.transform import Rotation

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'Outline'))
from fit import ease, lobe_edge, median, outline, verify


HEAD = (437, 344, 3)
EAR = (69, 108, 3)
STARTS = (159517, 166969)
SURFACE = 437 * 344
COUNT = 69 * 108


def read(path):
    return {a: {k: np.array(v) for k, v in json.loads(d).items()}
            for a, d in (line.split(" ", 1) for line in Path(path).read_text().splitlines())}


def alignment(m, profile):
    eyes = (m['lp'][0], m['rp'][0])
    anchor = max(eyes, key=lambda p: p[0]) if profile else np.mean(eyes, axis=0)
    return anchor, (m['edge'][:, 1].max() - anchor[1]) / 108


@lru_cache(maxsize=4)
def cameras(root, name):
    with (root / 'Projects' / (name + '.macpoly') / 'scene.json').open() as file:
        objects = json.load(file)['objects']
    return {o['name']: o for o in objects if o['name'] in ('Profile', 'Front')}


def projection(camera, landmarks, profile, positions):
    c = camera['camera']
    tr = camera['transform']
    relative = positions - np.array(tr['translation']) * 1000
    q = relative @ Rotation.from_quat(tr['rotation']).as_matrix()
    width = 600 if profile else 768
    focal = width * c['focalLengthMM'] / c['sensorWidthMM']
    shift = [.5 - c['optics']['shiftX'], 2/3 + c['optics']['shiftY']]
    uv = q[..., :2] / (-q[..., 2:]) * [focal, -focal] + np.array(shift) * width
    origin, scale = alignment(landmarks, profile)
    return (uv - origin) / scale


def warp(points, params):
    x, y, width, height, slope = params
    center = np.array([104, 24])
    q = (points - center) * [width, height] + [x, y] + center
    q[:, 0] += slope * (q[:, 1] - center[1])
    return q


def rim_fit(path, marks, arc, reference):
    """Detect the signed light-to-dark transition at the back of the helix.

    Fit the rendered edge too. The apparent boundary is displaced from the
    physical edge by lighting, overlying hair and the camera projection.
    """
    origin, scale = alignment(marks, True)
    direction = np.gradient(arc, axis=0)[:, ::-1] * [1, -1]
    direction /= np.linalg.norm(direction, axis=1)[:, None]
    gray = cv2.imread(str(path)).astype(float).mean(2)
    dy, dx = np.gradient(gaussian_filter(gray, 1.2 * scale))

    def score(params):
        v = (origin + warp(arc, params) * scale)[:, ::-1].T
        contrast = -sum(map_coordinates(c, v, order=1, mode='nearest') * scale * d
                        for c, d in zip((dx, dy), direction.T))
        x, y, width, height, slope = params
        prior = np.linalg.norm([x/12, y/9, (height-.95)/.14, (width-1.03)/.21, slope/.2])
        return -np.mean(np.tanh(contrast / (16 if reference else 7))) + .044 * prior**2

    bounds = [(-17, 17), (-12, 12), (.75, 1.38), (.73, 1.20), (-.18, .18)]
    result = differential_evolution(score, bounds, seed=3581, popsize=10, maxiter=56, tol=.003)
    if not np.isfinite(result.fun) or result.fun > -.30:
        raise ValueError(f"No reliable ear rim for {path}")
    print(path.name, "rim cost", round(result.fun, 3), np.round(result.x, 3))
    return result.x


def jawfield(points, down, gap):
    """Keep the ridge of the mandible distinct under the cheek."""
    grid = points[:SURFACE].reshape(HEAD)
    x, y, z = grid.transpose(2, 0, 1)
    row = np.arange(HEAD[0])[:, None]
    gap = gaussian_filter1d(gap, 4)
    angle = np.clip(median(gap, 59, 73), -1.45, 1.9)
    jaw = np.clip(median(gap, 76, 91), -2.4, 3.8)
    end = np.clip(median(gap, 94, 100), -2.4, 4)
    mask = ease((abs(x)-13)/32) * ease((405-row)/47)
    # Soften the lateral step into the chin and fade out before the neck.
    width = PchipInterpolator([22, 38, 60, 70, 86, 99, 108, 128],
                              [0, 0, angle*.75, angle, jaw, end*.86, end*.52, 0])
    change = np.zeros_like(points)
    view = change[:SURFACE].reshape(HEAD)
    base = width(np.clip(down, 22, 128)) * mask * ease((z+23)/34)
    side = ease((z-8)/38) * ease((abs(x)-29)/15) * ease((down-15)/17) * ease((360-row)/30)
    arch = np.exp(-((down-33)/24)**2) * np.clip(gap[27+72]*.54 + .9, .35, 1.65)
    flow = np.exp(-((down-63)/23)**2) * (.84 + angle*.22)
    view[:, :, 0] = np.sign(x) * (base + side * (arch + flow))
    view[:, :, 2] = side * arch * .75

    chin = grid[360:376, 172, 1].min()
    angle_y = points[STARTS[0]:STARTS[1], 1].min() - 15.5
    line = angle_y + (chin+7-angle_y) * np.clip((z+11)/87, 0, 1)
    h = y - line
    zone = (ease((abs(x)-9)/26) * ease((z+20)/25) * ease((83-z)/17)
            * ease((403-row)/22) * ease((row-245)/47))
    edge = 1.12 * zone * (np.exp(-((h-3)/12)**2) - 1.28*np.exp(-((h+11)/15)**2))
    view[:, :, 0] += np.sign(x) * edge * ease((88-z)/47)
    view[:, :, 2] += edge * .72 * ease((z+13)/66)
    view[:, :, 1] -= .98 * ease((z+21)/34) * zone * np.exp(-(h/10)**2)
    # The jaw line must recede smoothly towards the chin. Limit any extra
    # flare of the lower cheek where the original silhouette is already wide.
    demand = np.interp(down, np.arange(len(gap))-27, gap)
    taper = ease((down-49)/15) * ease((99-down)/13) * ease((abs(x)-32)/20)
    side_limit = np.clip(.66*demand, -.42, 2.6)
    view[:, :, 0] *= 1 - .74*taper
    view[:, :, 0] += .74*taper*np.sign(x)*side_limit*ease((z+23)/34)*mask
    return change


def temple(points, sign):
    skin = points[:SURFACE].reshape(HEAD)[79:315].reshape(-1, 3)
    skin = skin[sign * skin[:, 0] > 42]
    return LinearNDInterpolator(skin[:, 1:], skin[:, 0] * sign)


def sculpt(ear, sign, surface, post, target, current, ref, old):
    delta = target - current
    tx, ty = np.clip(delta[:2]*.86, [-9, -3], [7, 5])
    sz, sy = np.clip(target[2:4]/current[2:4], [.87, .82], [1.23, 1.1])
    shear = np.clip(delta[4], -.12, .12)
    lower = np.clip(lobe_edge(ref) - lobe_edge(old), -4, 6)

    x, y, z = ear.transpose(2, 0, 1)
    cy, cz = (y.max()+y.min())*.5, (z.max()+z.min())*.5
    down = (cy-y)*2/np.ptp(y)
    around = (cz-z)*2/np.ptp(z)
    depth = sign*x - surface(ear[:, :, 1:])
    bottom = ease((down-.07)/.86)
    new = ear.copy()
    new[:, :, 2] -= tx + (sz-1)*(cz-z)*.82 + shear*(cy-y)
    new[:, :, 1] -= (ty + (sy-1)*(cy-y)) * (1-.67*bottom) + .67*lower*bottom

    # Follow the underlying temple, independently of the Jaw and pinna weight.
    yz = new[:, :, 1:]
    change = (post(yz) - sign*x + depth) * (1-ease(depth/16))
    smooth = gaussian_filter(change, [2, 3], mode=('nearest', 'wrap'))
    clearance = np.minimum(surface(yz[0]), post(yz[0])) - sign*x[0] - smooth[0]
    smooth -= max(0, 1.46-clearance.min()) * (1-ease(depth/9))
    new[:, :, 0] += sign*smooth

    # Parameter space follows the sculpt loops. Sculpt the antihelix fork,
    # conchal depression and notch beside the tragus. Fade out at the roots.
    i, j = np.indices(EAR[:2])

    def bump(a, b, r, w):
        return np.exp(-((i-a)/r)**2 - (((j-b+54) % 108-54)/w)**2)

    relief = 1.12*bump(42, 51, 5, 15) + 1.3*bump(42, 68, 6, 6)
    relief += 1.75*bump(45, 16, 6, 13) - 1.65*bump(35, 27, 6, 9)
    relief += 1.35*bump(40, 35, 6, 7) - 1.18*bump(57, 56, 7, 13)
    relief += 2.2*bump(47, 101, 7, 9) - 1.1*bump(50, 86, 7, 6)
    relief += .74*bump(22, 38, 5, 19) - 1.2*bump(31, 49, 5, 17)
    relief += 1.3*bump(23, 81, 9, 7) + 1.5*bump(39, 96, 6, 6)
    new[:, :, 0] += sign * relief * ease((i-10)/10) * ease((66-i)/11)
    spread = np.clip(median(ref-old, 10, 31), -2, 2)
    cup = ease((depth+1.4)/15)
    roll = 2.65*ease((around+.24)/1.16) + 1.2*ease((-down+.58)/.69)
    new[:, :, 0] += sign * cup * (.35*spread - roll + .64*ease((down-.38)/.58))
    new[:, :, 2] += bump(47, 54, 8, 15) - .72*bump(44, 100, 9, 7)
    new[:, :, 1] -= .83*bump(31, 84, 10, 6)
    if not np.isfinite(new).all():
        raise ValueError("Ear outside support")
    return new - ear


def constrain_front(ear, delta, sign, project, gap):
    """Profile alignment can fold the helix too close to the skull.

    At each height, estimate lateral extent with a soft penalty for nearby
    rows. Restore the lost width and part of the photographic residual. Fade
    through the lower lobe, where the side view is more reliable.
    """
    rows = np.arange(1, 44, 2)
    new = ear + delta

    def edge(grid):
        x, y = project(grid.reshape(-1, 3)).T
        return np.array([np.max(sign*x - .45*(y-row)**2) for row in rows])

    lost = edge(ear) - edge(new)
    demand = np.clip(gaussian_filter1d(gap, 5)[rows+27], -1.6, 1.6)
    restore = gaussian_filter1d(np.clip(lost + .65*demand, -.8, 4.2), 2)
    y = project(new)[:, :, 1]
    loop = np.arange(EAR[0])[:, None]
    # Keep the base of the cartilage and the concha floor fixed.
    weight = ease((loop-5)/13) * ease((63-loop)/40) * ease((54-y)/23)
    delta[:, :, 0] += sign * weight * np.interp(y, rows, restore)
    return delta


def check(grid, delta):
    verify(grid, delta)
    verify(grid[:, ::-1], delta[:, ::-1])


def run(root, name, front, side):
    print(name, flush=True)
    path = Path(name)
    p = np.fromfile(path / 'base', 'd').reshape(199795, 3) * 1000
    ref, old = [outline(root / f, front[f]) for f in
                [f'Reference/{name}.png', f'Portraits/{name}/Front.png']]
    camera = cameras(root, name)
    grid = p[:SURFACE].reshape(HEAD)
    def frontal(points):
        return projection(camera['Front'], front[f'Portraits/{name}/Front.png'], False, points)

    uv = frontal(grid)
    jaw = jawfield(p, uv[:, :, 1], ref-old)
    check(grid[100:], jaw[:SURFACE].reshape(HEAD)[100:])

    rim = p[STARTS[0]:STARTS[1]].reshape(EAR)[17]
    render = f'Portraits/{name}/Profile.png'
    photo = f'Reference/{name}-Side.png'
    uv = projection(camera['Profile'], side[render], True, rim)
    arc = gaussian_filter1d(uv, 1, axis=0, mode='wrap')[13:93]
    target = rim_fit(root / photo, side[photo], arc, True)
    current = rim_fit(root / render, side[render], arc, False)
    field = np.zeros_like(p)
    for sign, start in zip([1, -1], STARTS):
        ear = p[start:start+COUNT].reshape(EAR)
        delta = sculpt(
            ear, sign, temple(p, sign), temple(p+jaw, sign), target, current, ref, old
        )
        field[start:start+COUNT] = constrain_front(
            ear, delta, sign, frontal, ref-old
        ).reshape(-1, 3)
    for strength in np.arange(10, 5, -1)/10:
        try:
            for start in STARTS:
                region = slice(start, start+COUNT)
                check(p[region].reshape(EAR), field[region].reshape(EAR)*strength)
        except ValueError:
            continue
        break
    else:
        raise ValueError("No stable ear fit")
    print("strength", strength)
    (field*.001*strength).tofile(path/'pinna')
    (jaw*.001).tofile(path/'throat')


if __name__ == '__main__':
    marks, side = read("marks"), read("side")
    for name in sys.argv[2:]:
        run(Path(sys.argv[1]), name, marks, side)
