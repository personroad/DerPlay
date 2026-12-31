import Foundation

public enum AnnexB {
    private static let startCode = Data([0, 0, 0, 1])
    private static let maximumUnitBytes = 8 * 1024 * 1024

    /// Ranges of the raw NAL units (without start codes) in `data`.
    /// The ranges use `data`'s indices, so callers can slice the original buffer
    /// instead of copying each NAL unit into a new `Data`.
    public static func unitRanges(in data: Data) throws -> [Range<Int>] {
        guard data.count <= maximumUnitBytes else { throw ProtocolError.limitExceeded("video access unit") }
        let count = data.count
        var starts: [(offset: Int, length: Int)] = []
        data.withUnsafeBytes { raw in
            guard let bytes = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            var i = 0
            while i + 2 < count {
                if bytes[i] == 0, bytes[i + 1] == 0 {
                    if bytes[i + 2] == 1 { starts.append((i, 3)); i += 3; continue }
                    if i + 3 < count, bytes[i + 2] == 0, bytes[i + 3] == 1 { starts.append((i, 4)); i += 4; continue }
                }
                i += 1
            }
        }
        guard let first = starts.first, data.prefix(first.offset).allSatisfy({ $0 == 0 }) else {
            throw ProtocolError.malformed("Annex B start code")
        }
        var ranges: [Range<Int>] = []
        ranges.reserveCapacity(starts.count)
        let base = data.startIndex
        for (index, entry) in starts.enumerated() {
            let begin = entry.offset + entry.length
            let end = index + 1 < starts.count ? starts[index + 1].offset : count
            guard end > begin else { throw ProtocolError.malformed("empty NAL unit") }
            ranges.append((base + begin)..<(base + end))
        }
        return ranges
    }

    /// Reuse a scan only from the trusted producer of this exact immutable AU.
    /// Bounds/order checks avoid unsafe indexing; missing or inconsistent metadata
    /// falls back to the original full scanner. This is not a parser for arbitrary
    /// externally supplied metadata. No payload or cross-frame state is retained.
    public static func unitRanges(in data: Data, reusing sourceRanges: [Range<Int>]?) throws -> [Range<Int>] {
        if let sourceRanges, !sourceRanges.isEmpty, data.count <= maximumUnitBytes {
            var end = data.startIndex
            var valid = true
            for (index, range) in sourceRanges.enumerated() {
                if range.isEmpty || range.lowerBound < end || range.upperBound > data.endIndex {
                    valid = false; break
                }
                let gap = range.lowerBound - end
                // Each gap must still contain the original three/four byte start
                // code (the first may have leading zero bytes). No NAL body scan.
                if gap < 3 || (index > 0 && gap > 4) || data[range.lowerBound - 1] != 1 ||
                    !data[end..<(range.lowerBound - 1)].allSatisfy({ $0 == 0 }) {
                    valid = false; break
                }
                end = range.upperBound
            }
            if valid, end == data.endIndex { return sourceRanges }
        }
        return try unitRanges(in: data)
    }

    /// Rejects empty, out-of-bounds, or oversized ranges.
    private static func checkedRange(_ range: Range<Int>, in data: Data) throws -> Range<Int> {
        guard !range.isEmpty,
              range.lowerBound >= data.startIndex, range.upperBound <= data.endIndex else {
            throw ProtocolError.malformed("NAL unit range")
        }
        guard range.count <= maximumUnitBytes else { throw ProtocolError.malformed("NAL unit size") }
        return range
    }

    /// Copies one NAL unit out of `data` as a standalone buffer with a zero-based index.
    public static func unit(_ range: Range<Int>, in data: Data) throws -> Data {
        let range = try checkedRange(range, in: data)
        var result = Data(capacity: range.count)
        result.append(data[range])
        return result
    }

