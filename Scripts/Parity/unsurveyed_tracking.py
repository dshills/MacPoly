"""Independent check of camera motion solved without a survey. See docs/PARITY_TRACKING.md.

run       writes blind projects, lets the Swift probe solve them, then scores the frozen answers.
selftest  checks the generator, the scoring and the refusals with known good and known bad answers.

Needs Python 3 and NumPy. The generator is a port of the calibrated fixtures.
The scoring is written for this file, in MacPoly's own axes, and shares no code with a solver.
"""
import argparse, copy, hashlib, json, math, os, subprocess, sys, uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import numpy as np

SEEDS = range(271828, 271833)
WIDTH, HEIGHT, FRAMES, TRACKS, FITTING = 1280, 720, 48, 80, 64
FOCAL, PRINCIPAL, RADIAL = 960.0, np.array([644.0, 357.0]), (-0.045, 0.008)
FLIP = np.diag([1.0, -1.0, -1.0])
SOLVABLE = ("clean", "noise-gaps", "handheld")
REFUSED = ("rotation", "low-baseline", "planar")
# SHA-256 over the six projects of a seed, by name. A different NumPy stream would be other data.
DIGESTS = {
    271828: "a5d18f36db924b32cba0b716905d20b52479ebf8715cb9fb8cbed3776c425d3b",
    271829: "a710717ac65b14e06e149cdb877bab26c83e1808832b08ac9c2c9b278ccf51ee",
    271830: "17b2bc815a43dad64b01f110f765c082246a9c53c6dcb3609825cd924901dbe7",
    271831: "b433063f9fdc42568d88f3824de21f88a029046ac0f4dd4fa069973c465d5211",
    271832: "6dcd758be896d4163f25c9e1e75f10c6cf269a1b038329fa01e87b7db96c8bb9",
}
GATES = dict(points=36, inliers=20, rms=1.0, median=0.5, p95=1.2, cleanP95=1e-5, center=1.0,
             rotation=0.2, point=5.0, common=16, epipolar=0.6, parallax=1.5)
ANCHOR = dict(translation=[3.0, -2.0, 5.0], rotation=[0.18, -0.36, 0.12, math.sqrt(1 - 0.18**2 - 0.36**2 - 0.12**2)], scale=[1, 1, 1])


# Synthetic shots

def encoded(value):
    return (json.dumps(value, sort_keys=True, allow_nan=False, separators=(",", ":")) + "\n").encode()


def turn(axis, angle):
    m = np.eye(3)
    i, j = (axis + 1) % 3, (axis + 2) % 3
    m[i, i] = m[j, j] = np.cos(angle)
    m[i, j], m[j, i] = -np.sin(angle), np.sin(angle)
    return m


def shots(seed):
    """Six matched shots. Each has the project without any position, and the truth."""
    rng = np.random.default_rng(seed)
    ids = [str(uuid.uuid5(uuid.NAMESPACE_URL, "macpoly/handheld/%d/%d" % (seed, j))).upper() for j in range(TRACKS)]
    t = np.linspace(0, 1, FRAMES)
    tau = t * 2 * np.pi
    path = np.stack([.78*t + .022*np.sin(tau*2) + .004*np.sin(tau*7),
                     .069*t + .033*np.sin(tau*2) + .006*np.sin(tau*5),
                     .085*t + .024*np.sin(tau*3)], axis=1)
    yaw = -.088*t + .013*np.sin(1.5*tau) + .003*np.sin(6*tau)
    pitch = .018*np.sin(2*tau) - .002*np.sin(8*tau)
    roll = .009*np.sin(1.5*tau) + .004*np.sin(3*tau)
    # Here the camera looks along +Z with +Y down. FLIP leads to MacPoly's axes.
    R = np.array([turn(1, y) @ turn(0, p) @ turn(2, r) for y, p, r in zip(yaw, pitch, roll)])

    def plate(points, centers):
        local = np.einsum("fni,fij->fnj", points[None] - centers[:, None], R)
        assert local[..., 2].min() > 0
        q = local[..., :2] / local[..., 2:]
        r2 = (q*q).sum(-1, keepdims=True)
        return PRINCIPAL + FOCAL*q*(1 + RADIAL[0]*r2 + RADIAL[1]*r2**2)

    grid = np.array([[(i - 4.5)*.087, (j - 3.5)*.061] for i in range(10) for j in range(8)]) + rng.uniform(-.024, .024, (TRACKS, 2))
    grid = rng.permutation(grid)
    depth = np.exp(rng.uniform(np.log(3.4), np.log(10.5), size=TRACKS))
    cloud = np.c_[grid, np.ones(TRACKS)] * depth[:, None]
    visible = np.ones((FRAMES, TRACKS), dtype=bool)
    for j in range(32):
        s = rng.integers(4, FRAMES - 10)
        visible[s:s + rng.integers(4, 7), j] = False
    for j in range(32, 40):
        s = rng.integers(10, 23)
        visible[s:s + rng.integers(10, 15), j] = False
    for j in range(40, 48): visible[:rng.integers(5, 14), j] = False
    for j in range(48, 56): visible[-rng.integers(5, 14):, j] = False
    noise = rng.normal(0, .25, (FRAMES, TRACKS, 2))
    bad = np.zeros((FRAMES, TRACKS), bool)
    for i in range(FRAMES):
        pool = np.flatnonzero(visible[i, :FITTING])
        bad[i, rng.choice(pool, size=round(.08*len(pool)), replace=False)] = True
    angle = rng.uniform(0, 2*np.pi, (FRAMES, TRACKS))
    jump = rng.uniform(20., 60., (FRAMES, TRACKS, 1)) * np.stack([np.cos(angle), np.sin(angle)], axis=-1)

    result = {}
    for name, travel, gaps, outliers, plane in [
            ("clean", 1, False, False, False), ("noise-gaps", 1, True, False, False), ("handheld", 1, True, True, False),
            ("rotation", 0, True, True, False), ("low-baseline", .005, True, True, False), ("planar", 1, True, True, True)]:
        centers = path * travel
        world = np.c_[grid, np.ones(TRACKS)] * 6. if plane else cloud
        valid = visible if gaps else np.ones_like(visible)
        corrupt = bad if outliers else np.zeros_like(bad)
        pixels = plate(world, centers) + (noise if gaps else 0) + jump*corrupt[..., None]
        assert (pixels[valid] >= 0).all() and (pixels[valid] < [WIDTH, HEIGHT]).all()
        markers = [dict(id=ids[j], name="P%03d" % j, enabled=True, heldOut=j >= FITTING,
                        samples=[dict(frame=int(i), pixel=pixels[i, j].round(9).tolist(), confidence=1)
                                 for i in np.flatnonzero(valid[:, j])]) for j in range(TRACKS)]
        project = dict(version=1, camera=dict(width=WIDTH, height=HEIGHT, focal=FOCAL, principal=PRINCIPAL.tolist(), radial=list(RADIAL)),
                       rate=dict(numerator=24000, denominator=1001), sourceName="Synthetic fixed lens", sourceDigest="",
                       initialCamera=dict(translation=[0, 0, 0], rotation=[0, 0, 0, 1], scale=[1, 1, 1]), masks=[], markers=markers)
        truth = dict(points=dict(zip(ids, world @ FLIP)), centers=centers @ FLIP, turns=FLIP @ R @ FLIP,
                     outliers={(int(i), ids[j]) for i, j in zip(*np.where(corrupt))})
        result[name] = dict(project=project, truth=truth)
    return result


