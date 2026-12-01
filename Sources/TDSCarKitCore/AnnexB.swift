import Foundation

public enum AnnexB {
    /// Splits complete Annex-B access units into raw NAL units (without start codes).
    public static func units(in data: Data) throws -> [Data] {
        guard data.count <= 8 * 1024 * 1024 else { throw ProtocolError.limitExceeded("video access unit") }
        // Scan borrowed contiguous bytes instead of allocating a full UInt8 array.
        return try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var starts: [(Int, Int)] = []; var i = 0
            while i + 2 < bytes.count {
                if bytes[i] == 0, bytes[i + 1] == 0 {
                    if bytes[i + 2] == 1 { starts.append((i, 3)); i += 3; continue }
                    if i + 3 < bytes.count, bytes[i + 2] == 0, bytes[i + 3] == 1 {
                        starts.append((i, 4)); i += 4; continue
                    }
                }
                i += 1
            }
            guard let first = starts.first, bytes.prefix(first.0).allSatisfy({ $0 == 0 }) else {
                throw ProtocolError.malformed("Annex B start code")
            }
            return try starts.enumerated().map { index, entry in
                let begin = entry.0 + entry.1
                let end = index + 1 < starts.count ? starts[index + 1].0 : bytes.count
                guard end > begin else { throw ProtocolError.malformed("empty NAL unit") }
                return Data(bytes[begin..<end])
            }
        }
    }
    /// Checks for an H.264 IDR or H.265 IRAP NAL without materializing NAL Data slices.
    /// Malformed access units return false, matching `try? units(in:)` call sites.
    public static func containsRandomAccess(in data: Data, codec: VideoCodec) -> Bool {
        guard data.count <= 8 * 1024 * 1024 else { return false }
        return (try? data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Bool in
            var currentNALStart: Int?
            var found = false
            var i = 0
            while i + 2 < bytes.count {
                var startCodeLength = 0
                if bytes[i] == 0, bytes[i + 1] == 0 {
                    if bytes[i + 2] == 1 {
                        startCodeLength = 3
                    } else if i + 3 < bytes.count, bytes[i + 2] == 0, bytes[i + 3] == 1 {
                        startCodeLength = 4
                    }
                }
                if startCodeLength == 0 {
                    i += 1
                    continue
                }
                if let nalStart = currentNALStart {
                    guard i > nalStart else { throw ProtocolError.malformed("empty NAL unit") }
                    found = found || Self.isRandomAccessHeader(bytes[nalStart], codec: codec)
                } else {
                    guard bytes[..<i].allSatisfy({ $0 == 0 }) else {
                        throw ProtocolError.malformed("Annex B start code")
                    }
                }
                currentNALStart = i + startCodeLength
                i += startCodeLength
            }
            guard let nalStart = currentNALStart else { throw ProtocolError.malformed("Annex B start code") }
            guard bytes.count > nalStart else { throw ProtocolError.malformed("empty NAL unit") }
            return found || Self.isRandomAccessHeader(bytes[nalStart], codec: codec)
        }) ?? false
    }

    private static func isRandomAccessHeader(_ header: UInt8, codec: VideoCodec) -> Bool {
        switch codec {
        case .h264: return header & 0x1f == 5
        case .h265:
            let type = (header >> 1) & 0x3f
            return (16...21).contains(type)
        }
    }

    public static func lengthPrefixed(_ units: [Data]) throws -> Data {
        var result = Data()
        for unit in units {
            guard !unit.isEmpty, unit.count <= 8 * 1024 * 1024 else { throw ProtocolError.malformed("NAL unit size") }
            result.putBE32(UInt32(unit.count)); result.append(unit)
        }
        return result
    }
}
