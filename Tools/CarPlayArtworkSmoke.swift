import Foundation
@main struct ArtworkSmoke {
    static func main() throws {
        var checks = 0
        func check(_ value: Bool, _ message: String) { precondition(value, message); checks += 1 }
        func group(_ id: UInt16, _ params: [IAP2Parameter]) -> IAP2Parameter {
            .init(id: id, value: try! params.reduce(into: Data()) { $0.append(try $1.encoded()) })
        }
        func field(_ id: UInt16, _ bytes: [UInt8]) -> IAP2Parameter { .init(id: id, value: Data(bytes)) }
        func setup(_ id: UInt8, _ length: UInt64, type: UInt8 = 2) -> Data {
            Data([id, 4] + (0..<8).reversed().map { UInt8(truncatingIfNeeded: length >> ($0 * 8)) } + [0, type])
        }
        func ref(_ id: UInt8, title: UInt8 = 65, album: UInt8 = 70) -> IAP2Message {
            .init(id: 0x5001, parameters: [group(0, [field(1,[title,0]),field(6,[album,0]),field(26,[id])]), group(1,[field(0,[1]),field(7,[88,0])])])
        }
        let sub = try IAP2ArtworkReceiver.subscription()
        check(sub.id == 0x5000, "subscription")
        let ids = try IAP2Parameter.parse(sub.parameters[0].value)
        check(ids.map(\.id) == [1,6,12,26] && ids.allSatisfy{$0.value.isEmpty}, "art reference requested")
        let base = try AccessoryMessages.identification(name: "Test", deviceID: "02:03:04:05:06:07")
        let opt = try AccessoryMessages.identification(name: "Test", deviceID: "02:03:04:05:06:07", nowPlaying: true)
        check(base.parameters[6].value == Data([0x43,1]), "baseline unchanged")
        check(opt.parameters[6].value == Data([0x43,1,0x50,0,0x50,2]) && opt.parameters[7].value == Data([0x43,0,0x50,1]), "declared messages")
        var r = IAP2ArtworkReceiver()
        check(r.receive(setup(7,3),now:0) == Data([7,6]), "no unreferenced cover")
        try r.update(ref(7),now:1)
        check(r.receive(setup(7,UInt64(IAP2ArtworkReceiver.maxBytes)+1),now:1) == Data([7,6]), "bound")
        check(r.receive(setup(7,3,type:3),now:1) == Data([7,6]), "type bound")
        check(r.receive(setup(7,3),now:1) == Data([7,1]), "start")
        check(r.receive(Data([7,0x80,1]),now:2) == nil && r.artwork == nil, "first")
        check(r.receive(Data([7,0,2]),now:3) == nil, "middle")
        check(r.receive(Data([7,0x40,3]),now:4) == Data([7,5]) && r.artwork == Data([1,2,3]), "last and publish")
        try r.update(.init(id:0x5001,parameters:[group(1,[field(0,[2])])]),now:5)
        check(r.artwork == Data([1,2,3]), "paused")
        try r.update(.init(id:0x5001,parameters:[group(0,[field(1,[66,0])])]),now:6)
        check(r.artwork == Data([1,2,3]), "same album partial title")
        try r.update(ref(8,title:67,album:71),now:7)
        check(r.artwork == Data([1,2,3]), "hold while replacing")
        check(r.receive(setup(7,3),now:7) == Data([7,6]), "wrong id")
        check(r.receive(setup(8,2),now:7) == Data([8,1]), "next start")
        check(r.receive(Data([8,0xc0,8,9]),now:8) == Data([8,5]) && r.artwork == Data([8,9]), "single fragment")
        try r.update(ref(9),now:9)
        check(r.receive(setup(9,2),now:9) == Data([9,1]), "next setup")
        check(r.receive(Data([9,0xc0,8]),now:10) == Data([9,6]) && r.artwork == nil, "size mismatch")
        try r.update(ref(10),now:11)
        check(r.receive(setup(10,2),now:11) == Data([10,1]), "timeout setup")
        check(r.expire(now:42) == Data([10,6]), "timeout")
        try r.update(ref(11),now:43)
        check(r.receive(setup(11,0),now:43) == Data([11,5]) && r.artwork == nil, "no art")
        try r.update(ref(12),now:44)
        check(r.receive(setup(12,2),now:44) == Data([12,1]), "last setup")
        check(r.receive(Data([12,0xc0,8,9]),now:45) == Data([12,5]), "last image")
        try r.update(.init(id:0x5001,parameters:[group(1,[field(0,[0])])]),now:46)
        check(r.artwork != nil,"stop before clear")
        try r.update(.init(id:0x5001,parameters:[group(1,[field(7,[0])])]),now:47)
        check(r.artwork == nil, "stopped and cleared")
        try r.update(ref(13),now:48)
        do { try r.update(.init(id:0x5001,parameters:[group(0,[field(26,[1,2])])]),now:49); preconditionFailure("bad reference accepted") } catch { checks += 1 }
        check(r.receive(setup(13,3),now:49) == Data([13,1]), "bad message didn't replace ref")
        r.reset(); check(r.artwork == nil && r.updates == 0 && r.receive(Data([13,0xc0,1,2,3]),now:50) == nil, "retired")
        print("PASS \(checks) artwork assertions (synthetic wire fixtures; not an iPhone negotiation test)")
    }
}
