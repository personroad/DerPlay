import Foundation
import CoreBluetooth

/// Owns the actual Apple central manager and its delegate callbacks. The BMS
/// provider owns device/family selection, the GATT peripheral delegate and all
/// read-only protocol logic. Main-queue confinement is unchanged.
public final class BLECentralTransport: NSObject, CBCentralManagerDelegate {
    private var manager: CBCentralManager?
    public var onState: ((CBManagerState) -> Void)?
    public var onDiscovery: ((CBPeripheral, BLEAdvertisement) -> Void)?
    public var onConnect: ((CBPeripheral) -> Void)?
    public var onConnectFailure: ((CBPeripheral) -> Void)?
    public var onDisconnect: ((CBPeripheral) -> Void)?

    public override init() { super.init() }
    public var state: CBManagerState { manager?.state ?? .unknown }
    public var isScanning: Bool { manager?.isScanning == true }
    public func start() {
        guard manager == nil else { return }
        manager = CBCentralManager(delegate: self, queue: .main)
    }
    public func scan(services: [CBUUID]?) {
        manager?.scanForPeripherals(withServices: services,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }
    public func stopScan() { manager?.stopScan() }
    public func retrieveConnectedPeripherals(withServices services: [CBUUID]) -> [CBPeripheral] {
        manager?.retrieveConnectedPeripherals(withServices: services) ?? []
    }
    public func retrievePeripherals(withIdentifiers identifiers: [UUID]) -> [CBPeripheral] {
        manager?.retrievePeripherals(withIdentifiers: identifiers) ?? []
    }
    public func connect(_ peripheral: CBPeripheral) { manager?.connect(peripheral) }
    public func cancelPeripheralConnection(_ peripheral: CBPeripheral) { manager?.cancelPeripheralConnection(peripheral) }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) { onState?(central.state) }
    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let services = ((advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []) +
            (advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? [])).map(\.uuidString)
        onDiscovery?(peripheral, BLEAdvertisement(localName: advertisementData[CBAdvertisementDataLocalNameKey] as? String,
            serviceUUIDs: services, manufacturerData: advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
            rssi: RSSI.intValue))
    }
    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) { onConnect?(peripheral) }
    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) { onConnectFailure?(peripheral) }
    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) { onDisconnect?(peripheral) }
}
