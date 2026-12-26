import Foundation
import CryptoKit
import VideoToolbox

// Touch is outside the video lifecycle exercised here.
enum CarPlayInfo {
    struct TouchContact {}
    enum HID { static let touch = "test" }
    static func touchReport(_ contacts: [TouchContact]) -> Data { Data() }
}

private func plist(_ value: [String: Any]) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
}
private func dictionary(_ data: Data) throws -> [String: Any] {
    guard let value = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    else { throw Failure(message: "expected a property list dictionary") }
    return value
}
private func connect(_ port: UInt16) throws -> TailingSocket {
    let socket = try TailingSocket.create()
    try socket.connect(localIP: "127.0.0.1", remoteIP: "127.0.0.1", port: port)
    return socket
}
private func header(_ size: Int, kind: UInt8) -> Data {
    var data = Data(count: 128)
    for offset in 0..<4 { data[offset] = UInt8(truncatingIfNeeded: size >> (8 * offset)) }
    data[4] = kind
    return data
}

// Synthetic, independently decodable IDR followed by a different picture in the same sequence.
private struct ScreenPictures {
    let config: Data, first: Data, second: Data
    init(phase: Int) throws {
        let source = try SyntheticSource(width: 160, height: 96)
        let idr = try source.frame(phase: phase, key: true)
        let delta = try source.frame(phase: (phase + 1) % 4)
        let units = try AnnexB.units(in: idr.data)
        var sets = VideoParameterSets(codec: .h264)
        for unit in units { sets.absorb(unit) }
        let avcc = try sets.decoderConfigurationRecord()
        config = header(avcc.count, kind: 1) + avcc
        first = try AnnexB.lengthPrefixed(units.filter { VideoCodec.h264.parameterSet($0) == nil })
        second = try AnnexB.lengthPrefixed(AnnexB.units(in: delta.data).filter { VideoCodec.h264.parameterSet($0) == nil })
    }
}
private func sealed(_ picture: Data, secret: SymmetricKey, id: UInt64, counter: UInt64) throws -> Data {
    let key = PairVerify.derive(secret, salt: "DataStream-Salt\(id)", info: "DataStream-Output-Encryption-Key")
    let head = header(picture.count + 16, kind: 0)
    let nonce = Data(count: 4) + Data((0..<8).map { UInt8(truncatingIfNeeded: counter >> (8 * $0)) })
    let box = try ChaChaPoly.seal(picture, using: key, nonce: .init(data: nonce), authenticating: head)
    return head + box.ciphertext + box.tag
}

