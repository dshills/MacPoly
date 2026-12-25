"""A small off-road racing buggy at a bend in a red canyon, ready for a game: one mesh for each moving part, one set of
hand-painted pictures, five motions, detail levels and collision shapes. Everything named "Stage ..." is only scenery."""
from kit import *
from scenes.parts_canyonbuggy import *


def build(s):
    open_with_sky(s)
    layout, pictures, _ = paint(s._temp / "pictures")
    s.material("Buggy Paint", (1, 1, 1), 1, 1, emissive=[1.7, 1.7, 1.7])
    for channel, path in pictures.items(): s.tool("image_add", name=path.stem, path=str(path))
    s.tool("build_steps", label="Buggy Paint", steps=[{"op": "material.texture", "materialID": "Buggy Paint", "channel": channel, "imageID": path.stem} for channel, path in pictures.items()])
    assemble(s, "Buggy Paint", layout)
    game_ready(s)
    animate(s)
    canyon(s)
    stage_motion(s)
    light(s)
    s.frame, s.spp, s.usdz_animation = 0, 300, True
