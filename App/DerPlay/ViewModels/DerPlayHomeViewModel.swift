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
        playbackIsActive(running: running, waitingForNetwork: waitingForNetwork)
            ? "正在启动 CarPlay…" : "等待启动 CarPlay"
    }

    func playbackIsActive(running: Bool, waitingForNetwork: Bool) -> Bool {
        running || waitingForNetwork
    }
}
