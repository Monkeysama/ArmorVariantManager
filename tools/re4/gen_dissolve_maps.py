"""Generate tileable RE4 dissolve data maps. Requires numpy and Pillow.

Run with --out <scratch>, then convert the PNGs to linear BC7 TEX 143221013
using png_to_tex.py --tex-version 143221013 --out <AVM dissolve directory>.
R controls cell timing, G masks the glowing outline. All distances are in pixels.
Dots and Cloud have a continuous R and no outline.
"""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image


SIZE = 512


def value_noise(rng, n, x, y):
    """Interpolate an n by n periodic grid of random values with zero slope at the grid points."""
    grid = rng.random((n, n))
    u, v = x * n / SIZE, y * n / SIZE
    i, j = u.astype(int), v.astype(int)
    a, b = (t * t * t * (t * (6 * t - 15) + 10) for t in (u - i, v - j))
    top = grid[j, i] * (1 - a) + grid[j, (i + 1) % n] * a
    bottom = grid[(j + 1) % n, i] * (1 - a) + grid[(j + 1) % n, (i + 1) % n] * a
    return top * (1 - b) + bottom * b


def maps():
    rng = np.random.default_rng(4819)
    y, x = np.mgrid[:SIZE, :SIZE] + 0.5

    def timing(n):
        return rng.uniform(0.05, 0.95, (n, n))

    # Rotate a periodic square lattice by 45 degrees.
    u, v = (x + y) / 64, (x - y) / 64
    dist = np.minimum(abs(u - np.rint(u)), abs(v - np.rint(v))) * 64 / np.sqrt(2)
    yield "Diamond", timing(8)[np.floor(u).astype(int) % 8, np.floor(v).astype(int) % 8], dist

    # Two triangles in each skewed parallelogram.
    u, v = x / 64 - y / 128, y / 64
    diag = u % 1 + v % 1
    dist = 64 * np.minimum(abs(v - np.rint(v)), np.minimum(abs(u - np.rint(u)), abs(diag - 1)) / np.sqrt(1.25))
    yield "Triangle", timing(16)[(y // 64).astype(int), 2 * (np.floor(u).astype(int) % 8) + (diag > 1)], dist

    # Staggered cutouts. The space between cells dissolves on a separate beat.
    dx, dy = (x + (y // 64 % 2) * 32) % 64 - 32, y % 64 - 32
    row, col = (y // 64).astype(int), ((x + (y // 64 % 2) * 32) // 64).astype(int) % 8
    radius = np.hypot(dx, dy)
    circle = radius - 26
    yield "Circle", np.where(circle < 0, timing(8)[row, col], 0.48), abs(circle)

    # Fold the five identical wedges onto one line segment.
    angle = abs((np.arctan2(dx, -dy) + np.pi / 5) % (2 * np.pi / 5) - np.pi / 5)
    px, py = radius * np.cos(angle) - 30, radius * np.sin(angle)
    ax, ay = 14 * np.cos(np.pi / 5) - 30, 14 * np.sin(np.pi / 5)
    t = np.clip((px * ax + py * ay) / (ax * ax + ay * ay), 0, 1)
    star = np.hypot(px - t * ax, py - t * ay)
    yield "Star", np.where(px * ay < py * ax, timing(8)[row, col], 0.4), star

    # Periodic Voronoi cells. Use the gap between the two closest seeds for cracks.
    nearest = np.full_like(x, np.inf)
    second = nearest.copy()
    rate = np.zeros_like(x)
    for i, j in np.ndindex(10, 10):
        sx, sy = (np.array([i, j]) + rng.uniform(0.08, 0.92, 2)) * SIZE / 10
        dx = (x - sx + SIZE / 2) % SIZE - SIZE / 2
        dy = (y - sy + SIZE / 2) % SIZE - SIZE / 2
        d = dx * dx + dy * dy
        rate[d < nearest] = rng.uniform(0.05, 0.95)
        second = np.minimum(second, np.maximum(nearest, d))
        nearest = np.minimum(nearest, d)
    yield "Shards", rate, (np.sqrt(second) - np.sqrt(nearest)) / 2

    # Halftone screen: holes open at the centres of a 45 degree lattice and grow until they merge.
    u, v = (x + y) / 64, (x - y) / 64
    dist = np.hypot(u - np.rint(u), v - np.rint(v)) * np.sqrt(2)
    yield "Dots", 0.98 - 0.96 * dist, None

    # Smooth periodic clouds, ranked so that every value covers the same area.
    cloud = sum(weight * value_noise(rng, n, x, y) for n, weight in ((7, 1.0), (14, 0.35), (28, 0.08)))
    yield "Cloud", 0.02 + 0.96 * cloud.argsort(axis=None).argsort().reshape(SIZE, SIZE) / SIZE**2, None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    out = parser.parse_args().out
    out.mkdir(parents=True, exist_ok=True)
    for name, rate, distance in maps():
        edge = np.zeros_like(rate) if distance is None else np.clip((4 - distance) / 3, 0, 1)
        rgb = np.stack((rate, edge, np.zeros_like(rate)), axis=-1)
        Image.fromarray(np.rint(rgb * 255).astype("uint8")).save(out / f"Dissolve_{name}_NoiseMap.png")


if __name__ == "__main__":
    main()