// Verify a fresh decoded pixel for each picture. The probe is replaced with each source.
private final class PictureProbe {
    private var sets = VideoParameterSets(codec: .h264)
    private var decoder: TailingH264Decoder?
    private let image = Box<CVPixelBuffer?>(nil), failure = Box<Error?>(nil)
    private var frame: Int64 = 0
    func receive(_ data: Data, codec: VideoCodec) throws -> Int? {
        try expect(codec == .h264, "unexpected source codec")
        let units = try AnnexB.units(in: data)
        for unit in units { sets.absorb(unit) }
        let pictures = units.filter { codec.parameterSet($0) == nil }
        guard !pictures.isEmpty else { return nil }
        let key = pictures.contains(where: codec.isRandomAccess)
        if decoder == nil {
            try expect(key && sets.isComplete, "replacement requires its own parameter sets and IDR")
            decoder = try TailingH264Decoder(configuration: sets.decoderConfigurationRecord(),
                output: { [image] in image.set($0) }, failure: { [failure] in failure.set($0) })
        }
        image.set(nil); failure.set(nil); frame += 1
        try decoder!.decode(AnnexB.lengthPrefixed(pictures), presentationTimeMicroseconds: frame * 33_333, isKeyframe: key)
        decoder!.waitForFrames()
        if let error = failure.get() { throw error }
        guard let pixel = image.get(), CVPixelBufferGetWidth(pixel) == 160, CVPixelBufferGetHeight(pixel) == 96,
              CVPixelBufferGetPixelFormatType(pixel) == kCVPixelFormatType_32BGRA else { throw Failure(message: "missing current image") }
        CVPixelBufferLockBaseAddress(pixel, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        let offset = 20 * CVPixelBufferGetBytesPerRow(pixel) + 20 * 4
        let sample = CVPixelBufferGetBaseAddress(pixel)!.advanced(by: offset).assumingMemoryBound(to: UInt8.self)
        let rgb = [sample[2], sample[1], sample[0]]
        let colors = [[1,0,0], [0,1,0], [0,0,1], [1,1,0]]
        guard let phase = colors.firstIndex(where: { zip($0, rgb).allSatisfy { $0.0 == 1 ? $0.1 > 190 : $0.1 < 65 } })
        else { throw Failure(message: "wrong decoded color") }
        return phase
    }
}

@main struct Kove450RRSourceSmoke {
    static func testBrowserMap() throws {
        let queue = DispatchQueue(label: "test.browser.dual")
        let secret = SymmetricKey(size: .bits256)
        let media = CarPlayMediaSession(queue: queue, secret: secret, peerAddress: "127.0.0.1",
            audioEnabled: false, hevc: false, audioPolicy: DerPlayAudioPolicy(), verifiedStreams: .init())
        defer { queue.sync { media.stop() } }
        func setup(_ request: [String: Any]) throws -> [String: Any] {
            try queue.sync { try dictionary(media.setup(plist(request))) }
        }
        let picture = DispatchSemaphore(value: 0)
        var output: [Int] = [], mainFrames = 0, resumeRequests = 0
        media.enableExternalMap(output: { data, codec, map, changed in
            guard changed, let phase = try? PictureProbe().receive(data, codec: codec) else { return }
            output.append(map ? 100 + phase : phase)
            picture.signal()
        }, resumeMain: { resumeRequests += 1 })
        media.onVideo = { _, _ in mainFrames += 1 }
        let initial = try setup(["timingPort": 0])
        try expect((initial["enabledFeatures"] as? [String])?.contains("altScreen") == true, "altScreen missing")
        // F04: all three transport stream types must fail at admission when
        // audio was disabled. Use real, supported formats/fields so a rejection
        // cannot be attributed to an invalid format or missing connection ID.
        // This directly exercises the media object's gate, not the RTSP
        // wrapper's separate policy for terminating malformed control sessions.
        func refuseAudio(_ type: Int, _ bits: Int, _ audioType: String,
                         alongside screens: [[String: Any]] = [], audioFirst: Bool = false) throws {
            let stream: [String: Any] = ["type": type, "audioFormat": bits,
                "audioType": audioType, "streamConnectionID": 7, "input": false]
            do {
                _ = try setup(["streams": audioFirst ? [stream] + screens : screens + [stream]])
                throw Failure(message: "disabled audio type \(type) accepted")
            } catch let error as ProtocolError {
                try expect(error == .malformed(CWL("不支持的媒体流类型 {1}", [String(describing: type)])),
                    "audio rejected for the wrong reason")
            }
        }
        try refuseAudio(100, 0x8000, "media")
        try refuseAudio(101, 0x8000, "default")
        try refuseAudio(102, 0x400000, "media")
        func port(_ type: Int, _ id: Int) throws -> UInt16 {
            let reply = try setup(["streams": [["type": type, "streamConnectionID": id]]])
            guard let info = (reply["streams"] as? [[String: Any]])?.first, info["type"] as? Int == type,
                  let port = info["dataPort"] as? NSNumber else { throw Failure(message: "bad display reply") }
            return port.uint16Value
        }
        let alt = try port(111, 9)
        try expect(try port(111, 9) == alt, "duplicate SETUP replaced listener")
        do { _ = try port(110, 9); throw Failure(message: "duplicate screen ID") }
        catch CarPlayMediaSession.VerifiedMediaStreams.Refusal.reusedID {}
        let primary = try port(110, 10)
        let map = try connect(alt), main = try connect(primary)
        defer { main.close(); map.close() }
        let a = try ScreenPictures(phase: 0), b = try ScreenPictures(phase: 2)
        try map.write(b.config)
        try main.write(a.config + sealed(a.first, secret: secret, id: 10, counter: 0))
        try expect(picture.wait(timeout: .now() + 3) == .success && queue.sync { output == [0] }, "no primary fallback")
        try map.write(sealed(b.first, secret: secret, id: 9, counter: 0))
        try expect(picture.wait(timeout: .now() + 3) == .success && queue.sync { output == [0,102] }, "no map")
        let owners = queue.sync { (media.videoSourceID, media.externalVideoSourceID) }
        try refuseAudio(102, 0x800000, "media")
        let proposedMain: [String: Any] = ["type": 110, "streamConnectionID": 12]
        let proposedMap: [String: Any] = ["type": 111, "streamConnectionID": 13]
        // Reject both audio-first and video-first mixed batches without replacing
        // the already connected/decrypted screens or reserving their proposed IDs.
        try refuseAudio(100, 0x8000, "media", alongside: [proposedMain, proposedMap])
        try refuseAudio(101, 0x8000, "default", alongside: [proposedMap, proposedMain], audioFirst: true)
        try refuseAudio(102, 0x400000, "media", alongside: [proposedMap, proposedMain])
        do {
            _ = try setup(["streams": [proposedMain, ["type": 111, "streamConnectionID": 12]]])
            throw Failure(message: "mixed screen IDs admitted twice")
        } catch CarPlayMediaSession.VerifiedMediaStreams.Refusal.reusedID {}
        // Retiring a current ID in a batch cannot make the old ID available again.
        do {
            _ = try setup(["streams": [proposedMap, ["type": 111, "streamConnectionID": 9]]])
            throw Failure(message: "retired ID reused within SETUP batch")
        } catch CarPlayMediaSession.VerifiedMediaStreams.Refusal.reusedID {}
        try expect(try port(110, 10) == primary && port(111, 9) == alt, "rejected SETUP replaced live listeners")
        try expect(queue.sync { media.videoSourceID == owners.0 && media.externalVideoSourceID == owners.1
            && media.showingExternalMap && resumeRequests == 0 }, "rejected SETUP retired a live screen")
        try expect(try queue.sync { try media.feedback() } == nil, "disabled audio unexpectedly created a stream")
        try main.write(sealed(a.second, secret: secret, id: 10, counter: 1))
        for _ in 0..<100 where queue.sync(execute: { mainFrames < 3 }) { usleep(10000) }
        try expect(queue.sync { mainFrames >= 3 && media.browserScreens?.showingMap == true }, "main stream lost")
        _ = try queue.sync { try media.teardown(plist(["streams": [["type": 111]]])) }
        try expect(queue.sync { resumeRequests == 1 }, "missing fallback keyframe request")
        try main.write(sealed(a.first, secret: secret, id: 10, counter: 2))
        try expect(picture.wait(timeout: .now() + 3) == .success && queue.sync { output == [0,102,0] }, "no main after map ended")
        // Both fresh IDs announced earlier only in failed requests must still be usable,
        // in order, with a duplicate live screen request remaining idempotent.
        let reply = try setup(["streams": [proposedMain, proposedMap, proposedMain]])
        let admitted = reply["streams"] as? [[String: Any]] ?? []
        try expect(admitted.count == 3 && (admitted[0]["type"] as? Int) == 110
            && (admitted[1]["type"] as? Int) == 111 && (admitted[2]["type"] as? Int) == 110,
            "valid batch reply order changed")
        try expect((admitted[0]["dataPort"] as? NSNumber) == (admitted[2]["dataPort"] as? NSNumber),
            "duplicate same-screen request changed port in one batch")
        print("PASS: disabled audio SETUP admission rejects types 100/101/102; mixed failed batches preserve both video owners, ID history and reply order at the media layer")
        print("PASS: independent 111-first and 110 streams, decoded main/map/main, isolated teardown")
    }

