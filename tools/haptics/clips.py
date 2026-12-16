"""Create reproducible test WAVs or cut a private local source with ffmpeg."""

import argparse
from array import array
import math
from pathlib import Path
import subprocess
import sys
import wave

RATE = 48_000


def gate(t, lo, hi, ramp=0.075):
    return max(0, min(1, (t - lo) / ramp, (hi - t) / ramp))


def fixtures(directory):
    for name in ("dynamics", "outlier", "backing", "bass", "silence"):
        pcm = array("h")
        for i in range(5 * RATE):
            t = i / RATE
            tone = 0.77 * math.sin(math.tau * 440 * t) + 0.23 * math.sin(math.tau * 880 * t)
            if name == "bass":
                tone = math.sin(math.tau * 90 * t)
            quiet = 0.115 if name != "backing" else 0.09
            loud = 0.36 if name != "backing" else 0.27
            x = (quiet * gate(t, 0.3, 1.65) + loud * gate(t, 2.15, 3.65)) * tone
            if name == "outlier":
                x += 0.92 * gate(t, 4.12, 4.36, 0.02) * tone
            elif name == "backing":
                x += 0.11 * math.sin(math.tau * 90 * t) * gate(t, 0.05, 4.95)
            elif name == "silence":
                x = 0
            pcm.append(round(x * 32767))
        if sys.byteorder == "big":
            pcm.byteswap()
        with wave.open(str(directory / f"{name}.wav"), "wb") as output:
            output.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
            output.writeframes(pcm.tobytes())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--source", type=Path)
    parser.add_argument("--start", default="0", help="ffmpeg timestamp")
    parser.add_argument("--seconds", type=float, default=8)
    args = parser.parse_args()
    if not 0 < args.seconds <= 10:
        parser.error("--seconds must be in (0, 10]")
    args.directory.mkdir(parents=True, exist_ok=True)
    if args.source:
        subprocess.run([
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-n",
            "-ss", args.start, "-i", str(args.source.resolve()), "-t", str(args.seconds),
            "-map", "0:a:0", "-ac", "1", "-ar", str(RATE), "-c:a", "pcm_s16le",
            str(args.directory / "user-clip.wav"),
        ], check=True)
    else:
        fixtures(args.directory)


if __name__ == "__main__":
    main()
