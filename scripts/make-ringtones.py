#!/usr/bin/env python3
"""Synthesize the bundled ringtones, except the original alarm.caf. Needs only macOS."""
import array
import math
import subprocess
import tempfile
import wave
from pathlib import Path

RATE = 22050
SECONDS = 10  # Every pattern below repeats a whole number of times, so the files loop cleanly.
PEAK = 21845  # As loud as alarm.caf.
OUT = Path(__file__).parent.parent / "ChallengeAlarm/Resources"


def strike(t, freq, decay, partials):
    """A struck note that fades out. Partials are (frequency ratio, level) pairs."""
    if t < 0:
        return 0
    attack = min(1, t / 0.004)
    return attack * sum(
        level * math.exp(-t * decay * ratio**0.5) * math.sin(math.tau * freq * ratio * t)
        for ratio, level in partials
    )


def gate(t, length, edge=0.005):
    """1 during the first `length` seconds, with short fades that avoid clicks."""
    return max(0, min(1, t / edge, (length - t) / edge))


def melody(t, notes, step, decay, partials):
    """Plays (step index, frequency) notes, each ringing on over the next ones."""
    return sum(strike(t - index * step, freq, decay, partials) for index, freq in notes)


def bell(t):
    # An old twin-bell clock: a hammer alternating between two bells, then a pause.
    t %= 2
    partials = [(1, 1), (2.76, 0.6), (5.4, 0.3)]
    return sum(
        strike(t - i * 0.05, 1180 if i % 2 else 1320, 9, partials) for i in range(28) if 0 <= t - i * 0.05 < 0.5
    ) * gate(t, 2)


def buzzer(t):
    t %= 1
    return math.tanh(4 * sum(math.sin(math.tau * 220 * n * t) / n for n in range(1, 16, 2))) * gate(t, 0.6)


def chimes(t):
    notes = [(0, 1046.5), (1, 1318.5), (2, 1568), (3, 2093), (4, 1568), (5, 2093)]
    t %= 2.5
    return melody(t, notes, 0.22, 3, [(1, 1), (2, 0.4), (3, 0.2)]) * gate(t, 2.5, 0.02)


def marimba(t):
    notes = [(0, 523.3), (1, 784), (2, 659.3), (3, 1046.5), (5, 784), (6, 1046.5), (8, 880), (9, 659.3), (11, 784)]
    t %= 2
    return melody(t, notes, 0.14, 7, [(1, 1), (4, 0.45), (9.2, 0.12)]) * gate(t, 2, 0.02)


def siren(t):
    # Sweeps between 600 and 1400 Hz once a second; the phase is the integral of that.
    phase = math.tau * 1000 * t - 400 * math.sin(math.tau * t)
    return math.sin(phase) + 0.35 * math.sin(2 * phase) + 0.2 * math.sin(3 * phase)


for sound in (bell, buzzer, chimes, marimba, siren):
    samples = [sound(i / RATE) for i in range(RATE * SECONDS)]
    scale = PEAK / max(map(abs, samples))
    with tempfile.TemporaryDirectory() as folder:
        source = Path(folder) / "sound.wav"
        with wave.open(str(source), "wb") as file:
            file.setnchannels(1)
            file.setsampwidth(2)
            file.setframerate(RATE)
            file.writeframes(array.array("h", (round(x * scale) for x in samples)).tobytes())
        target = OUT / f"{sound.__name__}.caf"
        subprocess.run(["afconvert", "-f", "caff", "-d", "LEI16", source, target], check=True)
    rms = math.sqrt(sum((x * scale) ** 2 for x in samples) / len(samples))
    print(f"{target.name}: rms {rms:.0f}, ends at {samples[-1] * scale:.0f}")