    static func testStreamPreflight() throws {
        let queue = DispatchQueue(label: "test.media.preflight")
        let secret = SymmetricKey(size: .bits256)
        var listenerFailureCountdown: Int?
        let media = CarPlayMediaSession(queue: queue, secret: secret, peerAddress: "127.0.0.1",
            audioEnabled: true, hevc: false, audioPolicy: DerPlayAudioPolicy(), verifiedStreams: .init(),
            listenerFactory: {
                if let countdown = listenerFailureCountdown {
                    if countdown == 0 { throw POSIXError(.EMFILE) }
                    listenerFailureCountdown = countdown - 1
                }
                return try MediaTCPListener(queue: queue, peerAddress: "127.0.0.1",
                    malformedPeer: { Failure(message: "invalid loopback") },
                    outputLimit: { Failure(message: "test event queue exceeded limit") })
            })
        defer { queue.sync { media.stop() } }
        func submitSetup(_ request: [String: Any]) throws -> [String: Any] {
            try queue.sync { try dictionary(media.setup(plist(request))) }
        }
        func malformed(_ request: [String: Any]) throws {
            do { _ = try submitSetup(request); throw Failure(message: "malformed SETUP admitted") }
            catch ProtocolError.malformed {}
        }
        func failListener(_ request: [String: Any], after count: Int) throws {
            queue.sync { listenerFailureCountdown = count }
            defer { queue.sync { listenerFailureCountdown = nil } }
            do { _ = try submitSetup(request); throw Failure(message: "failed listener construction committed SETUP") }
            catch let error as POSIXError where error.code == .EMFILE {}
        }
        // A malformed streams member cannot become an initial SETUP. Nor can a
        // boolean/real/non-number timing port be coerced into a new event session.
        try malformed(["streams": "not an array"])
        try malformed(["streams": ["not a dictionary"]])
        for bad in [true, 1.5, "7", -1, 65536] as [Any] {
            try malformed(["timingPort": bad])
        }
        try failListener(["timingPort": 0], after: 0)
        queue.sync { media.enableExternalMap(output: { _, _, _, _ in }, resumeMain: {}) }
        let initial = try submitSetup(["timingPort": 0])
        try expect(initial["eventPort"] != nil, "invalid initial SETUP reserved an event listener")
        let screen: [String: Any] = ["type": 110, "streamConnectionID": 90]
        let proposedScreen: [String: Any] = ["type": 110, "streamConnectionID": 91]
        let first = try submitSetup(["streams": [screen]])
        let validAudio: [String: Any] = ["type": 100, "audioFormat": 0x8000,
            "audioType": "media", "streamConnectionID": -7]
        // With audio enabled, validate malformed trailing members before even
        // allocating a valid earlier audio stream or changing video ownership.
        for (field, values) in [
            ("type", [true, 100.75] as [Any]),
            ("streamConnectionID", [true, 17.5] as [Any]),
            ("audioFormat", [true, 32768.5, 3] as [Any])
        ] {
            for bad in values {
                var invalid = validAudio; invalid[field] = bad
                try malformed(["streams": [proposedScreen, validAudio, invalid]])
                try expect(try queue.sync { try media.feedback() } == nil, "failed SETUP allocated valid audio")
                let repeated = try submitSetup(["streams": [screen]])
                let expectedPort = (first["streams"] as? [[String: Any]])?.first?["dataPort"] as? NSNumber
                let currentPort = (repeated["streams"] as? [[String: Any]])?.first?["dataPort"] as? NSNumber
                try expect(currentPort != nil && currentPort == expectedPort, "invalid audio displaced video")
            }
        }
        let replacement = try submitSetup(["streams": [proposedScreen]])
        try expect((replacement["streams"] as? [[String: Any]])?.count == 1, "failed SETUP consumed proposed video ID")
        // A valid signed wire ID still carries its identical 64-bit pattern through
        // the normal audio reply. No audio packet/render or device route is simulated.
        let audioReply = try submitSetup(["streams": [validAudio]])
        let acceptedAudio = (audioReply["streams"] as? [[String: Any]])?.first
        try expect((acceptedAudio?["streamConnectionID"] as? NSNumber)?.uint64Value == UInt64(bitPattern: -7)
            && (acceptedAudio?["type"] as? Int) == 100 && acceptedAudio?["dataPort"] != nil
            && acceptedAudio?["controlPort"] != nil, "valid signed audio ID/reply changed")
        try expect(try queue.sync { try media.feedback() } != nil, "valid audio did not register for feedback")

        let nextMain = ["type": 110, "streamConnectionID": 92]
        let nextMap = ["type": 111, "streamConnectionID": 93]
        var nextAudio = validAudio
        nextAudio["audioFormat"] = 0x800
        func audioRate() throws -> Int? {
            guard let feedback = try queue.sync(execute: { try media.feedback() }) else { return nil }
            return (try dictionary(feedback)["streams"] as? [[String: Any]])?.first?["sampleRate"] as? Int
        }
        let oldRate = try audioRate()
        let mixed: [[String: Any]] = [nextMain, nextAudio, nextMap]
        try failListener(["streams": mixed], after: 1)
        let unchanged = try submitSetup(["streams": [proposedScreen]])
        let unchangedPort = (unchanged["streams"] as? [[String: Any]])?.first?["dataPort"] as? NSNumber
        let replacementPort = (replacement["streams"] as? [[String: Any]])?.first?["dataPort"] as? NSNumber
        try expect(unchangedPort != nil && unchangedPort == replacementPort, "later bind failure retired the current main listener")
        try expect(try audioRate() == oldRate && oldRate != nil, "later bind failure replaced the current audio stream")
        let retried = try submitSetup(["streams": mixed])
        try expect((retried["streams"] as? [[String: Any]])?.count == 3, "bind failure consumed staged stream IDs")
        try expect(try audioRate() != oldRate, "successful retry did not replace audio")
        _ = try queue.sync { try media.teardown(plist(["streams": [["type": 100]]])) }
        try expect(try queue.sync { try media.feedback() } == nil, "audio-specific teardown failed")
        // Direct history fixture covers the same capacity bound without 4096 sockets.
        let history = CarPlayMediaSession.VerifiedMediaStreams()
        for id in UInt64(0)..<4095 { history.rememberScreenID(id) }
        try history.checkScreenID(4095)
        do {
            try history.checkScreenID(4096, reserving: [4095])
            throw Failure(message: "batch reservations exceeded history bound")
        } catch CarPlayMediaSession.VerifiedMediaStreams.Refusal.exhausted {}
        try history.checkScreenID(4095) // reservation did not mutate history
        print("PASS: malformed SETUP shape/number/format and batch history capacity preflight, no earlier stream mutation")
        print("PASS: staged SETUP bind failure preserves main listener and audio format; successful retry installs all streams")
    }

