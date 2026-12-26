"""Compare linear RGB with separate opacity and display checks. Use Blender's Python."""
import argparse
import json
from pathlib import Path

import numpy as np
import OpenEXR
import PyOpenColorIO as ocio


def read(path):
    file = OpenEXR.File(str(path), separate_channels=True)
    channels = file.channels()
    prefix = "ViewLayer.Combined." if "ViewLayer.Combined.R" in channels else ""
    def rgb(layer):
        return np.stack([channels[layer + ch].pixels for ch in "RGB"], axis=-1).astype(np.float32)
    image = rgb(prefix)
    if not np.isfinite(image).all():
        raise ValueError(f"Nonfinite input {path}")
    if "ViewLayer.Direct.R" in channels:
        layers = ["Direct", "Indirect", "Emission"]
        if "ViewLayer.Volume.R" in channels:
            layers.append("Volume")
        total = sum(rgb("ViewLayer." + key + ".") for key in layers)
        if not np.allclose(image, total, atol=1e-4, rtol=1e-4):
            raise ValueError(f"Passes do not reconstruct {path}, maximum absolute error {abs(image-total).max()}")
    alpha = channels[prefix+"A"].pixels.astype(np.float32)
    if not np.isfinite(alpha).all():
        raise ValueError(f"Nonfinite alpha {path}")
    image = np.divide(image, alpha[..., None], out=np.zeros_like(image), where=alpha[..., None] > 0)
    return image, alpha


def display_ssim(a, b):
    # Mean channel SSIM over valid 11x11 windows with 1.5 pixel Gaussian sigma.
    weights = np.exp(-0.5 * (np.arange(-5, 6) / 1.5) ** 2)
    weights /= weights.sum()

    def blur(x):
        for axis in (0, 1):
            x = np.moveaxis(x, axis, 0)
            x = sum(w * x[i:i+len(x)-10] for i, w in enumerate(weights))
            x = np.moveaxis(x, 0, axis)
        return x

    x, y = a.astype(np.float64), b.astype(np.float64)
    u, v = blur(x), blur(y)
    cov = blur(x*y)-u*v
    var = blur(x*x+y*y)-u*u-v*v
    return float(np.mean(((2*u*v+0.0001)/(u*u+v*v+0.0001)) * ((2*cov+0.0009)/(var+0.0009))))


def main():
    arg = argparse.ArgumentParser()
    arg.add_argument("reference", type=Path)
    arg.add_argument("candidate", type=Path)
    arg.add_argument("--scene", choices=("Solstice", "Swatches"), default="Solstice")
    arg.add_argument("--preview", type=Path, help="Save the candidate with the same AgX display transform")
    arg.add_argument("--config", type=Path, default=Path("/Applications/Blender.app/Contents/Resources/5.3/datafiles/colormanagement/config.ocio"))
    args = arg.parse_args()
    ref, alpha = read(args.reference)
    test, other = read(args.candidate)
    if ref.shape != test.shape:
        raise ValueError("Different film resolutions")
    config = ocio.Config.CreateFromFile(str(args.config))
    view = ocio.DisplayViewTransform(src="Linear Rec.709", display="sRGB", view="AgX")
    processor = config.getProcessor(view).getDefaultCPUProcessor()
    energy = np.sum(ref.astype(np.float64)**2)
    if energy <= 0:
        raise ValueError("Empty reference")
    error = np.sum((test.astype(np.float64)-ref)**2)
    summary = dict(reference=args.reference.name, candidate=args.candidate.name,
                   relativeRMSE=float(np.sqrt(error/energy)),
                   alphaMax=float(abs(alpha-other).max()), silhouetteDisagreement=float(np.mean((alpha>0.5)!=(other>0.5))),
                   meanReferenceRGB=ref.mean(axis=(0,1)).tolist(), meanCandidateRGB=test.mean(axis=(0,1)).tolist())
    if args.scene == "Solstice" and ref.shape[:2] == (560, 800):
        # Diagnostic regions in the Solstice camera, in pixels. Reuse unchanged across engines.
        regions = {"cap": (315, 115, 475, 203), "glass": (290, 204, 512, 425), "shadow": (540, 392, 729, 519)}
        summary["regionRMSE"] = {}
        for name, (left, top, right, bottom) in regions.items():
            a = ref[top:bottom, left:right].astype(np.float64)
            b = test[top:bottom, left:right].astype(np.float64)
            summary["regionRMSE"][name] = float(np.sqrt(np.sum((a-b)**2)/max(1e-8, np.sum(a*a))))
    for frame in (ref,test):
        processor.applyRGB(frame.reshape(-1,3))
    if args.preview:
        import OpenImageIO as oiio
        h, w = test.shape[:2]
        dest = oiio.ImageOutput.create(str(args.preview))
        if not dest or not dest.open(str(args.preview), oiio.ImageSpec(w, h, 3, oiio.UINT8)):
            raise RuntimeError(f"Could not open {args.preview}")
        try:
            if not dest.write_image(np.rint(test.clip(0, 1) * 255).astype(np.uint8)):
                raise RuntimeError(dest.geterror())
        finally:
            dest.close()
    summary["displaySSIM"] = display_ssim(ref, test)
    diff = np.max(abs(ref-test),axis=2)*255
    summary.update(displayMean=float(diff.mean()), displayP95=float(np.percentile(diff,95)),
                   fractionWithinTwo=float(np.mean(diff<=2)))
    print(json.dumps(summary,indent=2,allow_nan=False))


if __name__ == "__main__":
    main()
