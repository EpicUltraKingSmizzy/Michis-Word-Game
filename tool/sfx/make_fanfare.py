"""Synthesises assets/sfx/fanfare.wav, the Wheel game's victory fanfare.

A short brass-like "ta-ta-ta-daaa" (G4 C5 E5, then a C major chord) made
from a few harmonics with a soft attack and decay. Run from the repo root:
    python3 tool/sfx/make_fanfare.py
"""
import math
import struct
import wave

RATE = 22050

def note(freqs, dur, vol=0.5):
    n = int(RATE * dur)
    out = []
    for i in range(n):
        t = i / RATE
        attack = min(1.0, t / 0.02)
        release = min(1.0, (dur - t) / 0.08)
        env = attack * release * (0.75 + 0.25 * math.exp(-t * 3))
        vib = 1 + 0.004 * math.sin(2 * math.pi * 5.5 * t) * min(1.0, t / 0.3)
        s = 0.0
        for f in freqs:
            for h, a in ((1, 1.0), (2, 0.55), (3, 0.35), (4, 0.2), (5, 0.1)):
                s += a * math.sin(2 * math.pi * f * h * vib * t)
        out.append(s * env * vol / (len(freqs) * 2.2))
    return out

G4, C5, E5, G5, C6 = 392.0, 523.25, 659.25, 783.99, 1046.5
samples = []
for f in (G4, C5, E5):
    samples += note([f], 0.14)
    samples += [0.0] * int(RATE * 0.03)
samples += note([G5], 0.22)
samples += [0.0] * int(RATE * 0.03)
samples += note([C5, E5, G5, C6], 1.1, vol=0.6)

with wave.open('assets/sfx/fanfare.wav', 'wb') as w:
    w.setnchannels(1)
    w.setsampwidth(2)
    w.setframerate(RATE)
    w.writeframes(b''.join(struct.pack('<h', int(max(-1, min(1, s)) * 32000)) for s in samples))
