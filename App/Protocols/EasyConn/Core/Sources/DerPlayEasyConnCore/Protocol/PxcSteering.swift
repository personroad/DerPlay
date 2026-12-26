// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum PxcSteeringAction: String, Sendable {
    case home, back, select, knobPrevious, knobNext, previous, next, play, pause, playPause, siri, hookSwitch

    static func systemKey(_ code: UInt16) -> Self? {
        switch code {
        case 0x0412: return .home
        case 0x0414: return .back
        case 0x0417: return .play
        case 0x0418: return .pause
        case 0x0420: return .next
        case 0x0421: return .previous
        case 0x0426, 0x0428: return .knobPrevious
        case 0x0427, 0x0429: return .knobNext
        case 0x1300, 0x1301: return .hookSwitch
        default: return nil
        }
    }

    static func button(_ code: Int64) -> Self? {
        switch code {
        case 0x1030: return .siri
        case 0x1040: return .play
        case 0x1041: return .next
        case 0x1042: return .previous
        case 0x1043: return .pause
        case 0x1047: return .playPause
        case 0x1101, 0x1103, 0x1105: return .knobPrevious
        case 0x1102, 0x1104, 0x1106: return .knobNext
        case 0x1107: return .select
        case 0x1201: return .home
        case 0x1202: return .back
        case 0x1300, 0x1301: return .hookSwitch
        default: return nil
        }
    }
}

/// One button sequence belongs to the control connection that delivered it.
struct PxcButtonSequence {
    private var pressed: Set<Int64> = []
    private var released: (code: Int64, time: UInt64)?

    mutating func consume(_ payload: Data, now: UInt64) -> PxcSteeringAction? {
        guard payload.count <= 1024, let info = BikeClientInfo.parse(payload),
              case let .int(code)? = info.json["code"],
              case let .int(type)? = info.json["type"],
              let action = PxcSteeringAction.button(code) else { return nil }

        switch type {
        case 0: // Up without an explicit click.
            guard pressed.remove(code) != nil else { return nil }
            released = (code, now)
            return action
        case 1:
            pressed.insert(code)
            if released?.code == code { released = nil }
        case 2:
            pressed.remove(code)
            if let released, released.code == code, now &- released.time < 150_000_000 {
                self.released = nil
                return nil
            }
            return action
        case 3, 4:
            pressed.remove(code)
        default: break
        }
        return nil
    }
}
