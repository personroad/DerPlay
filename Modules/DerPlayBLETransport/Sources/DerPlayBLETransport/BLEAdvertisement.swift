import Foundation

/// A platform-neutral snapshot of one discovery callback, before any battery
/// family interpretation. Keep the raw local name for broadcast protocols.
public struct BLEAdvertisement {
    public let localName: String?
    public let serviceUUIDs: [String]
    public let manufacturerData: Data?
    public let rssi: Int
    public var manufacturerID: UInt16? {
        guard let data = manufacturerData, data.count >= 2 else { return nil }
        return UInt16(data[data.startIndex]) | UInt16(data[data.startIndex + 1]) << 8
    }
    public init(localName: String?, serviceUUIDs: [String], manufacturerData: Data?, rssi: Int) {
        self.localName = localName; self.serviceUUIDs = serviceUUIDs
        self.manufacturerData = manufacturerData; self.rssi = rssi
    }
}
