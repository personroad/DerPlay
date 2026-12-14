import Foundation
import CoreBluetooth

/// Concrete main-queue GATT transport. Selection, channel ranking, read-only
/// request validation, parser and recovery decisions remain with the BMS provider.
public final class BLEPeripheralTransport: NSObject, CBPeripheralDelegate {
    public private(set) var peripheral: CBPeripheral?
    private var writes = GATTWriteQueue()
    public var writeOutstanding: Bool { writes.outstanding }
    public var onServices: ((CBPeripheral, Error?) -> Void)?
    public var onCharacteristics: ((CBPeripheral, CBService, Error?) -> Void)?
    public var onNotification: ((CBPeripheral, CBCharacteristic, Error?) -> Void)?
    public var onValue: ((CBPeripheral, CBCharacteristic, Error?) -> Void)?
    public var onWrite: ((CBPeripheral, CBCharacteristic, Error?) -> Void)?
    public var onReadyToWrite: ((CBPeripheral) -> Void)?
    public override init() { super.init() }
    public func attach(_ item: CBPeripheral) {
        detach(); peripheral = item; item.delegate = self
    }
    public func detach() {
        peripheral?.delegate = nil; peripheral = nil; writes.reset()
    }
    public func resetWrites() { writes.reset() }
    public func discoverServices(_ services: [CBUUID]) { peripheral?.discoverServices(services) }
    public func discoverCharacteristics(for service: CBService) { peripheral?.discoverCharacteristics(nil, for: service) }
    public func setNotify(_ enabled: Bool, for characteristic: CBCharacteristic) { peripheral?.setNotifyValue(enabled, for: characteristic) }
    private func type(for writer: CBCharacteristic) -> CBCharacteristicWriteType {
        writer.properties.contains(.write) ? .withResponse : .withoutResponse
    }
    public func enqueue(_ frame: Data, for writer: CBCharacteristic) -> Bool {
        guard let peripheral, peripheral.state == .connected else { return false }
        return writes.enqueue(frame, maximum: peripheral.maximumWriteValueLength(for: type(for: writer)))
    }
    public func acknowledgeWrite() { writes.acknowledge() }
    public func pumpWrites(to writer: CBCharacteristic) {
        guard let item = peripheral, item.state == .connected else { return }
        let writeType = type(for: writer)
        while let part = writes.next(withResponse: writeType == .withResponse,
                                      canSendWithoutResponse: writeType == .withResponse || item.canSendWriteWithoutResponse) {
            item.writeValue(part, for: writer, type: writeType)
            if writes.awaitingResponse { return }
        }
    }
    public func peripheral(_ item: CBPeripheral, didDiscoverServices error: Error?) {
        guard item === peripheral else { return }; onServices?(item, error)
    }
    public func peripheral(_ item: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard item === peripheral else { return }; onCharacteristics?(item, service, error)
    }
    public func peripheral(_ item: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard item === peripheral else { return }; onNotification?(item, characteristic, error)
    }
    public func peripheral(_ item: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard item === peripheral else { return }; onValue?(item, characteristic, error)
    }
    public func peripheral(_ item: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard item === peripheral else { return }; onWrite?(item, characteristic, error)
    }
    public func peripheralIsReady(toSendWriteWithoutResponse item: CBPeripheral) {
        guard item === peripheral else { return }; onReadyToWrite?(item)
    }
}
