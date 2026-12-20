"""Write an original 16-bar, 160 bpm score for the native editing exercise."""
import math
from array import array
from functools import cache
from pathlib import Path
import random
import sys
import wave


def score(path):
    hz, beat = 48000, 18000
    count = beat * 64
    mix = array("d", [0.0]) * count
    rng = random.Random(422)

    @cache
    def pluck(midi, bass):
        note = 440 * 2 ** ((midi-69)/12)
        tone = math.tau * note / hz
        data = array("d")
        for i in range(hz):
            phase = i*tone
            t = i/hz
            envelope = min(1, t*400, (1-t)*80) * math.exp(-(5 if bass else 7)*t)
            x = math.sin(phase) + 0.34*math.sin(2.001*phase)
            if not bass:
                x += (0.32*math.sin(3.004*phase)+0.28*math.sin(4.02*phase))*math.exp(-14*t)
            data.append(x*envelope)
        return data

    def hit(start, midi, amount, low=False):
        for j, value in enumerate(pluck(midi, low)):
            if j+start >= count:
                break
            mix[j+start] += value*amount

    # A, F sharp minor, D and E with a rising response in the second phrase.
    bars = [(33, 61,64,71,76),(30,61,64,69,73),(26,62,66,69,76),(28,59,64,68,74)]
    melody = [(76,73,71),(69,73,76),(78,76,73),(71,68,64),
              (69,71,73),(76,73,69),(78,73,76),(80,78,76),
              (81,76,73),(73,69,71),(69,66,62),(64,68,71),
              (73,76,81),(80,76,73),(76,78,80),(81,76,81)]
    for bar, phrase in enumerate(melody):
        base = bar*beat*4
        chord = bars[bar%4 if bar != 15 else 0]
        hit(base, chord[0]+12, 0.24, True)
        if bar != 15:
            hit(base+beat*2, chord[0]+19, 0.14, True)
        for j,note in enumerate(chord[1:]):
            hit(base+beat*j//2, note, 0.078)
        for j,note in enumerate(phrase):
            if bar == 15 and j > 0:
                break
            start = base + [0,3*beat//2,5*beat//2][j]
            hit(start,note,0.16 if not j else 0.13)
            hit(start+beat*3//4,note,0.034)
        if 1 <= bar < 15:
            for j in range(4):
                start = base+j*beat
                for k in range(4200):
                    t = k/hz
                    mix[start+k] += 0.12*math.sin(math.tau*t*(90-330*t))*math.exp(-37*t)
                    mix[start+beat//2+k] += 0.039*rng.uniform(-1,1)*math.exp(-78*t)
    peak = max(map(abs,mix))
    pcm = array("h", (round(value*26400/peak) for value in mix))
    if sys.byteorder != "little":
        pcm.byteswap()
    with wave.open(str(path), "wb") as file:
        file.setparams((1,2,hz,count,"NONE","not compressed"))
        file.writeframes(pcm.tobytes())


if __name__ == "__main__":
    score(Path(sys.argv[1]))
