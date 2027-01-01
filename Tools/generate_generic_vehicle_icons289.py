from pathlib import Path
import cairosvg, json, io
from PIL import Image
r=Path(__file__).resolve().parents[1]/'App/Assets.xcassets'
# Matched monochrome front-view family, consistent dark gradient and 120px native OEM size.
# Different roof/grille shapes plus a small mode cue, not a brand logo.
styles={
'Browser':('M23 61 L31 44 Q35 38 48 38 H72 Q85 38 89 44 L97 61','M25 80 Q28 76 36 76 L84 76 Q92 76 95 80 L95 85 H25Z','<rect x="49" y="15" width="22" height="14" rx="2"/><path d="M49 19H71"/>'),
'CarLink':('M23 61 L33 43 Q37 35 52 35 H68 Q83 35 87 43 L97 61','M26 82 L33 75 H87 L94 82 L91 85 H29Z','<path d="M58 20l-5-5a5 5 0 0 0-7 7l5 5a5 5 0 0 0 7 0M62 24l5 5a5 5 0 0 0 7-7l-5-5a5 5 0 0 0-7 0M55 26l10-8"/>'),
'CarLife':('M22 61 L30 45 Q35 36 47 36 H73 Q85 36 90 45 L98 61','M29 76 H91 L86 85 H34Z','<path d="M60 29V18M60 24Q53 16 48 19Q48 28 60 29M60 24Q67 16 72 19Q72 28 60 29"/>'),
'EasyConn':('M23 61 L29 43 Q33 36 46 36 H74 Q87 36 91 43 L97 61','M25 80 L34 75 H86 L95 80 V85 H25Z','<path d="M48 23 Q60 11 72 23M52 27 Q60 19 68 27M58 30 Q60 28 62 30"/>')}
for mode,(roof,grille,cue) in styles.items():
 svg=f'''<svg xmlns="http://www.w3.org/2000/svg" width="120" height="120" viewBox="0 0 120 120"><defs><linearGradient id="g" x2=".2" y2="1"><stop stop-color="#2e3339"/><stop offset="1" stop-color="#191c20"/></linearGradient></defs><rect width="120" height="120" fill="url(#g)"/><g fill="none" stroke="#fff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">{cue}</g><path d="{roof}" stroke="#fff" stroke-width="2.4" stroke-linejoin="round" fill="#20252a"/><path d="M24 55Q17 56 16 64L15 78L17 87Q17 92 24 92H96Q103 92 103 86L105 78L104 64Q103 56 96 55Q80 51 60 51Q40 51 24 55Z" fill="#fcfcfc"/><path d="M19 64Q28 61 40 68L38 71Q26 71 20 68ZM101 64Q92 61 80 68L82 71Q94 71 100 68Z" fill="#272d33"/><path d="{grille}" fill="#20252a"/><path d="M43 68Q60 72 77 68" fill="none" stroke="#c7cbd0" stroke-width="1.3"/><path d="M19 53Q12 49 16 46Q22 45 25 50M101 53Q108 49 104 46Q98 45 95 50" fill="#fff"/></svg>'''
 png=cairosvg.svg2png(bytestring=svg.encode(),output_width=360,output_height=360)
 img=Image.open(io.BytesIO(png)).convert('RGB').resize((120,120),Image.Resampling.LANCZOS)
 d=r/f'DerPlayVehicle{mode}.imageset';d.mkdir(exist_ok=True);img.save(d/'icon.png');(d/'Contents.json').write_text(json.dumps({'images':[{'filename':'icon.png','idiom':'universal'}],'info':{'author':'xcode','version':1}},indent=2)+'\n')