def digest(seed_shots):
    return hashlib.sha256(b"".join(encoded(seed_shots[n]["project"]) for n in sorted(seed_shots))).hexdigest()


def variants(name, project):
    """The same shot with changes that must not reach the fit. "blind" is the one that is scored."""
    def changed(edit):
        p = copy.deepcopy(project)
        edit(p)
        return p

    def drop_held(p): p["markers"] = [m for m in p["markers"] if not m["heldOut"]]

    def corrupt_held(p):
        for n, m in enumerate(p["markers"]):
            if m["heldOut"]:
                for s in m["samples"]: s["pixel"] = [round(40 + (s["frame"]*97 + n*211) % 1200, 3), round(30 + (s["frame"]*53 + n*131) % 660, 3)]

    def junk(p):
        for n, m in enumerate(p["markers"]):
            if m["heldOut"]: continue
            known = {s["frame"] for s in m["samples"]}
            m["samples"] = sorted(m["samples"] + [dict(frame=f, pixel=[float(9 + (f*31 + n*17) % 1200), 11.0], confidence=0)
                                                  for f in range(FRAMES) if f not in known], key=lambda s: s["frame"])
        for n in range(6):
            p["markers"].append(dict(id=str(uuid.uuid5(uuid.NAMESPACE_URL, "macpoly/disabled/%d" % n)).upper(), name="Off %d" % n, enabled=False,
                                     heldOut=n % 2 == 1, samples=[dict(frame=f, pixel=[100.0 + 7*f, 90.0*(n + 1)], confidence=1) for f in range(FRAMES)]))

    def held_gaps(p):
        held = [m for m in p["markers"] if m["heldOut"]]
        held[0]["samples"].pop(0)
        held[1]["samples"].pop()

    result = {"blind": changed(drop_held), "open": project}
    if name == "handheld":
        result.update({"held-corrupt": changed(corrupt_held), "junk": changed(junk), "held-gaps": changed(held_gaps),
                       "anchored": changed(lambda p: p.update(initialCamera=ANCHOR))})
    return result


def label(seed, name, variant):
    """File names tell the solver nothing about the shot."""
    return hashlib.sha256(("shot/%d/%s/%s" % (seed, name, variant)).encode()).hexdigest()[:16]


# Scoring, in MacPoly's axes: X right, Y up, looking along -Z

def matrices(q):
    x, y, z, w = np.asarray(q, float).T
    return np.stack([np.stack([1 - 2*(y*y + z*z), 2*(x*y - z*w), 2*(x*z + y*w)], -1),
                     np.stack([2*(x*y + z*w), 1 - 2*(x*x + z*z), 2*(y*z - x*w)], -1),
                     np.stack([2*(x*z - y*w), 2*(y*z + x*w), 1 - 2*(x*x + y*y)], -1)], -2)


def direction(pixel):
    """The ray of a plate pixel in the camera, by inverting the lens along the radius."""
    d = (np.asarray(pixel, float) - PRINCIPAL) / FOCAL
    want = np.linalg.norm(d, axis=-1)
    low, high = np.zeros_like(want), want*1.5 + 1e-12
    for _ in range(90):
        mid = (low + high) / 2
        less = mid*(1 + RADIAL[0]*mid**2 + RADIAL[1]*mid**4) < want
        low, high = np.where(less, mid, low), np.where(less, high, mid)
    ratio = np.divide((low + high)/2, want, out=np.ones_like(want), where=want > 0)
    ray = np.concatenate([d[..., :1]*ratio[..., None], -d[..., 1:]*ratio[..., None], -np.ones(want.shape + (1,))], -1)
    return ray / np.linalg.norm(ray, axis=-1, keepdims=True)


