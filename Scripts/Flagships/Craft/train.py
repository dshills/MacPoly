"""Midnight Express. A brass dining saloon crossing the city viaduct."""
from math import cos, sin, tau
from random import Random
from kit import Mesh, box, lathe, sphere, cylinder, torus, tube
from scenes.parts_product import camera, light, goblet, lettering, round_rect

TITLE = "Midnight Express"
LENGTH = 2.22
BAYS = 5
HALF = 1.68


def city(s):
    far = s.material("Indigo skyline", (.013, .028, .087), emissive=[.019, .049, .152])
    near = s.material("Near roofs", (.005, .012, .024), emissive=[.003, .009, .024])
    amber = s.material("Drawing rooms", (.9, .46, .19), emissive=[3, 1.27, .31])
    ice = s.material("Office towers", (.28, .7, 1), emissive=[.45, 1.43, 3.65])
    sky = s.material("Blue hour", (.052, .26, .51), emissive=[.052, .26, .63])
    s.mesh("Night sky", box(.4, 60, 320), sky, (-41, -30, -90))
    s.instance("Night sky", "Distant hills", (41, -30, -90))
    s.tool("clip_create", name="City crossing", startFrame=0, endFrame=120, fps=24)
    rng = Random(35)
    for layer, (offset, stride) in enumerate(((26, 6.4), (11.5, 3.6), (4.7, 5.4))):
        line = Mesh()
        for i in range(48):
            z = 7.9 - i * stride
            if layer == 2:
                line.join(box(.19, 6, .14), (0, -1, z))
                line.join(box(.15, .12, .52), (.15, 2.65, z), slot=1)
                continue
            high = rng.uniform(2, 13) if not layer else rng.uniform(.6, 4)
            line.join(box(2, high+3, stride-.23), (0, -3, z))
            for row in range(int(high / .82)+2):
                for k in range(int(stride/.79)):
                    if rng.random() < .4:
                        line.join(box(.06, .3, .39), (1, row*.82-1.56, z-stride*.5+.54+.78*k),
                                  slot=rng.choice((1, 1, 2)))
        name = s.mesh(("Across the river", "Quayside", "Viaduct lamps")[layer], line,
                      [far if not layer else near, amber, ice], (-offset, 0, 0))
        for frame in (0, 120):
            s.tool("keyframe_insert", clip="City crossing", object=name, channel="translation",
                   frame=frame, value=[-offset, 0, frame*.31], interpolation="linear")
    s.tool("animation_clip", clip="City crossing", activate=True)


