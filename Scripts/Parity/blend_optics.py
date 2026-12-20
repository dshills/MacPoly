#!/usr/bin/env python3
"""Compare Blender-authored camera/light data after a native package round trip."""
import argparse
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def main():
    scripts = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", type=Path, default=scripts.parents[1] / ".build/DerivedData/Build/Products/Release/macpoly")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--output", type=Path, required=True)
    opts = parser.parse_args()
    opts.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="optics-", dir=opts.output.parent) as folder:
        root = Path(folder).resolve()
        private = dict(HOME=str(root), TMPDIR=str(root), PATH="/nonexistent")

        def run(*cmd, env, code=0):
            result = subprocess.run(cmd, env=env, capture_output=True, timeout=120, text=True)
            if result.returncode != code:
                raise RuntimeError(f"{cmd} exited {result.returncode}\n{result.stdout[-900:]}\n{result.stderr[-900:]}")
            return result.stdout

        def blender(mode):
            return run(opts.blender, "--background", "--factory-startup", "--disable-autoexec", "--threads", "1",
                       "--python-exit-code", "1", "--python", scripts / "blend_optics_blender.py", "--", mode, root,
                       env=dict(os.environ, HOME=str(root), OMP_NUM_THREADS="1"))

        def native(*args, code=0):
            return run(opts.cli.resolve(), "blend", *args, env=private, code=code)

        def read(name):
            project = root / (name + ".macpoly")
            scene = json.loads((project / "scene.json").read_text())
            render = json.loads((project / "render.json").read_text())
            items = {x["name"]: x for x in scene["objects"]}
            assert scene["activeCameraID"] == render["activeCameraID"] == items["Long"]["id"]
            assert render["width"] == 720 and render["height"] == 1280
            assert abs(items["Long"]["camera"]["focalLengthMM"] - 112) < 1e-5
            assert abs(items["Wide"]["camera"]["focalLengthMM"] - 47.25) < 1e-5
            assert abs(items["Portrait"]["camera"]["orthographicWidth"] - 4.21875) < 1e-5
            assert items["Desk"]["light"]["range"] == 12 and not items["Desk"]["light"]["castsShadow"]
            assert items["Sky"]["light"]["intensity"] == 5 and items["Sky"]["light"]["castsShadow"]
            assert abs(items["Key"]["light"]["innerConeAngleDegrees"] - 30) < 1e-5
            assert abs(items["Key"]["light"]["outerConeAngleDegrees"] - 40) < 1e-5
            assert items["Softbox"]["light"]["areaWidth"] == 2 and items["Softbox"]["light"]["areaHeight"] == 3
            return items

        blender("author")
        for name in ["Disk", "Panorama"]:
            blocked = root / (name + ".macpoly")
            native("convert", root / (name + ".blend"), blocked, "--accept-losses", code=4)
            assert not blocked.exists()
        source = root / "Source.blend"
        doc = root / "First.macpoly"
        native("convert", source, doc, code=4)
        assert not doc.exists()
        native("convert", source, doc, "--accept-losses")
        read("First")
        native("save", doc, root / "Returned.blend", "--accept-losses")
        native("convert", root / "Returned.blend", root / "Again.macpoly", "--accept-losses")
        read("Again")
        log = blender("compare")
        control = blender("library")
        result = json.loads((root / "measurements.json").read_text())
        a, b = result["original"], result["native"]
        assert a["active"] == b["active"] == "Long"
        assert a["size"] == b["size"] == [720, 1280]
        assert a["objects"].keys() == b["objects"].keys() and len(a["objects"]) == 7
        maximum = {}
        for name, fields in a["objects"].items():
            for key, original in fields.items():
                saved = b["objects"][name][key]
                if isinstance(original, list):
                    error = max(abs(x-y) for x, y in zip(original, saved, strict=True))
                    assert error < 1e-5, (name, key, error)
                    maximum[key] = max(maximum.get(key, 0), error)
                else:
                    assert original == saved, (name, key, original, saved)
        result.update(maxAbsoluteError=maximum, nativeReopens=2, refused=["disk", "panorama", "no approval"],
                      warnings=[line for line in log.splitlines() if line.startswith("Warning:")],
                      blenderLibraryWarnings=[line for line in control.splitlines() if line.startswith("Warning:")])
        opts.output.write_text(json.dumps(result, indent=2, sort_keys=True)+"\n")


if __name__ == "__main__":
    main()
