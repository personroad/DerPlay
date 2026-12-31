#!/usr/bin/env python3
"""Test the production direct-write block with real AVC/HEVC streams.
Darwin uses real CoreMedia allocation, format descriptions and CMSampleBuffer creation.
Linux models deferred allocation and checks the exact production buffer writer.
Neither path substitutes for actual iOS display-layer/device acceptance.
"""
from pathlib import Path
import subprocess, tempfile, sys

root = Path(__file__).resolve().parents[1]
core = root / 'Sources/DerPlayProtocolCore'
surface = (root / 'App/H264Surface.swift').read_text()
direct_block = surface[surface.index('        let sampleByteCount = try AnnexB.lengthPrefixedSize(of: picture, in: accessUnit)'):surface.index('        var sample: CMSampleBuffer?')]
sample_helper = surface[surface.index('    private func prepareVideoSample('):surface.index('    func suspendForExternalOutput()')].replace('    private func prepareVideoSample', 'func prepareVideoSample', 1)
format_helper = surface[surface.index('    private func makeFormat('):surface.index('    /// True only when this call')].replace('    private func makeFormat', 'func makeFormat', 1)
assert 'flags: kCMBlockBufferAssureMemoryNowFlag' in direct_block
assert 'CMBlockBufferGetDataPointer' in surface
assert 'AnnexB.lengthPrefixedSize(of: picture, in: accessUnit)' in surface
assert 'AnnexB.writeLengthPrefixed(picture, in: accessUnit, to: destinationBytes)' in surface
assert 'CMBlockBufferReplaceDataBytes' not in surface
assert 'AnnexB.lengthPrefixed(picture, in: accessUnit)' not in surface
assert 'lengthAtOffsetOut: &contiguousLength' in surface and 'contiguousLength >= sampleByteCount' in surface
assert 'totalLength >= sampleByteCount' in surface
assert 'pending.append((sample, sampleByteCount, isPicture)); pendingBytes += sampleByteCount' in surface
assert 'presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock())' in surface
assert 'dataBuffer: block' in surface and 'sampleSizeEntryCount: 1' in surface

