"""The tooth of the paper in the note reader: soft clouds, fine grain and short fibres on a tile whose edges meet.
Same recipe as the website's reader. Writes assets/paper.webp (shown at 256 logical pixels)."""
import math
import random
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

N = 512
rnd = random.Random(7).random
fibres = Image.new("L", (N, N), 0)
draw = ImageDraw.Draw(fibres)
for _ in range(620):
    x, y, a, length = rnd() * N, rnd() * N, rnd() * math.tau, 8 + rnd() * 26
    bend, dark = (rnd() - 0.5) * 14, int(255 * (0.1 + rnd() * 0.3))
    mid = (x + math.cos(a) * length / 2 - math.sin(a) * bend / 2, y + math.sin(a) * length / 2 + math.cos(a) * bend / 2)
    end = (x + math.cos(a) * length, y + math.sin(a) * length)
    for ox in (-N, 0, N):
        for oy in (-N, 0, N):
            draw.line([(p[0] + ox, p[1] + oy) for p in ((x, y), mid, end)], fill=dark, width=1)


def cloud(cells):
    g = np.array([[rnd() for _ in range(cells)] for _ in range(cells)])
    t = np.arange(N) * cells / N
    i, f = t.astype(int) % cells, t % 1
    f, j = f * f * (3 - 2 * f), (i + 1) % cells
    row = g[:, i] * (1 - f) + g[:, j] * f
    return row[i] * (1 - f)[:, None] + row[j] * f[:, None]


alpha = 0.014 * cloud(8) + 0.018 * cloud(48) + 0.042 * cloud(256) + 0.1 * np.asarray(fibres) / 255
out = np.zeros((N, N, 4), np.uint8)
out[..., :3] = (74, 56, 34)
out[..., 3] = np.round(255 * np.minimum(0.14, alpha))
Image.fromarray(out).save(Path(__file__).parents[2] / "assets/paper.webp", quality=60, alpha_quality=70, method=6)
