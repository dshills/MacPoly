#!/usr/bin/env python3
"""Draft or finish example scenes. See core.py."""
import argparse
import importlib
import sys
import traceback
from core import Scene

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("names", nargs="+")
parser.add_argument("--final", action="store_true", help="replace the files in Examples")
parser.add_argument("--check", action="store_true", help="save and export without a picture or any change to Examples")
parser.add_argument("--scale", type=float, default=0.5, help="draft size compared with the final picture")
parser.add_argument("--spp", type=int, default=64, help="draft samples")
parser.add_argument("--look", help="draft from elsewhere: x,y,z,targetX,targetY,targetZ,focalLength")
options = parser.parse_args()
failed = []
for name in options.names:
    try:
        scene = Scene(name)
        importlib.import_module(f"scenes.{name}").build(scene)
        if options.final:
            scene.final()
        elif options.check:
            scene.check()
        else:
            look = None
            if options.look:
                v = [float(x) for x in options.look.split(",")]
                look = (v[:3], v[3:6], v[6])
            scene.draft(options.scale, options.spp, look)
    except Exception:
        traceback.print_exc()
        failed.append(name)
if failed:
    sys.exit(f"Failed: {', '.join(failed)}")
