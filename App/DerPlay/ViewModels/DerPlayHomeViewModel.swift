// Presentation only. The receiver owns running and waitingForNetwork.
struct DerPlayHomeViewModel {
    var playbackActionTitle = ""

    func playbackIsActive(running: Bool, waitingForNetwork: Bool) -> Bool {
        running || waitingForNetwork
    }
}
