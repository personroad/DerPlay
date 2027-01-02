#!/usr/bin/env python3
"""Compile the complete BMS client and coarse host port against recording platform endpoints.
Actual Core, BMS family, read-only parser and HBB advertisement code; no physical BLE,
Keychain, DL crypto or UI. Platform endpoints and crypto fail closed.
"""
from pathlib import Path
import os, subprocess, sys, tempfile

root=Path(__file__).resolve().parents[1]
client=(root/'App/ANTBMSClient.swift').read_text()
assert 'private let bmsClient: any ReceiverBMSProvider' in (root/'App/ANTBMSController.swift').read_text()
assert 'ReceiverAppHost.makeBMSProvider(' in (root/'App/DerPlay/Application/AppDelegate.swift').read_text()
platform=r'''
import Foundation
final class ReceiverAppHost {}
struct CBUUID: Hashable { let uuidString:String; init(string:String){uuidString=string.uppercased()} }
enum CBManagerState { case poweredOn, poweredOff, unauthorized, unsupported, unknown }
enum CBPeripheralState { case connected, disconnected, connecting, disconnecting }
struct CBCharacteristicProperties: OptionSet { let rawValue:Int; static let write=Self(rawValue:1), writeWithoutResponse=Self(rawValue:2), notify=Self(rawValue:4), indicate=Self(rawValue:8) }
final class CBCharacteristic { var uuid=CBUUID(string:"FFE1"); var properties:CBCharacteristicProperties=[]; var isNotifying=false; var value:Data? }
final class CBService { var uuid=CBUUID(string:"FFE0"); var characteristics:[CBCharacteristic]? }
final class CBPeripheral { let identifier=UUID(); var name:String?; var state=CBPeripheralState.disconnected; var services:[CBService]? }
final class BLECentralTransport {
    static weak var last:BLECentralTransport?
    var onState:((CBManagerState)->Void)?; var onDiscovery:((CBPeripheral,BLEAdvertisement)->Void)?
    var onConnect:((CBPeripheral)->Void)?; var onConnectFailure:((CBPeripheral)->Void)?; var onDisconnect:((CBPeripheral)->Void)?
    var state=CBManagerState.poweredOn; var isScanning=false; var connects=0; var starts=0; var cancels=0
    init(){Self.last=self}
    func start(){starts+=1;onState?(state)}
    func scan(services:[CBUUID]?){isScanning=true}
    func stopScan(){isScanning=false}
    func retrieveConnectedPeripherals(withServices:[CBUUID])->[CBPeripheral]{[]}
    func retrievePeripherals(withIdentifiers:[UUID])->[CBPeripheral]{[]}
    func connect(_ item:CBPeripheral){connects+=1;item.state = .connecting}
    func cancelPeripheralConnection(_ item:CBPeripheral){cancels+=1;item.state = .disconnecting}
    func discover(_ item:CBPeripheral,_ name:String){onDiscovery?(item,.init(localName:name,serviceUUIDs:[],manufacturerData:nil,rssi:-40))}
}
final class BLEPeripheralTransport {
    var peripheral:CBPeripheral?;var writeOutstanding=false
    var onServices:((CBPeripheral,Error?)->Void)?;var onCharacteristics:((CBPeripheral,CBService,Error?)->Void)?
    var onNotification:((CBPeripheral,CBCharacteristic,Error?)->Void)?;var onValue:((CBPeripheral,CBCharacteristic,Error?)->Void)?
    var onWrite:((CBPeripheral,CBCharacteristic,Error?)->Void)?;var onReadyToWrite:((CBPeripheral)->Void)?
    func attach(_ item:CBPeripheral){peripheral=item};func detach(){peripheral=nil};func resetWrites(){}
    func discoverServices(_ ids:[CBUUID]){};func discoverCharacteristics(for service:CBService){}
    func setNotify(_ enabled:Bool,for characteristic:CBCharacteristic){}
    func enqueue(_ data:Data,for writer:CBCharacteristic)->Bool{fatalError("Unexpected GATT request in broadcast fixture")}
    func acknowledgeWrite(){};func pumpWrites(to writer:CBCharacteristic){}
}
enum BMSAccessStore {
    struct Access { let password:String;let mac:String }
    enum Failure:Error {case unavailable}
    static var allowEmptyAccess = false
    static func load(_ id:UUID)throws->Access?{if allowEmptyAccess { return nil }; throw Failure.unavailable}
    static func save(_ access:Access,id:UUID)throws{throw Failure.unavailable}
    static func remove(_ id:UUID){}
}
// DL crypto is deliberately unavailable, never synthetic success.
func tds_dl_make_key(_ privateKey:inout [UInt8],_ publicKey:inout [UInt8])->Int{0}
func tds_dl_public_key(_ privateKey:[UInt8],_ publicKey:inout [UInt8])->Int{0}
func tds_dl_shared_secret(_ privateKey:[UInt8],_ peer:[UInt8],_ output:inout [UInt8])->Int{0}
func tds_dl_valid_public_key(_ key:[UInt8])->Int{0}
func tds_dl_aes_cbc(_ mode:Int,_ key:[UInt8],_ iv:[UInt8],_ input:[UInt8],_ count:Int,_ output:inout [UInt8])->Int{-1}
'''
exercise=r'''
import Foundation
import DerPlayIntegrationContracts
@main struct Main {
 static func main() {
    let suite="DerPlayBMSFixture.\(UUID().uuidString)"
    let defaults=UserDefaults(suiteName:suite)!
    defer {defaults.removePersistentDomain(forName:suite)}
    defaults.set(true,forKey:"bmsUnifiedYYMigration")
    let provider=ReceiverAppHost.makeBMSProvider(foregroundNotification:.init("FixtureForeground"),isForeground:{true},defaults:defaults)
    precondition(provider.descriptor.capabilities == [.vehicleData] && provider.descriptor.sdkMajor == 1)
    var changes=0;provider.onChange={changes+=1};provider.start()
    guard let transport=BLECentralTransport.last else{fatalError("No BMS transport")}
    precondition(transport.isScanning && transport.starts==1)
    provider.start();precondition(transport.starts==1)
    let a=CBPeripheral(), b=CBPeripheral()
    transport.discover(a,"HBB12SOC078");transport.discover(b,"HBB12SOC099")
    precondition(provider.found.devices.count==2 && provider.freshReading==nil)
    precondition(provider.select(a.identifier,family:.xiaoha,requiresConfirmation:true))
    precondition(provider.isConfirmingSelection && !provider.confirmSelection())
    transport.discover(b,"HBB12SOC099");precondition(provider.freshReading==nil)
    transport.discover(a,"HBB12SOC000");precondition(provider.freshReading?.stateOfCharge==0 && provider.freshReading?.available == ["charge"])
    precondition(provider.confirmSelection() && provider.savedID==a.identifier)
    defer {defaults.removeObject(forKey:"bmsFamily.\(a.identifier.uuidString)");defaults.removeObject(forKey:"bmsFamily.\(b.identifier.uuidString)")}
    precondition(provider.select(b.identifier,family:.xiaoha,requiresConfirmation:true) && provider.sample==nil)
    transport.discover(a,"HBB12SOC078");precondition(provider.sample==nil)
    provider.cancelSelection();precondition(provider.selectedID==a.identifier && provider.sample==nil)
    transport.discover(a,"HBB12SOC078");precondition(provider.freshReading?.stateOfCharge==78)
    provider.stop();precondition(provider.sample==nil && !provider.isScanning)
    transport.discover(a,"HBB12SOC099");precondition(provider.sample==nil)
    precondition(changes>0 && transport.connects==0)
    // Separate simulated GATT endpoint. No Keychain or device success is implied.
    BMSAccessStore.allowEmptyAccess = true
    let client = ANTBMSClient(defaults:defaults, foregroundNotification:.init("FixtureGATTForeground"),isForeground:{true})
    client.start()
    guard let gattCentral=BLECentralTransport.last else { fatalError("Missing GATT central") }
    let gattDevice=CBPeripheral()
    gattCentral.discover(gattDevice,"JBD Fixture")
    precondition(client.select(gattDevice.identifier,family:.jbd,requiresConfirmation:true))
    precondition(gattCentral.connects == 1 && client.phase == .connecting)
    gattCentral.onDisconnect?(gattDevice)
    precondition(client.phase == .connecting)
    gattDevice.state = .connected;gattCentral.onConnect?(gattDevice)
    precondition(client.phase == .discovering)
    gattCentral.onConnect?(gattDevice);precondition(client.phase == .discovering)
    gattCentral.onDisconnect?(gattDevice);precondition(client.phase == .discovering)
    client.retry()
    precondition(gattCentral.connects == 1 && gattDevice.state == .disconnecting)
    let cancels=gattCentral.cancels
    for _ in 0..<20 {gattCentral.discover(gattDevice,"JBD Fixture")}
    precondition(gattCentral.connects == 1 && gattCentral.cancels == cancels)
    gattDevice.state = .disconnected;gattCentral.onDisconnect?(gattDevice)
    NotificationCenter.default.post(name:.init("FixtureGATTForeground"),object:nil)
    precondition(gattCentral.connects == 2 && client.phase == .connecting)
    gattCentral.onConnectFailure?(gattDevice);precondition(client.phase == .connecting)
    // Lost callback: even after the full grace, no new session while the
    // recording system endpoint is still disconnecting. Observed disconnection
    // without callback then permits the next attempt.
    client.retry()
    Thread.sleep(forTimeInterval:8.1)
    NotificationCenter.default.post(name:.init("FixtureGATTForeground"),object:nil)
    precondition(gattCentral.connects == 2 && gattDevice.state == .disconnecting)
    gattDevice.state = .disconnected
    NotificationCenter.default.post(name:.init("FixtureGATTForeground"),object:nil)
    precondition(gattCentral.connects == 3 && gattDevice.state == .connecting)
    gattCentral.onDisconnect?(gattDevice);precondition(client.phase == .connecting)
    client.cancelConnection()
    gattDevice.state = .disconnected;gattCentral.onDisconnect?(gattDevice)
    NotificationCenter.default.post(name:.init("FixtureGATTForeground"),object:nil)
    precondition(gattCentral.connects == 3 && client.phase == .idle)
    client.stop()
    print("PASS: recording GATT endpoint: stale connect/disconnect callbacks, retirement, foreground retry and manual cancellation")
    print("PASS: actual coarse BMS factory/client and HBB parser with recording BLE: one provider, read-only broadcast, selection confirmation/cancellation, stale sample clearing and stop; no device/crypto/Keychain acceptance")
 }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp); ext='dylib' if sys.platform=='darwin' else 'so'
    sdk='DerPlayIntegrationContracts';core='DerPlayCore'
    for name,deps in [(sdk,[]),(core,['-I',tmp,'-L',tmp,'-l'+sdk])]:
        sources=sorted((root/'Modules'/name/'Sources'/name).glob('*.swift'))
        subprocess.run(['swiftc','-swift-version','5','-emit-library','-emit-module','-module-name',name,'-emit-module-path',str(p/(name+'.swiftmodule')),'-o',str(p/f'lib{name}.{ext}'),*deps,*map(str,sources)],check=True)
    (p/'Platform.swift').write_text(platform)
    (p/'Client.swift').write_text(client.replace('import CoreBluetooth\n','').replace('import DerPlayBLETransport\n',''))
    (p/'Test.swift').write_text(exercise)
    model=root/'Sources/DerPlayProtocolCore'
    files=[model/(name+'.swift') for name in ['Localization','ANTBMSProtocol','BMSFamily','BMSExperience','BMSReadOnlyProtocol','BMSJBDJK','BMSYanYang','BMSLanbao','BMSLuXing','BMSDL','BMSXiaohaAdvertisement','BMSTrialBoards']]
    ble=root/'Modules/DerPlayBLETransport/Sources/DerPlayBLETransport'
    subprocess.run(['swiftc','-swift-version','5','-parse-as-library','-I',tmp,'-L',tmp,'-l'+sdk,'-l'+core,*map(str,files),str(ble/'GATTChannelPlan.swift'),str(ble/'BLEAdvertisement.swift'),str(p/'Platform.swift'),str(p/'Client.swift'),str(root/'App/DerPlay/Adapters/ReceiverBMSProvider.swift'),str(p/'Test.swift'),'-o',str(p/'test')],check=True)
    # Isolate defaults in the fixture process instead of reading/writing product preferences.
    home=p/'home';home.mkdir()
    subprocess.run([str(p/'test')],env=dict(os.environ,LD_LIBRARY_PATH=tmp,DYLD_LIBRARY_PATH=tmp,HOME=str(home),CFFIXED_USER_HOME=str(home),XDG_CONFIG_HOME=str(home)),check=True)
