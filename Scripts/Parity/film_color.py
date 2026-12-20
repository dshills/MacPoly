#!/usr/bin/env python3
"""Compile an OCIO display processor to MacPoly's portable, signed-HDR LUT."""
import argparse
import base64
import hashlib
import json
from pathlib import Path

import numpy as np
import PyOpenColorIO as ocio


def digest(data):
    return hashlib.sha256(data).hexdigest()


def compile_view(config_path, display="sRGB", view="AgX", look="", size=65, exposure=0.0):
    if not -32 <= exposure <= 32 or size not in (17, 33, 65):
        raise ValueError("Unsupported exposure or cube dimension")
    config = ocio.Config.CreateFromFile(str(config_path))
    source = "Linear Rec.709"
    if config.getColorSpace(source) is None:
        raise ValueError("The config must name MacPoly's Linear Rec.709 input space")
    transforms = ocio.GroupTransform()
    if look:
        transforms.appendTransform(ocio.LookTransform(src=source, dst=source, looks=look))
    transforms.appendTransform(ocio.DisplayViewTransform(src=source, display=display, view=view))
    processor = config.getProcessor(transforms)
    files = sorted(Path(x).resolve() for x in processor.getProcessorMetadata().getFiles())
    dependencies = {}
    for path in files:
        if not path.is_file():
            raise ValueError(f"Missing OCIO dependency {path}")
        key = path.relative_to(config_path.resolve().parent).as_posix() if path.is_relative_to(config_path.resolve().parent) else path.name
        if key in dependencies:
            raise ValueError(f"Ambiguous dependency {key}")
        dependencies[key] = digest(path.read_bytes())
    axis = np.sinh(np.linspace(-4, 12, size, dtype=np.float32)) * 0.01
    blue, green, red = np.meshgrid(axis, axis, axis, indexing="ij")
    data = np.stack([red, green, blue], axis=-1).astype("<f4")
    cpu = processor.getDefaultCPUProcessor()
    cpu.applyRGB(data.reshape(-1, 3))
    if not np.isfinite(data).all():
        raise ValueError("OCIO processor generated a non-finite value")
    raw = data.tobytes(order="C")
    result = dict(version=1, workingSpace=source, display=display, view=view, look=look,
                  configDigest=digest(config_path.read_bytes()), dependencyDigests=dependencies,
                  roles=dict(config.getRoles()), exposure=exposure, dimension=size,
                  cube=base64.b64encode(raw).decode("ascii"), cubeDigest=digest(raw))
    return result, cpu


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--display", default="sRGB")
    parser.add_argument("--view", default="AgX")
    parser.add_argument("--look", default="")
    parser.add_argument("--size", type=int, choices=[17, 33, 65], default=65)
    parser.add_argument("--exposure", type=float, default=0.0)
    args = parser.parse_args()
    lut, _ = compile_view(args.config, args.display, args.view, args.look, args.size, args.exposure)
    args.destination.write_text(json.dumps(lut, sort_keys=True, separators=(",", ":")))
    print(f"{args.destination}  {lut['cubeDigest']}")
