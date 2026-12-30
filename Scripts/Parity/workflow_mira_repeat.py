"""Preserve every frame-40 raster outlier. Exit 1 on any pixel mismatch.

Use a verified Mira directory with open.png and result.json from this device.
Swift deterministic hashing is an extra diagnostic, never a replacement for normal launches.
"""
import argparse
from hashlib import sha256
from pathlib import Path
import sys

from workflow_launch import SIZE, digest, observe, phases, require, validate, write_json
from workflow_replay_analysis import changed, decode


def pixels(folder, identity):
    raw = decode((folder / "open.png").read_bytes())
    require(sha256(raw).hexdigest() == identity["rgba"], f"Decoders disagree in {folder}")
    return raw


def difference(reference, actual, seen):
    require(len(actual) == len(reference) and len(actual) % 4 == 0, "Inconsistent RGBA buffers")
    delta = changed(reference, actual)
    if not delta:
        return None
    x, y = zip(*[(i % SIZE[0], i // SIZE[0]) for i in delta])
    peak = max(abs(reference[4*i+c] - actual[4*i+c]) for i in delta for c in range(4))
    result = dict(pixels=len(delta), maxChannel=peak, bounds=[min(x), min(y), max(x), max(y)],
                  recurringPixels=len(delta & seen))
    # Keep sparse changes directly comparable across machines without transferring
    # frames. Count every mismatch even when only the first 32 are shown.
    result["examples"] = [
        dict(x=i % SIZE[0], y=i // SIZE[0], rgbaDelta=[
            actual[4*i+c] - reference[4*i+c] for c in range(4)
        ]) for i in sorted(delta)[:32]
    ]
    seen.update(delta)
    return result


def run(cli, source, reference, out, pairs):
    require(pairs > 0, "Need at least one pair")
    baseline, _ = validate(reference, 40, "Mira Wave", reference=True)
    original = pixels(reference, baseline)
    out.mkdir(parents=True)
    build = digest(cli)
    samples, seen = [], set()
    for i in range(pairs):
        for fixed in ((False, True) if i % 2 == 0 else (True, False)):
            mode = "fixed" if fixed else "standard"
            folder = out / f"{i+1}-{mode}"
            folder.mkdir()
            cmd = [cli, "render", source, "--engine", "raster", "--frame", "40", "--clip", "Mira Wave",
                   "--width", str(SIZE[0]), "--height", str(SIZE[1]), "--samples", "1",
                   "--output", folder / "open.png", "--json"]
            observed = observe(cmd, folder, deterministic_hashing=fixed)
            identity, elapsed = validate(folder, 40, "Mira Wave")
            require(all(identity[k] == baseline[k] for k in ("document", "clip", "camera")),
                    f"Different render request in {folder}")
            delta = difference(original, pixels(folder, identity), seen)
            samples.append(dict(run=folder.name, mode=mode, rgba=identity["rgba"], difference=delta,
                                timingsMS=phases(*observed, 40, elapsed)))
    require(build == digest(cli), "CLI changed during comparison")
    counts = {k: sum(s["difference"] is not None and s["mode"] == k for s in samples)
              for k in ("standard", "fixed")}
    write_json(out / "repeat.json", dict(cliSHA256=build, reference=baseline, pairs=pairs,
                                         mismatches=counts, samples=samples))
    print(pairs, "pairs. Mismatches", counts)
    return not any(counts.values())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("cli", "source", "reference", "out"):
        parser.add_argument(arg, type=Path)
    parser.add_argument("--pairs", type=int, default=12)
    args = parser.parse_args()
    ok = run(args.cli.resolve(), args.source.resolve(), args.reference.resolve(), args.out.resolve(), args.pairs)
    sys.exit(0 if ok else 1)
