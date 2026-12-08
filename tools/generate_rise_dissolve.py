"""Bake the World dissolve UV fields as Rise TEX v28 textures.

Run with Python 3, NumPy and Pillow 12+:
    python tools/generate_rise_dissolve.py

UV fields adapted from ArmorVariantManager-World, AmberCrystal.hlsl and
DissolveCoverage.hlsl, copyright (c) 2026 明月别枝(moon), under the MIT
license in ArmorVariantManager/natives/STM/ArmorVariantManager/Rise/Dissolve/LICENSE.txt.
"""
import argparse
import io
from itertools import product
from pathlib import Path
import struct

import numpy as np
from PIL import Image


SIZE = 256
SAMPLES = 2
STEPS = 32
# Width of the reference garment's projection in the World offscreen comparisons.
# Keep line weights independent of the number of samples used to bake the texture.
REFERENCE_PIXELS = 192
DEFAULT_OUTPUT = (Path(__file__).resolve().parents[1] / "ArmorVariantManager"
                  / "natives/STM/ArmorVariantManager/Rise/Dissolve")


def saturate(x):
    return np.clip(x, 0, 1)


def smooth(lo, hi, x):
    v = saturate((x - lo) / (hi - lo))
    return v * v * (3 - 2 * v)


def fwidth(field):
    dy, dx = np.gradient(field)
    return np.maximum((np.abs(dx) + np.abs(dy)) * (field.shape[1]/REFERENCE_PIXELS), 0.0001)


def blend(a, b, weight):
    return a + (b - a) * weight[..., None]


def rgb(r, g, b):
    return np.array([r, g, b])


def cell_jitter(x, y, z):
    bits = ((x.astype(np.uint32) * np.uint32(1597334677))
            ^ (y.astype(np.uint32) * np.uint32(3812015801))
            ^ (z.astype(np.uint32) * np.uint32(958282793)))
    bits ^= bits >> 16
    bits *= np.uint32(2246822519)
    bits ^= bits >> 13
    return np.stack([bits & 1023, (bits >> 10) & 1023, (bits >> 20) & 1023], axis=-1) / 1023


def amber(x, y):
    grid = np.stack([(x + .23*y)*9, (y - .15*x)*6.2, np.zeros_like(x)], axis=-1)
    base = np.floor(grid).astype(np.int32)
    first = np.full(x.shape, np.inf)
    second = first.copy()
    closest = np.zeros_like(grid)
    neighbor = closest.copy()
    tint = np.zeros_like(x)
    for offset in product((-1, 0, 1), repeat=3):
        cell = base + offset
        jitter = cell_jitter(*np.moveaxis(cell, -1, 0))
        site = cell + .22 + .56*jitter
        d = np.sum((grid - site)**2, axis=-1)
        nearer = d < first
        alternate = d < second
        neighbor = np.where(nearer[..., None], closest,
                            np.where(alternate[..., None], site, neighbor))
        second = np.where(nearer, first, np.minimum(second, d))
        first = np.minimum(first, d)
        closest = np.where(nearer[..., None], site, closest)
        tint = np.where(nearer, jitter[..., 0], tint)
    seam = (second - first) / np.maximum(2*np.linalg.norm(neighbor - closest, axis=-1), .001)
    center = closest / [9, 6.2, 7.6]
    start = .72 * saturate(.5 + center @ [.64, .87, .33] + (tint - .5)*.085)
    field = start + .245*saturate(seam/.42)
    width = np.clip(2.2*fwidth(seam), .023, .10)

    def frame(t):
        remain = t - field
        vein = (1 - smooth(.18*width, width, seam)) * (1 - smooth(.22, .34, t-start))
        front = 1 - smooth(.009, .06, remain)
        facet = .32*(1 - smooth(0, .13, remain))*(.65 + .35*tint)
        edge = blend(rgb(.81, .28, .035), rgb(1, .62, .13), front)
        edge = blend(edge, rgb(1, .91, .56), vein)
        return remain >= 0, edge, np.maximum.reduce([vein, front, facet]), None
    return field, frame


