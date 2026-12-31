#!/usr/bin/env python3
"""Compare actual local-preview NAL preparation against the old copying algorithm.
Real AVC/HEVC fixtures; Apple renderer/CMBlockBuffer not emulated or claimed tested.
Exercise the source-range validation and reuse, including non-zero Data indices.
"""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
core = root / 'Sources/DerPlayProtocolCore'
s = (root / 'App/H264Surface.swift').read_text()
body = s[s.index('        let ranges = try AnnexB.unitRanges(in: accessUnit, reusing: nalRanges)'):s.index('        if changed || format == nil, let sets = parameters, sets.isComplete {')]
# The production preview now writes straight into CMBlockBuffer storage. Exercise
# the exact shared writer on owned final storage and statically guard the CoreMedia path.
assert 'CMBlockBufferGetDataPointer' in s and 'AnnexB.writeLengthPrefixed' in s
assert 'AnnexB.lengthPrefixed(picture, in: accessUnit)' not in s
pack = '''        let sampleByteCount = try AnnexB.lengthPrefixedSize(of: picture, in: accessUnit)
        var bytes = Data(count: sampleByteCount)
        let written = try bytes.withUnsafeMutableBytes { destination in
            try AnnexB.writeLengthPrefixed(picture, in: accessUnit, to: destination)
        }
        precondition(written == sampleByteCount)
'''
p = (root / 'App/DerPlay/Models/DerPlayVideoInteractionPolicy.swift').read_text()
policy = p[p.index('enum DerPlayVideoInteractionPolicy {'):p.index('    static func videoIsPortrait(')] + '}\n'
fixture = '''import Foundation
''' + policy + '''
struct Prepared: Equatable {
    let bytes: Data; let keyframe: Bool; let isPicture: Bool; let changed: Bool
    let parameters: VideoParameterSets?
}
struct Preview {
    var parameters: VideoParameterSets?
    var format: Int?
    mutating func prepare(_ accessUnit: Data, codec: VideoCodec, nalRanges: [Range<Int>]?) throws -> Prepared {
''' + body + pack + '''
        return Prepared(bytes: bytes, keyframe: keyframe, isPicture: isPicture, changed: changed, parameters: parameters)
    }
}
struct OldPreview {
    var parameters: VideoParameterSets?
    mutating func prepare(_ accessUnit: Data, codec: VideoCodec) throws -> Prepared {
        let units = try AnnexB.units(in: accessUnit)
        if parameters?.codec != codec { parameters = VideoParameterSets(codec: codec) }
        var picture: [Data] = []; var changed = false
        for unit in units {
            if codec.parameterSet(unit) != nil { if parameters!.absorb(unit) { changed = true } }
            else { picture.append(unit) }
        }
        return Prepared(bytes: try AnnexB.lengthPrefixed(picture), keyframe: picture.contains { codec.isRandomAccess($0) },
            isPicture: picture.contains { DerPlayVideoInteractionPolicy.isPictureNALType(codec.nalType($0), isHEVC: codec == .h265) },
            changed: changed, parameters: parameters)
    }
}
func withOffset(_ data: Data) -> Data { (Data([0xfe,0xfd,0xfc])+data).dropFirst(3) }
func check(_ data: Data, codec: VideoCodec, current: inout Preview, old: inout OldPreview) throws {
    let ranges = try AnnexB.unitRanges(in: data)
    let reused = try AnnexB.unitRanges(in: data, reusing: ranges)
    precondition(reused == ranges)
    let expected = try old.prepare(data, codec: codec)
    let actual = try current.prepare(data, codec: codec, nalRanges: ranges)
    precondition(actual == expected)
    precondition(actual.parameters?.ordered.allSatisfy { $0.startIndex == 0 } ?? true)
    // Invalid or missing metadata must use the original parser.
    let missing = try AnnexB.unitRanges(in: data, reusing: nil)
    let empty = try AnnexB.unitRanges(in: data, reusing: [])
    let outOfBounds = try AnnexB.unitRanges(in: data, reusing: [data.endIndex..<(data.endIndex+1)])
    let badStart = try AnnexB.unitRanges(in: data, reusing: [data.startIndex..<data.endIndex])
    precondition(missing == ranges && empty == ranges && outOfBounds == ranges && badStart == ranges)
    if ranges.count > 1 {
        let incomplete = try AnnexB.unitRanges(in: data, reusing: Array(ranges.dropLast()))
        precondition(incomplete == ranges)
    }
}
@main struct Main {
    static func main() throws {
        var new = Preview(), old = OldPreview()
        for (codec, name) in [(VideoCodec.h264, CommandLine.arguments[1]),(.h265, CommandLine.arguments[2])] {
            let data = try Data(contentsOf: URL(fileURLWithPath:name))
            let units = try AnnexB.units(in:data)
            var pictures = 0, group=Data(), hasPicture=false
            func flush() throws {
                guard !group.isEmpty else {return}
                try check(group, codec:codec, current:&new, old:&old)
                try check(withOffset(group), codec:codec, current:&new, old:&old)
                if hasPicture {pictures += 1}; group.removeAll(); hasPicture=false
            }
            for (i,unit) in units.enumerated() {
                let type=codec.nalType(unit)!
                let vcl=DerPlayVideoInteractionPolicy.isPictureNALType(type, isHEVC:codec == .h265)
                if (codec == .h264 && type == 9) || (codec == .h265 && vcl && hasPicture) {try flush()}
                group.append(contentsOf:i%2==0 ? [0,0,1] : [0,0,0,1]); group.append(unit)
                hasPicture = hasPicture || vcl
            }
            try flush(); precondition(pictures == 30)
            // Exercise every possible header type, including AVC extensions and HEVC IRAP boundaries.
            for i in 0..<(codec == .h264 ? 32:64) {
                let header=UInt8(codec == .h264 ? (0x60 | i):(i << 1))
                let data=Data([0,0,0,0,1,header,0x77,0,0,1,header,0x55])
                try check(withOffset(data), codec:codec, current:&new, old:&old)
            }
            print("PASS \\(codec): 30 real pictures, both base/offset data indices, mixed 3/4-byte start codes, all header types; local sample bytes and flags identical")
        }
        for malformed in [Data(),Data([1,2,3]),Data([0,0,1]),Data([0,0,1,0x65,0,0,1]),Data([0xff,0,0,1,0x65]),Data(repeating:0,count:8*1024*1024+1)] {
            for data in [malformed,withOffset(malformed)] {
                do { _=try AnnexB.unitRanges(in:data,reusing:nil); fatalError("malformed data accepted") } catch {}
                do { _=try AnnexB.unitRanges(in:data,reusing:[data.startIndex..<data.endIndex]); fatalError("malformed metadata accepted") } catch {}
            }
        }
        print("PASS invalid/empty/oversize AUs and bad metadata fall back/reject; no synthetic PTS or payload cache")
    }
}
'''
assets=root/'App/Protocols/CarLink/Native/ProtocolSources/oxp-clink/assets'
with tempfile.TemporaryDirectory() as d:
    d=Path(d); (d/'Main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5','-parse-as-library',*[str(core/(n+'.swift')) for n in ('Binary','Localization','AnnexB','VideoCodec')],str(d/'Main.swift'),'-o',str(d/'test')],check=True)
    subprocess.run([str(d/'test'),str(assets/'placeholder-1280x720.h264'),str(assets/'placeholder-1280x720.h265')],check=True)
