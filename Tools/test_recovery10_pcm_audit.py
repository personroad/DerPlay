#!/usr/bin/env python3
"""Validate existing PCM format declaration bits against the actual receiver parser.
Portable production-source extraction; does not claim Apple hardware support.
"""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
s=(r/'Sources/DerPlayProtocolCore/AudioStream.swift').read_text()
parser=s[s.index('public struct PCMFormat'):s.index('public final class AudioStream')]
a=(r/'App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift').read_text()
mapper=a[a.index('    static func mapOutputOnlyPCMChannels'):a.rindex('\n}')].replace('    static func','func')
i=(r/'App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift').read_text()
rows=i[i.index('            let profiles: [(Int, String, Int, Int)]'):i.index('            // A type-only latency entry')].replace('info["audioFormats"] =','return')
fixture='''import Foundation
enum ProtocolError: Error { case malformed(String) }
'''+parser+mapper+'''
func declared()->[[String:Any]] {
'''+rows+'''}
let original=declared()
var pcmCount=0, compressedCount=0
for row in original {
 for key in ["audioOutputFormats","audioInputFormats"] {
  let mask=row[key] as? Int ?? 0
  for bit in 0..<32 where mask & (1<<bit) != 0 {
   let fmt=try ReceiverAudioFormat(bits:UInt64(1<<bit))
   if fmt.isAAC || fmt.isOpus { compressedCount+=1 }
   else { precondition([8000,16000,24000,32000,44100,48000].contains(fmt.sampleRate)); precondition([1,2].contains(fmt.channels)); pcmCount+=1 }
  }
 }
}
for rates in [[44100],[48000],[44100,48000]] { for channels in [1,2] {
 var mapped=original
 mapMusicSampleRates(rates,channels:channels,profiles:&mapped)
 if channels==1 { mapOutputOnlyPCMChannels(profiles:&mapped) }
 for (before,after) in zip(original,mapped) {
  let old=before["audioOutputFormats"] as! Int, new=after["audioOutputFormats"] as! Int
  precondition((before["audioInputFormats"] as? Int)==(after["audioInputFormats"] as? Int))
  let media=after["audioType"] as? String == "media", type=after["type"] as! Int
  if media && type==100 {
   let bits=(0..<32).filter { new & (1<<$0) != 0 }
   let formats=try bits.map { try PCMFormat(bits:UInt64(1<<$0)) }
   precondition(formats.count==rates.count && formats.allSatisfy { $0.channels==channels && rates.contains($0.sampleRate) })
  } else if !media && channels==1 && before["audioInputFormats"]==nil && [100,101].contains(type) {
   precondition(new == ((old & ~0x8800) | ((old & 0x8800)>>1)))
  } else if !media { precondition(old==new) }
 }
}}
// Existing PCM parser has no additional bit-depth or >2-channel formats.
for bit in 0..<32 {
 let format=try? PCMFormat(bits:UInt64(1<<bit))
 precondition((format != nil)==([2,3,4,5,6,7,8,9,10,11,14,15].contains(bit)))
}
print("PASS: \\(pcmCount) PCM and \\(compressedCount) compressed bit occurrences in existing declarations; 6 media rate/channel mapping cases; all 32 PCM bit positions checked; input and unrelated profiles unchanged")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)
