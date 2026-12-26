#!/usr/bin/env python3
"""Check exact origin recovery, dependency graph, and real app alias seam.
No claim of Apple Keychain, UDP or encoder acceptance.
"""
from pathlib import Path
import json, re, subprocess, hashlib
from upstream_provenance import archive_files
ROOT=Path(__file__).resolve().parents[1]
manifest=json.loads((ROOT/'Upstream/manifest.json').read_text())
archives=[archive_files(ROOT/manifest[k]['archive']) for k in ('baseline','latestReviewed')]
candidate_path=ROOT/'Upstream/snapshots/CarWithin-2b17cab.zip'
assert hashlib.sha256(candidate_path.read_bytes()).hexdigest() == '2434b9f75b984ea9eafe36660b5607a30c8e0aa8aac5cc0fae1e1ec0c99067d0'
candidate=archive_files(candidate_path)
wire='Modules/DerPlayNinebotProtocol/Sources/DerPlayNinebotProtocol/NinebotProtocol.swift'
credentials='Modules/DerPlayBMSCredentials/Sources/DerPlayBMSCredentials/BMSAccessStore.swift'
text=(ROOT/wire).read_text()
normalized=re.sub(r'^(\s*)public ',r'\1',text,flags=re.M).replace('    init() {}\n','')
normalized=re.sub(r'Bundle\.main\.localizedString\(forKey: ("[^"\n]+"), value: \1, table: nil\)',r'CWL(\1)',normalized)
# Local reviewed repair: Data slices retain nonzero startIndex. Reverse only
# these two exact indexing expressions to verify every other upstream byte.
for payload in ('annexB', 'jpeg'):
    repaired = f'{payload}.subdata(in: ({payload}.startIndex + offset)..<({payload}.startIndex + offset + count))'
    assert normalized.count(repaired) == 1, payload
    normalized = normalized.replace(repaired, f'{payload}.subdata(in: offset..<(offset + count))')
assert normalized.encode()==candidate['App/NinebotProtocol.swift']
text=(ROOT/credentials).read_text()
normalized=re.sub(r'^(\s*)public ',r'\1',text,flags=re.M)
normalized=normalized.replace('''    struct Access: Codable {
        var password: String; public var mac: String
        init(password: String, mac: String) { self.password = password; self.mac = mac }
    }''','    struct Access: Codable { var password: String; var mac: String }')
assert all(normalized.encode()==a['App/BMSAccessStore.swift'] for a in archives)
# Confirm the original localization helper is equivalent for calls with no arguments.
loc=(ROOT/'Sources/DerPlayProtocolCore/Localization.swift').read_text()
assert 'let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)' in loc
assert 'guard !arguments.isEmpty else { return format }' in loc
project=(ROOT/'DerPlay.xcodeproj/project.pbxproj').read_text()
for name,alias,old in [('DerPlayNinebotProtocol','NinebotProtocolAliases','App/NinebotProtocol.swift'),('DerPlayBMSCredentials','BMSAccessStoreAlias','App/BMSAccessStore.swift')]:
    assert f'relativePath = Modules/{name};' in project and f'productName = {name};' in project
    assert f'path = "App/DerPlay/Adapters/{alias}.swift"' in project
    assert not (ROOT/old).exists() and f'path = "{old}"' not in project
    data=json.loads(subprocess.check_output(['swift','package','--package-path',str(ROOT/'Modules'/name),'dump-package']))
    assert not data['dependencies']
for name in ('NinebotH264Packetizer','NinebotJPEGPacketizer','H264AnnexB','NinebotProtocolError','NinebotLinkQuality'):
    assert f'typealias {name} = DerPlayNinebotProtocol.{name}' in (ROOT/'App/DerPlay/Adapters/NinebotProtocolAliases.swift').read_text()