    static func main() throws {
        try testBrowserMap()
        try testStreamPreflight()
        let queue = DispatchQueue(label: "test.carplay.video")
        let secret = SymmetricKey(size: .bits256)
        let history = CarPlayMediaSession.VerifiedMediaStreams(), lease = ProjectionSourceLease()
        func newMedia(_ key: SymmetricKey, _ streams: CarPlayMediaSession.VerifiedMediaStreams) -> CarPlayMediaSession {
            CarPlayMediaSession(queue: queue, secret: key, peerAddress: "127.0.0.1", audioEnabled: false, hevc: false, audioPolicy: DerPlayAudioPolicy(), verifiedStreams: streams)
        }
        var session = newMedia(secret, history)
        defer { queue.sync { session.stop() } }
        let notified = DispatchSemaphore(value: 0), picture = DispatchSemaphore(value: 0)
        var changes: [(UUID, Bool)] = [], colors: [Int] = [], logs: [String] = []
        var probe = PictureProbe(), failure: Error?
        func observe(resetProbeOnConnect: Bool = true) {
            session.onLog = { logs.append($0) }
            session.onVideoSourceState = { id, active in
                if active {
                    _ = lease.begin(id)
                    if resetProbeOnConnect { probe = PictureProbe() }
                } else { _ = lease.end(id) }
                changes.append((id, active)); notified.signal()
            }
            session.onVideo = { data, codec in
                do { if let color = try probe.receive(data, codec: codec) { colors.append(color); picture.signal() } }
                catch { failure = error; picture.signal() }
            }
        }
        func initial() throws -> UInt16 {
            let reply = try queue.sync { try dictionary(session.setup(plist(["timingPort": 0]))) }
            try expect((reply["enabledFeatures"] as? [String])?.contains("altScreen") == false, "unexpected altScreen")
            guard let port = (reply["eventPort"] as? NSNumber)?.uint16Value else { throw Failure(message: "missing event port") }
            return port
        }
        func setup(_ stream: UInt64) throws -> UInt16 {
            let reply = try queue.sync { try dictionary(session.setup(plist(["streams": [["type": 110, "streamConnectionID": stream]]]))) }
            guard let port = ((reply["streams"] as? [[String: Any]])?.first?["dataPort"] as? NSNumber)?.uint16Value
            else { throw Failure(message: "missing video port") }
            return port
        }
        var index = 0, decoded = 0
        @discardableResult func next(_ active: Bool, _ id: UUID? = nil) throws -> UUID {
            try expect(notified.wait(timeout: .now() + 4) == .success, "missing lifecycle transition \(index)")
            let change = queue.sync { changes[index] }
            try expect(change.1 == active && (id == nil || change.0 == id), "unexpected owner or transition")
            index += 1
            return change.0
        }
        func nextPicture(_ expected: Int) throws {
            try expect(picture.wait(timeout: .now() + 4) == .success, "missing decoded image \(decoded), expected color \(expected)")
            try queue.sync {
                if let failure {
                    throw Failure(message: "picture \(decoded), expected color \(expected): \(failure)")
                }
                try expect(colors[decoded] == expected, "old or incorrect decoded image \(decoded), expected color \(expected)")
            }
            decoded += 1
        }
        func refusedID(_ id: UInt64) throws {
            do { _ = try setup(id); throw Failure(message: "retired stream ID reused") }
            catch CarPlayMediaSession.VerifiedMediaStreams.Refusal.reusedID {}
        }
        func retired(_ port: UInt16, id: UInt64, reason: String) throws {
            do {
                let old = try connect(port); defer { old.close() }
                _ = try old.readExactly(1, timeout: 1)
                throw Failure(message: "retired port produced data")
            } catch TailingError.system(_, let e) where [ECONNREFUSED, ECONNRESET].contains(e) {}
            catch TailingError.closed {}
            try refusedID(id)
            try expect(queue.sync { logs.contains(where: { $0.contains(reason) }) && changes.count == index && colors.count == decoded },
                       "retired port started output or lost close reason \(reason)")
        }
        observe()
        func eventReader(_ key: SymmetricKey) -> ControlCipher {
            ControlCipher(readKey: PairVerify.derive(key, salt: "Events-Salt", info: "Events-Write-Encryption-Key"),
                         writeKey: PairVerify.derive(key, salt: "Events-Salt", info: "Events-Read-Encryption-Key"))
        }
        var event = try connect(initial()); defer { event.close() }
        var eventCipher = eventReader(secret)
        func expectKeyRequest() throws {
            let head = try event.readExactly(2, timeout: 4)
            let length = Int(head[0]) | Int(head[1]) << 8
            var parser = RTSPParser()
            let request = try parser.append(eventCipher.receive(head + event.readExactly(length + 16, timeout: 1))).first
            try expect(request?.method == "POST" && request?.target == "/command", "expected encrypted event command")
            try expect(try dictionary(request!.body)["type"] as? String == "forceKeyFrame", "expected a keyframe request")
        }
        let frames = try ScreenPictures(phase: 0), replacement = try ScreenPictures(phase: 2)
        let firstID: UInt64 = 0xf123456789abcdef
        let port = try setup(firstID), first = try connect(port), a = try next(true)
        try expectKeyRequest() // silent first TCP still asks the iPhone
        let firstWire = try sealed(frames.first, secret: secret, id: firstID, counter: 0)
        try first.write(frames.config + firstWire.prefix(71)); try first.write(Data(firstWire.dropFirst(71)))
        try nextPicture(0)
        for bad in [NSNumber(value: true), NSNumber(value: 1.5)] {
            do {
                _ = try queue.sync { try session.setup(plist(["streams": [["type": 110, "streamConnectionID": bad]]])) }
                throw Failure(message: "non-integer stream ID accepted")
            } catch ProtocolError.malformed {}
        }
        try expect(try setup(firstID) == port, "live SETUP retransmission changed the port")
        try first.write(sealed(frames.second, secret: secret, id: firstID, counter: 1))
        try nextPicture(1)
        let audioOnly = try queue.sync { try session.teardown(plist(["streams": [["type": 100]]])) }
        try expect(!audioOnly && lease.accepts(a), "audio-only TEARDOWN interrupted static video")
        first.close(); try next(false, a)
        try retired(port, id: firstID, reason: "EOF at record boundary")

        let resumedPort = try setup(2), resumed = try connect(resumedPort), b = try next(true)
        try expect(a != b && lease.accepts(b), "fresh TCP owner")
        try resumed.write(replacement.config) // parameter sets are not a picture
        try expectKeyRequest()
        try resumed.write(sealed(replacement.first, secret: secret, id: 2, counter: 0))
        try nextPicture(2)
        try resumed.write(sealed(replacement.second, secret: secret, id: 2, counter: 1))
        try nextPicture(3)
        do { _ = try event.readExactly(1, timeout: 3.3); throw Failure(message: "retry from an old or recovered connection") }
        catch TailingError.timeout {}
        try expect(lease.accepts(b), "quiet page lost its source")
        // Replacement while a TCP owner exists; a late close cannot retire its successor.
        let thirdPort = try setup(3); try next(false, b)
        let third = try connect(thirdPort), c = try next(true)
        resumed.close()
        try third.write(frames.config + sealed(frames.first, secret: secret, id: 3, counter: 0)); try nextPicture(0)
        try expect(lease.accepts(c) && lease.end(b) == nil, "old close displaced the new owner")
        var damaged = try sealed(frames.second, secret: secret, id: 3, counter: 1)
        damaged[damaged.count - 1] ^= 1
        try third.write(damaged); try next(false, c); third.close()
        try retired(thirdPort, id: 3, reason: "rejected record")

        for (id, count) in [(UInt64(4), 53), (UInt64(5), 131)] {
            let port = try setup(id), truncated = try connect(port), owner = try next(true)
            let wire = try sealed(frames.first, secret: secret, id: id, counter: 0)
            try truncated.write(Data(wire.prefix(count))); truncated.close(); try next(false, owner)
            try retired(port, id: id, reason: "EOF inside record")
        }
        let last = try connect(setup(6)), d = try next(true)
        try last.write(replacement.config + sealed(replacement.first, secret: secret, id: 6, counter: 0)); try nextPicture(2)
        let videoOnly = try queue.sync { try session.teardown(plist(["streams": [["type": 110]]])) }
        try next(false, d); last.close()
        try expect(!videoOnly && !lease.accepts(d), "video-only TEARDOWN")
        let full = try connect(setup(7)), e = try next(true)
        try expect(try queue.sync { try session.teardown(Data()) }, "full TEARDOWN")
        try next(false, e); full.close()
        queue.sync { session.stop(); session = newMedia(secret, history); observe() }
        let retiredEvent = try connect(initial()); defer { retiredEvent.close() }
        do { _ = try retiredEvent.readExactly(1, timeout: 1); throw Failure(message: "event cipher restarted with old keys") }
        catch TailingError.closed {} catch TailingError.system(_, ECONNRESET) {}
        try expect(queue.sync { !session.hasEventChannel }, "retired event accepted")
        try refusedID(firstID) // same pair-verified control session even after full media teardown
        let final = try connect(setup(8)), f = try next(true)
        try final.write(frames.config + sealed(frames.first, secret: secret, id: 8, counter: 0)); try nextPicture(0)
        queue.sync { session.stop(); session.stop() }; try next(false, f); final.close()
        event.close()
        let freshSecret = SymmetricKey(size: .bits256)
        queue.sync { session = newMedia(freshSecret, .init()); observe() }
        event = try connect(initial()); eventCipher = eventReader(freshSecret)
        let fresh = try connect(setup(firstID)), g = try next(true)
        try expectKeyRequest()
        try fresh.write(replacement.config + sealed(replacement.first, secret: freshSecret, id: firstID, counter: 0))
        try nextPicture(2)
        queue.sync { session.stop() }; try next(false, g); fresh.close()
        try expect(queue.sync { changes.count == index && colors.count == decoded }, "duplicate end or extra image")
        let old = lease.begin(a), current = lease.begin(b)
        try expect(!lease.isCurrent(old) && lease.isCurrent(current) && lease.end(a) == nil, "stale UI owner")
        guard let waiting = lease.end(b) else { throw Failure(message: "missing end token") }
        lease.invalidate()
        try expect(!lease.isCurrent(current) && !lease.isCurrent(waiting) && !lease.accepts(b), "receiver stop")
        print("PASS source: \(decoded) independently decoded color pictures, 3 encrypted forceKeyFrame requests, clean/partial/rejected streams, retired ports, fresh SETUP and fresh control keys, teardown and stale callbacks")

        // The legacy SETUP keeps one screen stream and decoder across a TCP
        // reconnect, with distinct connection notifications for the host.
        let legacyKey = SymmetricKey(size: .bits256), closed = DispatchSemaphore(value: 0)
        queue.sync {
            session = CarPlayMediaSession(queue: queue, secret: legacyKey, peerAddress: "127.0.0.1", audioEnabled: false, hevc: false, audioPolicy: DerPlayAudioPolicy())
            probe = PictureProbe()
            observe(resetProbeOnConnect: false)
            session.onLog = { if $0 == CWL("视频通道已关闭") { closed.signal() } }
        }
        _ = try initial()
        let legacyID: UInt64 = 9
        let legacyPort = try setup(legacyID), firstPeer = try connect(legacyPort)
        defer { firstPeer.close() }
        let firstLegacyOwner = try next(true)
        try firstPeer.write(frames.config + sealed(frames.first, secret: legacyKey, id: legacyID, counter: 0))
        try nextPicture(0)
        firstPeer.close()
        try expect(closed.wait(timeout: .now() + 3) == .success, "legacy connection closed normally")
        try next(false, firstLegacyOwner)
        let secondPeer = try connect(legacyPort)
        defer { secondPeer.close() }
        let secondLegacyOwner = try next(true)
        try expect(secondLegacyOwner != firstLegacyOwner && lease.accepts(secondLegacyOwner), "legacy reconnect must report a fresh TCP owner")
        try secondPeer.write(sealed(frames.second, secret: legacyKey, id: legacyID, counter: 1))
        try nextPicture(1)
        try expect(queue.sync { changes.count == index && session.videoSourceID == nil && !session.videoSourceActive },
                   "legacy output entered the 450RR video lifecycle")
        print("PASS legacy source: two decoded pictures across EOF on the original listener, with distinct TCP notifications")
        // Ninebot keeps the original media listener, but setup bytes alone cannot open its picture.
        queue.sync {
            session.stop()
            session = CarPlayMediaSession(queue: queue, secret: legacyKey, peerAddress: "127.0.0.1",
                                          audioEnabled: false, hevc: false, audioPolicy: DerPlayAudioPolicy(), tracksOpeningPicture: true)
            probe = PictureProbe()
            observe()
        }
        event.close()
        event = try connect(initial())
        eventCipher = eventReader(legacyKey)
        var milestones = [ProjectionStartupMilestone]()
        queue.sync { session.onStartupMilestone = { milestones.append($0) } }
        let ninebotID: UInt64 = 10
        let ninebot = try connect(setup(ninebotID))
        defer { ninebot.close() }
        try ninebot.write(frames.config)
        try expectKeyRequest()
        try expect(queue.sync { milestones == [.screenSetup, .videoTCP] }, "screen setup and video TCP must be distinct")
        try ninebot.write(sealed(frames.first, secret: legacyKey, id: ninebotID, counter: 0))
        try nextPicture(0)
        do {
            _ = try event.readExactly(1, timeout: 3.4)
            throw Failure(message: "Ninebot requested another keyframe after receiving its first picture")
        } catch TailingError.timeout {}
        print("PASS Ninebot source: configuration alone triggers a keyframe request, a decoded IDR stops retries")

        // A second session receives parameters only. Bound the requests even if it never sends an IDR.
        let configOnly = try connect(setup(11))
        defer { configOnly.close() }
        try configOnly.write(frames.config)
        try expectKeyRequest()
        try expectKeyRequest()
        do {
            _ = try event.readExactly(1, timeout: 3.4)
            throw Failure(message: "Opening picture recovery exceeded two attempts")
        } catch TailingError.timeout {}
        print("PASS tracked source: no picture after SETUP, retries limited to two encrypted requests")
    }
}
