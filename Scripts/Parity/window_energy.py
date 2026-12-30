"""Independent GGX white-furnace and metal gain checks for the calibrated window."""
import argparse
from functools import lru_cache
import json
import math
from pathlib import Path
import subprocess


ROOT = Path(__file__).resolve().parents[2]
ROUGHNESS = (.05, .14, .25, .4, .5, .65, .8, 1.)
COSINES = (.01, .05, .15, .25, .5, .75, .9, 1.)


@lru_cache(maxsize=None)
def quadrature(order):
    """Gauss-Legendre nodes and weights mapped to (0, 1)."""
    if not 2 <= order <= 512:
        raise ValueError("Quadrature order must be between 2 and 512")
    nodes = []
    for i in range(order):
        x = math.cos(math.pi * (i + .75) / (order + .5))
        for _ in range(20):
            previous, current = 1., x
            for k in range(2, order + 1):
                previous, current = current, ((2*k - 1) * x * current - (k - 1) * previous) / k
            slope = order * (previous - x * current) / (1 - x*x)
            correction = current / slope
            if abs(correction) < 1e-15:
                break
            x -= correction
        else:
            raise ArithmeticError("Quadrature root failed to converge")
        nodes.append(((x + 1) / 2, 1 / ((1 - x*x) * slope*slope)))
    return tuple(nodes)


def directional(roughness, mu, order):
    """Hemispherical integral of isotropic GGX with correlated Smith masking and F=1."""
    if not .04 <= roughness <= 1 or not .01 <= mu <= 1:
        raise ValueError("Outside the supported roughness or angle range")
    return _integral(roughness, mu, order)


def _integral(roughness, mu, order):
    alpha = roughness**2
    s = alpha**2
    view = math.sqrt(s + (1 - s) * mu*mu)
    # Concentrate nodes on the mirror lobe. Its width in the outgoing
    # cosine shrinks from order alpha near grazing to alpha² at normal view.
    width = 2 * alpha * math.sqrt(1 - mu*mu + s)
    cuts = {0., mu, 1.}
    while width < 1:
        cuts.update(v for v in (mu - width, mu + width) if 0 < v < 1)
        width *= 4
    cuts = sorted(cuts)

    def integrand(v):
        # The azimuthal factor of D is (1 + c/(q + b*cos(phi)))²,
        # b = 2*sin(view)*sin(exit). Average it analytically over phi.
        # Factor q²-b² before subtraction to resolve narrow mirror lobes.
        square = (mu + v)**2
        c = (1 - s) * square
        base = 2 - mu*mu - v*v
        q = base + s * square
        d = (mu + v) * math.sqrt((mu - v)**2 + s * (2 * base + s * square))
        azimuth = 1 + 2*c/d + c*c*q/d**3
        masking = v / (v * view + mu * math.sqrt(s + (1 - s) * v*v))
        return s * azimuth * masking

    return math.fsum((hi - lo) * w * integrand(lo + (hi - lo) * x)
                     for lo, hi in zip(cuts, cuts[1:]) for x, w in quadrature(order))


def hemispherical_average(roughness, order):
    """Cosine-weighted average of directional energy over incident directions."""
    if not .04 <= roughness <= 1:
        raise ValueError("Outside the supported roughness range")
    return math.fsum(2 * mu * w * _integral(roughness, mu, order)
                     for mu, w in quadrature(order))


def cpu_fit(roughnesses=ROUGHNESS, cosines=COSINES):
    """Interpret the checked-out Swift fit and compensation block on the fixed grid."""
    metal = ROOT / "Sources/PolyMetal"
    cpu = (metal / "CPUPathTracer.swift").read_text()
    shader = (metal / "Shaders/MacPolyPathTracer.metal").read_text()
    if not shader or shader not in (metal / "PathTracerShaderSources.swift").read_text():
        raise ValueError("Embedded path tracer differs from the Metal source")

    # Keep the scalar reference independent of the code under test. Refuse
    # an unrecognized source layout instead of falling back to old coefficients.
    def extract(prefix, end):
        if cpu.count(prefix) != 1:
            raise ValueError(f"Update the Swift probe for {prefix!r}")
        start = cpu.index(prefix)
        return cpu[start:cpu.index(end, start)]

    fit = extract("    private static let ggxEnergy: [UInt16]", "\n    }") + "\n    }"
    compensation = extract("                let fit = CalibratedGloss.directionalFit(",
                           "                layerF = interfaceReflectance(")
    # One perfectly reflecting channel and one with the window's wall tint.
    probe = f"""
import simd
typealias RGB = SIMD3<Float>
enum CalibratedGloss {{
{fit}
}}
struct Surface {{ let metal: Float = 1 }}
let m = Surface(), color = RGB(1, 0.45, 0), f: Float = 0.2
for rough: Float in {list(roughnesses)} {{
    for nv: Float in {list(cosines)} {{
        var multiplier = RGB.one
{compensation}
        print(Double(fit.loss), Double(average), Double(multiplier.x), Double(multiplier.y))
    }}
}}
"""
    cache = ROOT / ".build/windowEnergyModules"
    output = subprocess.run(["swift", "-module-cache-path", str(cache), "-"],
                            input=probe, text=True, stdout=subprocess.PIPE, check=True)
    values = [tuple(map(float, row.split())) for row in output.stdout.splitlines()]
    grid = [(r, m) for r in roughnesses for m in cosines]
    if len(values) != len(grid) or any(len(row) != 4 or not all(map(math.isfinite, row)) for row in values):
        raise ValueError("Incomplete or non-finite Swift probe")
    return dict(zip(grid, values))


def grid_report():
    fits = cpu_fit()
    rows = []
    largest_change = 0.
    for roughness in ROUGHNESS:
        average = hemispherical_average(roughness, 128)
        largest_change = max(largest_change, abs(average - hemispherical_average(roughness, 64)))
        for mu in COSINES:
            energy = directional(roughness, mu, 128)
            largest_change = max(largest_change, abs(energy - directional(roughness, mu, 64)))
            loss, fitted_average, white_gain, gray_gain = fits[roughness, mu]
            # Retain MacPoly's multiple-scatter model and its Schlick average,
            # replacing only the two energy estimates with numerical integrals.
            tint = .45 + .55 / 21
            gain = 1 + tint * average * (1 / energy - 1) / (1 - tint * (1 - average))
            rows.append(dict(roughness=roughness, cosine=mu, energy=energy, average=average,
                             fitEnergy=1 / (1 + loss), fitAverage=fitted_average,
                             furnace=energy * white_gain, gain=gain, fitGain=gray_gain,
                             relativeGainError=gray_gain / gain - 1))
    if largest_change > 1e-8:
        raise ArithmeticError(f"Energy integration failed to converge: {largest_change}")
    window = next(row for row in rows if row["roughness"] == .65 and row["cosine"] == 1)
    return dict(maxChange64To128=largest_change, window=window,
                lowest=min(rows, key=lambda r: r["furnace"]),
                highest=max(rows, key=lambda r: r["furnace"]), rows=rows)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args()
    try:
        print(json.dumps(grid_report(), indent=2, allow_nan=False))
    except (ArithmeticError, ValueError, OSError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))
