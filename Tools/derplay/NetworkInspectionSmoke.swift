import Foundation

@main struct NetworkInspectionSmoke {
    static func main() {
        var state = DerPlayNetworkInspectionState()
        var count = 0
        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            precondition(condition(), name); count += 1
        }
        check(state.route == .checking && state.wifiPathAvailable == nil, "unknown initial route")
        state.updateRoute(.cellular); state.updateWiFiPath(true)
        check(state.route == .cellular && state.wifiPathAvailable == true, "independent cellular and Wi-Fi path")
        let first = state.beginRead()
        check(state.finishRead(first, ssid: "Car A", bssid: "aa:bb:cc:dd:ee:ff"), "valid identity")
        check(state.identity?.ssid == "Car A" && state.identity?.bssid == "aa:bb:cc:dd:ee:ff", "actual identity")
        state.updateWiFiPath(true)
        check(state.identity == nil && state.identityStatus == .checking, "same-status path invalidates old identity")
        let previous = state.beginRead(), current = state.beginRead()
        check(!state.isPending(previous) && state.isPending(current), "superseded ticket")
        check(!state.finishRead(previous, ssid: "Car A", bssid: nil), "late result rejected")
        check(state.finishRead(current, ssid: nil, bssid: nil), "nil result accepted")
        check(state.identityStatus == .unavailable && state.wifiPathAvailable == true, "nil identity is not disconnection")
        let b = state.beginRead()
        check(state.finishRead(b, ssid: "Car B", bssid: ""), "SSID with unavailable BSSID")
        check(state.identity?.ssid == "Car B" && state.identity?.bssid == nil, "missing BSSID not fabricated")
        check(!state.finishRead(b, ssid: nil, bssid: nil), "late timeout ignored")
        let c = state.beginRead(); state.updateRoute(.unavailable)
        check(!state.finishRead(c, ssid: "Car B", bssid: nil), "path change cancels read")
        let d = state.beginRead(); state = DerPlayNetworkInspectionState()
        check(!state.finishRead(d, ssid: "Car C", bssid: nil), "page exit invalidates ticket")
        let e = state.beginRead()
        check(state.finishRead(e, ssid: "", bssid: "fake") && state.identity == nil, "no fabricated SSID")
        print("NetworkInspectionSmoke: \(count)/\(count) PASS")
    }
}
