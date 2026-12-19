# SPDX-License-Identifier: GPL-3.0-only
"""Render DoneBar's optional chimes with Python 3. No samples or voices required."""
from math import exp, pi, sin
from pathlib import Path
import struct
import wave

RATE = 32000


def render(name, notes, partials, decay):
    end = notes[-1][0] + 5 * decay
    samples = [0.0] * round(RATE * end)
    for start, hz, strength in notes:
        for index in range(round(start * RATE), len(samples)):
            t = index / RATE - start
            onset = 1 - exp(-t / 0.006)
            release = min(1.0, (end - index / RATE) / 0.12)
            tone = sum(gain * sin(2 * pi * hz * ratio * t) * exp(-t * damping / decay)
                       for ratio, gain, damping in partials)
            samples[index] += strength * onset * release * tone
    scale = 19000 / max(map(abs, samples))
    with wave.open(str(Path(__file__).with_name(name + ".wav")), "wb") as out:
        out.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        out.writeframes(b"".join(struct.pack("<h", round(s * scale)) for s in samples))


if __name__ == "__main__":
    render("wood", [(0, 329.63, 0.78), (0.16, 493.88, 1.0)],
           [(1, 1, 1), (2, 0.32, 1.6), (3.97, 0.15, 3.6)], 0.21)
    render("harp", [(0, 392, 0.82), (0.10, 493.88, 0.74), (0.22, 587.33, 0.9)],
           [(1, 1, 1), (2.002, 0.38, 1.6), (3, 0.16, 2.8), (4.01, 0.08, 4)], 0.32)
    render("porcelain", [(0, 659.25, 0.64), (0.25, 440, 1)],
           [(1, 1, 1), (1.004, 0.36, 1), (2.72, 0.18, 2.6), (4.14, 0.08, 3)], 0.43)