fixture = r'''
import Foundation
#if canImport(CoreMedia)
import CoreMedia
#endif
func be32(_ d: Data, _ i: Int) -> Int {
    Int(d[i]) << 24 | Int(d[i+1]) << 16 | Int(d[i+2]) << 8 | Int(d[i+3])
}
func withOffset(_ data: Data) -> Data { (Data([0xfe,0xfd,0xfc])+data).dropFirst(3) }
#if !canImport(CoreMedia)
typealias OSStatus = Int32
let noErr: OSStatus = 0
let kCFAllocatorDefault = 0
let kCMBlockBufferAssureMemoryNowFlag = 1
final class CMBlockBuffer {
    let memory: UnsafeMutableRawPointer?
    let length: Int
    init(_ length: Int, allocateNow: Bool) {
        self.length = length
        memory = allocateNow ? .allocate(byteCount: length, alignment: 16) : nil
        memory?.initializeMemory(as: UInt8.self, repeating: 0, count: length)
    }
    deinit { memory?.deallocate() }
}
func CMBlockBufferCreateWithMemoryBlock(allocator: Int, memoryBlock: UnsafeMutableRawPointer?,
    blockLength: Int, blockAllocator: Int, customBlockSource: Int?, offsetToData: Int,
    dataLength: Int, flags: Int, blockBufferOut: UnsafeMutablePointer<CMBlockBuffer?>) -> OSStatus {
    guard memoryBlock == nil, blockLength == dataLength, blockLength > 0, offsetToData == 0 else { return -1 }
    blockBufferOut.pointee = CMBlockBuffer(blockLength, allocateNow: flags & kCMBlockBufferAssureMemoryNowFlag != 0)
    return noErr
}
func CMBlockBufferGetDataPointer(_ block: CMBlockBuffer, atOffset: Int,
    lengthAtOffsetOut: UnsafeMutablePointer<Int>?, totalLengthOut: UnsafeMutablePointer<Int>?,
    dataPointerOut: UnsafeMutablePointer<UnsafeMutablePointer<Int8>?>) -> OSStatus {
    guard atOffset == 0 else { return -1 }
    guard let memory = block.memory else { return -12707 }
    lengthAtOffsetOut?.pointee = block.length
    totalLengthOut?.pointee = block.length
    dataPointerOut.pointee = memory.assumingMemoryBound(to: Int8.self)
    return noErr
}
func directBuffer(_ picture: [Range<Int>], in accessUnit: Data) throws -> (CMBlockBuffer, Int)? {
''' + direct_block + r'''
    return (block, sampleByteCount)
}
func directWrite(_ ranges: [Range<Int>], in data: Data, parameters: VideoParameterSets) throws -> Data {
    guard let (block, size) = try directBuffer(ranges, in: data) else { return Data() }
    return Data(bytes: block.memory!, count: size)
}
#else
''' + format_helper + sample_helper + r'''
func directWrite(_ ranges: [Range<Int>], in data: Data, parameters: VideoParameterSets) throws -> Data {
    let format = try makeFormat(parameters)
    // The returned sample must retain its block after the helper returns.
    guard let (sample, size) = try autoreleasepool(invoking: {
        try prepareVideoSample(accessUnit: data, picture: ranges, format: format)
    }) else { return Data() }
    precondition(CMSampleBufferDataIsReady(sample))
    precondition(CMSampleBufferGetNumSamples(sample) == 1)
    precondition(CMSampleBufferGetSampleSize(sample, at: 0) == size)
    precondition(CMSampleBufferGetFormatDescription(sample) != nil)
    precondition(CMSampleBufferGetPresentationTimeStamp(sample).isValid)
    guard let block = CMSampleBufferGetDataBuffer(sample) else { fatalError("sample lost its buffer") }
    var bytes = Data(count: size)
    let copied = bytes.withUnsafeMutableBytes { dest in
        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: dest.baseAddress!)
    }
    precondition(copied == noErr)
    return bytes
}
#endif
func checkDeferredAllocation() {
    // Negative control: the original flags=0 path is not safe to assume allocated.
    var block: CMBlockBuffer?
    precondition(CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
        blockLength: 16, blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
        offsetToData: 0, dataLength: 16, flags: 0, blockBufferOut: &block) == noErr)
    var pointer: UnsafeMutablePointer<Int8>?
    let status = CMBlockBufferGetDataPointer(block!, atOffset: 0, lengthAtOffsetOut: nil,
        totalLengthOut: nil, dataPointerOut: &pointer)
    #if canImport(CoreMedia)
    // Some OS versions may allocate eagerly even without the flag. Log rather than
    // requiring the failure on every OS; the production path must always succeed.
    precondition(status == noErr || status == -12707)
    print("Apple CoreMedia flags=0 control status=\(status)")
    #else
    precondition(status == -12707 && pointer == nil)
    print("PASS Linux deferred-allocation negative control: flags=0 returns -12707")
    #endif
}
func appendAVCCAsAnnexB(_ sample: Data, to output: inout Data) {
    var offset = 0
    while offset < sample.count {
        precondition(sample.count - offset >= 4)
        let length = be32(sample, offset)
        precondition(length > 0 && length <= sample.count - offset - 4)
        output.append(contentsOf: [0,0,0,1])
        output.append(sample[(offset+4)..<(offset+4+length)])
        offset += 4 + length
    }
    precondition(offset == sample.count)
}
@main struct Main {
 static func main() throws {
    checkDeferredAllocation()
    #if canImport(CoreMedia)
    print("REAL APPLE COREMEDIA: production sample creation and lifetime")
    #else
    print("LINUX FIXTURE: deferred allocation model, not Apple runtime")
    #endif
    for (codec, path, outputPath) in [(VideoCodec.h264, CommandLine.arguments[1], CommandLine.arguments[3]), (.h265, CommandLine.arguments[2], CommandLine.arguments[4])] {
        let source = try Data(contentsOf: URL(fileURLWithPath: path))
        let ranges = try AnnexB.unitRanges(in: source)
        var parameters = VideoParameterSets(codec: codec)
        var samples = [Data]()
        var group = Data()
        var hasPicture = false
        var pictureCount = 0
        func flush() throws {
            guard !group.isEmpty else { return }
            let groupRanges = try AnnexB.unitRanges(in: group)
            let pictureRanges = groupRanges.filter { range in
                codec.parameterSet(firstByte: group[range.lowerBound]) == nil
            }
            if !pictureRanges.isEmpty {
                let expected = try AnnexB.lengthPrefixed(pictureRanges, in: group)
                let actual = try directWrite(pictureRanges, in: group, parameters: parameters)
                precondition(actual == expected, "direct write differs from legacy AVCC/HVCC sample")
                let shifted = withOffset(group)
                precondition(shifted.startIndex != 0, "offset fixture must retain a non-zero Data index")
                let shiftedRanges = try AnnexB.unitRanges(in: shifted).filter { range in
                    codec.parameterSet(firstByte: shifted[range.lowerBound]) == nil
                }
                let shiftedActual = try directWrite(shiftedRanges, in: shifted, parameters: parameters)
                precondition(shiftedActual == expected, "non-zero Data index mismatch")
                samples.append(actual)
                pictureCount += 1
            }
            group.removeAll(keepingCapacity: true)
            hasPicture = false
        }
        for range in ranges {
            let first = source[range.lowerBound]
            if let _ = codec.parameterSet(firstByte: first) {
                _ = parameters.absorb(try AnnexB.unit(range, in: source))
            }
            let type = codec.nalType(firstByte: first)
            let vcl = codec == .h264 ? (1...5).contains(type) : type <= 31
            if (codec == .h264 && type == 9 && !group.isEmpty) || (codec == .h265 && vcl && hasPicture) {
                try flush()
            }
            group.append(contentsOf: [0,0,0,1])
            group.append(source[range])
            hasPicture = hasPicture || vcl
        }
        try flush()
        precondition(parameters.isComplete, "missing parameter sets")
        precondition(pictureCount == 30 && samples.count == 30, "expected 30 real access units, got \(pictureCount)")
        var reconstructed = Data()
        for unit in parameters.ordered {
            reconstructed.append(contentsOf: [0,0,0,1]); reconstructed.append(unit)
        }
        for sample in samples { appendAVCCAsAnnexB(sample, to: &reconstructed) }
        try reconstructed.write(to: URL(fileURLWithPath: outputPath))

        // Capacity and error-boundary checks use the same production helper.
        if let firstRange = ranges.first {
            let oneRange = [firstRange]
            let required = try AnnexB.lengthPrefixedSize(of: oneRange, in: source)
            var tooSmall = Data(count: required - 1)
            do {
                _ = try tooSmall.withUnsafeMutableBytes { try AnnexB.writeLengthPrefixed(oneRange, in: source, to: $0) }
                fatalError("undersized destination accepted")
            } catch { }
            let emptySize = try AnnexB.lengthPrefixedSize(of: [], in: source)
            precondition(emptySize == 0)
            var empty = Data()
            let emptyWritten = try empty.withUnsafeMutableBytes { try AnnexB.writeLengthPrefixed([], in: source, to: $0) }
            precondition(emptyWritten == 0)
        }
        print("PASS \(codec.rawValue): 30 real access units, direct final-buffer writer byte-equal to legacy, sliced Data index, reconstructed elementary stream")
    }
 }
}
'''

