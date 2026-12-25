import macpoly
with macpoly.script("Evening room", needs=["document.edit", "document.read", "mesh.read", "mesh.edit", "tools.run"]) as s:
    t = s.tools
    for name in [o.name for o in s.objects()]: t.object_delete(object=name)
    def paint(name, color, rough=.7, metal=0, **k):
        t.material_create(name=name, base_color=(*color, 1), roughness=rough, metallic=metal, **k); return name
    wall = paint("Wall", (.62, .5, .42), .95); floor = paint("Floor", (.3, .17, .09), .45); wood = paint("Wood", (.24, .12, .06), .5)
    cloth = paint("Cloth", (.16, .3, .32), .95); cream = paint("Cream", (.8, .74, .64), .9); brass = paint("Brass", (.8, .55, .25), .3, 1)
    clay = paint("Clay", (.62, .28, .16), .7); leaf = paint("Leaf", (.1, .25, .08), .6); dark = paint("Dark", (.04, .035, .03), .6)
    shade = paint("Shade", (.85, .7, .5), .9, emissive=(1.1, .62, .28), double_sided=True)
    panel = paint("Panel", (.8, .8, .8), .9, emissive=(.9, 1.6, 2.4))
    def add(kind, name, material, at, scale=None, turn=None, **k):
        t.object_add_primitive(kind=kind, name=name, material=material, **k)
        t.object_transform(object=name, translation=at, scale=scale or (1, 1, 1), rotation_degrees=turn or (0, 0, 0))
    def box(name, material, at, size, turn=None): add("cube", name, material, at, size, turn, size=1)
    box("Floor", floor, (0, -.05, 0), (7, .1, 6)); box("Back Wall", wall, (0, 1.4, -2.05), (7, 3, .1)); box("Side Wall", wall, (-3.05, 1.4, 0), (.1, 3, 6))
    box("Other Wall", wall, (3.05, 1.4, 0), (.1, 3, 6)); box("Ceiling", cream, (0, 2.75, 0), (7, .1, 6))
    box("Rug", cream, (.1, .01, .2), (3, .02, 2))
    box("Seat", cloth, (.1, .32, -1.25), (2, .28, .85)); box("Back", cloth, (.1, .66, -1.62), (2, .6, .2))
    for x in (-.98, 1.18): box(f"Arm {x}", cloth, (x, .45, -1.25), (.2, .45, .9))
    box("Cushion", clay, (-.55, .62, -1.4), (.42, .4, .14), (-15, 12, 8)); box("Cushion Two", cream, (.8, .62, -1.4), (.42, .4, .14), (-15, -14, -6))
    # table, lamp and things that throw shadows
    box("Side Table", wood, (-1.75, .52, -1.3), (.62, .05, .62))
    for x in (-2.02, -1.48):
        for z in (-1.57, -1.03): box(f"Leg {x} {z}", wood, (x, .25, z), (.04, .5, .04))
    add("cylinder", "Lamp Foot", brass, (-1.8, .56, -1.35), radius=.1, height=.03); add("cylinder", "Lamp Stem", brass, (-1.8, .74, -1.35), radius=.012, height=.36)
    add("cylinder", "Lamp Shade", shade, (-1.8, 1.02, -1.35), radius=.19, height=.26, cap_ends=False)
    add("uvSphere", "Apple", clay, (-1.55, .595, -1.1), radius=.05)
    box("Coffee Table", wood, (.1, .38, .1), (1.1, .05, .6))
    for x in (-.38, .58):
        for z in (-.13, .33): box(f"Foot {x} {z}", wood, (x, .18, z), (.04, .36, .04))
    add("cylinder", "Vase", clay, (.35, .53, .1), radius=.07, height=.25); add("torus", "Ring", brass, (-.1, .43, .15), major_radius=.09, minor_radius=.02)
    for i, (x, z, a) in enumerate([(.36, .1, 0), (.31, .08, 22), (.4, .13, -20), (.35, .05, 10)]): add("cylinder", f"Stem {i}", leaf, (x - a*.004, .82, z), turn=(0, 0, a), radius=.008, height=.45)
    for i, (x, z) in enumerate([(.36, .1), (.22, .08), (.5, .13), (.3, .05)]): add("uvSphere", f"Bud {i}", cream, (x, 1.06, z), radius=.045)
    # a picture shelf under the spot
    box("Shelf", wood, (.9, 1.5, -1.9), (1.2, .04, .22)); box("Frame", dark, (.65, 1.77, -1.95), (.36, .5, .03), (-6, 0, 0)); box("Print", cream, (.65, 1.77, -1.93), (.28, .42, .02), (-6, 0, 0))
    add("cone", "Cone", brass, (1.05, 1.64, -1.88), radius=.07, height=.24); add("uvSphere", "Ball", clay, (1.28, 1.585, -1.87), radius=.065)
    # glowing panel on the right wall, a chair in front of it
    box("Glow Panel", panel, (2.96, 1.4, -1.0), (.03, 1.1, .5))
    box("Chair Seat", wood, (2.05, .45, -.35), (.45, .04, .45), (0, 20, 0))
    for i, z in enumerate((-.52, -.35, -.18)): box(f"Chair Bar {i}", wood, (1.83 - .06*i, .75, z - .0), (.035, .6, .035))
    for i, (x, z) in enumerate([(1.8, -.5), (1.93, -.1), (2.2, -.6), (2.28, -.2)]): add("cylinder", f"Chair Leg {i}", wood, (x, .22, z), radius=.02, height=.44)
    t.object_add_light(name="Table Lamp", kind="point", position=(-1.8, 1.02, -1.35), color=(1, .68, .36), intensity=5, casts_shadows=True)
    t.light_edit(action="set", light="Table Lamp", size=.05)
    t.object_add_light(name="Wall Spot", kind="spot", position=(1.3, 2.6, -1.0), target=(.9, 1.6, -1.95), color=(1, .84, .62), intensity=9, inner_cone_degrees=24, outer_cone_degrees=38, casts_shadows=True)
    t.light_edit(action="set", light="Wall Spot", size=.04)
    t.object_add_light(name="Glow", kind="area", position=(2.92, 1.4, -1.0), target=(0, 1.0, -.4), color=(.42, .68, 1), intensity=9, width=.5, height=1.1, casts_shadows=True)
    t.object_add_camera(name="View", position=(-.35, 1.55, 3.9), target=(.32, .98, -1.2), focal_length_mm=29, set_active=True)
    t.environment_set(preset="studio", ambient_intensity=.05)
    print(t.light_edit(action="inspect", light="Wall Spot"))
