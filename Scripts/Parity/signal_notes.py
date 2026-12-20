"""Write an original 48 kHz sequence of bell tones aligned to the drawing exposures."""
from array import array
import json
import math
from pathlib import Path
import sys
import wave


def chimes(root):
    duration = json.loads((root / "Signal.mpsequence").read_text())["root"]["duration"]
    rate = 48000
    buffer = [0.0] * (duration * 2000)
    for step, midi in enumerate((62, 69, 74, 76, 81, 78, 69, 74)):
        start = ((step * duration + 7) // 8) * 2000
        omega = math.tau * 440 * 2 ** ((midi - 69) / 12)
        for index in range(min(rate*2, len(buffer) - start)):
            t = index / rate
            env = min(1, t*260) * math.exp(-3.2*t)
            wavelet = math.sin(omega*t) + 0.23*math.sin(omega*t*2.01) + 0.07*math.sin(omega*t*4.24)
            buffer[start + index] += 0.25 * env * wavelet
    audio = array("h", (round(32767*x) for x in buffer))
    if sys.byteorder != "little":
        audio.byteswap()
    with wave.open(str(root / "Chimes.wav"), "wb") as f:
        f.setparams((1, 2, rate, 0, "NONE", "not compressed"))
        f.writeframes(audio.tobytes())


if __name__ == "__main__":
    chimes(Path(sys.argv[1]))
