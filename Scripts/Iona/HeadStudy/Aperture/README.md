# Aperture · four editable eye studies

This is a local art experiment for the 199,795-vertex Head II portraits.
No gallery defaults, public APIs or project formats change. Run from the
MacPoly source root on a Mac with the Release libraries, Python, NumPy,
OpenCV and SciPy. Set PRODUCTS to the absolute build products directory
and PYTHON to the Python interpreter if needed.

```sh
bash Scripts/Iona/HeadStudy/Aperture/run.sh /path/to/input /path/to/new-folder
```

The private input folder contains seed/{Kenji,Priya,Amara,Evan}.macpoly,
Inputs/References/*.png and Inputs/Renders/*.png named after the same four
characters. Use the Poise result for Kenji and the Studio 51 portraits for
the others. Keep the paired front renders intact. Source images and projects
are excluded from Git. The input checksum list covers all twelve inputs.
Use a fresh destination. The replay leaves its working data in .build.

Vision finds eye and brow landmarks on the reference and the source render.
The same bounded adjustment drives both sides of all four heads. Treat the
60 mm spacing as a common unit, not a physical measurement from a photograph.
Lids, brow hairs, sclera, rim and lashes follow the local deformation. The
pose corrections are differences between the deformed pose and rest fields.
Keep optical offsets in Eye • rest to avoid folding the undeformed mesh.
Redistribute the inner iris rings separately from the surrounding tissue.
A small depth correction protects the iris against the sclera over the
saved take. The two area lights are editable scene objects.

Check reopened motion over 145 half frames per take. Test closed-lid depth,
brow root and tip samples, and both projected diagonals of each iris cell.
The shape statistic is a ratio of singular values in head-local XY on ring 7.
It does not measure the visible pupil after refraction. Neither this nor
the landmark residual measures resemblance. The checks cover the supplied
take, not arbitrary key combinations or every possible surface intersection.

For the lighting control, compile isolated.swift and stage.swift together
using the same swiftc flags as run.sh plus -parse-as-library. Pass the
seed folder, a fresh output folder and the four names to the executable.
This renders the original heads with just the two lamp changes. The
renderer reports a material approximation on these portraits. Compare
the control to the final output before attributing gains to the fit.
