# Why rough surfaces look different since December 2026

On 24 December 2026 the live view changed how much of the sky a surface reflects. **Rough dark surfaces are darker and metals are brighter on purpose.** Pictures and reference values from before that day hold the old fault.

## What was wrong

The live view added a part of the sky to every surface. The part grew with roughness and did not depend on the color or the index of refraction. A gray haze lay over cloth, soil, asphalt, bark and matt paint. Metals lost light instead. The ray traced picture never did this.

Calculated share of an even sky that a surface reflects, seen straight on:

| Surface | Roughness | Live view before | Ray tracer | Live view now |
|---|---:|---:|---:|---:|
| Black, ior 1.5 | 0.3 | 9.4 % | 4.0 % | 3.9 % |
| Black, ior 1.5 | 0.7 | 16.6 % | 2.9 % | 2.8 % |
| Black, ior 1.5 | 1.0 | 22.0 % | 1.4 % | 1.4 % |
| Bright metal, 0.9 | 0.5 | 77.5 % | 91.6 % | 89.0 % |
| Darker metal, 0.3 | 1.0 | 35.0 % | 12.2 % | 13.1 % |

The ray tracer column is an integral over its surface model. Over all angles and roughness steps tried, the largest error is now 1.4 points for clear surfaces and 5 for metals. Before, it was 21 to 23 points.

## What to expect

- **Rough dark surfaces:** darker and richer in color.
- **Bright metals:** brighter, most of all at medium roughness. Dark rough metals get darker.
- **Clear coat:** a rough coat adds less gray. A smooth one looks almost the same.
- **Cloth with sheen:** deep in the middle, with a soft bright rim. Before, the sky added a quarter of the sheen color even seen straight on, so dark velvet looked like pale paint. Fibers now also shade what lies below them, by as much as they send back.
- **Smooth plastic:** a little darker at the middle, because the old extra part began at low roughness.
- **Ray traced pictures with real-world light units:** only cloth with sheen changes. The sky now lights the same fiber model as lamps do.
- **Ray traced pictures of new scenes:** new projects start with **Realistic surfaces**, which brings the same surface model to simple light. Lamps keep their brightness, and light still passes through glass onto what lies behind it.
- **Ray traced pictures of older projects:** unchanged, bit for bit, until someone turns on **Realistic surfaces**. This path has no compensation for light that bounces several times inside a rough surface, so rough metal comes out darker there than in the live view (at roughness 1 and a metal of 0.6, 18 % instead of 35 %). Its cloth keeps the old pale sheen.

A scene that is too dark now was lit by the haze. Give it more light, or raise its sky or exposure. Do not put the haze back.

## Where it is

`facetFit` and `skyShare` in `Sources/PolyMetal/Shaders/MacPolyShaders.metal`, and the same text in `ShaderSources.swift`. They use the fit of `ptSurfaceEnergy` in the ray tracer, and `sheenReach` and `sheenBalance` have twins there too, so change both together. `RoughReflectionTests` compares the live view with the ray traced picture, with real-world light units, for plain, metal, coated and cloth balls at five roughness steps and three angles. When it fails, the live view is wrong, not the number in the test, unless the ray tracer changed too.

Light from the sun and from lamps uses a slightly different shadowing term between facets than the ray tracer. That adds no haze and is a change of its own.
