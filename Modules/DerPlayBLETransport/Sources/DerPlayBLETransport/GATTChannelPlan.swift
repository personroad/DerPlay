/// Main-queue owned candidate enumeration and active endpoint ownership.
/// The protocol provider supplies ranked, family-specific candidates; no BLE
/// identifiers, family inference or request bytes are interpreted here.
public struct GATTChannelPlan<Endpoint: AnyObject> {
    public struct Link {
        public let priority: Int
        public let writer: Endpoint
        public let reader: Endpoint
        public init(priority: Int, writer: Endpoint, reader: Endpoint) {
            self.priority = priority; self.writer = writer; self.reader = reader
        }
    }
    private var candidates: [Link] = []
    private var remainingServices = 0
    private var index = -1
    public private(set) var active: Link?
    public var count: Int { candidates.count }
    public var position: Int { index + 1 }
    public var hasNext: Bool { candidates.indices.contains(index + 1) }
    public init() {}

    public mutating func begin(serviceCount: Int) {
        reset()
        remainingServices = serviceCount
    }

    /// ANT ranks across all services before applying the cap. Other families
    /// retain discovery order and stop collecting at the original 24-pair cap.
    public mutating func collect(_ links: [Link], rankAcrossServices: Bool) {
        guard remainingServices > 0 else { return }
        for link in links {
            guard rankAcrossServices || candidates.count < 24 else { break }
            if !candidates.contains(where: { $0.writer === link.writer && $0.reader === link.reader }) {
                candidates.append(link)
            }
        }
    }

    /// Returns true exactly when the current discovery pass is complete.
    public mutating func finishService(rankAcrossServices: Bool) -> Bool {
        guard remainingServices > 0 else { return false }
        remainingServices -= 1
        guard remainingServices == 0 else { return false }
        if rankAcrossServices {
            candidates = Array(candidates.sorted { $0.priority < $1.priority }.prefix(24))
        }
        return true
    }

    public mutating func advance() -> Link? {
        guard remainingServices == 0, hasNext else { return nil }
        index += 1
        active = candidates[index]
        return active
    }

    public mutating func reset() {
        candidates.removeAll(); remainingServices = 0; index = -1; active = nil
    }
}
