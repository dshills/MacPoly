# Surface-1 shading and sampling

The [distributed rendering plan](../specs/DISTRIBUTED_RENDERING_PLAN.md) calls for a portable rendering reference. This describes the simple-light, uncalibrated path through [MacPolyPathTracer.metal](../Sources/PolyMetal/Shaders/MacPolyPathTracer.metal) and [MetalPathTracer.swift](../Sources/PolyMetal/MetalPathTracer.swift). Treat a change in these equations, constants or lookup data as a profile revision. Qualify each worker build independently. The CPU checks here establish reference numbers. A GPU comparison requires the raw film tests in the plan.

Two details matter when porting the default material. Its matte appearance includes a dielectric GGX reflection. A constant primary background still permits indirect light from the built-in studio dome. Omitting either changes the result.

## Coordinate and data conventions

| Input | Interpretation |
| --- | --- |
| Camera | Perspective pinhole. Meters, right-handed, +Y up, local −Z forward. Focal length in mm. Column vectors and column-major matrices. The projection matrix already contains the lens and aspect. |
| Film | Integer pixel coordinates from the top left. Use full-film coordinates even for tiled execution. A frame's evaluated geometry and matrices already account for shot, tick and frame rate. |
| Mesh | Local Float32 positions and normals, UV origin at top left, UInt32 triangle indices. A vertex split preserves distinct corner UVs and normals. The instance selects one material. |
| Color | Scene-linear RGB in sRGB primaries. Multiply the linear material factor by the linear texture sample and saturate each component. A missing map multiplies by white. |
| Texture | Straight RGBA8 in sRGB for color and linear alpha. Sample the base level, repeat both axes, bilinear interpolation in linear light. For normalized component c, decode as c/12.92 through 0.04045 and ((c+0.055)/1.055)^2.4 above it. Opaque coverage is independent of texture alpha. |
| Point light | Position in meters, linear RGB times simple intensity divided by squared distance. No conversion from radiant power, angular spread, range cutoff or soft shadows. |
| Result | Top-to-bottom, packed little-endian Float32 RGBA, premultiplied, scene-linear. No display transfer, exposure, glow, denoising or quantization at the worker. |

[GPUResourceCache.mapArray](../Sources/PolyMetal/GPUResourceCache.swift) resizes base maps to the largest width and height of their array before sampling. A non-Apple worker should consume the same resolved bytes or refuse mixed image sizes until a matching resampler is tested. Start cross-device tests with equal-size maps. The surface-1 Metal adapter rejects more than 16 point lights and nonzero dome rotation. Above 16 lights, [LightShapes](../Sources/PolyMetal/LightShapes.swift) groups them and uses object identifiers to break position ties. That case needs separate ordering and sampling evidence before cross-device qualification.

## CUDA tracer revision 2

An M4 Pro texture ramp measured all 256 sRGB codes on the grid
`round(linear × 4095) / 4095`. [Trace.cu](../Workers/Portable/Trace.cu)
uses this grid for each decoded color texel **before** bilinear filtering.
A difference of one grid step can change the probability of choosing GGX
and send an entire indirect path in a different direction. Linear material
factors, alpha and film storage retain their existing precision.

The CUDA camera uses reciprocal multiplication for raster and projection
scaling and rounds the reciprocal length once. A sample on the boundary
between opaque triangles can select different primitives across devices.
For a primary hit, test the four corners at ±2 × Float32 epsilon on each
normalized device coordinate axis (under 0.0005 pixel per axis at UHD).
Give the original path half the weight. Each corner contributes one eighth,
reusing the original for a miss or the same primitive. Shade a competing
primitive using the same path random draws. Center coverage determines alpha
and primary misses remain unchanged. Ambiguous boundaries can require four
additional visibility queries and shading for competing primitives.

The optimized worker always traces the center. For beauty renders at four
samples or more, [Visibility.hpp](../Workers/Portable/Visibility.hpp) can
skip the corner queries when one triangle covers an expanded 16 × 16 tile
and remains closer than every potential occluder. It bounds the projected
edge functions and pairwise inverse-depth differences over the whole tile.
Checking just its corners could miss a narrow blocker. The expansion includes
one pixel on each side and an allowance for Float32 rounding.

The worker retains all four probes for uncertain tiles, clipping or
conditioning risks, unavailable mask storage, more than 256 instanced
triangles or over four million tile-triangle pairs. OptiX hit objects
provide the closest primitive for probes. Only shadow rays stop at the
first blocker. Batching parameter uploads preserves individual launches,
absolute sample indices and the existing Float32 reduction order.