def ink(x, y):
    q = np.stack([x+.38, y-.21, np.full_like(x, .19)], axis=-1)
    q += .075*np.sin(np.roll(q, -1, axis=-1)*13 + np.roll(q, -2, axis=-1)*4.1 + [.1, 2.3, 4.7])
    wet = np.cos(q*[17.8, 14.5, 16.4] + np.roll(q, -1, axis=-1)*4.2)
    grain = np.sin(q @ [142, 37, 53] + 2.2*np.sin(q[..., 1]*20))
    field = .5 - (wet @ [.23, .18, .09])*1.23 + .14*x + .23*y + .018*grain
    field = np.where(field < .14, .14*np.exp((field-.14)/.14),
                     np.where(field > .86, 1-.14*np.exp((.86-field)/.14), field))
    width = np.clip(17*fwidth(field), .065, .22)
    fibre = .5 + .5*np.sin(158*x + 43*y + 1.8*np.sin(23*y))

    def frame(t):
        d = t-field
        u = saturate(d/width)
        lip = (1-smooth(.13, .36, u))*(.80 + .20*fibre)
        tide = (1-smooth(.025, .11, np.abs(u-(.67+.035*fibre))))*(.48+.46*fibre)
        pigment = blend(rgb(.012, .037, .077), rgb(.035, .21, .23), u)
        edge = blend(blend(pigment, rgb(.32, .96, .74), lip), rgb(.19, .67, .60), tide)
        opacity = np.maximum(1-smooth(.45, 1, u), tide)*.96
        # In World the two lerps leave this fraction of dark pigment behind
        # the bright meniscus. Rise's colour-change map reads its R channel.
        fade = smooth(0, .022, t) * (1 - smooth(.965, 1, t))
        opacity *= fade * (d <= width)
        deposit = opacity * (1-lip) * (1-tide)
        return d >= 0, edge, opacity, deposit
    return field, frame


def silver(x, y):
    h = .5 + y
    u = 1.32*x + .11*h
    bend = .145*np.sin(5.6*u+2.4*h-.6) + .055*np.sin(9.3*u-3.8*h+.5) - .14*u
    field = saturate(h + 4*h*(1-h)*bend)
    px = fwidth(field)
    lead = np.minimum(7.4*px, .086)

    def frame(t):
        d = t-field
        lobe = .5+.5*np.cos(6.8*u+2.8*h-4.6*t+.8)
        other = .5+.5*np.cos(7.6*u-2.1*h+3.4*t+1.7)
        bow_a = lead*.26+.165*lobe*lobe
        bow_b = lead*.18+.110*other*other
        pulse = saturate(.5+.5*np.cos(13.6*u-10*t+2.2*h))**9

        def stripe(center, width):
            return 1-smooth(np.maximum(0,width-px*.5), width+px*.5, np.abs(d-center))
        a = stripe(bow_a, np.minimum((1+lobe+.9*pulse)*px,.021))*(.25+.75*lobe)
        b = stripe(bow_b, np.minimum((.65+.8*other)*px,.014))*(.15+.85*other)
        body = 1-smooth(.73,1,d/lead)
        core = 1-smooth(.19,.46,d/lead)
        between = saturate(d/np.maximum(bow_a,.001))
        veil = np.sin(np.pi*between)*lobe*(.41+.35*lobe)
        color = blend(rgb(.20,.055,.48),rgb(.64,.29,.91),between**2)*veil[...,None]
        opacity = veil
        white = rgb(1,.97,1)
        color = blend(color,blend(rgb(.47,.095,.99),white,core),body)
        opacity += (1-opacity)*body
        color = blend(color,rgb(.43,.23,.91),b)
        opacity += (1-opacity)*b
        color = blend(color,blend(rgb(.70,.48,1),white,pulse),a)
        opacity += (1-opacity)*a
        join = saturate(1-np.abs(bow_a-bow_b)/np.maximum(3*px,.006))*pulse*np.maximum(a,b)
        color = blend(color,white,join)
        opacity = np.maximum(opacity,join)
        along = (u-(-.67+1.31*t+.07*np.sin(5*t))) / np.maximum(fwidth(u),.0004)
        across = (d-bow_a)/np.maximum(fwidth(d-bow_a),.0003)
        halo = .55*np.exp2(-.009*along**2-.085*across**2)
        flare = np.maximum(np.exp2(-.011*along**2-1.4*across**2),
                           .90*np.exp2(-1.3*along**2-.10*across**2))
        color = blend(blend(color,rgb(.83,.57,1),halo),white,flare)
        opacity += (1-opacity)*halo
        opacity += (1-opacity)*flare
        color /= np.maximum(opacity,.001)[...,None]
        return d >= 0, color, opacity * (smooth(0,.035,t)*(1-smooth(.955,1,t))), None
    return field, frame