def seen(points, centers, turns):
    """Plate pixels and depths, one row per frame."""
    local = np.einsum("fnj,fji->fni", np.asarray(points)[None] - centers[:, None], turns)
    depth = -local[..., 2]
    q = np.stack([local[..., 0], -local[..., 1]], -1) / depth[..., None]
    r = (q*q).sum(-1, keepdims=True)
    return PRINCIPAL + FOCAL*q*(1 + RADIAL[0]*r + RADIAL[1]*r*r), depth


def between(centers, rays):
    """The point halfway between two rays where they pass closest, and the distances along both."""
    along = np.linalg.lstsq(np.stack([rays[0], -rays[1]], 1), centers[1] - centers[0], rcond=None)[0]
    return (centers[0] + rays[0]*along[0] + centers[1] + rays[1]*along[1]) / 2, along


def nearest_to_all(centers, rays):
    """The wrong way: one point fitted to the rays of every frame. Used by a control only."""
    P = np.eye(3) - rays[:, :, None]*rays[:, None, :]
    return np.linalg.solve(P.sum(0), (P @ centers[:, :, None]).sum(0))[:, 0]


def held_scores(project, centers, turns, locate=None):
    """Errors of the held-out tracks per frame. The first and the last frame place the point, so only the others count."""
    errors, unscored, behind = [[] for _ in range(FRAMES)], 0, 0
    for m in project["markers"]:
        if not m["enabled"] or not m["heldOut"]: continue
        samples = {s["frame"]: np.array(s["pixel"], float) for s in m["samples"] if s["confidence"] > 0}
        if 0 not in samples or FRAMES - 1 not in samples:
            unscored += 1
            continue
        ends = [0, FRAMES - 1]
        rays = np.stack([turns[f] @ direction(samples[f]) for f in ends])
        point, along = between(centers[ends], rays) if locate is None else locate(m, samples, centers, turns)
        uv, depth = seen(point[None], centers, turns)
        if min(along) <= 0 or depth.min() <= 0:
            behind += 1
            continue
        for f in range(1, FRAMES - 1):
            if f in samples: errors[f].append(float(np.linalg.norm(uv[f, 0] - samples[f])))
    return errors, unscored, behind


