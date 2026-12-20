"""Check named EXR channels on the far side of a ray portal using Blender's bundled Python."""
import json
from pathlib import Path
import sys

import numpy as np
import OpenEXR

from verify import file_hash, require


def verify(folder):
    source = json.loads((folder/"print.json").read_bytes())["documentHash"]
    results = {}
    for backend in ("cpu", "metal"):
        path = folder/(backend + ".exr")
        receipt = json.loads((folder/(backend+"-passes.json")).read_bytes())
        render = receipt["result"]
        output = receipt["outputs"][0]
        require(receipt["status"] == "ok" and receipt["documentHash"] == source and
                render["engine"] == backend and output["frame"] == 46 and
                render["samplesPerPixel"] == 8 and output["bytes"] == path.stat().st_size and
                Path(output["path"]).name == path.name, "Unexpected render receipt")
        with OpenEXR.File(str(path), separate_channels=True) as image:
            channels = image.channels()
            alpha = channels["ViewLayer.Solar.A"].pixels
            polish = channels["ViewLayer.Polish.X"].pixels
            require(alpha.shape == polish.shape == (270, 400), "Wrong image extent")
            require(alpha.min() == 0 and alpha.max() == 1 and 1490 <= np.count_nonzero(alpha) <= 1620,
                    "Unexpected solar silhouette")
            require(np.any((alpha > 0) & (alpha < 1)) and alpha[98,209] == 1, "Missing antialiased sun")
            require(polish[98,209] == 0 and abs(polish.max()-0.9) < 1e-5 and polish.min() == 0,
                    "Wrong metallic response")
            for key, level in zip("RGB", (5.9,3.94,1.33)):
                color = channels["ViewLayer.Solar."+key].pixels
                require(np.allclose(color, level*alpha, atol=2e-6, rtol=0), "Incorrect sun emission")
            results[backend] = dict(nonzero=int(np.count_nonzero(alpha)), coverage=float(alpha.sum()),
                                    metalPeak=float(polish.max()), sha256=file_hash(path))
    return dict(document=source, results=results)


if __name__ == "__main__":
    print(json.dumps(verify(Path(sys.argv[1])), indent=2, allow_nan=False))
