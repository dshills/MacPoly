#!/usr/bin/env python3
"""Checks how the live view sees through glass and water, in about a second and without building MacPoly or using the graphics chip.

    python3 Scripts/glass_replay.py                    # the shader as it is now
    python3 Scripts/glass_replay.py --against main     # and what changed since another commit
    python3 Scripts/glass_replay.py --pictures folder  # keeps the pictures

Compile only trusted revisions. This runs extracted shader code as a local C++ program.
The sign check flags duplicate green pixels. Use the Metal tests for final validation.
"""
import argparse, pathlib, re, shutil, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
SHADER = "Sources/PolyMetal/Shaders/MacPolyShaders.metal"


def cut(text):
    """The glass code alone, as C++."""
    scene = text.index("struct ClearScene {")
    start = text.index("constant float kGlassBlur")
    # Stop at the end of the function, before the unrelated screen reflection
    # pass which uses Metal-only function constants.
    entry = text.index("float4 lightThroughGlass(", start)
    end = text.index("\n}", entry) + 2
    part = text[scene:text.index("// Which object a place belongs to.", scene)] + text[start:end]
    part = re.sub(r"constexpr sampler smooth\(.*?\);", "const int smooth = 1;", part)
    return re.sub(r"constexpr sampler point\(.*?\);", "const int point = 0;", part)


def run(text, name, folder):
    work = folder / name
    work.mkdir()
    (work / "glass_part.h").write_text(cut(text))
    subprocess.run(["clang++", "-O2", "-std=c++20", "-I", work, ROOT / "Scripts/glass_replay.cpp", "-o", work / "replay"], check=True)
    result = subprocess.run([work / "replay", name], cwd=work, check=True, capture_output=True, text=True)
    print(result.stdout, end="")
    images = {}
    for p in work.glob("*.ppm"):
        magic, size, maximum, rgb = p.read_bytes().split(b"\n", 3)
        width, height = map(int, size.split())
        if magic != b"P6" or maximum != b"255" or len(rgb) != 3 * width * height:
            raise ValueError(f"Malformed RGB data in {p.name}")
        images[p.stem.replace("-" + name, "")] = rgb
    if len(images) != 6:
        raise ValueError("Expected three sign pictures and three water pictures")
    return images


def main():
    options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    options.add_argument("--against", metavar="COMMIT")
    options.add_argument("--pictures", type=pathlib.Path, metavar="FOLDER")
    chosen = options.parse_args()
    with tempfile.TemporaryDirectory() as place:
        folder = pathlib.Path(place)
        now = run((ROOT / SHADER).read_text(), "now", folder)
        if chosen.against:
            old = subprocess.run(["git", "show", "--end-of-options", f"{chosen.against}:{SHADER}"], cwd=ROOT, check=True, capture_output=True, text=True).stdout
            before = run(old, "before", folder)
            for name in sorted(now):
                a, b = before[name], now[name]
                changed = sum(max(abs(a[i + c] - b[i + c]) for c in range(3)) > 8 for i in range(0, len(a), 3))
                print(f"{name}: {changed} of {len(a) // 3} points changed")
        if chosen.pictures:
            chosen.pictures.mkdir(parents=True, exist_ok=True)
            for picture in folder.glob("*/*.ppm"):
                target = chosen.pictures / (picture.stem + ".png")
                if not shutil.which("sips") or subprocess.run(["sips", "-s", "format", "png", picture, "--out", target], capture_output=True).returncode:
                    shutil.copy(picture, chosen.pictures)


if __name__ == "__main__":
    sys.exit(main())
