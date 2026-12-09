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

    func playbackIsActive(running: Bool, waitingForNetwork: Bool) -> Bool {
        running || waitingForNetwork
    }
}
