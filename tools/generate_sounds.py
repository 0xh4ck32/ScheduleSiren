#!/usr/bin/env python3
"""Synthesise the bundled alarm sounds (original, no samples or assets).

Usage: tools/generate_sounds.py   (macOS: needs afconvert)
Each is a short phrase repeated for 24 s; system alert sounds must stay
under 30 s.
"""
import math, pathlib, struct, subprocess, tempfile, wave

RATE, SECONDS = 22050, 24
OUT = pathlib.Path(__file__).resolve().parent.parent / "MeetingAlarm" / "Sounds"


def tone(freq, length, decay, partials):
    n = int(RATE * length)
    for i in range(n):
        t = i / RATE
        envelope = min(1, t / 0.004) * math.exp(-t * decay) * min(1, (n - i) / (RATE * 0.01))
        yield envelope * sum(a * math.sin(2 * math.pi * freq * k * t) for k, a in partials)


def phrase(length, notes):
    """notes: (start, frequency, duration, decay, partials)"""
    out = [0.0] * int(RATE * length)
    for start, *note in notes:
        for i, v in enumerate(tone(*note), int(start * RATE)):
            if i < len(out):
                out[i] += v
    return out


BELL = [(1, 1), (2.01, 0.5), (3.02, 0.25), (4.1, 0.12)]
WOOD = [(1, 1), (3.93, 0.35), (9.2, 0.08)]
BUZZ = [(1, 1), (3, 0.33), (5, 0.2), (7, 0.1)]
SOFT = [(1, 1), (2, 0.15)]

# Apps can't set an alarm's volume, so iOS gets quieter copies. The same
# numbers as AlarmVolume.gain in MeetingAlarm/App/AlarmSound.swift.
VOLUMES = {"": 1, "-medium": 0.75, "-low": 0.4}

SOUNDS = {
    "chime": phrase(3.0, [(i * 0.28, f, 1.8, 2.5, BELL) for i, f in enumerate([659.3, 830.6, 987.8, 1318.5])]),
    "marimba": phrase(2.0, [(i * 0.16, f, 0.6, 7, WOOD) for i, f in enumerate([523.3, 784, 659.3, 1046.5, 784, 1046.5])]),
    "beacon": phrase(1.5, [(t, 880, 0.11, 0, BUZZ) for t in (0, 0.18, 0.36, 0.54)]),
    "pulse": phrase(1.6, [(0, 587.3, 0.35, 1.5, SOFT), (0.4, 880, 0.35, 1.5, SOFT), (0.8, 587.3, 0.35, 1.5, SOFT)]),
}

def save(path, samples, scale):
    path.parent.mkdir(parents=True, exist_ok=True)
    frames = b"".join(struct.pack("<h", int(v * scale)) for v in samples)
    frames = (frames * (SECONDS * RATE * 2 // len(frames) + 1))[: len(frames) * int(SECONDS * RATE * 2 / len(frames))]
    with tempfile.TemporaryDirectory() as tmp:
        wav = f"{tmp}/{path.stem}.wav"
        with wave.open(wav, "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE); w.writeframes(frames)
        subprocess.run(["afconvert", "-f", "caff", "-d", "ima4", wav, str(path)], check=True)


for name, samples in SOUNDS.items():
    peak = max(map(abs, samples))
    for suffix, gain in VOLUMES.items():
        folder = OUT.parent / "QuietSounds" if suffix else OUT # the Mac app needs no copies
        save(folder / f"{name}{suffix}.caf", samples, 29000 * gain / peak)
