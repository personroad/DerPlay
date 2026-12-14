#!/usr/bin/env python3
"""Test real compressed video through the production relay and reused FIFO. Linux injects
known fixture dimensions instead of CoreMedia; no Apple encoder or HID is claimed."""
from pathlib import Path
import tempfile, subprocess
ROOT=Path(__file__).resolve().parents[1]
APP=ROOT/'App'; CORE=ROOT/'Sources/TDSCarKitCore'
def run(*cmd): return subprocess.check_output([str(x) for x in cmd],text=True)
with tempfile.TemporaryDirectory() as td:
    p=Path(td)
    run('ffmpeg','-v','error','-f','lavfi','-i','testsrc2=size=320x240:rate=30','-frames:v','15','-c:v','libx264','-profile:v','baseline','-x264-params','aud=1:keyint=5:scenecut=0:repeat-headers=1','-f','h264',p/'input.h264')
    source=(APP/'TailingDisplayProfile.swift').read_text()
    (p/'FIFO.swift').write_text('import Foundation\n'+source[source.index('struct ZeehoRelayBuffer'):source.index('struct InstrumentFrameSize')])
    run('swiftc','-swift-version','5',p/'FIFO.swift',APP/'DerPlay/AutomotiveEasyConn/AutomotiveH264Relay.swift',ROOT/'Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift',ROOT/'Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/FordPlainProtocol.swift',CORE/'AnnexB.swift',CORE/'VideoCodec.swift',CORE/'Binary.swift',CORE/'Localization.swift',ROOT/'Tools/DerPlayAutomotiveMediaSmoke.swift','-o',p/'driver')
    print(run(p/'driver',p/'input.h264',p/'output.h264'),end='')
    # Compare actual decoded pixels frame by frame, not just metadata or frame counts.
    def hashes(f):
        return [x.split(',')[-1].strip() for x in run('ffmpeg','-v','error','-i',f,'-f','framemd5','-').splitlines() if not x.startswith('#')]
    a,b=hashes(p/'input.h264'),hashes(p/'output.h264')
    assert len(a)==len(b)==15 and a==b
    print('PASS: FFmpeg decoded all 15 relayed frames; decoded pixel hashes identical')