    /// Splits complete Annex-B access units into raw NAL units (without start codes).
    public static func units(in data: Data) throws -> [Data] {
        try unitRanges(in: data).map { try unit($0, in: data) }
    }

    public static func lengthPrefixed(_ units: [Data]) throws -> Data {
        var capacity = 0
        for unit in units {
            guard !unit.isEmpty, unit.count <= maximumUnitBytes else { throw ProtocolError.malformed("NAL unit size") }
            capacity += 4 + unit.count
        }
        var result = Data()
        result.reserveCapacity(capacity)
        for unit in units {
            result.putBE32(UInt32(unit.count)); result.append(unit)
        }
        return result
    }

    /// Computes the exact byte count for a length-prefixed sample without allocating it.
    public static func lengthPrefixedSize(of ranges: [Range<Int>], in data: Data) throws -> Int {
        var capacity = 0
        for range in ranges {
            let checked = try checkedRange(range, in: data)
            let (withPrefix, prefixOverflow) = capacity.addingReportingOverflow(4)
            let (next, payloadOverflow) = withPrefix.addingReportingOverflow(checked.count)
            guard !prefixOverflow, !payloadOverflow else {
                throw ProtocolError.limitExceeded("length-prefixed sample")
            }
            capacity = next
        }
        return capacity
    }

    /// Writes a length-prefixed sample directly into caller-owned contiguous memory.
    /// The destination remains owned by the caller (for example, a CMBlockBuffer);
    /// this method borrows it only for the duration of the call and retains no pointer.
    /// The destination must be distinct from the source Data storage. Data indices are
    /// translated relative to `data.startIndex`, so sliced Data is safe.
    @discardableResult
    public static func writeLengthPrefixed(_ ranges: [Range<Int>], in data: Data,
                                           to destination: UnsafeMutableRawBufferPointer) throws -> Int {
        let required = try lengthPrefixedSize(of: ranges, in: data)
        guard destination.count >= required else {
            throw ProtocolError.malformed("length-prefixed destination is too small")
        }
        guard required > 0 else { return 0 }
        guard let destinationBase = destination.baseAddress else {
            throw ProtocolError.malformed("length-prefixed destination is unavailable")
        }

        try data.withUnsafeBytes { source in
            guard let sourceBase = source.baseAddress else {
                throw ProtocolError.malformed("length-prefixed source is unavailable")
            }
            var offset = 0
            for range in ranges {
                let checked = try checkedRange(range, in: data)
                let count = checked.count
                destination[offset] = UInt8(truncatingIfNeeded: count >> 24)
                destination[offset + 1] = UInt8(truncatingIfNeeded: count >> 16)
                destination[offset + 2] = UInt8(truncatingIfNeeded: count >> 8)
                destination[offset + 3] = UInt8(truncatingIfNeeded: count)
                destinationBase.advanced(by: offset + 4).copyMemory(
                    from: sourceBase.advanced(by: checked.lowerBound - data.startIndex),
                    byteCount: count)
                offset += 4 + count
            }
        }
        return required
    }

    /// Builds the length-prefixed sample for `ranges` without copying the units first.
    public static func lengthPrefixed(_ ranges: [Range<Int>], in data: Data) throws -> Data {
        var capacity = 0
        for range in ranges {
            let range = try checkedRange(range, in: data)
            capacity += 4 + range.count
        }
        var result = Data()
        result.reserveCapacity(capacity)
        for range in ranges {
            result.putBE32(UInt32(range.count)); result.append(data[range])
        }
        return result
    }

    /// Builds an Annex-B byte stream from `ranges` in one allocation.
    public static func annexB(_ ranges: [Range<Int>], in data: Data) throws -> Data {
        var capacity = 0
        for range in ranges {
            let range = try checkedRange(range, in: data)
            capacity += 4 + range.count
        }
        var result = Data()
        result.reserveCapacity(capacity)
        for range in ranges {
            result.append(startCode); result.append(data[range])
        }
        return result
    }
}
