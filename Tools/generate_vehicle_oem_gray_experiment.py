#!/usr/bin/env python3
"""Replace only the backgrounds of the historical gray OEM tiles.

The RGB stops are sampled from the supplied Settings icon OUTSIDE its gear
(378x386 reference). The hidden background is interpolated between samples.
Existing vehicle pixels are retained; only edge/background mixtures are
recomposited, without adding contours, highlights or changing geometry.
This is an intentional multitone non-prerendered OEM experiment, not a
protocol-conforming white alpha mask. The original assets remain untouched.
"""
from pathlib import Path
from statistics import median
import json
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1] / 'App/Assets.xcassets'
SIZE = 120
STOPS = [(0, (230, 223, 237)), (5, (229, 222, 236)),
         (20, (225, 221, 234)), (40, (220, 217, 227)),
         (70, (216, 211, 224)), (90, (211, 207, 220)),
         (110, (205, 203, 213)), (130, (200, 198, 208)),
         (150, (197, 195, 205)), (170, (191, 190, 197)),
         (190, (186, 185, 192)), (210, (184, 184, 190)),
         (230, (179, 178, 185)), (250, (173, 174, 181)),
         (270, (168, 170, 176)), (290, (165, 166, 175)),
         (310, (160, 161, 169)), (330, (157, 158, 164)),
         (350, (149, 155, 160)), (370, (145, 148, 154)),
         (385, (145, 147, 151))]


def source(name):
    img = Image.open(ROOT / f'DerPlayVehicle{name}.imageset/icon.png').convert('RGBA')
    assert img.size == (SIZE, SIZE)
    return img


def reference_color(y):
    pos = y * 385 / (SIZE - 1)
    for (a, lo), (b, hi) in zip(STOPS, STOPS[1:]):
        if a <= pos <= b:
            return tuple(round(l + (h-l)*(pos-a)/(b-a)) for l, h in zip(lo, hi))
    raise ValueError(pos)


def mix(original, old_bg, new_bg, coverage):
    # Keep solid foreground pixels exactly. Recompose only pixels containing
    # background (including the original anti-aliased edges / shadow).
    if coverage >= 1:
        return original
    if coverage <= 0:
        return new_bg
    return tuple(max(0, min(255, round(p + (n-o)*(1-coverage))))
                 for p, o, n in zip(original, old_bg, new_bg))


def make(vehicle):
    orig = source('Day' if vehicle == 'Car' else 'ScooterGrayOEM')
    night = source('Night') if vehicle == 'Car' else None
    out = Image.new('RGBA', (SIZE, SIZE))
    foreground = 0
    for y in range(SIZE):
        new_bg = reference_color(y)
        # The original car is flattened over its own background. Its matched
        # Day/Night versions expose the background contribution at the same
        # pixel positions; use that difference to recover edge coverage.
        if night:
            edge = [(x,y) for x in (*range(7), *range(SIZE-7,SIZE))]
            old_bg = tuple(median(orig.getpixel(p)[c] for p in edge) for c in range(3))
            delta = median(median(orig.getpixel(p)[c]-night.getpixel(p)[c] for c in range(3)) for p in edge)
        else:
            old_bg = (99, 99, 102)  # Original flat scooter tile.
        for x in range(SIZE):
            p = orig.getpixel((x,y))[:3]
            if night:
                d = median(p[c]-night.getpixel((x,y))[c] for c in range(3))
                coverage = 1-d/max(delta, 1) if 10 <= x <= 110 and 30 <= y <= 103 else 0
                # Preserve the original solid vehicle, including dark glass,
                # grille, wheels, and the original shading inside its contour.
                if coverage >= .80:
                    coverage = 1
                elif coverage < .045:
                    coverage = 0
            else:
                coverage = (p[0]-old_bg[0])/(255-old_bg[0]) if 6 <= x <= 114 and 23 <= y <= 97 else 0
                if coverage >= .98:
                    coverage = 1
                elif coverage < .015:
                    coverage = 0
            coverage = max(0, min(1, coverage))
            rgb = mix(p, old_bg, new_bg, coverage)
            if coverage == 1:
                assert rgb == p
                foreground += 1
            out.putpixel((x,y), (*rgb,255))
    # Retain the previous experiment's rounded tile geometry. Only the tile's
    # color and the source of the unchanged foreground have been corrected.
    alpha = Image.new('L', (SIZE*4, SIZE*4))
    ImageDraw.Draw(alpha).rounded_rectangle((0,0,SIZE*4-1,SIZE*4-1), radius=27*4, fill=255)
    out.putalpha(alpha.resize((SIZE,SIZE), Image.Resampling.LANCZOS))
    dest = ROOT / f'DerPlayVehicle{vehicle}GrayExperiment.imageset'
    dest.mkdir(exist_ok=True)
    out.save(dest / 'icon.png')
    (dest / 'Contents.json').write_text(json.dumps({'images':[{'filename':'icon.png','idiom':'universal'}], 'info':{'author':'xcode','version':1}},indent=2)+'\n')
    assert foreground > 500
    assert out.getpixel((0,0))[3] == 0 and out.getpixel((60,5))[3] == 255
    assert out.getpixel((60,5))[:3] == reference_color(5)
    assert out.getpixel((60,115))[:3] == reference_color(115)
    print(f'PASS {vehicle}: {foreground} solid foreground pixels unchanged; sampled reference RGB background; 120x120')
    return out


if __name__ == '__main__':
    for vehicle in ('Car','Scooter'):
        make(vehicle)
