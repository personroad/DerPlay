import Foundation

enum DerPlayDockPosition: String, CaseIterable {
    case automatic, left, right, bottom
    static let defaultsKey = "derplay.dockPosition"
    static func saved(in defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: defaultsKey) ?? "") ?? .automatic
    }
    var title: String {
        switch self { case .automatic: return "自动"; case .left: return "左侧"; case .right: return "右侧"; case .bottom: return "底部" }
    }
    var edge: Int? {
        switch self { case .automatic: return nil; case .bottom: return 1; case .left, .right: return 2 }
    }
    func driverSide(legacy: Bool) -> Bool {
        switch self { case .left: return false; case .right: return true; default: return legacy }
    }
    // Match the upstream DisplayViewArea output scope, not browser screen history.
    static func saved(output: Int, in defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: "\(defaultsKey).\(output)") ?? "") ?? .automatic
    }
    func save(output: Int, in defaults: UserDefaults = .standard) {
        let key = "\(Self.defaultsKey).\(output)"
        if self == .automatic { defaults.removeObject(forKey: key) }
        else { defaults.set(rawValue, forKey: key) }
    }
}
