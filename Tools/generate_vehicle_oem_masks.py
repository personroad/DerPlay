#!/usr/bin/env python3
"""Reproducible offline extraction of the existing two OEM silhouettes (Pillow).
No new artwork, video processing, or runtime image generation.
"""
from pathlib import Path
from PIL import Image
import json

ROOT = Path(__file__).resolve().parents[1] / 'App/Assets.xcassets'

def make(source, target, background, cutoff):
    original = Image.open(ROOT / f'DerPlayVehicle{source}.imageset/icon.png').convert('RGBA')
    # Source has white artwork over a dark tile. Recover coverage from luminance,
    # excluding the tile and its highlights. Preserve cutouts in the silhouette.
    luminance = original.convert('RGB').convert('L')
    alpha = Image.new('L', original.size)
    alpha.putdata([0 if a == 0 or v <= cutoff else round(255 * min(1, (v-background)/(255-background)))
                   for v, a in zip(luminance.getdata(), original.getchannel('A').getdata())])
    alpha = alpha.resize((120, 120), Image.Resampling.LANCZOS)
    # Keep RGB solid white everywhere; only alpha describes the vehicle.
    result = Image.new('RGBA', (120,120), (255,255,255,0))
    result.putalpha(alpha)
    dest = ROOT / f'DerPlayVehicle{target}Mask.imageset'
    dest.mkdir(exist_ok=True)
    result.save(dest / 'icon.png')
    (dest / 'Contents.json').write_text(json.dumps({'images':[{'filename':'icon.png','idiom':'universal'}], 'info':{'author':'xcode','version':1}},indent=2)+'\n')

make('Night', 'Car', 55, 95)
make('Scooter', 'Scooter', 43, 47)
