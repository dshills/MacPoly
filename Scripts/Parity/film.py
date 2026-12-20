#!/usr/bin/env python3
"""Q22 independent OpenEXR and OCIO checks. Run with Blender's Python distribution."""
import argparse
import json
from pathlib import Path
import subprocess

import numpy as np
import OpenEXR
import PyOpenColorIO as ocio

from film_color import compile_view

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def build(products, target):
    subprocess.run(["xcrun", "swiftc", "-O", "-parse-as-library", "-target", "arm64-apple-macos15.0",
                    "-module-cache-path", str(target.parent / "modules"), "-I", str(products),
                    "-I", str(ROOT / "Sources/PolyGeometry/include"), "-L", str(products),
                    str(HERE / "film_probe.swift"), "-lPolyMetal", "-lPolyEvaluation", "-lPolyCore",
                    "-lPolyGeometry", "-lc++", "-lz", "-o", str(target)], check=True)


def check_film(file, config):
    channels = file.channels()
    head = file.header()
    assert head["macpoly/ocioConfigSHA256"] == config["configDigest"]
    assert head["macpoly/ocioLUTSHA256"] == config["cubeDigest"]
    assert head["macpoly/workingSpace"] == "Linear Rec.709"
    assert head["macpoly/alpha"] == "premultiplied"
    assert json.loads(head["macpoly/ocioDependencies"]) == config["dependencyDigests"]
    assert json.loads(head["macpoly/ocioRoles"]) == config["roles"]
    # Independent vectors from OpenEXR Imf::IDManifest::MurmurHash32.
    for suffix, expected in [("cf3329c", {"Cube": "a8fce865", "Plane": "4159b52a"}),
                             ("0f166b6", {"Rust": "4f34e246"})]:
        assert json.loads(head[f"cryptomatte/{suffix}/manifest"]) == expected

    y, x = np.indices((37, 61), dtype=np.int32)
    i = y * 61 + x
    u, v = x / 64, y / 64
    alpha = (i % 5) / 4
    expected = {}

    def assign(prefix, names, values, dtype=np.float32):
        for key, value in zip(names, values, strict=True):
            expected[prefix + "." + key] = np.broadcast_to(np.asarray(value, dtype=dtype), i.shape)

    direct = [(u - 0.5) * alpha, v * alpha, 8 * u * alpha]
    indirect = [v * 0.25 * alpha, 0.125 * alpha, -0.5 * alpha]
    beauty = [a + b for a, b in zip(direct, indirect)] + [alpha]
    assign("Front.Direct", "RGB", direct)
    assign("Front.Indirect", "RGB", indirect)
    assign("Front.Combined", "RGBA", beauty)
    assign("Back.Combined", "RGBA", beauty, np.float16)
    assign("Front.Depth", "Z", [1000 + i / 128])
    assign("Front.Mist", "Z", [1 - np.exp(-(1000 + i / 128) / 25)])
    assign("Front.Normal", "XYZ", [-0.5, 0, 0.8660254])
    assign("Front.Position", "XYZ", [u, v, 12 - u])
    assign("Front.Vector", "XYZW", [2*u, -v, -u, 2*v])
    assign("Front.Albedo", "RGB", [0.18, u, v])
    object_codes = np.array([0, 0xfedcba98, 0xffffffff], np.uint32)[i % 3]
    assign("Front.ObjectID", ["ID"], [object_codes], np.uint32)
    assign("Front.MaterialID", ["ID"], [21], np.uint32)
    matte = np.array([0, 0xa8fce865, 0x4159b52a], np.uint32).view(np.float32)[i % 3]
    assign("Front.CryptoObject00", "RGBA", [matte, i % 3 != 0, 0, 0])
    assign("Front.CryptoMaterial00", "RGBA", [np.uint32(0x4f34e246).view(np.float32), 1, 0, 0])
    assert set(channels) == set(expected)
    for name, values in expected.items():
        actual = channels[name].pixels
        assert actual.dtype == values.dtype, (name, actual.dtype)
        np.testing.assert_array_equal(actual, values, err_msg=name)
    for comp in "RGB":
        np.testing.assert_array_equal(channels[f"Front.Combined.{comp}"].pixels,
                                      channels[f"Front.Direct.{comp}"].pixels + channels[f"Front.Indirect.{comp}"].pixels)
    return dict(width=61, height=37, layers=2, channels=len(channels), samples=61*37*len(channels),
                maximumChannelError=0, maximumReconstructionError=0)


def run():
    if not __debug__:
        raise RuntimeError("Use Python without -O to run the independent checks")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--products", type=Path, default=ROOT/".build/DerivedData/Build/Products/Release")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--config", type=Path, default=Path("/Applications/Blender.app/Contents/Resources/5.3/datafiles/colormanagement/config.ocio"))
    parser.add_argument("--probe", type=Path, help="Existing isolated native probe")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    probe = args.probe.resolve() if args.probe else out / "film-probe"
    if not args.probe:
        build(args.products.resolve(), probe)
    config, cpu = compile_view(args.config)
    (out / "display.json").write_text(json.dumps(config))
    patches = np.array([[v, v, v] for v in (0, 0.001, 0.01, 0.05, 0.18, 0.9, 1, 4, 10, 50)] +
                       [[1,0,0], [0,1,0], [0,0,1], [0.9,0.3,0.15], [1,0.1,0.5], [0.3,0.1,4]], np.float32)
    (out / "patches.json").write_text(json.dumps(patches.tolist()))
    subprocess.run([probe, "write", out], check=True)
    native = np.asarray(json.loads((out / "display-values.json").read_text()), np.float32)
    cpu.applyRGB(patches)
    delta = np.abs(patches - native)
    with OpenEXR.File(str(out/"layers.exr"), separate_channels=True) as file:
        result = check_film(file, config)
        data = {name: value.pixels for name, value in file.channels().items()}
        for method, compression in [("none", OpenEXR.NO_COMPRESSION), ("zip", OpenEXR.ZIP_COMPRESSION),
                                    ("zips", OpenEXR.ZIPS_COMPRESSION)]:
            meta = dict(compression=compression, type=OpenEXR.scanlineimage)
            meta["macpoly/ocioConfigSHA256"] = config["configDigest"]
            OpenEXR.File(meta, data).write(str(out/f"foreign-{method}.exr"))
    subprocess.run([probe, "read", out], check=True)
    result.update(openEXR=OpenEXR.__version__, ocio=ocio.GetVersion(), ocioConfigSHA256=config["configDigest"],
                  ocioCubeSHA256=config["cubeDigest"], patches=len(patches), maxDisplayError=float(delta.max()),
                  meanDisplayError=float(delta.mean()), foreignReads=["uncompressed", "ZIP", "ZIPS"])
    (out / "film-check.json").write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result, indent=2))
    if not np.isfinite(delta).all() or delta.max() > 0.01:
        raise ValueError("Display approximation exceeded one percent on the pinned patches")


if __name__ == "__main__":
    run()