The revision travels alongside `surface-1` in the worker advertisement and
transfer receipt. The coordinator includes it in the delivery profile so
a resumed job cannot silently mix revisions. The scene format is unchanged.

## Sampler vectors

Run the standalone [CPU checks](../Scripts/Distributed/SamplerVectors.swift) from the repository root.

```sh
swift Scripts/Distributed/SamplerVectors.swift
```

The script verifies six pixel addresses, two direct-light probes and eight block reductions. The R2 reference rounds multiplies and adds separately to binary32. Inspect any platform-dependent contraction at the first differing expression. Compare the integer states and draws exactly.

| x, y | Absolute sample | Jitter x, y | Initial state in hex | First three draw numerators |
| --- | ---: | --- | --- | --- |
| 0, 0 | 0 | 0.20550025, 0.049805522 | 9a46e4e2 | 11459771, 4618884, 2355313 |
| 2, 1 | 0 | 0.9225565, 0.73300254 | 5d43e05a | 14547618, 910006, 10522362 |
| 37, 9 | 15 | 0.38489723, 0.3689251 | fc21c8fa | 3199308, 15010438, 12841180 |
| 37, 9 | 16 | 0.13977528, 0.9387655 | 0b0e2a1d | 13046281, 4144354, 10367264 |
| 327, 211 | 63 | 0.14263153, 0.18312836 | e4f22cc3 | 1867571, 207720, 13702142 |
| 3839, 2159 | 4095 | 0.009765625, 0.56884766 | 35c46bca | 9081006, 15245591, 10617929 |

Use unsigned 32-bit wraparound, logical shifts, XOR and a fixed seed of `0x9e3779b9`. For `s = sampleStart + localIndex`, compute the following.

```text
pcg(v)
    a = 747796405*v + 2891336453
    b = ((a >> ((a >> 28) + 4)) XOR a) * 277803737
    return (b >> 22) XOR b

p      = pcg(1973*x + 9277*y + 26699*seed + 911)
shift  = (p & 65535, p >> 16) / 65536.0
jitter = fract(shift + (s+1) * (0.7548776662466927, 0.5698402909980532))
state  = pcg(x + 4099*y + 104729*s + 65537*seed + 17)
draw()
    state = pcg(state)
    return (state & 0x00ffffff) / 16777216.0
```

The camera jitter never advances the path RNG. The first ordinary hit consumes one draw for the lobe and two for its direction. Subsequent hits may first consume a lamp selection draw and later a roulette draw. Neither host identity, task attempt, tile index nor frame number changes the RNG address. Calibrated Sobol scrambling and the calibrated camera response are outside this profile.

## Camera and hits

1. Compute the camera-relative inverse `inverse(projection × (view × translation(eye)))` in Double and cast to Float32. Use `uv = ((x,y) + jitter) / (width,height)` and `ndc = (2u−1,1−2v)`. Unproject at z=0 and z=1. Divide by homogeneous w when its absolute value exceeds 1e−6, otherwise divide by one.
2. Trace from the eye in the direction of far minus near normalized with a precise reciprocal square root. Fall back to (0,0,−1) for nonfinite or ≤1e−12 squared length. Use the camera's near and far as ray distances. Secondary rays use [0.001, 1e6] meters.
3. At a hit with barycentrics (u,v), interpolate position, normal and UV with weights (max(0,1−u−v),u,v). Compute the geometric normal from the cross product of transformed edge differences, scaled by its largest absolute component before normalization. Reverse for negative determinant. Orient it toward the incoming ray's origin to obtain Ng.
4. Transform the shading normal by the inverse transpose and normalize. Orient it into Ng's hemisphere. With V opposite the incoming ray direction, replace N by Ng if N·V < 1e−4. Spawn shadow and continuation rays at `P + Ng × max(0.001, hitDistance × 0.0001)`.

## Lighting and scattering

Use [MaterialResource](../Sources/PolyCore/Resources.swift) defaults with opaque base color C. Metallic, transmission, clearcoat, emission and sheen are zero. Index of refraction 1.5 gives F0=0.04. Roughness 0.5 gives GGX slope a=0.25. Use componentwise RGB products and luminance Y from weights (0.2126, 0.7152, 0.0722).

