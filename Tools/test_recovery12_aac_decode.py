#!/usr/bin/env python3
"""Real software AAC fixture: production ADTS framing + FFmpeg decoder, not a vehicle.
"""
from pathlib import Path
import subprocess, tempfile, json
root=Path(__file__).resolve().parents[1]
car=(root/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
fn=car[car.index('    static func adts('):car.index('    func appendAAC(')].replace('    static func adts','func adts',1)
with tempfile.TemporaryDirectory() as tmp:
 d=Path(tmp)
 for rate in (44100,48000):
  original=d/'input.aac'; rebuilt=d/'rebuilt.aac'
  subprocess.run(['ffmpeg','-v','error','-y','-f','lavfi','-i',f'sine=frequency=440:sample_rate={rate}:duration=0.25','-ac','2','-c:a','aac','-b:a','128k','-f','adts',str(original)],check=True)
  data=original.read_bytes(); frames=[]; offset=0
  while offset<len(data):
   h=data[offset:offset+7]; assert h[0]==255 and h[1]==241
   length=((h[3]&3)<<11)|(h[4]<<3)|(h[5]>>5); assert length>7 and offset+length<=len(data)
   frames.append(data[offset+7:offset+length]); offset+=length
  (d/'raw.json').write_text(json.dumps([list(f) for f in frames]))
  (d/'main.swift').write_text('import Foundation\n'+fn+'''\nlet units = try JSONDecoder().decode([[UInt8]].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var output=Data()
for unit in units { output.append(adts(Data(unit),rate:Int(CommandLine.arguments[3])!)!) }
try output.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
''')
  subprocess.run(['swift',str(d/'main.swift'),str(d/'raw.json'),str(rebuilt),str(rate)],check=True)
  def decode(p):return subprocess.check_output(['ffmpeg','-v','error','-i',str(p),'-f','s16le','-acodec','pcm_s16le','-'])
  pcm=decode(original); assert pcm and any(pcm) and pcm==decode(rebuilt)
  info=json.loads(subprocess.check_output(['ffprobe','-v','error','-show_streams','-of','json',str(rebuilt)]))['streams'][0]
  assert int(info['sample_rate'])==rate and info['channels']==2
  print(f'PASS actual FFmpeg AAC-LC software decode after production ADTS framing: {rate} Hz stereo, {len(frames)} units, {len(pcm)//4} PCM frames, byte-identical decoded PCM',flush=True)
