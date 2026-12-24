#!/usr/bin/env python3
"""Copy the ringtones that come with macOS into the app. Needs only macOS.

They are Apple's, so the output is git-ignored and is for personal builds only: never
distribute a build that contains it. Delete the output folder to build without them.
"""
import shutil
import subprocess
import tempfile
import wave
from pathlib import Path

SOURCE = Path("/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones")
OUT = Path(__file__).parent.parent / "ChallengeAlarm/Resources/System"
PREFIX = "system-"  # Same as Ringtone.systemPrefix.
VARIANT = "-EncoreInfinitum"  # Marks the newer tones. Reflection exists both with and without it.
MAX_SECONDS = 29  # iOS plays its default sound instead of files of 30 seconds or more.


def convert(source, target, folder):
    full, cut = folder / "full.wav", folder / "cut.wav"
    subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16", source, full], check=True)
    with wave.open(str(full), "rb") as reader, wave.open(str(cut), "wb") as writer:
        writer.setparams(reader.getparams())
        writer.writeframes(reader.readframes(MAX_SECONDS * reader.getframerate()))
    # IMA4 is a quarter of the size of PCM, and iOS accepts it for alerts.
    subprocess.run(["afconvert", "-f", "caff", "-d", "ima4", cut, target], check=True)


# Sorted so that the newer variant of a tone replaces the older one.
tones = {path.stem.removesuffix(VARIANT): path for path in sorted(SOURCE.glob("*.m4r"), key=lambda path: len(path.stem))}
if not tones:
    raise SystemExit(f"No ringtones found in {SOURCE}")

with tempfile.TemporaryDirectory() as temporary:
    folder = Path(temporary)
    converted = folder / "converted"
    converted.mkdir()
    for name, source in tones.items():
        convert(source, converted / f"{PREFIX}{name}.caf", folder)
    # Replaced only once every tone has been converted.
    shutil.rmtree(OUT, ignore_errors=True)
    shutil.copytree(converted, OUT)

print(f"Copied {len(tones)} ringtones to {OUT}")
