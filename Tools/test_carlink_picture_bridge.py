#!/usr/bin/env python3
"""Compile the exact local CarLink Swift reader against its production C ABI.
The C fixture is a mock snapshot provider, not a Rust or iOS runtime test.
"""
from pathlib import Path
import re, subprocess, tempfile
root=Path(__file__).resolve().parents[1]
read=lambda path:(root/path).read_text()
header=read('App/DerPlay-Bridging-Header.h')
signature=re.search(r'^bool cw_clink_picture_snapshot\([^\n]+;',header,re.M).group()
swift=read('App/Protocols/CarLink/CarLinkDirect.swift')
method=swift[swift.index('    func outputPictureSnapshot()'):swift.index('    func appendAAC(')]
media=read('App/Protocols/CarLink/Native/ProtocolSources/oxp-clink/src/media.rs')
output=read('App/Protocols/CarLink/Native/ProtocolSources/oxp-clink/src/output.rs')
ffi=read('App/Protocols/CarLink/Native/src/lib.rs')
assert 'written_packets > 0 && written_packets == unit.packet_count()' in media
assert media.index('match write(packet)') < media.index('state.pictures.record(picture, Instant::now())')
assert 'self.picture = None;' in media and 'value.format.revision != revision' in media
assert 'unit.observe_picture(picture);' in output and 'contains_picture(&frame.data, f.codec)' in output
assert 'pts, None, || {\n                muxer.write_video(data, clip_config' in output
assert 'pts, None, || {\n                            muxer.write_audio' in output
assert 'session.output.picture_snapshot()' in ffi and 'picture.fps.unwrap_or(-1.0)' in ffi
assert 'case .carLinkDirect: deliver(self.carLinkDirect.outputPictureSnapshot())' in read('App/Protocols/CarPlay/Receiver/NativeReceiver.swift')
with tempfile.TemporaryDirectory() as td:
    p=Path(td)
    (p/'snapshot.h').write_text('#include <stdbool.h>\n#include <stdint.h>\nstruct CWCarLinkSession;\n'+signature+'\n')
    (p/'snapshot.c').write_text('''#include "snapshot.h"
#include <math.h>
'''+signature[:-1]+''' {
    uintptr_t id = (uintptr_t)session;
    if (id == 1) return false;
    *codec = id == 4 ? 999 : (id == 3 ? 265 : 264);
    *width = id == 5 ? 0 : 1280; *height = 720;
    *fps = id == 2 ? -1.0 : (id == 5 ? NAN : 29.5);
    return true;
}
''')
    (p/'main.swift').write_text('''import Foundation
final class Reader {
    var session: OpaquePointer?
    var failed = false
    var outputPictureSessionID = UUID()
'''+method+'''}
let r = Reader()
precondition(r.outputPictureSnapshot() == nil)
#if CARLINK_DIRECT
r.session = OpaquePointer(bitPattern: 1)
precondition(r.outputPictureSnapshot()?.format == nil)
r.session = OpaquePointer(bitPattern: 2)
precondition(r.outputPictureSnapshot()?.format?.codec == "H.264")
precondition(r.outputPictureSnapshot()?.fps == nil)
r.session = OpaquePointer(bitPattern: 3)
precondition(r.outputPictureSnapshot()?.format == .init(codec: "H.265", width: 1280, height: 720))
precondition(r.outputPictureSnapshot()?.fps == 29.5)
r.session = OpaquePointer(bitPattern: 4)
precondition(r.outputPictureSnapshot()?.format == nil)
r.session = OpaquePointer(bitPattern: 5)
precondition(r.outputPictureSnapshot()?.format?.width == nil && r.outputPictureSnapshot()?.fps == nil)
r.failed = true
precondition(r.outputPictureSnapshot() == nil)
#else
r.session = OpaquePointer(bitPattern: 3)
precondition(r.outputPictureSnapshot() == nil)
#endif
''')
    subprocess.run(['clang','-c',str(p/'snapshot.c'),'-o',str(p/'snapshot.o')],check=True,timeout=30)
    for direct in (True,False):
        flags=['-D','CARLINK_DIRECT','-import-objc-header',str(p/'snapshot.h'),str(p/'snapshot.o')] if direct else []
        subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',*flags,str(root/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift'),str(p/'main.swift'),'-o',str(p/'test')],check=True,timeout=90)
        subprocess.run([str(p/'test')],check=True,timeout=10)
print('PASS: exact Swift reader / C ABI mock, enabled and disabled feature branches; structural Rust observation checks (not Rust compilation)')
