import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import ImageIO

@main
struct NinebotCanvasSmoke {
    static let context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    static let bounds = CGRect(x: 0, y: 0, width: 480, height: 272)

    static func main() throws {
        let source = try buffer(width: 960, height: 544)
        let renderer = InstrumentVideoCanvas()
        for (width, height) in [(480, 272), (848, 480), (1024, 600), (800, 480), (1600, 770), (2048, 968), (480, 800)] {
            let frame = try buffer(width: width, height: height)
            let unchanged = try renderer.fittedImage(frame, width: width, height: height)
            precondition(unchanged === frame)
            let fitted = try renderer.fittedImage(source, width: width, height: height)
            precondition(CVPixelBufferGetWidth(fitted) == width && CVPixelBufferGetHeight(fitted) == height)
            let received = try h264RoundTrip(fitted, width: width, height: height)
            try expectColor(CIImage(cvPixelBuffer: received), at: CGPoint(x: width / 2, y: height / 2), channel: 2)
        }
        let first = try required(renderer.jpeg(source, in: bounds, refresh: true))
        precondition(first == renderer.jpeg(source, in: bounds, refresh: false))
        let decodedImage = try decoded(first)
        for point in [CGPoint(x: 60, y: 20), CGPoint(x: 420, y: 252), CGPoint(x: 240, y: 136)] {
            try expectColor(decodedImage, at: point, channel: 2)
        }
        renderer.discardRenderCaches()
        try expectColor(decoded(required(renderer.jpeg(source, in: bounds, refresh: false))), at: CGPoint(x: 420,y: 252), channel: 2)
        let resizedJPEG = try decoded(required(renderer.jpeg(source, in: CGRect(x: 0, y: 0, width: 240, height: 136), refresh: false)))
        precondition(resizedJPEG.extent.width == 240 && resizedJPEG.extent.height == 136)
        let jpegLimit = 80 * 1024
        let bounded = try required(renderer.boundedJPEG(source, in: bounds, refresh: true, byteLimit: jpegLimit, qualities: [0.8, 0.5]))
        precondition(bounded.count <= jpegLimit)
        try expectColor(decoded(bounded), at: CGPoint(x: 420, y: 252), channel: 2)
        precondition(renderer.boundedJPEG(source, in: bounds, refresh: false, byteLimit: 1, qualities: [0.5]) == nil)
        print("PASS: native canvas size, source-only JPEG/H.264, cache and byte limits")
        let wideBounds = CGRect(x: 0, y: 0, width: 960, height: 480)
        let wideSource = try buffer(width: 960, height: 480)
        let wideJPEG = try required(renderer.boundedJPEG(wideSource, in: wideBounds, refresh: true,
                                                        byteLimit: jpegLimit, qualities: [0.8]))
        let wideImage = try decoded(wideJPEG)
        precondition(wideImage.extent == wideBounds)
        try expectColor(wideImage, at: CGPoint(x: 16, y: 240), channel: 2)
        try expectColor(wideImage, at: CGPoint(x: 944, y: 240), channel: 2)
        print("PASS: a 960×480 source fills the JPEG to both horizontal edges")
    }

    static func buffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var result: CVPixelBuffer?
        precondition(CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &result) == kCVReturnSuccess)
        let image = try required(result)
        let area = CGRect(x: 0, y: 0, width: width, height: height)
        context.render(CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: area),
            to: image, bounds: area, colorSpace: CGColorSpaceCreateDeviceRGB())
        return image
    }

    static func decoded(_ data: Data) throws -> CIImage { try required(CIImage(data: data)) }
    static func required<T>(_ value: T?) throws -> T {
        guard let value else { throw NSError(domain: "NinebotCanvasSmoke", code: 1) }
        return value
    }
    static func expectColor(_ image: CIImage, at point: CGPoint, channel: Int) throws {
        let pixel = Self.pixel(image, at: point)
        precondition(pixel[channel] > 170 && (0..<3).filter { $0 != channel }.allSatisfy { pixel[$0] < 90 },
            "Unexpected pixel at \(point): \(pixel), expected channel \(channel)")
    }
    static func pixel(_ image: CIImage, at point: CGPoint) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { bytes in
            context.render(image, toBitmap: bytes.baseAddress!, rowBytes: 4,
                bounds: CGRect(x: point.x, y: point.y, width: 1, height: 1), format: .RGBA8,
                colorSpace: CGColorSpaceCreateDeviceRGB())
        }
        return pixel
    }

    static func h264RoundTrip(_ image: CVPixelBuffer, width: Int, height: Int) throws -> CVPixelBuffer {
        let encoded = CanvasValue<Result<H264EncodedFrame, Error>?>(nil)
        let encoder = try H264Encoder(width: width, height: height, fps: 25, bitrate: 2_500_000) { encoded.set($0) }
        defer { encoder.invalidate() }
        try encoder.encode(image, presentationTime: .zero, forceKeyframe: true)
        encoder.complete()
        let frame = try required(encoded.get()).get()
        precondition(frame.isKeyframe)
        var parameters = VideoParameterSets(codec: .h264)
        var picture: [Data] = []
        for unit in try AnnexB.units(in: frame.data) {
            if VideoCodec.h264.parameterSet(unit) != nil { _ = parameters.absorb(unit) }
            else { picture.append(unit) }
        }
        precondition(parameters.isComplete && !picture.isEmpty)
        let decoded = CanvasValue<CVPixelBuffer?>(nil)
        let failure = CanvasValue<Error?>(nil)
        let decoder = try TailingH264Decoder(configuration: parameters.decoderConfigurationRecord(),
            output: { decoded.set($0) }, failure: { failure.set($0) })
        defer { decoder.invalidate() }
        try decoder.decode(AnnexB.lengthPrefixed(picture), presentationTimeMicroseconds: 0, isKeyframe: true)
        decoder.waitForFrames()
        if let error = failure.get() { throw error }
        let result = try required(decoded.get())
        precondition(CVPixelBufferGetWidth(result) == width && CVPixelBufferGetHeight(result) == height)
        return result
    }
}

private final class CanvasValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func set(_ value: Value) { lock.withLock { self.value = value } }
    func get() -> Value { lock.withLock { value } }
}
