import Foundation
#if canImport(CoreMedia) && canImport(ImageIO)
import CoreMedia
import ImageIO

extension OutputPictureSnapshot.Format {
    static func jpeg(_ data: Data) -> Self {
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        return .init(codec: "JPEG", width: properties?[kCGImagePropertyPixelWidth] as? Int,
                     height: properties?[kCGImagePropertyPixelHeight] as? Int)
    }
}

/// Only caches parameter-set metadata; never stores a picture or changes transmission.
struct OutputPictureH264Evidence {
    private var parameters = VideoParameterSets(codec: .h264)
    private var dimensions: CGSize?
    mutating func observe(_ data: Data) -> OutputPictureSnapshot.Format? {
        guard let ranges = try? AnnexB.unitRanges(in: data) else { return nil }
        var picture = false, changed = false
        for range in ranges {
            let type = VideoCodec.h264.nalType(firstByte: data[range.lowerBound])
            if (1...5).contains(type) { picture = true }
            if type == 7 || type == 8 {
                if let unit = try? AnnexB.unit(range, in: data), parameters.absorb(unit) { changed = true }
            }
        }
        if changed { dimensions = parameters.encodedPresentationDimensions() }
        guard picture else { return nil }
        return .init(codec: "H.264", width: dimensions.map { Int($0.width.rounded()) },
                     height: dimensions.map { Int($0.height.rounded()) })
    }
}
#endif