assets = root / 'App/Protocols/CarLink/Native/ProtocolSources/oxp-clink/assets'
h264 = assets / 'placeholder-1280x720.h264'
h265 = assets / 'placeholder-1280x720.h265'

def run(*args):
    return subprocess.check_output([str(x) for x in args], text=True)

def frame_hashes(path):
    out = run('ffmpeg', '-v', 'error', '-threads', '1', '-i', str(path), '-map', '0:v:0', '-fps_mode', 'passthrough', '-f', 'framemd5', '-')
    return [line.rsplit(',', 1)[-1].strip() for line in out.splitlines() if line and not line.startswith('#')]

with tempfile.TemporaryDirectory() as td:
    td = Path(td)
    (td / 'Main.swift').write_text(fixture)
    run('swiftc', '-swift-version', '5', '-warnings-as-errors', '-parse-as-library',
        *[core / f'{n}.swift' for n in ('Binary', 'VideoCodec', 'AnnexB', 'Localization')],
        td / 'Main.swift', '-o', td / 'test')
    result = run(td / 'test', h264, h265, td / 'rebuilt.h264', td / 'rebuilt.h265')
    if sys.platform == 'darwin':
        assert 'REAL APPLE COREMEDIA:' in result, 'Darwin must use real CoreMedia, never the Linux substitute'
    print(result, end='')
    for codec, original, rebuilt in [('H264', h264, td/'rebuilt.h264'), ('H265', h265, td/'rebuilt.h265')]:
        before, after = frame_hashes(original), frame_hashes(rebuilt)
        assert len(before) == len(after) == 30, (codec, len(before), len(after))
        assert before == after, codec
        print(f'PASS {codec}: FFmpeg decoded pixel hashes identical for all 30 frames')
