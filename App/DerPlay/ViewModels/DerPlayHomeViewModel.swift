import Foundation

// Presentation only. The receiver owns running and waitingForNetwork.
struct DerPlayHomeViewModel {
    var playbackActionTitle = ""

    // R518 status aggregation, preserving Build25 readiness/error messages.
    // No new business status, only a presentation projection of upstream text.
    func statusLines(_ labels: [String?]) -> [String] {
        var lines: [String] = []
        for label in labels {
            guard let text = label?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, !lines.contains(text) else { continue }
            lines.append(text)
        }
        return lines
    }

    // R518 idle/starting text. Upstream remains the only session owner.
    func idlePreviewMessageKey(running: Bool, waitingForNetwork: Bool) -> String {
        // Keep the preview placeholder action-oriented in both idle and active states.
        "正在启动 CarPlay"
    }

    func playbackIsActive(running: Bool, waitingForNetwork: Bool) -> Bool {
        running || waitingForNetwork
    }
}

// One time-based height interpolation, independent of SwiftUI row transitions.
// A retarget starts at the last displayed height, never the previous target.
struct DerPlayDashboardHeightMotion {
    static let duration: TimeInterval = 0.38
    let from: CGFloat
    let to: CGFloat

    func height(at elapsed: TimeInterval) -> CGFloat {
        if elapsed <= 0 { return from }
        if elapsed >= Self.duration { return to }
        let t = CGFloat(elapsed / Self.duration)
        let eased = t * t * (3 - 2 * t)
        return from + (to - from) * eased
    }
}

// UI-only measurement of successfully queued preview pictures. No pacing or transport changes.
struct DerPlayHomePictureRate {
    private var start: TimeInterval?
    private var count = 0
    private(set) var codec: String?
    private(set) var fps: Double?

    mutating func record(codec: String, at now: TimeInterval) -> Bool {
        if self.codec != codec || start == nil {
            self.codec = codec
            start = now
            count = 0
            fps = nil
            return true
        }
        guard let start else { return false }
        count += 1
        let elapsed = now - start
        guard elapsed >= 1 else { return false }
        fps = Double(count) / elapsed
        self.start = now
        count = 0
        return true
    }
}