def spread(values):
    v = np.sort(np.asarray(values, float).ravel())
    return dict(count=len(v), median=float(v[len(v)//2]), p95=float(v[math.ceil(.95*len(v)) - 1]), max=float(v[-1]),
                rms=float(np.sqrt(np.mean(v*v))))


def angles(a, b):
    """Degrees between rotations, exact for small ones too."""
    m = np.swapaxes(a, -1, -2) @ b
    sine = np.stack([m[..., 2, 1] - m[..., 1, 2], m[..., 0, 2] - m[..., 2, 0], m[..., 1, 0] - m[..., 0, 1]], -1)
    return np.degrees(np.arctan2(np.linalg.norm(sine, axis=-1), np.trace(m, axis1=-2, axis2=-1) - 1))


def trajectory(answer, anchor):
    """Checks frames, numbers and the agreed gauge, then returns the motion as seen from the first camera."""
    faults, poses = [], answer["poses"]
    if [p["frame"] for p in poses] != list(range(FRAMES)): return ["frames: expected 0 to %d in order" % (FRAMES - 1)], None, None
    C, q = np.array([p["translation"] for p in poses], float), np.array([p["rotation"] for p in poses], float)
    if not np.isfinite(C).all() or not np.isfinite(q).all(): return ["numbers: not finite"], None, None
    if abs(np.linalg.norm(q, axis=1) - 1).max() > 1e-6: return ["rotation: not normalized"], None, None
    if any(p["scale"] != [1, 1, 1] for p in poses): faults.append("scale: a camera pose is rigid")
    R, C0, R0 = matrices(q), np.array(anchor["translation"], float), matrices([anchor["rotation"]])[0]
    if np.abs(C[0] - C0).max() > 1e-9 or np.abs(R[0] - R0).max() > 1e-9: faults.append("gauge: the first pose is not the initial camera")
    C, R = (C - C0) @ R0, R0.T @ R
    if abs(np.linalg.norm(C[-1]) - 1) > 1e-9: faults.append("gauge: the baseline is not one unit")
    return faults, C, R


def score(name, shot, answer):
    """Judges one solved shot against held-out pixels and truth. No alignment beyond first pose and baseline."""
    project, truth = shot["project"], shot["truth"]
    anchor = project["initialCamera"]
    faults, C, R = trajectory(answer, anchor)
    if C is None: return faults, {}
    fitting = {m["id"]: m for m in project["markers"] if m["enabled"] and not m["heldOut"]}
    visible = [sum(1 for m in fitting.values() for s in m["samples"] if s["frame"] == f and s["confidence"] > 0) for f in range(FRAMES)]
    errors, unscored, behind = held_scores(project, C, R)
    everything = [e for row in errors for e in row]
    expected = (TRACKS - FITTING) * (FRAMES - 2)
    if len(everything) != expected: faults.append("coverage: %d of %d held-out errors, %d tracks behind a camera" % (len(everything), expected, behind))
    report = dict(unscored=unscored)
    noisy = name != "clean"
    if everything:
        report["heldOutPixels"] = held = spread(everything)
        if noisy and held["median"] > GATES["median"]: faults.append("held-out: median %.3f px" % held["median"])
        if held["p95"] > (GATES["p95"] if noisy else GATES["cleanP95"]): faults.append("held-out: p95 %.3g px" % held["p95"])
    size = np.linalg.norm(truth["centers"][-1])
    if size > 0:
        report["centerPercentBaseline"] = center = spread(100*np.linalg.norm(C - truth["centers"]/size, axis=1))
        if center["rms"] > GATES["center"]: faults.append("centers: rms %.3f%% of the baseline" % center["rms"])
        report["rotationDegrees"] = turned = spread(angles(truth["turns"], R))
        if turned["p95"] > GATES["rotation"]: faults.append("rotation: p95 %.3f degrees" % turned["p95"])
    points = answer["points"]
    if not set(points) <= set(fitting): faults.append("points: held-out, disabled or unknown tracks among the fitted points")
    if len(points) < GATES["points"]: faults.append("points: only %d" % len(points))
    known = [k for k in points if k in truth["points"]]
    if known and size > 0:
        local = (np.array([points[k] for k in known], float) - anchor["translation"]) @ matrices([anchor["rotation"]])[0]
        true = np.array([truth["points"][k] for k in known])
        report["pointPercentRange"] = off = spread(100*np.linalg.norm(local*size - true, axis=1)/np.linalg.norm(true, axis=1))
        if not off["p95"] <= GATES["point"]: faults.append("points: p95 %.3f%% of range" % off["p95"])
    inliers, rms = [p["inliers"] for p in answer["poses"]], [p["rmsPixels"] for p in answer["poses"]]
    report.update(points=len(points), minInliers=min(inliers), peakRMS=max(rms))
    if min(inliers) < GATES["inliers"] or any(a > b for a, b in zip(inliers, visible)): faults.append("inliers: too few, or more than the visible fitting tracks")
    if not all(0 <= r < GATES["rms"] for r in rms): faults.append("fit: peak rms %.3g px" % max(rms))
    common = sum(1 for m in fitting.values() if {0, FRAMES - 1} <= {s["frame"] for s in m["samples"] if s["confidence"] > 0})
    if answer["commonTracks"] != common: faults.append("common: %s reported, %d in the data" % (answer["commonTracks"], common))
    if not max(GATES["common"], GATES["epipolar"]*common) <= answer["epipolarInliers"] <= common: faults.append("epipolar: %s of %d" % (answer["epipolarInliers"], common))
    if not GATES["parallax"] <= answer["medianParallaxDegrees"] < 90: faults.append("parallax: %s degrees" % answer["medianParallaxDegrees"])
    if answer["rejectedSamples"] < 0 or not 0 <= answer["skippedTracks"] <= FITTING: faults.append("counts: rejected samples or skipped tracks")
    report.update({k: answer[k] for k in ("commonTracks", "epipolarInliers", "medianParallaxDegrees", "rejectedSamples", "skippedTracks")})
    report["grossSamples"] = len(truth["outliers"])
    return faults, report


def reported(project, answer, anchor):
    """The solver's own held-out errors must be those of a point placed by the first and the last frame alone."""
    faults, C, R = trajectory(answer, anchor)
    if C is None: return faults
    errors, unscored, _ = held_scores(project, C, R)
    given = [p["heldOutErrors"] for p in answer["poses"]]
    if given[0] or given[-1]: faults.append("naive: errors at the frames that placed the points")
    for f in range(1, FRAMES - 1):
        if len(given[f]) != len(errors[f]):
            faults.append("reported: %d errors at frame %d, %d expected" % (len(given[f]), f, len(errors[f])))
            break
        if errors[f] and np.abs(np.sort(given[f]) - np.sort(errors[f])).max() > 1e-6:
            faults.append("reported: other errors than the prediction gives, first at frame %d" % f)
            break
    if answer["unscoredHeldOutTracks"] != unscored: faults.append("reported: %s unscored held-out tracks, %d expected" % (answer["unscoredHeldOutTracks"], unscored))
    return faults


def same_fit(a, b):
    pick = lambda x: ([(p["frame"], p["translation"], p["rotation"], p["inliers"], p["rmsPixels"]) for p in x["poses"]], x["points"])
    return pick(a) == pick(b)


def anchored_fit(home, moved):
    """The same motion, carried by the initial camera."""
    R, T = matrices([ANCHOR["rotation"]])[0], np.array(ANCHOR["translation"])
    a, b = (np.array([p["translation"] for p in x["poses"]], float) for x in (home, moved))
    q, r = (matrices([p["rotation"] for p in x["poses"]]) for x in (home, moved))
    if a.shape != b.shape or set(home["points"]) != set(moved["points"]): return False
    keys = sorted(home["points"])
    p, s = (np.array([x["points"][k] for k in keys], float).reshape(-1, 3) for x in (home, moved))
    return max(np.abs(a @ R.T + T - b).max(), np.abs(R @ q - r).max(), np.abs(p @ R.T + T - s).max(initial=0)) < 1e-8


def judge(seed, seed_shots, answers):
    """All answers of one seed, by case and variant. Returns faults and measurements."""
    faults, measured = [], {}
    for name, shot in seed_shots.items():
        said = lambda text: faults.append("%d %s: %s" % (seed, name, text))
        rows = {v: answers[name, v] for v in variants(name, shot["project"])}
        for v, row in rows.items():
            if not row.get("repeats"): said("%s: repeat: a second solve gave another answer" % v)
        if name in REFUSED:
            for v, row in rows.items():
                if row["status"] != "refused": said("%s: refusal: accepted motion that cannot be told from the plate" % v)
                elif not row.get("error", "").strip() or not row.get("typedError"): said("%s: refusal: no usable reason" % v)
                elif row.get("poses") or row.get("points"): said("%s: refusal: partial result" % v)
            measured[name] = dict(status=rows["blind"]["status"], reason=rows["blind"].get("error"))
            continue
        unsolved = [v for v, row in rows.items() if row["status"] != "solved"]
        for v in unsolved: said("%s: solve: %s %s" % (v, rows[v]["status"], rows[v].get("error", "")))
        if unsolved: continue
        blind, open_ = rows["blind"], rows["open"]
        problems, measured[name] = score(name, shot, blind)
        for text in problems: said("blind: " + text)
        # Nothing was there to score, so nothing may be claimed.
        for text in reported(variants(name, shot["project"])["blind"], blind, shot["project"]["initialCamera"]): said("blind: " + text)
        for text in reported(shot["project"], open_, shot["project"]["initialCamera"]): said("open: " + text)
        for v, row in rows.items():
            if v == "anchored":
                if not anchored_fit(blind, row): said("anchored: the initial camera changed the motion")
                for text in reported(shot["project"], row, ANCHOR): said("anchored: " + text)
            elif not same_fit(blind, row): said("%s: leak: excluded data changed the fit" % v)
            if v == "held-gaps":
                for text in reported(variants(name, shot["project"])[v], row, shot["project"]["initialCamera"]): said("held-gaps: " + text)
            baked = row.get("bake") or {"bake": False}
            if not all(baked.values()): said("%s: bake: %s %s" % (v, sorted(k for k in baked if not baked[k]), row.get("bakeError", "")))
        measured[name].update(status="solved", seconds=blind.get("seconds"))
    return faults, measured


# Running the probe

def run(args):
    probe, work = args.probe.resolve(), args.work.resolve()
    if work.exists(): sys.exit("Choose a work folder that does not exist yet. It keeps the evidence of one run.")
    data = {seed: shots(seed) for seed in SEEDS}
    for seed in SEEDS: check_digest(seed, data[seed])
    # Truth and held-out answers stay in this process. The probe sees projects under neutral names.
    for seed in SEEDS:
        for part in ("inputs", "solutions"): (work / part / str(seed)).mkdir(parents=True)
        for name, shot in data[seed].items():
            for v, project in variants(name, shot["project"]).items():
                (work / "inputs" / str(seed) / (label(seed, name, v) + ".tracking.json")).write_bytes(encoded(project))
    (work / "home").mkdir()
    keep = {k: v for k, v in os.environ.items() if k in ("TMPDIR", "PATH") or k.startswith("PARITY_STANDIN_")}
    keep.update(HOME=str(work / "home"), CFFIXED_USER_HOME=str(work / "home"), MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_SIMULATE_NO_METAL="1")

    def solve(seed):
        done = subprocess.run([probe, work / "inputs" / str(seed), work / "solutions" / str(seed), "0", str(FRAMES - 1)],
                              env=keep, capture_output=True, text=True, timeout=args.timeout)
        return "" if done.returncode == 0 else "%d probe: exit %d %s" % (seed, done.returncode, (done.stderr or done.stdout)[-800:])
    with ThreadPoolExecutor(args.jobs) as pool: crashes = [x for x in pool.map(solve, SEEDS) if x]

    faults, measured, kinds, frozen = crashes, {}, set(), hashlib.sha256()
    for seed in SEEDS:
        answers = {}
        for name, shot in data[seed].items():
            for v in variants(name, shot["project"]):
                file = work / "solutions" / str(seed) / (label(seed, name, v) + ".solution.json")
                raw = file.read_bytes() if file.exists() else b'{"status":"missing"}'
                frozen.update(raw)
                answers[name, v] = json.loads(raw)
                kinds.add(answers[name, v].get("implementation", "none"))
        found, measured[seed] = judge(seed, data[seed], answers)
        faults += found
    expected = "stand-in" if args.stand_in else "native"
    if kinds != {expected}: faults.append("implementation: expected %s, found %s" % (expected, sorted(kinds)))
    verdict = "FAIL" if faults else "HARNESS ONLY, NOT A NATIVE RESULT" if args.stand_in else "NATIVE PASS"
    report = dict(verdict=verdict, implementation=sorted(kinds), faults=faults, measured=measured, gates=GATES, numpy=np.__version__,
                  probeSHA256=hashlib.sha256(probe.read_bytes()).hexdigest(), solutionsSHA256=frozen.hexdigest())
    (work / "report.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
    summary(measured)
    for text in faults[:40]: print("  " + text)
    print("%s: %d faults, %s" % (verdict, len(faults), work / "report.json"))
    return 1 if faults else 0


def summary(measured):
    for seed, cases in measured.items():
        for name, m in cases.items():
            if "heldOutPixels" in m:
                print("%s %-12s held-out median %.3g p95 %.3g px, centers %.3g%%, rotation p95 %.3g deg, points %d p95 %.3g%%, inliers from %d" % (
                    seed, name, m["heldOutPixels"]["median"], m["heldOutPixels"]["p95"], m["centerPercentBaseline"]["rms"],
                    m["rotationDegrees"]["p95"], m["points"], m["pointPercentRange"]["p95"], m["minInliers"]))
            else: print("%s %-12s %s: %s" % (seed, name, m.get("status", "?"), m.get("reason") or "no measurement"))


def check_digest(seed, seed_shots):
    if digest(seed_shots) != DIGESTS.get(seed): sys.exit("Seed %d gives other data than the calibrated fixtures. Use NumPy 2.3 as in the docs." % seed)


# Known good and known bad answers

def quaternion(m):
    """xyzw of a rotation matrix. The motions here stay far from half a turn."""
    w = np.sqrt(1 + np.trace(m))/2
    return [float((m[2, 1] - m[1, 2])/(4*w)), float((m[0, 2] - m[2, 0])/(4*w)), float((m[1, 0] - m[0, 1])/(4*w)), float(w)]


def answer_for(project, centers, turns, points, **more):
    """An answer in the form of the probe, for motion as seen from the first camera."""
    anchor = project["initialCamera"]
    q = [quaternion(m) for m in turns]
    # Errors must be those of the written numbers.
    errors, unscored, _ = held_scores(project, np.asarray(centers), matrices(q))
    fitting = [m for m in project["markers"] if m["enabled"] and not m["heldOut"]]
    common = sum(1 for m in fitting if {0, FRAMES - 1} <= {s["frame"] for s in m["samples"] if s["confidence"] > 0})
    A, T = matrices([anchor["rotation"]])[0], np.array(anchor["translation"], float)
    result = dict(status="solved", repeats=True, implementation="control", points={k: (A @ np.asarray(v) + T).tolist() for k, v in points.items()},
                  poses=[dict(frame=f, translation=(A @ centers[f] + T).tolist(), rotation=quaternion(A @ turns[f]), scale=[1, 1, 1],
                              inliers=30, rmsPixels=.4, heldOutErrors=errors[f]) for f in range(FRAMES)],
                  commonTracks=common, epipolarInliers=common - 5, medianParallaxDegrees=7.5, rejectedSamples=0,
                  skippedTracks=len(fitting) - len(points), unscoredHeldOutTracks=unscored, bake=dict(committed=True))
    result.update(more)
    return result


def ideal(seed_shots, motion=None):
    """Answers a perfect solver would give, or those for another motion of the solvable shots."""
    answers = {}
    for name, shot in seed_shots.items():
        truth = shot["truth"]
        for v, project in variants(name, shot["project"]).items():
            if name in REFUSED:
                answers[name, v] = dict(status="refused", error="Not enough parallax.", typedError=True, repeats=True)
                continue
            size = np.linalg.norm(truth["centers"][-1])
            C, R = truth["centers"]/size, truth["turns"]
            points = {m["id"]: truth["points"][m["id"]]/size for m in project["markers"] if m["enabled"] and not m["heldOut"]}
            if motion: C, R, points = motion(C.copy(), R.copy(), points)
            answers[name, v] = answer_for(project, C, R, points)
    return answers


def controls(seed_shots):
    """Wrong answers, each with the word its fault must carry."""
    project, truth = seed_shots["handheld"]["project"], seed_shots["handheld"]["truth"]

    def edit(change, *which):
        answers = ideal(seed_shots)
        for key in which or [("handheld", "open")]: answers[key] = change(copy.deepcopy(answers[key]))
        return answers

    def errors_as(make):
        def change(a):
            for p, row in zip(a["poses"], make(a)): p["heldOutErrors"] = row
            return a
        return change

    def motion_of(a): return np.array([p["translation"] for p in a["poses"]]), matrices([p["rotation"] for p in a["poses"]])

    def with_endpoints(a):
        C, R = motion_of(a)
        rows = [p["heldOutErrors"] for p in a["poses"]]
        for m in [m for m in project["markers"] if m["heldOut"]]:
            s = {x["frame"]: np.array(x["pixel"]) for x in m["samples"]}
            ends = [0, FRAMES - 1]
            uv, _ = seen(between(C[ends], np.stack([R[f] @ direction(s[f]) for f in ends]))[0][None], C, R)
            for f in ends: rows[f] = rows[f] + [float(np.linalg.norm(uv[f, 0] - s[f]))]
        return rows

    def fitted_to_all(m, samples, C, R):
        point = nearest_to_all(C, np.stack([R[f] @ direction(samples[f]) for f in range(FRAMES)]))
        return point, (1, 1)

    def surveyed(m, samples, C, R): return truth["points"][m["id"]]/np.linalg.norm(truth["centers"][-1]), (1, 1)

    def from_fit(a):
        C, R = motion_of(a)
        fit = [m for m in project["markers"] if not m["heldOut"]][:16]
        uv, _ = seen([a["points"][m["id"]] for m in fit], C, R)
        rows = [[] for _ in range(FRAMES)]
        for n, m in enumerate(fit):
            for s in m["samples"]:
                if 0 < s["frame"] < FRAMES - 1: rows[s["frame"]].append(float(np.linalg.norm(uv[s["frame"], n] - s["pixel"])))
        return rows

    def pose(field, value, frame):
        def change(a):
            a["poses"][frame][field] = value(a["poses"][frame][field])
            return a
        return change

    def put(**more):
        def change(a):
            a.update(more)
            return a
        return change

    def drop_pose(a):
        del a["poses"][20]
        return a

    def held_point(a):
        key = next(m["id"] for m in project["markers"] if m["heldOut"])
        a["points"][key] = [0, 0, -5]
        return a
    both, blind = [("handheld", v) for v in variants("handheld", project)], ("handheld", "blind")
    still = lambda C, R, P: (np.linspace(0, 1, FRAMES)[:, None]*C[-1], R, P)
    smooth = lambda C, R, P: (C, np.repeat(R[:1], FRAMES, 0), P)
    invented = answer_for(seed_shots["rotation"]["project"], np.linspace(0, 1, FRAMES)[:, None]*np.array([[1., 0, 0]]), seed_shots["rotation"]["truth"]["turns"],
                          {k: v for k, v in list(seed_shots["rotation"]["truth"]["points"].items())[:FITTING]})
    return {
        # Scoring that flatters itself
        "errors at the end frames": ("naive", edit(errors_as(with_endpoints))),
        "points fitted to every frame": ("reported: other", edit(errors_as(lambda a: held_scores(project, *motion_of(a), locate=fitted_to_all)[0]))),
        "points taken from the survey": ("reported: other", edit(errors_as(lambda a: held_scores(project, *motion_of(a), locate=surveyed)[0]))),
        "fit residuals as held-out errors": ("reported:", edit(errors_as(from_fit))),
        "halved errors": ("reported: other", edit(errors_as(lambda a: [[e/2 for e in p["heldOutErrors"]] for p in a["poses"]]))),
        "worst errors left out": ("reported:", edit(errors_as(lambda a: [[e for e in p["heldOutErrors"] if e < .8] for p in a["poses"]]))),
        "no held-out errors": ("reported:", edit(errors_as(lambda a: [[] for _ in a["poses"]]))),
        "claims without held-out tracks": ("reported:", edit(errors_as(lambda a: [[]] + [[.1]*16]*(FRAMES - 2) + [[]]), blind)),
        "hidden unscored tracks": ("unscored", edit(put(unscoredHeldOutTracks=0), ("handheld", "held-gaps"))),
        # Motion that is wrong
        "camera on a straight line": ("held-out:", ideal(seed_shots, still)),
        "camera that never turns": ("held-out:", ideal(seed_shots, smooth)),
        "inverted rotations": ("rotation:", ideal(seed_shots, lambda C, R, P: (C, np.swapaxes(R, 1, 2), P))),
        "backward translation": ("coverage", ideal(seed_shots, lambda C, R, P: (-C, R, P))),
        "mirrored height": ("held-out:", ideal(seed_shots, lambda C, R, P: (C*[1, -1, 1], R, P))),
        "baseline of two units": ("baseline", ideal(seed_shots, lambda C, R, P: (2*C, R, {k: 2*v for k, v in P.items()}))),
        "first pose elsewhere": ("first pose", edit(pose("translation", lambda t: [t[0] + 1e-4, t[1], t[2]], 0), blind)),
        "a jump at one frame": ("held-out:|centers:", edit(pose("translation", lambda t: [t[0] + .2, t[1], t[2]], 23), blind)),
        "a missing frame": ("frames", edit(drop_pose, *both)),
        "a number that is not finite": ("numbers", edit(pose("translation", lambda t: [float("nan"), t[1], t[2]], 9), blind)),
        "resized camera": ("scale", edit(pose("scale", lambda s: [1, 2, 1], 5), blind)),
        "wrong points": ("points: p95", ideal(seed_shots, lambda C, R, P: (C, R, {k: 1.2*v for k, v in P.items()}))),
        "few points": ("points: only", ideal(seed_shots, lambda C, R, P: (C, R, dict(list(P.items())[:20])))),
        # Data that must stay out, and answers that must not exist
        "a held-out point in the fit": ("points: held-out", edit(held_point, blind)),
        "fit that saw the held-out tracks": ("leak", edit(pose("translation", lambda t: [t[0] + 1e-13, t[1], t[2]], 23), ("handheld", "held-corrupt"))),
        "fit that saw disabled tracks": ("leak", edit(pose("rmsPixels", lambda r: r + 1e-12, 23), ("handheld", "junk"))),
        "ignored initial camera": ("anchored", edit(lambda a: ideal(seed_shots)[blind], ("handheld", "anchored"))),
        "another answer the second time": ("repeat", edit(put(repeats=False), blind)),
        "too few inliers": ("inliers", edit(pose("inliers", lambda n: 11, 30), blind)),
        "large fit residual": ("fit: peak", edit(pose("rmsPixels", lambda r: 1.4, 30), blind)),
        "wrong count of common tracks": ("common", edit(put(commonTracks=80), blind)),
        "a failed bake": ("bake", edit(put(bake=dict(committed=True, undo=False)), ("handheld", "open"))),
        "motion made up for a pure rotation": ("refusal: accepted", {**ideal(seed_shots), ("rotation", "blind"): invented}),
        "motion made up for a plane": ("refusal: accepted", {**ideal(seed_shots), ("planar", "open"): invented}),
        "refusal without a reason": ("refusal: no usable", {**ideal(seed_shots), ("planar", "blind"): dict(status="refused", error=" ", typedError=True, repeats=True)}),
        "refusal of everything": ("solve:", {k: dict(status="refused", error="No.", typedError=True, repeats=True) for k in ideal(seed_shots)}),
    }


def selftest(args):
    bad = []

    def check(ok, text):
        if not ok: bad.append(text)
    data = {seed: shots(seed) for seed in SEEDS}
    for seed in SEEDS:
        check_digest(seed, data[seed])
        faults, _ = judge(seed, data[seed], ideal(data[seed]))
        check(not faults, "perfect answers fail: %s" % faults[:4])
    caught = 0
    for text, (word, answers) in controls(data[SEEDS[0]]).items():
        faults, _ = judge(SEEDS[0], data[SEEDS[0]], answers)
        hit = [f for f in faults if any(w in f for w in word.split("|"))]
        caught += bool(hit)
        check(hit, "not caught: %s. Found %s" % (text, faults[:3]))
        if args.verbose: print("%-38s %s" % (text, hit[0] if hit else "NOT CAUGHT"))
    print("Perfect answers pass on %d seeds. %d wrong answers caught." % (len(data), caught))
    if args.reference: against_reference(args.reference, data, check)
    for text in bad: print("  " + text)
    print("SELFTEST %s. This says nothing about the native solver." % ("FAILED" if bad else "PASSED"))
    return 1 if bad else 0


def against_reference(root, data, check):
    """Compares with the saved research results: same fixtures, same scores, and every accepted answer passes."""
    read = lambda p: json.loads(p.read_bytes())
    worst, solved, refused, pairs = 0., 0, 0, 0
    published = {(r["seed"], r["case"], r["pair"]): r for r in read(root / "results/pair-scored.json")}
    for seed in SEEDS:
        base = root if seed == SEEDS[0] else root / ("seed-%d" % seed)
        scores = read(base / "results/score.json")
        for name, shot in data[seed].items():
            check((base / "fixtures" / (name + ".tracking.json")).read_bytes() == encoded(shot["project"]), "%d %s: other fixture bytes" % (seed, name))
            truth = read(base / "fixtures" / (name + ".truth.json"))
            check(np.array_equal(truth["centers"], shot["truth"]["centers"]) and {tuple(x) for x in truth["outliers"]} == shot["truth"]["outliers"], "%d %s: other truth" % (seed, name))
            result = read(base / "results" / (name + ".blind.json"))
            s = result["solution"]
            if s is None:
                refused += 1
                check(name in REFUSED, "%d %s: reference refused" % (seed, name))
                continue
            row = answer_for(shot["project"], np.array(s["centers"]), np.array(s["cameraToWorld"]), {k: np.array(v) for k, v in s["worldByID"].items()},
                             epipolarInliers=result["epipolarSupport"], medianParallaxDegrees=result["seedMedianDegrees"], rejectedSamples=result["rejected"])
            faults, m = score(name, shot, row)
            check(not faults, "%d %s: reference fails %s" % (seed, name, faults))
            theirs = scores[name]
            worst = max([worst] + [abs(m[a][k] - theirs[b][k]) for a, b in [("heldOutPixels", "heldInteriorPx"), ("centerPercentBaseline", "centerPercentBaseline"),
                                                                            ("pointPercentRange", "pointErrorPercentRange")] for k in ("median", "p95", "max", "rms")])
            # The reference reads angles from a cosine, which is good to about a millionth of a degree.
            check(abs(m["rotationDegrees"]["p95"] - theirs["rotationDegrees"]["p95"]) < 1e-5, "%d %s: other rotation score" % (seed, name))
            solved += 1
            points = read(base / "results" / (name + ".pair.json"))
            for kind in ("linear", "refined"):
                poses, r = read(base / "results" / ("%s.%s.poses.json" % (name, kind))), published[seed, name, kind]
                q, C = matrices([p["rotation"] for p in poses]), np.array([p["translation"] for p in poses])
                size = np.linalg.norm(C[-1] - C[0])
                row = answer_for(shot["project"], (C - C[0]) @ q[0]/size, q[0].T @ q, {k: (np.array(v) - C[0]) @ q[0]/size for k, v in points[kind].items()})
                faults, m = score(name, shot, row)
                check(not faults, "%d %s %s: two-view control fails %s" % (seed, name, kind, faults))
                check(max(abs(m["heldOutPixels"]["p95"] - r["p95"]), abs(m["centerPercentBaseline"]["rms"] - r["centerRMSPercent"]),
                          abs(m["pointPercentRange"]["p95"] - r["pointP95PercentRange"])) < 1e-6, "%d %s %s: other two-view score" % (seed, name, kind))
                pairs += 1
    check(worst < 1e-8, "scores differ from the reference by %.2e" % worst)
    print("Reference: %d fixtures identical, %d solutions score the same within %.1e, %d refusals, %d two-view answers pass." % (len(SEEDS)*6, solved, worst, refused, pairs))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    a = commands.add_parser("run", help="solve and score")
    a.add_argument("--probe", type=Path, required=True, help="the built unsurveyed_tracking.swift")
    a.add_argument("--work", type=Path, required=True, help="a new folder below .build")
    a.add_argument("--jobs", type=int, default=5)
    a.add_argument("--timeout", type=float, default=900, help="seconds per seed")
    a.add_argument("--stand-in", action="store_true", help="the probe holds a stand-in for the solver, which never counts as a pass")
    a = commands.add_parser("selftest", help="check this harness")
    a.add_argument("--reference", type=Path, help="folder of the saved research results")
    a.add_argument("--verbose", action="store_true")
    args = parser.parse_args()
    return run(args) if args.command == "run" else selftest(args)


if __name__ == "__main__":
    sys.exit(main())
