"""Strict repeat and crop checks on three production shots, including denoising."""
import argparse
import json
from pathlib import Path
import sys

from production_delivery import CROP, ROOT, SCENES, decode, launch, require, sha, validate, varied

SHOTS = {
    "Watch": "CinematicWatchMacro",
    "Hypercar": "HypercarStudioReveal",
    "Lounge": "MidCenturyLounge",
}
PINS = {**SCENES, "MidCenturyLounge": "c405580874f0427c3e3f4bc38fcbff678fcb17672b0002692e3850591bc4981b"}
SIZE = (1600, 900)


def difference(left, right):
    require(len(left) == len(right) and len(left) % 4 == 0 and left, "Wrong pixel buffer")
    count = peak = 0
    if left != right:
        for i in range(0, len(left), 4):
            a, b = left[i:i+4], right[i:i+4]
            if a != b:
                count += 1
                peak = max(peak, max(abs(x-y) for x, y in zip(a, b)))
    return dict(changed=count, peak=peak)


def region(pixels):
    x, y, w, h = CROP
    stride = SIZE[0]
    return b"".join(pixels[4*(row*stride+x):4*(row*stride+x+w)] for row in range(y, y+h))


def measure(cli, folder, name, denoised):
    source = SHOTS[name]
    shots, images = {}, []
    for key in ("first", "second", "crop"):
        stem = folder / (name + "-" + key)
        path = stem.with_suffix(".png")
        args = [cli, "render-tiles", ROOT / "Examples" / (source + ".macpoly"), "--engine", "metal",
                "--frame", "0", "--width", "1600", "--height", "900", "--tile-size", "256",
                "--spp", "16", "--bounces", "6", "--json", "--output", path]
        size = SIZE
        if key == "crop":
            args.extend(["--crop", ",".join(map(str, CROP))])
            size = CROP[2:]
        if not denoised:
            args.append("--no-denoise")
        receipt, wall = launch(args, stem, False)
        require(receipt["documentHash"] == PINS[source] and len(receipt["outputs"]) == 1 and
                receipt["outputs"][0]["kind"] == "png", "Changed document or output")
        metrics = validate(receipt, path, size, 256, False, spp=16, denoised=denoised)
        pixels = decode(path, *size)
        require(varied(pixels), "Flat image")
        images.append(pixels)
        shots[key] = dict(wallSeconds=wall, metrics=metrics, png=sha(path.read_bytes()), rgba=sha(pixels),
                          meanRGB=[sum(pixels[i::4])/(len(pixels)//4) for i in range(3)])
        print(stem.name, round(wall, 3), shots[key]["rgba"][:12], flush=True)
    a, b, crop = images
    diffs = dict(repeat=difference(a, b), firstCrop=difference(region(a), crop),
                 secondCrop=difference(region(b), crop))
    print(name, diffs, flush=True)
    return dict(shots=shots, differences=diffs, document=PINS[source],
                exact=shots["first"]["png"] == shots["second"]["png"] and
                all(d["changed"] == 0 for d in diffs.values()))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--scene", choices=SHOTS)
    parser.add_argument("--no-denoise", action="store_true")
    opts = parser.parse_args()
    out = opts.output.resolve()
    out.mkdir()
    report = dict(cli=sha(opts.cli.read_bytes()), denoised=not opts.no_denoise, scenes={})
    for name in ([opts.scene] if opts.scene else SHOTS):
        report["scenes"][name] = measure(opts.cli.resolve(), out, name, report["denoised"])
        (out / "report.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    if not all(s["exact"] for s in report["scenes"].values()):
        sys.exit("Repeatability failed. See report.json for exact differences.")
