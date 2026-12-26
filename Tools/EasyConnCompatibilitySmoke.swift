import Foundation
import DerPlayEasyConnCore

private enum Failure: Error { case check(String) }
private func expect(_ condition: @autoclosure () -> Bool, _ label: String) throws {
    guard condition() else { throw Failure.check(label) }
    print("PASS " + label)
}

@main struct EasyConnCompatibilitySmoke {
    static func main() throws {
        let subnet = InterfaceAddress(name: "wifi", ipv4: "192.168.13.2", netmask: "255.255.255.0")
        let automatic = EasyConnPeerPolicy(localIP: "192.168.13.2", interfaces: [subnet])
        try expect(automatic.allows("192.168.13.1"), "automatic policy allows same-subnet dash")
        try expect(!automatic.allows("192.168.14.1"), "automatic policy rejects other subnet")
        try expect(!automatic.allows("192.168.13.2"), "automatic policy rejects phone's own address")
        try expect(!automatic.allows("127.0.0.1"), "automatic policy rejects loopback")
        try expect(!automatic.allows("224.0.0.251"), "automatic policy rejects multicast")

        let explicit = EasyConnPeerPolicy(localIP: "192.168.13.2", expectedHost: "192.168.13.8", interfaces: [subnet])
        try expect(explicit.allows("192.168.13.8"), "manual policy allows selected dash")
        try expect(!explicit.allows("192.168.13.1"), "manual policy refuses fallback to a different dash")

        let canvas = VideoCanvas(width: 800, height: 480)
        var touches = EasyConnTouchState()
        let first = touches.update(DashTouch(action: .down, pointerId: 7, x: 799, y: 479), canvas: canvas) ?? []
        try expect(first.count == 1 && first[0].id == 7 && first[0].x == 1 && first[0].y == 1,
                   "single touch maps bottom-right to normalized coordinates")
        let second = touches.update(DashTouch(action: .down, pointerId: 3, x: -10, y: 120), canvas: canvas) ?? []
        try expect(second.count == 2 && second[0].id == 3 && second[0].x == 0 && second[1].id == 7,
                   "multitouch preserves stable pointer IDs and clamps coordinates")
        let afterUp = touches.update(DashTouch(action: .up, pointerId: 7, x: 799, y: 479), canvas: canvas) ?? []
        try expect(afterUp.count == 1 && afterUp[0].id == 3, "touch-up removes only the released pointer")
        touches.reset()
        try expect(touches.count == 0, "session reset releases all active contacts")
        print("PASS OpenCfMoto integration policy and touch bridge smoke tests")
    }
}
