# Collision shapes

Physics does not test the visible mesh of a moving object. It uses a simpler shape around it, which is faster and steadier.

| Shape | Use it for |
|---|---|
| Automatic | A good start. Moving objects get a hull, obstacles their exact surface |
| Box, Sphere | Crates, books, balls. The fastest choice |
| Capsule, Cylinder | Rods, cans, wheels. A capsule runs along the longest side of the object, and a cylinder the way it fits closest. Cylinders are truly round, so they roll smoothly |
| Hull | Anything else without deep hollows. It wraps the object like cling film, with up to 128 corners |
| Exact surface | Obstacles only: floors, stairs, bowls, terrain |
| Game Asset shapes | Objects with hollows that move, such as a mug or a chair. Choose **Keep Openings Free** in **Game Asset** to fit hulls to the hollows, or add boxes, balls and hulls yourself. They act as one body. Where they overlap, their weight counts once |

Shapes follow the evaluated mesh and the object's scale, also when it is uneven or mirrored.

## Good to know

- Obstacles push toward the outside of their faces. If things fall into a closed obstacle or are thrown out of a hollow one, check its normals. A container needs walls with thickness, or normals that point inward.
- A single open sheet, such as a plane, holds things on both sides.
- Flat objects get a thickness of one millimetre or less.
- Box, sphere, capsule and cylinder enclose the whole object. If something seems to float, choose Hull or a closer shape.
- A ball or capsule from Game Asset on an unevenly scaled object becomes a hull of 126 corners.
