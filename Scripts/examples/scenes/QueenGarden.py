"""Carroll's Alice in the Queen's rose garden, with a rigged walk and breathing poses."""
from scenes import parts_alice as alice, parts_alicestage as garden, parts_dusk as dusk


def build(s, pose="stand", hair="honey", quick=False, morning=False):
    clip = {"stand": "Hammer Stand", "walk": "Hammer Walk"}[pose]
    s.tool("scene_new", template="empty")
    alice.materials(s, hair)
    alice.fighter(s, hair=hair)
    alice.stand(s)
    alice.stride(s, reuse_rig=True)
    garden.materials(s)
    stage = garden if morning else dusk
    stage.stage(s, quick=quick)
    stage.light(s)
    s.camera = s.tool("object_add_camera", name="Porch", position=[-1.56, 1.33, 4.0] if morning else [-.7,.76,4.34],
                      target=[0, 1.0, 0] if morning else [0,.92,0], focalLengthMM=55 if morning else 102, setActive=True)
    s.tool("object_add_camera", name="Mirror", position=[-.38, 1.65, 1.16],
           target=[0, 1.59, 0], focalLengthMM=71, setActive=False)
    if not morning:
        dusk.focus(s,s.camera)
        dusk.focus(s,"Mirror",portrait=True)
    s.tool("animation_clip", clip=clip, activate=True)
    s.width, s.height = (1500, 2048) if morning else (1400, 2100)
