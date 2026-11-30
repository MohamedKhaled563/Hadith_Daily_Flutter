"""Turns the studio recordings into the hadith audio the app bundles.

    python tool/encode_hadith_audio.py <recordings folder> [path to ffmpeg]

Reads "Hadith #N.mp3" for N = 1..42 and writes assets/audio/hadith_NN.mp3:
mono, 64 kbps, 44.1 kHz, levelled for a phone speaker (a gain aimed at
-16 LUFS, landing near -17.4 after the limiter), with the tags and cover
art stripped. The studio files
are 128 kbps and about -23 LUFS, which is twice the size and quiet on a
phone speaker.

Levelling is one fixed gain per file, measured with ffmpeg's loudnorm,
then a fast peak limiter at -1.5 dB. The recordings have short peaks (a
plosive, a click) already near full scale while the voice sits low, so a
plain gain would clip them; loudnorm's own dynamic mode would ride the gain
between sentences instead. The limiter only touches those short peaks and
leaves the voice as it was recorded.
"""

import json
import os
import re
import subprocess
import sys

COUNT = 42
TARGET_LUFS = -16.0
TARGET = f"I={TARGET_LUFS}:TP=-1.5:LRA=11"
# -1.5 dBFS as a linear level, for alimiter.
LIMIT = 10 ** (-1.5 / 20)
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "audio")


def measure(ffmpeg, src):
    run = subprocess.run(
        [ffmpeg, "-hide_banner", "-nostats", "-i", src,
         "-af", f"loudnorm={TARGET}:print_format=json", "-f", "null", "-"],
        capture_output=True, text=True, encoding="utf-8", errors="replace",
        check=True,
    )
    return json.loads(re.findall(r"\{[^{}]*\}", run.stderr)[-1])


def encode(ffmpeg, src, dst, m):
    gain = TARGET_LUFS - float(m["input_i"])
    filt = (
        f"volume={gain:.2f}dB,"
        f"alimiter=limit={LIMIT:.4f}:attack=5:release=50:level=0"
    )
    subprocess.run(
        [ffmpeg, "-hide_banner", "-nostats", "-y", "-i", src,
         "-af", filt, "-ac", "1", "-ar", "44100",
         "-codec:a", "libmp3lame", "-b:a", "64k",
         "-map_metadata", "-1", "-vn", "-id3v2_version", "0", dst],
        capture_output=True, text=True, encoding="utf-8", errors="replace",
        check=True,
    )
    return measure(ffmpeg, dst)


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    src_dir = sys.argv[1]
    ffmpeg = sys.argv[2] if len(sys.argv) > 2 else "ffmpeg"
    os.makedirs(OUT, exist_ok=True)

    for n in range(1, COUNT + 1):
        src = os.path.join(src_dir, f"Hadith #{n}.mp3")
        dst = os.path.join(OUT, f"hadith_{n:02d}.mp3")
        before = measure(ffmpeg, src)
        after = encode(ffmpeg, src, dst, before)
        print(f"#{n:2}  {float(before['input_i']):6.1f} -> "
              f"{float(after['input_i']):6.1f} LUFS  "
              f"peak {float(after['input_tp']):5.1f} dBTP  "
              f"{os.path.getsize(dst) // 1024:5} KB")


if __name__ == "__main__":
    main()