assert 'typealias BMSAccessStore = DerPlayBMSCredentials.BMSAccessStore' in (ROOT/'App/DerPlay/Adapters/BMSAccessStoreAlias.swift').read_text()
client=(ROOT/'App/ANTBMSClient.swift').read_text()
assert all(f'BMSAccessStore.{method}(' in client for method in ('load','save','remove'))
# Recovery16: exact synchronous-drop protection from 46a2bb7. Everything else
# must match the immutable successor, not merely the current destination hash.
local_drop = b"""        // A synchronous drop may not deliver an output callback. Surface it to
        // the caller instead of treating an absent encoded frame as success.
        if flags.contains(.frameDropped) { throw H264EncoderError.frameDropped }
"""
for f in ('App/NinebotOutput.swift','App/NinebotH264Encoder.swift'):
    actual=(ROOT/f).read_bytes()
    if f.endswith('NinebotH264Encoder.swift'):
        assert actual.count(local_drop)==1 and actual.replace(local_drop,b'',1)==candidate[f]
    else:
        assert actual==candidate[f]
print('PASS: original pinned wire and credential implementations recovered exactly after reversing access/localization and reviewed slice-index seams; live app aliases, packages, keychain identity and upstream output files preserved')

# Typecheck a host consumer with the real standalone module, not mock API declarations.
import tempfile
package=ROOT/'Modules/DerPlayNinebotProtocol'
subprocess.run(['swift','build','--package-path',str(package)],check=True,stdout=subprocess.DEVNULL)
bin_path=subprocess.check_output(['swift','build','--package-path',str(package),'--show-bin-path'],text=True).strip()
with tempfile.TemporaryDirectory() as tmp:
    consumer=Path(tmp)/'Consumer.swift'
    consumer.write_text("""import Foundation
func exerciseHostAliases() throws {
    let h264 = NinebotH264Packetizer()
    _ = h264.packets(for: Data([0,0,0,1,0x65]), timestampMilliseconds: 0, isKeyframe: true, repeatKeyframe: false)
    _ = NinebotH264Packetizer.heartbeat(counter: 0)
    let jpeg = NinebotJPEGPacketizer(ssrc: 1)
    _ = try jpeg.packets(for: Data([0xff,0xd8,0xff,0xd9]), timestamp: 0)
    _ = try H264AnnexB.convertFromAVCC(Data([0,0,0,1,0x65]))
    _ = NinebotProtocolError.invalidJPEG.localizedDescription
}
""")
    subprocess.run(['swiftc','-typecheck','-I',str(Path(bin_path)/'Modules'),str(ROOT/'App/DerPlay/Adapters/NinebotProtocolAliases.swift'),str(consumer)],check=True)
print('PASS: host compatibility aliases typecheck against the real built Ninebot package')
# The original touch policy body is unchanged after reversing API visibility.
import hashlib
# Body SHA256 from 144113fa479e69e112af7b885095e074669d6f45:App/Protocols/CarPlay/Input/CarPlayControls.swift.
# Avoid requiring historical commits in shallow CI checkouts.
old_hash='2f720c3552f72e049eec8691cebe905829a907155798db987663e739c77c6057'
new=(ROOT/'Modules/DerPlayCore/Sources/DerPlayCore/StartupTouchBoundary.swift').read_text().removeprefix('import Foundation\n\n')
new=new.replace('public struct StartupTouchBoundary {\n    public init() {}','struct StartupTouchBoundary {').replace('public mutating func filter','mutating func filter')
assert hashlib.sha256(new.encode()).hexdigest()==old_hash
assert 'typealias StartupTouchBoundary = DerPlayCore.StartupTouchBoundary' in (ROOT/'App/Protocols/CarPlay/Input/CarPlayControls.swift').read_text()
assert 'startupTouchBoundary.filter(points' in (ROOT/'App/H264Surface.swift').read_text()
print('PASS: original DerPlay touch boundary body and live H264Surface routing preserved')
# Check the actual added upstream smoke cases, not a claim of executing them.
marker='        // Ninebot keeps the original media listener'
origin=archives[1]['Tools/Kove450RRSourceSmoke.swift'].decode()
current=(ROOT/'Tools/Kove450RRSourceSmoke.swift').read_text()
want=origin[origin.index(marker):origin.rindex('\n    }\n}')]
got=current[current.index(marker):current.rindex('\n    }\n}')]
assert got.replace('audioPolicy: DerPlayAudioPolicy(), ','').replace('ProjectionStartupMilestone','CarPlayMediaSession.StartupMilestone')==want
print('PASS: upstream Ninebot opening-picture smoke source cases adapted to actual SDK and audio policy; Apple execution pending')