Evaluate each primary point light on front-facing hits and either side of qualifying open meshes. The CUDA adapter mirrors the position welding and boundary length test from [OpenSurfaces](../Sources/PolyMetal/OpenSurfaces.swift). Let d = lamp position − P, r² = max(d·d, 1e−4), L = d/√r², v = max(N·V, 1e−4) and l = max(N·L, 0). Skip attenuation ≤1e−6 or l ≤1e−4. Shadow visibility is zero for a blocker between 0.001 and max(√r²−0.002, 0.001) meters. Use H = normalize(V+L), h = max(N·H,0) and the following direct response.

```text
F(t) = 0.04 + 0.96 × clamp(1−t,0,1)^5
D(h) = a² / max(π × (h² × (a²−1) + 1)², 1e−7)
c(t) = max(t², 1e−6)
Λ(t) = (sqrt(1 + a² × max(1−c(t),0) / c(t)) − 1) / 2
G    = 1 / (1 + Λ(v) + Λ(l))
f    = F(max(H·V,0))
BRDF = C × (1−f) / π + D(h) × G × f / max(4vl,1e−5)
ΔRGB = throughput × BRDF × l × lightRGB × visibility × intensity / r²
```

For gray C=0.5, a white point light of intensity four at two meters along the normal and V=N, the direct contribution in each channel is 0.64/π, about 0.20371833. Doubling distance quarters it.

For subsequent non-clear hits with two through sixteen lamps, choose one lamp by cumulative weight in manifest order. Use squared distance clamped to 1e−3 for selection, weight `Y(lightRGB) × intensity × max(N·L,0.05) / r²` with that distance, and one draw times total weight. Multiply its contribution by total weight divided by max(chosen weight,1e−30). Skip an all-zero set without consuming a draw. Use the direct-light distance floor for shading.

For scattering, set `A = max(F(v),1e−4)`, `B = max(Y(C × (1−F(v))),1e−4)` and `p = clamp(A/(A+B),0.08,0.95)`. Form the tangent by normalizing cross(up,N) with +Y up unless abs(N.y) ≥ 0.99, in which case use +X. The bitangent is cross(N,tangent).

- If the lobe draw is less than p, sample the visible GGX normal with the next two draws via `sampleGGXVNDF` in the linked shader. Preserve its stable disk projection and basis. Reflect −V around that half-vector H. Stop if N·L ≤1e−4 or Ng·L ≤0. Multiply throughput by `F(max(V·H,0)) × G × (1+Λ(v)) / p`.
- Otherwise map the next draws (u,w) to `(√u cos(2πw), √u sin(2πw), √(1−u))` in this basis. Normalize the world direction L. For Ng·L ≤0 normalize `L + Ng × (0.05−Ng·L)` instead. Recompute H from V+L. Multiply throughput by `C × (1−F(max(V·H,0))) / (1−p)`.
- Stop at the requested bounce budget, nonfinite throughput or peak throughput ≤1e−5. Starting at zero-based bounce three, keep the path when the next draw is ≤ `clamp(peak,0.05,0.95)` and divide surviving throughput by that probability.

## Misses and accumulation

A primary miss contributes the specified background at alpha one, or black at zero alpha for a transparent film. An opaque hit has alpha one. A secondary miss adds throughput times 0.25 times the [studio dome](../Sources/PolyMetal/HDRILoader.swift), even at zero ambient intensity. For the unrotated dome use a 256 × 128 linear RGBA16Float equirectangular texture sampled bilinearly at mip zero. Use u = atan2(z,x)/(2π)+0.5, or 0.5 at a pole, and v = acos(clamp(y,−1,1))/π. Repeat u and clamp v to the edge. The CUDA worker embeds Metal’s exact FP16 texels, exported by [StudioDome](../Scripts/Distributed/StudioDome.swift). Compare the lookup and an indirect-only fixture before qualifying that worker.

Replace nonfinite sample radiance with black and clamp negative channels to zero. When the peak exceeds 25, multiply all channels by 25/peak. This per-sample guard precedes averaging. Do not clamp the resulting film to display range.

Use consecutive blocks of at most 16 samples to avoid the standard kernel's adaptive stop at 16 completed samples. Carry the absolute sample start into each block. Average RGBA in Float32, starting from sample zero of each block and updating by `mean += (sample−mean)/(localIndex+1)`. Combine blocks in increasing sample order with `combined += (blockMean−combined) × (blockCount/(previousCount+blockCount))`. A 17-sample frame weights its last block by 1/17. The [CPU script](../Scripts/Distributed/SamplerVectors.swift) tests this boundary without invoking the renderer.
