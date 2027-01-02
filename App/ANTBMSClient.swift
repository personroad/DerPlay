import CoreBluetooth
import Foundation
import DerPlayCore
import DerPlayBLETransport

/// Read-only multibrand telemetry. Main-queue owned, explicit device and family selection.
/// Existing ANT preference keys and the callback model remain compatible with older builds.
final class ANTBMSClient: NSObject {
    private struct Selection { let id: UUID; let name: String; let family: BMSFamily }
    private var pendingSelection: Selection?
    private var recovery = VehicleConnectionRecovery()
    private var reconnectPolicy = BMSReconnectPolicy()
    // Keep the exact retiring peripheral until its disconnect event or its actual
    // disconnected state is observed. Never attach a new session on a timer alone.
    private var retiringPeripherals: [UUID: CBPeripheral] = [:]
    private var awaitingConnectCallback = false
    private(set) var phase: BMSConnectionPhase = .idle
    var isConfirmingSelection: Bool { pendingSelection != nil }
    var isScanning: Bool { central?.isScanning == true }
    var savedID: UUID? { selectionStore.identifier }
    var savedName: String { selectionStore.name ?? "未选择" }
    var savedFamily: BMSFamily? { savedID.flatMap { rememberedFamily(for: $0) } }
    private static let supportedServices = Set(BMSFamily.allCases.flatMap { $0.channels.map { CBUUID(string: $0.service) } })
    private let foregroundNotification: Notification.Name
    private let isForeground: () -> Bool
    private let selectionStore: VehicleSelectionStore
    private var central: BLECentralTransport?
    private let gatt = BLEPeripheralTransport()
    private var peripheral: CBPeripheral? { gatt.peripheral }
    private var discovered: [UUID: CBPeripheral] = [:]
    private(set) var found = BMSScanResults()
    private var channels = GATTChannelPlan<CBCharacteristic>()
    private var writer: CBCharacteristic? { channels.active?.writer }
    private var reader: CBCharacteristic? { channels.active?.reader }
    private var parser = BMSReadOnlyProtocol(family: .ant)
    private var timer: Timer?
    private var reconnectWork: DispatchWorkItem?
    private var scanTimeout: DispatchWorkItem?
    private var enabled = false
    private var automaticReconnect = true
    private var scanRequested = false
    private var foregroundObserver: NSObjectProtocol?
    private var access: BMSAccessStore.Access?
    private(set) var status = "未连接 BMS"
    private var vehicleData = VehicleDataHub<ANTBMSSample>()
    // A selection change clears the previous device's observations. Keep the original
    // full sample for ride statistics, cell data and protocol-specific fields.
    private(set) var sample: ANTBMSSample? {
        get { selectedID.flatMap { vehicleData.latest(sourceID: $0.uuidString) } }
        set {
            guard let newValue, let id = selectedID else { vehicleData.removeAll(); return }
            vehicleData.update(sourceID: id.uuidString, sample: newValue, observedAt: newValue.uptime)
        }
    }
    var onChange: (() -> Void)?
    var onLog: ((String) -> Void)?
    func suggestedFamily(for id: UUID) -> BMSFamily? {
        if let pendingSelection, pendingSelection.id == id { return pendingSelection.family }
        return BMSSelectionPolicy.family(saved: selectionStore.profile(for: id),
                                         inferred: found[id]?.family)
    }
    var selectedID: UUID? { pendingSelection?.id ?? savedID }
    var selectedName: String { pendingSelection?.name ?? savedName }
    func rememberedFamily(for id: UUID) -> BMSFamily? {
        if let raw = selectionStore.profile(for: id) { return BMSFamily(rawValue: raw) }
        return savedID == id ? .ant : nil // Legacy ANT selections had no family field.
    }
    var presentation: BMSConnectionPresentation {
        BMSConnectionPresentation(enabled: enabled, hasSelection: selectedID != nil, family: selectedFamily,
            phase: phase, hasFreshData: freshReading != nil,
            lastReadingAge: recovery.lastReadingUptime.map { ProcessInfo.processInfo.systemUptime - $0 }, reason: status)
    }
    var selectedFamily: BMSFamily {
        pendingSelection?.family ?? savedFamily ?? .ant
    }
    var freshReading: ANTBMSReading? {
        guard let id = selectedID else { return nil }
        return vehicleData.sample(sourceID: id.uuidString, now: ProcessInfo.processInfo.systemUptime, maximumAge: 5)?.reading
    }
    init(defaults: UserDefaults = .standard, foregroundNotification: Notification.Name,
         isForeground: @escaping () -> Bool) {
        self.foregroundNotification = foregroundNotification; self.isForeground = isForeground
        let selectionStore = VehicleSelectionStore(defaults: defaults, keys: .init(identifier: "antBMSPeripheral", name: "antBMSName", profilePrefix: "bmsFamily."))
        self.selectionStore = selectionStore
        // Move the former isolated YY entry into the unified client once; preserve ANT choices.
        if !defaults.bool(forKey: "bmsUnifiedYYMigration") {
            if let raw = defaults.string(forKey: "experimentalYYBMSPeripheral"), let id = UUID(uuidString: raw) {
                let activeANT = defaults.bool(forKey: "antBMSEnabled") && selectionStore.rawIdentifier == raw
                if selectionStore.profile(for: id) == nil, !activeANT {
                    selectionStore.setProfile(BMSFamily.yanyang.rawValue, for: id)
                }
                if defaults.bool(forKey: "experimentalYYBMSEnabled"), !defaults.bool(forKey: "antBMSEnabled") {
                    selectionStore.save(rawIdentifier: raw, name: defaults.string(forKey: "experimentalYYBMSName") ?? "彦阳保护板")
                    defaults.set(true, forKey: "antBMSEnabled")
                }
            }
            defaults.set(false, forKey: "experimentalYYBMSEnabled")
            defaults.set(true, forKey: "bmsUnifiedYYMigration")
        }
        super.init()
        configureGATT()
        clearUnsupportedSelection()
    }
    private func configureGATT() {
        gatt.onServices = { [weak self] item, error in self?.handleServices(item, error: error) }
        gatt.onCharacteristics = { [weak self] item, service, error in self?.handleCharacteristics(item, service: service, error: error) }
        gatt.onNotification = { [weak self] item, characteristic, error in self?.handleNotification(item, characteristic: characteristic, error: error) }
        gatt.onValue = { [weak self] item, characteristic, error in self?.handleValue(item, characteristic: characteristic, error: error) }
        gatt.onWrite = { [weak self] item, characteristic, error in self?.handleWrite(item, characteristic: characteristic, error: error) }
        gatt.onReadyToWrite = { [weak self] item in guard let self, item === self.peripheral else { return }; self.pumpWrites() }
    }
    @discardableResult
    private func clearUnsupportedSelection() -> Bool {
        guard let id = selectedID,
              let raw = selectionStore.profile(for: id),
              BMSFamily(rawValue: raw) == nil else { return false }
        selectionStore.clearSelection()
        sample = nil
        update("原板型已不再支持，请重新选择设备与板型", phase: .needsFamily)
        return true
    }
    deinit {
        timer?.invalidate(); reconnectWork?.cancel(); scanTimeout?.cancel()
        if let foregroundObserver { NotificationCenter.default.removeObserver(foregroundObserver) }
    }
    func start() {
        guard !enabled else { return }
        enabled = true
        automaticReconnect = true
        if foregroundObserver == nil {
            foregroundObserver = NotificationCenter.default.addObserver(
                forName: foregroundNotification, object: nil, queue: .main
            ) { [weak self] _ in
                self?.handleForeground()
            }
        }
        if central == nil {
            let transport = BLECentralTransport()
            transport.onState = { [weak self] in self?.handleCentralState($0) }
            transport.onDiscovery = { [weak self] in self?.handleDiscovery($0, advertisement: $1) }
            transport.onConnect = { [weak self] in self?.handleConnect($0) }
            transport.onConnectFailure = { [weak self] in self?.disconnected($0, "BMS 连接失败") }
            transport.onDisconnect = { [weak self] in self?.disconnected($0, "BMS 已断开") }
            central = transport; transport.start()
        }
        else if central?.state == .poweredOn { connectRememberedOrScan() }
        else { update("等待蓝牙可用", phase: .bluetoothUnavailable) }
        let timer = Timer(timeInterval:0.25,repeats:true) { [weak self] _ in self?.tick() }
        self.timer=timer;RunLoop.main.add(timer,forMode:.common)
    }
    private func handleForeground() {
        guard enabled, automaticReconnect, selectedFamily.supportsGATT,
              central?.state == .poweredOn else { return }
        if peripheral != nil { recovery.noteResume(now: ProcessInfo.processInfo.systemUptime); return }
        guard !scanRequested, selectedID != nil else { return }
        reconnectWork?.cancel(); reconnectWork = nil
        recovery.resetBackoff()
        connectRememberedOrScan()
    }
    func stop() {
        enabled=false;scanRequested=false;timer?.invalidate();timer=nil
        reconnectWork?.cancel();reconnectWork=nil;scanTimeout?.cancel();scanTimeout=nil
        if let foregroundObserver { NotificationCenter.default.removeObserver(foregroundObserver); self.foregroundObserver = nil }
        central?.stopScan();pendingSelection=nil;recovery.clearReadingHistory();clearConnection();update("未连接 BMS", phase: .idle)
    }
    func scan() {
        guard enabled else { return }
        scanRequested = true
        found = BMSScanResults()
        discovered.removeAll()
        beginScan()
    }
    @discardableResult
    func select(_ id:UUID, family: BMSFamily? = nil, requiresConfirmation: Bool = false) -> Bool {
        guard enabled, let device = found[id],
              let family = family ?? rememberedFamily(for: id) ?? device.family else { return false }
        automaticReconnect = true
        sample=nil;recovery.clearReadingHistory()
        let selection = Selection(id: id, name: device.name ?? "未命名设备", family: family)
        if requiresConfirmation || family.requiresTrial { pendingSelection = selection }
        else { pendingSelection = nil; persist(selection) }
        reconnectWork?.cancel();reconnectWork=nil;scanTimeout?.cancel();scanTimeout=nil
        central?.stopScan();scanRequested=false;clearConnection();recovery.resetBackoff()
        connectRememberedOrScan()
        return true
    }
    private func persist(_ selection: Selection) {
        selectionStore.save(id: selection.id, name: selection.name, profile: selection.family.rawValue)
    }
    @discardableResult
    func confirmSelection() -> Bool {
        guard let pendingSelection, freshReading != nil else { return false }
        persist(pendingSelection); self.pendingSelection = nil; onChange?(); return true
    }
    func cancelSelection() {
        guard pendingSelection != nil else { return }
        pendingSelection=nil;recovery.clearReadingHistory()
        reconnectWork?.cancel();reconnectWork=nil;scanTimeout?.cancel();central?.stopScan();clearConnection()
        automaticReconnect=true
        if enabled { connectRememberedOrScan() }
        else { update("已取消添加电池", phase: .idle) }
    }
    func retry() {
        guard enabled else { start(); return }
        automaticReconnect=true;recovery.resetBackoff()
        reconnectWork?.cancel();reconnectWork=nil;scanTimeout?.cancel();central?.stopScan();clearConnection()
        connectRememberedOrScan()
    }
    func cancelConnection() {
        automaticReconnect=false;scanRequested=false
        reconnectWork?.cancel();reconnectWork=nil;scanTimeout?.cancel();central?.stopScan();clearConnection()
        update("连接已暂停，可手动重试", phase: .idle)
    }
    func setFamily(_ family:BMSFamily) {
        guard let id=selectedID else { return }
        automaticReconnect = true
        if let pendingSelection { self.pendingSelection = Selection(id: id, name: pendingSelection.name, family: family) }
        else if family.requiresTrial && family != selectedFamily { pendingSelection = Selection(id: id, name: selectedName, family: family) }
        else { selectionStore.setProfile(family.rawValue, for: id) }
        sample = nil
        recovery.clearReadingHistory()
        reconnectWork?.cancel();reconnectWork=nil;scanTimeout?.cancel();scanTimeout=nil;central?.stopScan();clearConnection()
        if enabled { connectRememberedOrScan() } else { update(family.supportDescription) }
    }
    func saveAccess(password:String,mac:String) throws {
        guard let id=selectedID else { return }
        let password=password.trimmingCharacters(in:.whitespacesAndNewlines)
        let mac=mac.trimmingCharacters(in:.whitespacesAndNewlines)
        if !password.isEmpty {
            let valid = selectedFamily == .jbd
                ? password.utf8.count==6 && password.utf8.allSatisfy { (32...126).contains($0) }
                : password.range(of:"^[0-9]{6}$|^[0-9A-Fa-f]{12}$",options:.regularExpression) != nil
            guard valid else { throw AccessError.invalidPassword }
        }
        guard mac.isEmpty || mac.range(of:"^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$",options:.regularExpression) != nil else { throw AccessError.invalidMAC }
        try BMSAccessStore.save(.init(password:password,mac:mac),id:id)
        setFamily(selectedFamily)
    }
    enum AccessError: LocalizedError {
        case invalidPassword, invalidMAC
        var errorDescription:String? {
            self == .invalidMAC ? "请输入真实的六字节 MAC，例如 AA:BB:CC:DD:EE:FF；不清楚可留空。" : "JBD 密码需六位可打印字符；蓝宝匹配码需六位数字或十二位十六进制。"
        }
    }
    func forget() {
        let id=selectedID
        pendingSelection=nil;recovery.clearReadingHistory()
        central?.stopScan();scanTimeout?.cancel();clearConnection();reconnectWork?.cancel();reconnectWork=nil
        if let id { BMSAccessStore.remove(id);selectionStore.removeProfile(for: id) }
        reconnectPolicy = BMSReconnectPolicy()
        selectionStore.clearSelection()
        if enabled { scan() } else { update("未选择 BMS") }
    }
    func restoreSelection(id:UUID?,name:String?,family:String? = nil) {
        automaticReconnect = true
        pendingSelection=nil;recovery.clearReadingHistory()
        clearConnection();reconnectWork?.cancel();reconnectWork=nil
        central?.stopScan();scanTimeout?.cancel()
        if let id {
            selectionStore.save(id: id, name: name ?? "BMS", profile: family)
        } else { selectionStore.clearSelection() }
        if clearUnsupportedSelection() { return }
        if enabled { connectRememberedOrScan() } else { update("已恢复车辆 BMS 配置") }
    }
    private func handleCentralState(_ state: CBManagerState) {
        guard enabled else { return }
        if state == .poweredOn {
            if scanRequested {beginScan()}else{connectRememberedOrScan()}
        } else {
            reconnectWork?.cancel();reconnectWork=nil;scanTimeout?.cancel();scanTimeout=nil
            clearConnection();recovery.clearDisconnects();retiringPeripherals.removeAll()
            switch state {
            case .unauthorized:update("蓝牙权限未允许，请在系统设置中开启", phase: .bluetoothUnavailable)
            case .poweredOff:update("蓝牙已关闭，请在系统设置中开启", phase: .bluetoothUnavailable)
            case .unsupported:update("此设备不支持 BMS 蓝牙读取", phase: .bluetoothUnavailable)
            default:update("等待蓝牙可用", phase: .bluetoothUnavailable)
            }
        }
    }
    private func connectRememberedOrScan() {
        guard enabled,automaticReconnect,let central,central.state == .poweredOn,peripheral==nil else{return}
        guard let id=selectedID else{scan();return}
        let family=selectedFamily
        if !family.supportsGATT {
            parser=BMSReadOnlyProtocol(family:family)
            scanRequested=true;beginScan()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let retiring = retiringPeripherals[id] {
            let disconnected = retiring.state == .disconnected
            let minimumWait = family == .ant || family == .luxing ? 3.0 : 8.0
            if recovery.shouldWaitForDisconnect(id, now: now, allowsTimeout: disconnected, minimumWait: minimumWait) {
                // Retry cancellation only on the existing reconnect backoff. Do
                // not create a concurrent connection while CoreBluetooth is busy.
                if !disconnected, reconnectWork == nil { central.cancelPeripheralConnection(retiring) }
                scheduleReconnect(); return
            }
            retiringPeripherals.removeValue(forKey: id)
        }
        if reconnectPolicy.action(id: id, family: family, disconnectAge: nil) == .rescan {
            if !scanRequested || !central.isScanning { scanRequested = true; beginScan() }
            return
        }
        do {access=try BMSAccessStore.load(id)} catch {update(error.localizedDescription, phase: .needsAccess);return}
        let serviceUUIDs = Array(Set(family.channels.map(\.service))).map(CBUUID.init(string:))
        let systemConnected = family == .ant ? central.retrieveConnectedPeripherals(withServices: serviceUUIDs).first { $0.identifier == id } : nil
        if let target = systemConnected ?? discovered[id] ?? central.retrievePeripherals(withIdentifiers:[id]).first {
            guard target.state != .disconnecting else { scheduleReconnect(); return }
            scanRequested = false; reconnectWork?.cancel(); reconnectWork = nil
            central.stopScan();scanTimeout?.cancel();gatt.attach(target);awaitingConnectCallback=true
            parser=BMSReadOnlyProtocol(family:family,password:access?.password,mac:access?.mac)
            recovery.beginConnect(now: now)
            update("正在连接 \(selectedName)（\(family.shortName)）…", phase: .connecting);central.connect(target)
        } else {scanRequested=true;beginScan()}
    }
    private func beginScan() {
        guard enabled,let central,central.state == .poweredOn else{return}
        scanTimeout?.cancel()
        let services = Array(Self.supportedServices)
        central.scan(services: VehicleDiscoveryPolicy.scansAllServices(foreground: isForeground(),
            broadcastOnly: selectedFamily == .xiaoha) ? nil : services)
        update(selectedFamily == .xiaoha && selectedID != nil ? "正在监听小哈广播电量…":"正在扫描 BMS 与电量计…", phase: .scanning)
        // A selected broadcast-only battery needs continuous listening, not GATT reconnect backoff.
        // iOS may still suppress duplicate/name advertisements while the app is in the background.
        if selectedFamily == .xiaoha, selectedID != nil { return }
        let timeout=DispatchWorkItem { [weak self] in
            guard let self,self.enabled else{return}
            self.central?.stopScan();self.scanRequested=false
            if self.peripheral == nil, self.automaticReconnect, let id = self.selectedID,
               self.reconnectPolicy.finishScan(id: id, family: self.selectedFamily) {
                self.onLog?("陆行重扫超时，尝试按已保存的设备标识连接")
                self.connectRememberedOrScan(); return
            }
            if self.peripheral==nil {
                self.update(self.found.devices.isEmpty ? "未找到 BMS，请确认蓝牙模块已开启":"请选择自己的设备与板型", phase: self.selectedID == nil ? .idle : .reconnecting)
                if self.selectedID != nil {self.scheduleReconnect()}
            }
        }
        scanTimeout=timeout;DispatchQueue.main.asyncAfter(deadline:.now()+15,execute:timeout)
    }
    private func handleDiscovery(_ item: CBPeripheral, advertisement: BLEAdvertisement) {
        guard enabled else{return}
        let name = VehicleDiscoveryPolicy.resolvedName(advertised: advertisement.localName,
            known: found[item.identifier]?.name, peripheral: item.name)
        let services = advertisement.serviceUUIDs
        let family = BMSFamily.identify(name: name, services: services,
            manufacturerID: advertisement.manufacturerID, manufacturerData: advertisement.manufacturerData)
        guard VehicleDiscoveryPolicy.admits(name: name, recognizedFamily: family != nil, selected: item.identifier == selectedID,
            supportedService: services.contains { Self.supportedServices.contains(CBUUID(string: $0)) },
            known: found[item.identifier] != nil, resultCount: found.count) else { return }
        discovered[item.identifier]=item
        // The existing 250 ms UI tick batches discovery. Telemetry and reconnects below stay immediate.
        found.record(id: item.identifier, name: name, family: family, rssi: advertisement.rssi)
        if automaticReconnect, scanRequested, item.identifier == selectedID,
           reconnectPolicy.finishScan(id: item.identifier, family: selectedFamily) {
            onLog?("已重新发现已选择的 \(selectedName)，准备建立新的蓝牙连接")
        }
        let now=ProcessInfo.processInfo.systemUptime
        if let broadcast=BMSXiaohaAdvertisement.sample(name:advertisement.localName ?? "", deviceID:item.identifier,
            selectedID:selectedID, family:selectedFamily, acceptingUpdates:automaticReconnect, uptime:now) {
            sample=broadcast;recovery.recordReading(now: now, channelData: false)
            update("小哈广播电量已更新；仅提供电量", phase: .receiving)
        } else if automaticReconnect, selectedID == item.identifier, peripheral == nil, selectedFamily.supportsGATT {
            connectRememberedOrScan()
        }
    }
    private func handleConnect(_ item: CBPeripheral) {
        guard enabled,item === peripheral,item.state == .connected,awaitingConnectCallback else{return}
        awaitingConnectCallback = false
        recovery.beginConnect(now: ProcessInfo.processInfo.systemUptime)
        update("已连接蓝牙，正在发现 \(selectedFamily.shortName) 通道…", phase: .discovering)
        gatt.discoverServices(Array(Set(selectedFamily.channels.map(\.service))).map(CBUUID.init(string:)))
    }
    private func disconnected(_ item:CBPeripheral,_ reason:String) {
        // CoreBluetooth does not supply a request generation. A late callback
        // is not proof of disconnection if the peripheral is connecting/connected.
        guard item.state == .disconnected else { return }
        if let retiring = retiringPeripherals[item.identifier] {
            guard item === retiring else { return }
            retiringPeripherals.removeValue(forKey: item.identifier)
            _ = recovery.consumeDisconnect(item.identifier)
            if enabled,peripheral==nil{scheduleReconnect()};return
        }
        guard item === peripheral else{return}
        clearConnection();guard enabled else{return};update(reason+"，等待重连", phase: .reconnecting);scheduleReconnect()
    }
    private func handleServices(_ item:CBPeripheral,error:Error?) {
        guard enabled,item === peripheral else{return}
        let wanted=selectedFamily.channels.map{CBUUID(string:$0.service)}
        let services=(item.services ?? []).filter{wanted.contains($0.uuid)}
        guard error==nil,!services.isEmpty else{failConnection("未找到所选板型的服务，请核对板型", phase: .needsFamily);return}
        channels.begin(serviceCount: services.count)
        for service in services {gatt.discoverCharacteristics(for:service)}
    }
    private func handleCharacteristics(_ item:CBPeripheral,service:CBService,error:Error?) {
        guard enabled,item === peripheral else{return}
        if error==nil {
            let characteristics = service.characteristics ?? []
            let properties = characteristics.map { item in
                (uuid: item.uuid, canWrite: item.properties.contains(.write) || item.properties.contains(.writeWithoutResponse),
                 canNotify: item.properties.contains(.notify) || item.properties.contains(.indicate))
            }
            let endpoints = selectedFamily.candidateEndpoints(service: service.uuid, characteristics: properties, uuid: CBUUID.init(string:))
            channels.collect(endpoints.map { endpoint in
                .init(priority: endpoint.priority, writer: characteristics[endpoint.write], reader: characteristics[endpoint.notify])
            }, rankAcrossServices: selectedFamily == .ant)
        }
        if channels.finishService(rankAcrossServices: selectedFamily == .ant) { nextChannel() }
    }
    private func nextChannel() {
        guard let item=peripheral,item.state == .connected else{return}
        let previousReader = reader
        guard let next = channels.advance() else{failConnection("所有候选通道均未收到有效 \(selectedFamily.shortName) 数据，请核对板型、登录信息或结束其他 App 连接", phase: .needsFamily);return}
        if let previousReader, previousReader !== next.reader, previousReader.isNotifying {
            gatt.setNotify(false, for: previousReader)
        }
        gatt.resetWrites();sample=nil
        parser=BMSReadOnlyProtocol(family:selectedFamily,password:access?.password,mac:access?.mac)
        recovery.beginChannel(now: ProcessInfo.processInfo.systemUptime)
        update("正在订阅 \(selectedFamily.shortName) 候选通道 \(channels.position)/\(channels.count)…", phase: .subscribing)
        if next.reader.isNotifying {
            update("等待校验有效的 \(selectedFamily.shortName) 实时数据…", phase: .waitingForData)
            poll()
        } else {
            gatt.setNotify(true, for: next.reader)
        }
    }
    private func handleNotification(_ item:CBPeripheral,characteristic:CBCharacteristic,error:Error?) {
        guard enabled,item === peripheral,characteristic === reader else{return}
        guard error==nil,characteristic.isNotifying else{nextChannel();return}
        update("等待校验有效的 \(selectedFamily.shortName) 实时数据…", phase: .waitingForData);poll()
    }
    private func handleValue(_ item:CBPeripheral,characteristic:CBCharacteristic,error:Error?) {
        guard enabled,item === peripheral,characteristic === reader,error==nil,let data=characteristic.value else{return}
        let now=ProcessInfo.processInfo.systemUptime
        for reading in parser.append(data,now:now) {
            sample=ANTBMSSample(reading:reading,uptime:now);recovery.recordReading(now: now, channelData: true)
            update("\(selectedFamily.shortName) 实时数据已连接", phase: .receiving)
        }
        poll()
    }
    private func handleWrite(_ item:CBPeripheral,characteristic:CBCharacteristic,error:Error?) {
        guard item === peripheral,characteristic === writer else{return}
        gatt.acknowledgeWrite()
        if error != nil {
            handleWriteFailure("BMS 读取请求发送失败")
        } else {
            pumpWrites()
        }
    }
    private func handleWriteFailure(_ reason: String) {
        if selectedFamily == .ant, !recovery.hasValidChannelData, channels.hasNext {
            nextChannel()
        } else {
            failConnection(reason)
        }
    }
    private func tick() {
        guard enabled else{return}
        let now=ProcessInfo.processInfo.systemUptime
        recovery.observeTick(now: now)
        // Prune completed retirements for devices no longer selected, even when
        // a system disconnect callback never arrived.
        for (id, item) in retiringPeripherals where id != selectedID && item.state == .disconnected {
            if !recovery.shouldWaitForDisconnect(id, now: now, allowsTimeout: true, minimumWait: 8) {
                retiringPeripherals.removeValue(forKey: id)
            }
        }
        if parser.halted {
            let message = parser.error ?? "所选板型协议不兼容，请核对配置后重试"
            automaticReconnect = false
            clearConnection(); update(message, phase: selectedFamily == .jbd ? .needsAccess : .needsFamily)
            return
        }
        if selectedFamily == .xiaoha {
            if sample != nil,freshReading==nil {update("小哈广播电量已过期，等待新广播")}
            onChange?();return
        }
        if sample != nil,freshReading==nil{update("BMS 数据已过期，等待恢复")}
        let firstTimeout = selectedFamily == .yanyang ? 30.0 : selectedFamily == .jbd ? 25.0 : 12.0
        switch recovery.timeout(now: now, writeOutstanding: gatt.writeOutstanding, firstDataTimeout: firstTimeout) {
        case .write: handleWriteFailure("BMS 发送超时"); return
        case .firstData, .interruptedData:
            if let error = parser.error { onLog?(error) }
            if selectedFamily == .ant, recovery.hasValidChannelData {
                failConnection(CWL("蚂蚁 BMS 实时数据中断，正在重连已选设备"))
            } else { nextChannel() }
            return
        case .connect: failConnection("BMS 服务发现或连接超时"); return
        case nil: break
        }
        poll();onChange?()
    }
    private func poll() {
        guard enabled,let item=peripheral,item.state == .connected,reader?.isNotifying==true,let writer,
              !gatt.writeOutstanding else{return}
        let now=ProcessInfo.processInfo.systemUptime
        guard let frame=parser.nextRequest(now:now) else{return}
        guard parser.permitsRequest(frame) else{failConnection("已阻止非读取命令");return}
        guard gatt.enqueue(frame, for: writer) else{failConnection("BMS 写入长度不可用");return}
        recovery.queuedWrite(now: now);pumpWrites()
    }
    private func pumpWrites() {
        guard enabled,let writer else{return}
        gatt.pumpWrites(to: writer)
    }
    private func failConnection(_ message:String, phase: BMSConnectionPhase = .reconnecting){clearConnection();update(message, phase: phase);scheduleReconnect()}
    private func clearConnection() {
        let previous=peripheral
        if let previous, previous.identifier == selectedID, selectedFamily == .luxing {
            reconnectPolicy.disconnected(id: previous.identifier, family: .luxing)
            discovered.removeValue(forKey: previous.identifier)
            onLog?("陆行连接已清理，下次重连先重新扫描已选设备")
        }
        awaitingConnectCallback=false;gatt.detach();channels.reset();sample=nil;recovery.resetConnection()
        access=nil
        parser=BMSReadOnlyProtocol(family:.ant)
        if let previous,previous.state != .disconnected {
            retiringPeripherals[previous.identifier] = previous
            recovery.markDisconnecting(previous.identifier, now: ProcessInfo.processInfo.systemUptime)
            central?.cancelPeripheralConnection(previous)
        }
    }
    private func scheduleReconnect(){
        guard enabled,automaticReconnect,selectedID != nil,reconnectWork==nil,central?.state == .poweredOn else{return}
        let retry=DispatchWorkItem{[weak self] in guard let self else{return};self.reconnectWork=nil;self.connectRememberedOrScan()}
        reconnectWork=retry;DispatchQueue.main.asyncAfter(deadline:.now()+recovery.nextRetryDelay(),execute:retry)
    }
    private func update(_ message:String, phase: BMSConnectionPhase? = nil) {
        if let phase { self.phase = phase }
        if message != status { status=message;onLog?(message) }
        onChange?()
    }
}
