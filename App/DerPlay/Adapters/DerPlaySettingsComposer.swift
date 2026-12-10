// DerPlay owns menu ordering; CarWithin owns feature implementation.
// IDs describe semantics, never localized titles or indexes.
struct DerPlaySettingsEntry<Value> {
    let id: String
    let value: Value
    init(_ id: String, _ value: Value) { self.id = id; self.value = value }
}

enum DerPlaySettingsComposer {
    static func additions<Value>(originalIDs: Set<String>, upstream: [DerPlaySettingsEntry<Value>], excludedIDs: Set<String> = []) -> [Value] {
        var seen = originalIDs.union(excludedIDs)
        return upstream.compactMap { entry in
            seen.insert(entry.id).inserted ? entry.value : nil
        }
    }
}