def encode_tex(image, format_id):
    size = image.width
    levels = []
    while True:
        if format_id == 77:
            # Some older coverage routes sample alpha, others read red.
            encoded = io.BytesIO()
            Image.merge("RGBA", [image]*4).save(encoded, "DDS", pixel_format="DXT5")
            payload = encoded.getvalue()[128:]
            pitch = max(1,(image.width+3)//4)*16
        else:
            planes = image.split()
            payload = np.stack([np.asarray(p) for p in planes],axis=-1).tobytes()
            pitch = image.width * len(planes)
        levels.append((pitch, payload))
        if image.width == 1:
            break
        image = resize_planes(image,image.width//2)
    return tex_container(size, format_id, levels)


def resize_planes(image, size):
    if image.mode == "LA":
        # The engine mixes the two dyes sequentially, so the optical weight
        # of red is R*(1-G). Average the actual contributions before encoding
        # the two shader inputs again. This retains hairline detail at distance.
        r,g = np.moveaxis(np.asarray(image,dtype=np.float32)/255,-1,0)
        span = image.width//size
        weighted = (r*(1-g)).reshape(size,span,size,span).mean(axis=(1,3))
        g = g.reshape(size,span,size,span).mean(axis=(1,3))
        r = np.divide(weighted,1-g,out=np.zeros_like(g),where=g<1)
        return Image.merge("LA",tuple(Image.fromarray(np.uint8(np.round(255*saturate(p)))) for p in (r,g)))
    planes = [p.resize((size,size),Image.Resampling.BOX) for p in image.split()]
    return Image.merge(image.mode,planes)


def tex_container(size, format_id, levels):
    header = struct.pack("<4sIHHHBBII16x", b"TEX\0", 28, size, size, 1,
                         1, len(levels)*16, format_id, 0xffffffff)
    offset = len(header) + 16*len(levels)
    table = bytearray()
    for pitch, payload in levels:
        table.extend(struct.pack("<QII", offset, pitch, len(payload)))
        offset += len(payload)
    return header + table + b"".join(payload for _, payload in levels)


def write_order(folder, field):
    # A stock Rise alpha cutoff retains R >= cutoff. Set cutoff to 1 - visible.
    # Linear R8 preserves all 256 threshold values in the base image.
    image = Image.fromarray(np.uint8(np.round(255*saturate(1-field))))
    folder.mkdir(parents=True, exist_ok=True)
    (folder/"order.tex.28").write_bytes(encode_tex(image,61))


PALETTES = {
    "amber": (rgb(.81,.28,.035),rgb(1,.91,.56)),
    "silver": (rgb(.47,.095,.99),rgb(1,.97,1)),
    "ink": (rgb(.024,.119,.152),rgb(.32,.96,.74)),
}


def dye_channels(style, color, opacity):
    # Stock PL_Default blends R before G. This produces the desired opacity
    # even when a thread crosses a second thread and the two colours overlap.
    low,high = PALETTES[style]
    direction = high-low
    weight = saturate(((color-low) @ direction) / (direction @ direction))
    g = opacity*weight
    r = np.divide(opacity-g,1-g,out=np.zeros_like(g),where=g<1)
    return np.stack([saturate(r),g],axis=-1)


def generate(output, reference_frames=False):
    coordinate = (np.arange(SIZE*SAMPLES)+.5)/(SIZE*SAMPLES)-.5
    x, v = np.meshgrid(coordinate,coordinate)
    # The mesh fallback is an upright garment in bind space. Texture V grows
    # downward, whereas World evaluates height and crystal activation upward.
    y = -v
    for style in (amber, silver, ink):
        field, curve = style(x,y)
        folder = output / style.__name__
        write_order(folder, field)
        for index in range(STEPS+1):
            mask, color, opacity, deposit = curve(index/STEPS)
            if index in (0,STEPS):
                mask.fill(index == STEPS)
                opacity.fill(0)
            opacity = np.where(mask & (opacity >= .004),saturate(opacity),0)
            dye = dye_channels(style.__name__,color,opacity)
            rgb_edge = color * opacity[...,None]
            coverage = np.uint8(mask)*255
            light = np.uint8(np.round(255*saturate(rgb_edge)))
            mask_image = Image.fromarray(coverage)
            edge_image = Image.fromarray(light).convert("RGBA")
            red,green = np.moveaxis(np.uint8(np.round(255*dye)),-1,0)
            dye_image = Image.merge("LA",(Image.fromarray(red),Image.fromarray(green)))
            images = [("mask",mask_image,77)]
            if reference_frames:
                images.extend([("edge",edge_image,28),("dye",dye_image,49)])
            if reference_frames and deposit is not None:
                red = Image.fromarray(np.uint8(np.round(255*saturate(deposit)*(opacity>0))))
                images.append(("deposit",red,61))
            for name, image, format_id in images:
                image = resize_planes(image,SIZE)
                (folder/f"{name}_{index:02d}.tex.28").write_bytes(encode_tex(image,format_id))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--reference-frames", action="store_true", help="Also bake color frames for native generator comparison")
    args = parser.parse_args()
    generate(args.output.resolve(), args.reference_frames)
