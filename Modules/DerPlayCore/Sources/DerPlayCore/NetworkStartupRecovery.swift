import Foundation

/// Main-queue policy for local projection startup. The host owns the actual
/// address source, sampling timer/task and UI, while Core decides when an
/// address is stable enough and consumes the bounded recovery allowance.
public struct NetworkStartupRecovery {
    public private(set) var restartCount = 0
    public init() {}
    public var hasRestarted: Bool { restartCount > 0 }
    public mutating func resetManualStart() { restartCount = 0 }

    public struct Wait {
        private var candidate: String?
        public init() {}
        public mutating func observe(address: String?, foreground: Bool) -> Bool {
            if let address, address == candidate, foreground { return true }
            candidate = address
            return false
        }
    }
    public struct Watch {
        private let initialAddress: String
        private var candidate: String?
        private var stableSamples = 0
        private var lostAddress = false
        public init(initialAddress: String) { self.initialAddress = initialAddress }
        fileprivate mutating func observe(address: String?, foreground: Bool) -> Bool {
            if address == nil { lostAddress = true }
            if address != candidate { candidate = address; stableSamples = 0 }
            stableSamples += 1
            guard let address, address != initialAddress || lostAddress, stableSamples >= 3, foreground else { return false }
            return true
        }
    }
    public mutating func shouldRestart(watch: inout Watch, address: String?, foreground: Bool) -> Bool {
        // Observe even while out of allowance/backgrounded, preserving the
        // original stability history and loss detection.
        let stable = watch.observe(address: address, foreground: foreground)
        guard stable, restartCount < 2 else { return false }
        restartCount += 1
        return true
    }
}