def compose(s):
    wood = s.material("French polish", (.175, .039, .015), .265, clearcoat=.51,
                      clearcoatRoughness=.18, surfacePattern="woodGrain", patternScale=8)
    brass = s.material("Champagne", (.89, .53, .21), .21, .93)
    shade = s.material("Pleated silk", (.94, .62, .33), .51, emissive=[3.8, 1.64, .38], doubleSided=True)
    green = s.material("Peacock velvet", (.012, .109, .12), .51,
                       surfacePattern="knittedFabric", patternScale=9)
    cream = s.material("Porcelain", (.79, .71, .51), .24, clearcoat=.48)
    ceiling = s.material("Satin vault", (.43, .28, .162), .52)
    silver = s.material("Sterling", (.82, .84, .89), .16, .91)
    carpet = s.material("Claret", (.215, .009, .024), .68, surfacePattern="knittedFabric", patternScale=9)
    glass = s.material("Glazing", (.86, .93, .99), .034, transmission=1, ior=1.49)
    wine = s.material("Claret reserve", (.13, .003, .018), .17, transmission=.4, ior=1.315)
    city(s)
    zmid = -LENGTH*(BAYS-1)/2
    length = LENGTH*BAYS
    hull = Mesh()
    hull.join(box(2*HALF, .1, length), (0, -.1, 0))
    hull.join(box(.74, .014, length), (0, 0, 0), slot=3)
    hull.join(box(2*HALF, .2, length), (0, 2.59, 0), slot=2)
    hull.join(box(.74, .03, length), (0, 2.566, 0))
    for j in range(BAYS):
        for inset in (0, .041):
            hull.join(box(.647-inset*2, .001, .02), (0, .014, j*LENGTH+zmid+inset), slot=1)
    for sign in (-1, 1):
        hull.join(box(.017, .015, length), (.31*sign, 0, 0), slot=1)
        hull.join(box(.061, .78, length), (HALF*sign, 0, 0))
        hull.join(box(.082, .48, length), (HALF*sign, 2.12, 0))
        hull.join(box(.23, .078, length, .014), (1.583*sign, .77, 0))
        hull.join(box(.4, .142, length, .04), (1.49*sign, 2.17, 0))
        for x, y in ((1.47, .83), (1.302, 2.17), (1.29, 2.295), (.37, 2.57)):
            hull.join(box(.018, .023, length), (x*sign, y, 0), slot=1)
        for x in (1.24, 1.31, 1.38, 1.45):
            hull.join(tube([(x*sign, 2.386, -length/2), (x*sign, 2.386, length/2)], .018), slot=1)
    s.mesh("Dining car", hull, [wood, brass, ceiling, carpet], (0, 0, zmid))
    s.mesh("End bulkhead", box(3.41, 2.7, .1), wood, (0, 0, zmid-length/2))
    s.mesh("Vestibule", box(.86, 2.26, .11, .05), green, (0, 0, zmid-length/2+.08))
    s.mesh("Saloon number", lettering("07", .18), brass, (0, 1.6, zmid-length/2+.138), (90, 0, 0))

    # The full bays are linked. A change to one banquette carries down the car.
    windows, drapes, seat, table, lamp = (Mesh() for _ in range(5))
    windows.join(box(.14, 2.16, .39, .02), (HALF, 0, -LENGTH/2))
    windows.join(box(.017, 1.38, 1.88), (HALF, .77, 0), slot=2)
    for w,h,x,r in ((1.88, 1.41, 1.62, .042), (1.807, 1.335, 1.596, .012)):
        windows.join(tube([(x, 1.474+y,z) for z,y in round_rect(w,h,.16)], r, 10, closed=True), slot=1)
    for sign in (-1,1):
        rows = []
        for j in range(24):
            v = j/23
            width = .15+.32*(v-.33)**2+.13*v
            rows.append([(1.497+.045*cos(tau*k/10), .852+1.29*v+.012*sin(tau*k/10),
                          sign*(1.104-width*k/40)) for k in range(41)])
        drapes.grid(rows, flip=sign>0)
        drapes.join(box(.13, .063, .236, .025), (1.51, 1.243, sign*1.002), slot=1)
    for y in (1.245, 1.294, 1.352):
        windows.join(box(.037, .017, .16, .007), (1.592, y, -LENGTH/2), slot=1)
    seat.join(box(1.1, .4, .59, .031), (1.027, .01, 0))
    for y in (1.245, 1.294, 1.352):
        windows.join(box(.037, .017, .16, .007), (1.592, y, -LENGTH/2), slot=1)
    seat.join(box(1.12, .195, .61, .067, 5), (1.027, .336, 0), slot=1)
    for y in (1.245, 1.294, 1.352):
        windows.join(box(.037, .017, .16, .007), (1.592, y, -LENGTH/2), slot=1)
    seat.join(box(1.14, 1.11, .14, .05, 4), (1.027, .08, -.275))
    for i in range(8):
        seat.join(box(.14, .705, .2, .059, 5), (.537+.14*i, .475, -.176), slot=1)
    for y in (1.245, 1.294, 1.352):
        windows.join(box(.037, .017, .16, .007), (1.592, y, -LENGTH/2), slot=1)
    seat.join(box(1.127, .037, .175, .017), (1.027, 1.167, -.245), slot=2)
    seat.join(box(.11, .336, .625, .045), (.503, .406, -.021))
    seat.join(box(.12, .09, .635, .04), (.502, .685, -.006), slot=1)
    table.join(box(1.05, .06, .707, .024), (.993, .71, 0))
    table.join(box(1.057, .017, .713, .008), (.993, .728, 0), slot=1)
    table.join(cylinder(.067, .71), (.993, 0, 0), slot=1)
    table.join(cylinder(.226, .025, bevel=.011), (.993, 0, 0), slot=1)
    for sign in (-1, 1):
        table.join(lathe([(0,0), (.07,0), (.141,.015), (.138,.021), (.079,.008), (0,.008)], 48),
                   (.86, .771, sign*.192), slot=2)
        table.join(torus(.13,.0025,56,8), (.86, .791, sign*.192), slot=1)
        table.join(torus(.11,.0017,56,8), (.86,.788,sign*.192), slot=1)
        for side in (-1, 1):
            x = .86+sign*side*.183
            table.join(box(.016,.009,.146,.004), (x,.771,sign*.254), slot=3)
            if side == 1:
                table.join(box(.022,.007,.09,.003), (x,.771,sign*.138), slot=3)
            else:
                table.join(box(.029,.008,.038,.003), (x,.771,sign*.166), slot=3)
                for k in range(4):
                    table.join(box(.004,.005,.05,.002), (x+.008*k-.012,.773,sign*.123), slot=3)
        table.join(box(.123,.013,.106,.006), (.86,.78,sign*.186), (0,21*sign,0), slot=4)
        table.join(box(.14,.003,.018,.001), (.86,.794,sign*.186), (0,21*sign,0), slot=1)
    lamp.join(lathe([(0,0), (.132,0), (.111,.023), (.046,.052), (.019,.094), (.016,.334),
                     (.046,.363), (.024,.423), (.01,.653), (0,.661)], 56))
    lamp.join(sphere(.041), (0,.16,0))
    lamp.join(sphere(.023), (0,.663,0))
    folds = [[((r+.006*(-1)**k)*cos(k*tau/96), y, (r+.006*(-1)**k)*sin(k*tau/96))
              for k in range(96)] for y, r in ((.341, .181),(.625,.098))]
    lamp.grid(folds, closed_u=True, slot=1, smooth=False, flip=True)
    for y,r in ((.341,.182),(.625,.1)):
        lamp.join(torus(r,.009,96,8), (0,y,0))
    claret = goblet(.214,.047,.034,.55,32)
    for bay in range(BAYS):
        z = -LENGTH*bay
        def place(label, mesh, materials, at, scale=(1,1,1)):
            if bay == 0:
                s.mesh(label, mesh, materials, at, scale=scale)
            else:
                s.instance(label, f"{label} {bay+1}", at, scale=scale)

        place("Ceiling light", sphere(.193), shade, (0, 2.56, z), (1, .47, 1))
        place("Binnacle", torus(.198, .022), brass, (0, 2.531, z))
        for sign, side in ((-1, "River"), (1, "Hills")):
            flip = (sign, 1, 1)
            place(f"{side} windows", windows, [wood, brass, glass], (0, 0, z), flip)
            place(f"{side} curtains", drapes, [carpet, brass], (0, 0, z), flip)
            place(f"{side} seat", seat, [wood, green, brass], (0, 0, z-.761), flip)
            if bay or sign == 1:
                s.instance(f"{side} seat", f"{side} return {bay}", (0, 0, z+.761), scale=(sign, 1, -1))
            place(f"{side} table", table, [wood, brass, cream, silver, green], (0, 0, z), flip)
            place(f"{side} lamp", lamp, [brass, shade], (sign*1.29, .77, z))
            place(f"{side} claret", claret, [glass,wine], (sign*1.168,.77,z+.211))
            place(f"{side} second glass", claret, [glass,wine], (sign*1.168,.77,z-.211))
            s.tool("object_add_light", name=f"{side} pool {bay}", kind="point", color=[1, .525, .19],
                   position=[sign*1.23, 1.093, z], range=2.5, intensity=2.35, castsShadows=True)
        light(s, f"Downlight {bay}", (0, 2.434, z), (0, 0, z), (.69, 1.45), (1, .64, .35), 2.6)
    s.tool("environment_set", preset="studio", ambientIntensity=.025, exposureStops=-1.2,
           backgroundColor=[.015, .037, .086], hdriVisibleInBackground=False)
    light(s, "Passing light", (-1.51, 1.84, -.12), (-.3, 1, -.51), (.71, 1.2), (.19,.51,1), 3.55)
    camera(s, "Dinner for two", (.091, 1.38, 1.064), (-.71, 1.214, -.64), 21, 3.2)
