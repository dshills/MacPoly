"""Check derived grid publication, reuse and selective rebuild with the native CLI."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import subprocess


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    root = args.out.resolve()
    root.mkdir(parents=True)
    cache = root / "cache"

    def bake(name, source, *options):
        target = root / name
        subprocess.run([args.cli.resolve(), "fluid", source, "--frame", "4", "--cache", cache,
                        "--output", target, *options], check=True)
        return json.loads((target / "metrics.json").read_text())

    base = bake("base", "plume", "--resolution", "16")
    assert base["framesComputed"] == 5
    controls = root / "base/settings.json"
    manifest = digest(cache / "simulation-v1.json")
    detail = bake("detail", controls, "--noise", "2", "--noise-strength", "1")
    assert detail["resolution"] == 32 and detail["framesComputed"] == 0
    assert detail["noise"]["framesComputed"] == 5
    replay = bake("replay", controls, "--noise", root / "detail/noise.json")
    assert replay["framesComputed"] == replay["noise"]["framesComputed"] == 0
    edit = bake("edit", controls, "--noise", "2", "--noise-strength", "0.1")
    assert edit["framesComputed"] == 0 and edit["noise"]["invalidatedFrom"] == 0
    assert edit["noise"]["framesComputed"] == 5
    assert digest(cache / "simulation-v1.json") == manifest
    assert bake("baseAgain", controls)["framesComputed"] == 0
    for path in ("fluid.mpvolume", "preview.exr"):
        assert digest(root / "base" / path) == digest(root / "baseAgain" / path)
        assert digest(root / "detail" / path) == digest(root / "replay" / path)
        assert digest(root / "detail" / path) != digest(root / "edit" / path)
    print("PASS · 16³ → 32³ · exact EXR and volume replay · strength edit retained base")


if __name__ == "__main__":
    main()
