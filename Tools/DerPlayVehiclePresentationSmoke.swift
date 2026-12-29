import Foundation

@main struct DerPlayVehiclePresentationSmoke {
    static func main() {
        let expected: [String: String] = [
            "idle": "车辆会话未启动", "scanning": "正在查找车辆", "connecting": "正在连接车辆",
            "discovering": "正在连接车辆", "preparing": "正在连接车辆", "needsPairing": "等待车辆配对",
            "pairing": "等待车辆配对", "authenticating": "正在认证车辆", "starting": "等待车机确认导航",
            "active": "导航已确认", "reconnecting": "正在重新连接车辆", "stopping": "正在结束车辆会话",
            "unavailable": "蓝牙暂不可用", "failed": "车辆会话失败"
        ]
        var checks = 0
        func check(_ result: Bool, _ description: String) {
            precondition(result, description); checks += 1
        }
        for (phase, title) in expected {
            check(DerPlayVehicleSessionPresentation.titleKey(phase: phase, hasPairing: true) == title, phase)
            check(DerPlayVehicleSessionPresentation.titleKey(phase: phase, hasPairing: false) == nil, "no pairing: \(phase)")
        }
        for phase in Array(expected.keys).map(Optional.some) + [nil, "future"] {
            for instrument in [true, false] {
                for remote in [true, false] {
                    for enabled in [true, false] {
                        for name in [nil, "", "  ", "Vehicle A"] as [String?] {
                            let result = DerPlayVehiclePresentation.make(instrumentMode: instrument, remoteMode: remote,
                                profileName: "Instrument A", pairingEnabled: enabled, pairedName: name, phase: phase)
                            if !instrument || remote { check(result == nil, "non-instrument/remote must hide"); continue }
                            let pair = enabled && name == "Vehicle A" ? name : nil
                            if pair == nil { check(result == nil, "no actual pairing must hide"); continue }
                            check(result?.profileName == "Instrument A", "configuration label")
                            check(result?.pairedName == pair, "actual paired name only")
                            check(result?.sessionTitleKey == (pair == nil ? nil : phase.flatMap { expected[$0] }), "known paired phase only")
                        }
                    }
                }
            }
        }
        check(DerPlayVehiclePresentation.make(instrumentMode: true, remoteMode: false, profileName: " ", pairingEnabled: true, pairedName: "Vehicle A", phase: "active") == nil, "missing profile")
        print("PASS vehicle presentation: \(checks) assertions; no inferred connection or telemetry")
    }
}
