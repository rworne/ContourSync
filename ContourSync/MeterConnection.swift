import Foundation
import CoreBluetooth
import Combine
import ContourCore

struct NearbyMeter: Identifiable {
    let peripheral: CBPeripheral
    var name: String
    var rssi: Int
    var services: String
    var id: UUID { peripheral.identifier }
}

struct ClockDifferencePrompt: Identifiable {
    let id = UUID()
    let meterID: UUID
    let meterDate: Date
    let phoneDate: Date
    var difference: TimeInterval { meterDate.timeIntervalSince(phoneDate) }
}

final class MeterConnection: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var devices: [NearbyMeter] = []
    @Published var status = "Ready to diagnose"
    @Published var log: [String] = []
    @Published var scanning = false
    @Published var busy = false
    @Published var importReady = false
    @Published var importing = false
    @Published var connectedName: String?
    @Published private(set) var savedMeterName: String?
    private var savedMeterID: UUID?
    private var reconnectRequested = false
    @Published var automaticEnabled = UserDefaults.standard.object(forKey: "automaticMeterImport") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(automaticEnabled, forKey: "automaticMeterImport")
            if automaticEnabled { startMonitoring() } else { retryTimer?.invalidate(); disconnect() }
        }
    }
    @Published var clockPromptsEnabled = true {
        didSet { clockPreferences?.promptsEnabled = clockPromptsEnabled }
    }
    @Published var clockPromptThreshold = MeterClockPreferences.defaultThreshold {
        didSet { clockPreferences?.threshold = clockPromptThreshold }
    }
    @Published private(set) var clockDifference: ClockDifferencePrompt?
    private var clockPreferences: MeterClockPreferences?
    @Published private(set) var checkingClock = false
    private var initialClockCheckFinished = false
    private var initialClockTimer: Timer?
    private func loadClockPreferences(for id: UUID) {
        let preferences = MeterClockPreferences(meterID: id.uuidString)
        clockPreferences = preferences
        clockPromptsEnabled = preferences.promptsEnabled; clockPromptThreshold = preferences.threshold
    }
    @Published var deviceDetails: [String: String] = [:]
    private var rawDeviceDetails: [String: String] = [:]
    private let informationID = CBUUID(string: "180A")
    private let detailFields = [
        "2A00": "name",
        "2A29": "manufacturer",
        "2A24": "model",
        "2A25": "serialNumber",
        "2A27": "hardware",
        "2A26": "firmware",
        "2A28": "software",
        "2A50": "pnpID"
    ]
    func details(for meterID: String) -> [String: String] {
        let raw = UserDefaults.standard.dictionary(forKey: "meterDetails.\(meterID)") as? [String: String] ?? [:]
        let advertised = UserDefaults.standard.string(forKey: "meterAdvertisedName.\(meterID)")
            ?? (savedMeterID?.uuidString == meterID ? savedMeterName : nil)
        return ContourMeterIdentity.normalized(raw, advertisedName: advertised)
    }
    @Published var canSetClock = false
    @Published var clockStatus = "Connect to check the meter clock"
    @Published var settingClock = false
    private var currentTime: CBCharacteristic?
    private var contourClock: CBCharacteristic?
    private var activeClockWrite: CBCharacteristic?
    private var clockWriteSent = false
    private let contourServiceID = CBUUID(string: "00000000-0002-11E2-9E96-0800200C9A66")
    private let contourCommandID = CBUUID(string: "00001022-0002-11E2-9E96-0800200C9A66")
    private var capturedMeter: Bool {
        guard let diagnosticID = Self.infoValue("DiagnosticMeterIdentifier") else { return false }
        return meter?.identifier.uuidString == diagnosticID
    }
    private var clockTimeout: Timer?
    private var clockAwaitingVerification = false
    private var retryTimer: Timer?
    private var userPaused = false
    private let timeServiceID = CBUUID(string: "1805")
    private let timeID = CBUUID(string: "2A2B")

    private func makeCentral() {
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: "ContourSync.meter"])
    }
    func startMonitoring() {
        guard automaticEnabled else { return }
        userPaused = false
        if !busy { reconnectSavedMeter() }
    }
    private func scheduleReconnect() {
        guard automaticEnabled, !userPaused else { return }
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in self?.reconnectSavedMeter() }
    }
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard automaticEnabled, let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral],
              let peripheral = restored.first(where: { $0.identifier == savedMeterID }) else { return }
        meter = peripheral; peripheral.delegate = self; busy = true
        connectedName = savedMeterName ?? peripheral.name
        if peripheral.state == .connected { self.centralManager(central, didConnect: peripheral) }
        else { central.connect(peripheral) }
        note("Restored remembered meter connection")
    }

    private static func infoValue(_ key: String) -> String? {
        guard let raw = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return raw
    }

    override init() {
        super.init()
        // Optionally seed from local diagnostic meter configuration in Local.xcconfig.
        let identifier = UserDefaults.standard.string(forKey: "savedMeterID")
            ?? Self.infoValue("DiagnosticMeterIdentifier")
        savedMeterID = identifier.flatMap(UUID.init(uuidString:))
        savedMeterName = UserDefaults.standard.string(forKey: "savedMeterName")
            ?? Self.infoValue("DiagnosticMeterName")
        if let savedMeterID { deviceDetails = details(for: savedMeterID.uuidString); loadClockPreferences(for: savedMeterID) }
    }

    func reconnectSavedMeter() {
        guard !busy, savedMeterID != nil else { return }
        userPaused = false; retryTimer?.invalidate()
        scanRequested = false; reconnectRequested = true
        if central == nil { makeCentral() }
        else if central.state == .poweredOn { reconnectKnownPeripheral() }
        else { centralManagerDidUpdateState(central) }
    }
    private func reconnectKnownPeripheral() {
        reconnectRequested = false
        guard let savedMeterID else { return }
        let known = central.retrievePeripherals(withIdentifiers: [savedMeterID])
        let connected = central.retrieveConnectedPeripherals(withServices: [glucoseService])
        guard let peripheral = (known + connected).first(where: { $0.identifier == savedMeterID }) else {
            status = "Watching for saved meter"
            central.scanForPeripherals(withServices: [glucoseService], options: nil)
            scanning = true; note(status)
            return
        }
        note("Retrieved saved meter from iOS: \(peripheral.identifier) · state \(peripheral.state.rawValue)")
        connect(NearbyMeter(peripheral: peripheral, name: savedMeterName ?? peripheral.name ?? "Saved meter", rssi: 0, services: "1808"))
    }
    var onReading: ((GlucoseReading) throws -> Void)?
    var onControlSolution: ((ControlSolutionReading) throws -> Void)?
    var onGlucoseContext: ((String, GlucoseContext) throws -> Void)?
    var highestKnownSequence: ((String) -> Int?)?
    var timezone = TimeZone.current
    private var central: CBCentralManager!
    private var meter: CBPeripheral?
    private var measurement: CBCharacteristic?
    private var control: CBCharacteristic?
    private var context: CBCharacteristic?
    private var activeOpcode: UInt8?
    private var usedIncrementalImport = false
    private var sessionReadingIDsBySequence: [Int: String] = [:]
    private var pendingContextsBySequence: [Int: GlucoseContext] = [:]
    private var requestedInitialCount = false
    private var receivedCount = 0
    private var savedCount = 0
    private var rejectedCount = 0
    private var connectionTimeout: Timer?
    private var scanTimeout: Timer?
    private var importTimeout: Timer?
    private var pendingCharacteristics = 0
    private var scanRequested = false
    private let glucoseService = CBUUID(string: "1808")
    private let measurementID = CBUUID(string: "2A18")
    private let contextID = CBUUID(string: "2A34")
    private let controlID = CBUUID(string: "2A52")

    func note(_ message: String) {
        let time = Date().formatted(date: .omitted, time: .standard)
        log.append("\(time)  \(message)")
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }
    func scan() {
        reconnectRequested = false; scanRequested = true
        if central == nil { makeCentral() }
        else if central.state == .poweredOn { beginScan() }
        else { centralManagerDidUpdateState(central) }
    }
    private func beginScan() {
        guard !busy else { return }
        scanRequested = false; devices = []; scanning = true; status = "Searching nearby Bluetooth devices"
        // No UUID filter: the US meter's advertised service is not yet verified.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        note("Scan started (all advertised services)")
        scanTimeout?.invalidate()
        scanTimeout = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in self?.stopScan() }
    }
    func stopScan() {
        scanRequested = false; central?.stopScan(); scanTimeout?.invalidate(); scanning = false
        if !busy { status = "Scan stopped · \(devices.count) devices" }
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            status = "Bluetooth ready"
            if reconnectRequested { reconnectKnownPeripheral() }
            else if scanRequested { beginScan() }
        case .poweredOff: status = "Turn Bluetooth on in Settings"; reset()
        case .unauthorized: status = "Allow Bluetooth access in Settings → Privacy & Security"; reset()
        case .unsupported: status = "Bluetooth LE unavailable. Use a physical iPhone."; reset()
        case .resetting: status = "Bluetooth is resetting"; reset()
        default: status = "Waiting for Bluetooth"
        }; note(status)
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "Unnamed device"
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString).joined(separator: ", ")
        let device = NearbyMeter(peripheral: peripheral, name: name, rssi: RSSI.intValue, services: services)
        let previous = devices.first(where: { $0.id == device.id })
        if let index = devices.firstIndex(where: { $0.id == device.id }) { devices[index] = device } else { devices.append(device) }
        devices.sort {
            let left = $0.name.localizedCaseInsensitiveContains("Contour")
            let right = $1.name.localizedCaseInsensitiveContains("Contour")
            if left != right { return left }
            return $0.rssi > $1.rssi
        }
        if previous == nil || previous?.name != name || previous?.services != services {
            note("Advertised: \(name) · \(peripheral.identifier) · RSSI \(RSSI) · services [\(services)]")
        }
        if automaticEnabled, !userPaused, !busy, peripheral.identifier == savedMeterID { connect(device) }
    }
    func connect(_ device: NearbyMeter) {
        guard !busy else { return }
        stopScan(); reset(); meter = device.peripheral; busy = true
        meter?.delegate = self; connectedName = device.name; status = "Connecting to \(device.name)"
        userPaused = false
        note(status); central.connect(device.peripheral)
        // A pending automatic connection is fulfilled by iOS when the saved meter becomes available.
        guard !automaticEnabled else { return }
        connectionTimeout = Timer.scheduledTimer(withTimeInterval: 25, repeats: false) { [weak self] _ in
            guard let self, let meter = self.meter else { return }
            self.note("Connection or discovery timed out"); self.central.cancelPeripheralConnection(meter)
            self.reset(); self.status = "Connection timed out. Wake meter and try again."
        }
    }
    func disconnect() {
        userPaused = true; retryTimer?.invalidate()
        if let meter { central.cancelPeripheralConnection(meter) }
        reset(); status = "Disconnected · automatic connection paused"
    }
    private func recoverConnection(_ message: String) {
        if let meter { central.cancelPeripheralConnection(meter) }
        reset(); status = message; note(message); scheduleReconnect()
    }
    private func reset() {
        connectionTimeout?.invalidate(); importTimeout?.invalidate(); scanTimeout?.invalidate(); clockTimeout?.invalidate(); initialClockTimer?.invalidate()
        checkingClock = false; initialClockCheckFinished = false; clockDifference = nil
        currentTime = nil; contourClock = nil; activeClockWrite = nil; clockWriteSent = false
        canSetClock = false; settingClock = false; clockAwaitingVerification = false
        central?.stopScan(); scanning = false
        context = nil; activeOpcode = nil; requestedInitialCount = false
        usedIncrementalImport = false
        sessionReadingIDsBySequence.removeAll()
        pendingContextsBySequence.removeAll()
        measurement = nil; control = nil; importReady = false; importing = false; busy = false
        meter = nil; connectedName = nil; pendingCharacteristics = 0
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral == meter else { return }
        connectionTimeout?.invalidate()
        loadClockPreferences(for: peripheral.identifier)
        rawDeviceDetails = [:]
        deviceDetails = ContourMeterIdentity.normalized([:], advertisedName: connectedName ?? peripheral.name)
        status = "Connected · discovering services"; note(status); peripheral.discoverServices(nil)
        connectionTimeout = Timer.scheduledTimer(withTimeInterval: 25, repeats: false) { [weak self] _ in
            self?.recoverConnection("Meter service discovery timed out")
        }
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral == meter else { return }
        reset(); status = "Connection failed"; note(error?.localizedDescription ?? status); scheduleReconnect()
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral == meter else { return }
        reset(); status = "Disconnected"; note(error?.localizedDescription ?? status); scheduleReconnect()
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral == meter else { return }
        if let error { recoverConnection("Service discovery failed: \(error.localizedDescription)"); return }
        let services = peripheral.services ?? []; pendingCharacteristics = services.count
        for service in services { note("Service \(service.uuid)"); peripheral.discoverCharacteristics(nil, for: service) }
        if services.isEmpty { finishDiscovery() }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral == meter else { return }
        if let error { note("Characteristic discovery: \(error.localizedDescription)") }
        for c in service.characteristics ?? [] {
            note("  \(service.uuid)/\(c.uuid) · properties 0x\(String(c.properties.rawValue, radix: 16))")
            if (service.uuid == informationID || service.uuid == CBUUID(string: "1800")), detailFields[c.uuid.uuidString] != nil, c.properties.contains(.read) {
                peripheral.readValue(for: c)
            }
            if service.uuid == timeServiceID, c.uuid == timeID { currentTime = c }
            if service.uuid == contourServiceID, c.uuid == contourCommandID, c.properties.contains(.write), c.properties.contains(.indicate), capturedMeter { contourClock = c }
            if service.uuid == glucoseService {
                if c.uuid == measurementID, c.properties.contains(.notify) { measurement = c }
                if c.uuid == contextID, c.properties.contains(.notify) { context = c }
                if c.uuid == controlID, c.properties.contains(.indicate), c.properties.contains(.write) { control = c }
            }
        }
        pendingCharacteristics -= 1
        if pendingCharacteristics == 0 { finishDiscovery() }
    }
    private func finishDiscovery() {
        connectionTimeout?.invalidate()
        if let currentTime {
            canSetClock = currentTime.properties.contains(.read) && (currentTime.properties.contains(.write) || contourClock != nil)
            clockStatus = canSetClock ? "Meter supports setting time from iOS" : "Meter clock is read-only over standard Bluetooth"
            if currentTime.properties.contains(.read), let meter {
                checkingClock = true
                initialClockTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
                    self?.finishInitialClockCheck(message: "Meter clock check timed out; no time change made")
                }
                meter.readValue(for: currentTime)
            } else { initialClockCheckFinished = true }
        } else { clockStatus = "No standard meter clock service found"; initialClockCheckFinished = true }
        if measurement != nil && control != nil {
            if let meter {
                savedMeterID = meter.identifier; savedMeterName = connectedName ?? meter.name ?? "Saved meter"
                UserDefaults.standard.set(meter.identifier.uuidString, forKey: "savedMeterID")
                UserDefaults.standard.set(savedMeterName, forKey: "savedMeterName")
                UserDefaults.standard.set(savedMeterName, forKey: "meterAdvertisedName.\(meter.identifier.uuidString)")
            }
            status = "Standard glucose service found · preparing notifications"
            if let meter, let measurement, let control {
                meter.setNotifyValue(true, for: measurement)
                if let context { meter.setNotifyValue(true, for: context) }
                meter.setNotifyValue(true, for: control)
            }
        } else {
            status = "Diagnostic complete · standard glucose import unavailable"
            note("No usable 1808 / 2A18 / 2A52 combination. Save this diagnostic for compatibility review.")
        }; note(status)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == meter else { return }
        if characteristic === contourClock {
            if settingClock && !clockWriteSent {
                if let error { finishClock("Clock response subscription failed: \(error.localizedDescription)") }
                else if characteristic.isNotifying { sendClockWrite() }
            }
            return
        }
        if let error { note("Subscription failed: \(error.localizedDescription)") }
        importReady = measurement?.isNotifying == true && control?.isNotifying == true && (context == nil || context?.isNotifying == true)
        if importReady && !importing { status = "Ready to import standard glucose records" }
        note("\(characteristic.uuid) subscribed: \(characteristic.isNotifying)")
        continueInitialConnection()
    }
    private func continueInitialConnection() {
        guard importReady, initialClockCheckFinished, clockDifference == nil, !settingClock, !requestedInitialCount else { return }
        requestedInitialCount = true; checkRecordCount()
    }
    private func finishInitialClockCheck(message: String? = nil) {
        checkingClock = false; initialClockCheckFinished = true; initialClockTimer?.invalidate()
        if let message { clockStatus = message; note(message) }
        continueInitialConnection()
    }
    func resolveClockDifference(_ id: UUID, correct: Bool, doNotPromptAgain: Bool) {
        guard let prompt = clockDifference, prompt.id == id, meter?.identifier == prompt.meterID else { return }
        if doNotPromptAgain { clockPromptsEnabled = false }
        clockDifference = nil
        initialClockCheckFinished = true
        if correct && canSetClock { setClockFromPhone() }
        else {
            clockStatus = "Meter clock left unchanged"; note(clockStatus); continueInitialConnection()
        }
    }
    func setClockFromPhone() {
        guard let meter, let currentTime, canSetClock, !settingClock, clockDifference == nil, !checkingClock, activeOpcode == nil else { return }
        activeClockWrite = currentTime.properties.contains(.write) ? currentTime : contourClock
        guard activeClockWrite != nil else { return }
        settingClock = true; clockAwaitingVerification = false; clockWriteSent = false
        clockStatus = "Setting meter time from iOS"
        note(clockStatus)
        clockTimeout = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            self?.finishClock("Meter clock update timed out · time change not verified")
        }
        if let contourClock, activeClockWrite === contourClock, !contourClock.isNotifying {
            meter.setNotifyValue(true, for: contourClock)
        } else { sendClockWrite() }
    }
    private func sendClockWrite() {
        guard settingClock, !clockWriteSent, let meter, let activeClockWrite else { return }
        do {
            let now = Date()
            let data = activeClockWrite === contourClock ? try MeterClock.contourPayload(date: now, timezone: .current) : MeterClock.payload(date: now, timezone: .current)
            clockWriteSent = true
            note("Clock write: \(activeClockWrite.uuid) · \(data.count) bytes generated from current iOS time")
            meter.writeValue(data, for: activeClockWrite, type: .withResponse)
        } catch { finishClock(error.localizedDescription) }
    }
    private func finishClock(_ message: String) {
        clockTimeout?.invalidate(); settingClock = false; clockAwaitingVerification = false
        activeClockWrite = nil; clockWriteSent = false; clockStatus = message
        note(message); continueInitialConnection()
    }
    func checkRecordCount() { startProcedure(opcode: 4, request: RecordAccessRequest.countAll(), incremental: false) }
    func importRecords() { startProcedure(opcode: 1, request: RecordAccessRequest.reportAll(), incremental: false) }
    func importRecords(fromSequence minSequence: UInt16) {
        startProcedure(opcode: 1, request: RecordAccessRequest.reportFromSequence(minSequence), incremental: true)
    }
    private func startProcedure(opcode: UInt8, request: Data, incremental: Bool) {
        guard importReady, initialClockCheckFinished, clockDifference == nil, !settingClock, activeOpcode == nil, let meter, let control else { return }
        activeOpcode = opcode; importing = true; usedIncrementalImport = incremental
        receivedCount = 0; savedCount = 0; rejectedCount = 0
        status = opcode == 4 ? "Checking meter record count" : (incremental ? "Checking for new readings" : "Importing stored readings")
        note(status)
        // Standard report-all / report-from-sequence / count-all requests. Never delete records or modify meter settings.
        note("RACP TX: " + request.map { String(format: "%02X", $0) }.joined(separator: " "))
        meter.writeValue(request, for: control, type: .withResponse)
        importTimeout = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in
            self?.recoverConnection("Meter request timed out; saved readings retained")
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == meter else { return }
        if characteristic === activeClockWrite, settingClock {
            if let error { finishClock("Meter rejected time update: \(error.localizedDescription)") }
            else {
                clockStatus = "Time write accepted · verifying meter clock"
                clockAwaitingVerification = true
                // Allow the vendor operation to apply before reading its standard clock.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak peripheral] in
                    guard let self, let peripheral, peripheral === self.meter, self.settingClock,
                          let currentTime = self.currentTime else { return }
                    peripheral.readValue(for: currentTime)
                }
            }
            return
        }
        guard characteristic.uuid == controlID, characteristic.service?.uuid == glucoseService else { return }
        if let error {
            note("RACP write failed: \(error.localizedDescription)")
            recoverConnection("Meter request failed")
        } else { note("RACP write acknowledged") }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == meter else { return }
        if let error {
            if characteristic === currentTime, checkingClock {
                finishInitialClockCheck(message: "Could not read meter clock: \(error.localizedDescription)")
            } else { note("Read failed: \(error.localizedDescription)") }
            return
        }
        guard let data = characteristic.value else { return }
        if let field = detailFields[characteristic.uuid.uuidString], characteristic.service?.uuid == informationID || characteristic.service?.uuid == CBUUID(string: "1800") {
            let decoded: String?
            if characteristic.uuid.uuidString == "2A50" {
                decoded = PnPID.format(data)
            } else {
                decoded = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters)
            }
            if let text = decoded, !text.isEmpty {
                rawDeviceDetails[field] = text
                deviceDetails = ContourMeterIdentity.normalized(rawDeviceDetails, advertisedName: connectedName ?? peripheral.name)
                UserDefaults.standard.set(rawDeviceDetails, forKey: "meterDetails.\(peripheral.identifier.uuidString)")
                note("Device detail read: \(field)")
            }
            return
        }
        if characteristic === contourClock {
            note("Contour command response received · \(data.count) bytes")
            return
        }
        if characteristic.uuid == timeID, characteristic.service?.uuid == timeServiceID {
            // Compare wall clocks in the iPhone's current zone, independently of the import zone.
            if let date = MeterClock.date(data, timezone: .current) {
                let phoneDate = Date()
                let drift = abs(date.timeIntervalSince(phoneDate))
                if settingClock && clockAwaitingVerification {
                    if drift < 10 { timezone = .current; UserDefaults.standard.set(TimeZone.current.identifier, forKey: "meterTimezone") }
                    finishClock(drift < 10 ? "Meter time verified against iOS" : "Meter time change not verified · clock still differs from iOS")
                } else if checkingClock {
                    checkingClock = false; initialClockTimer?.invalidate()
                    clockStatus = "Meter: \(date.formatted(date: .abbreviated, time: .standard))"
                    if canSetClock, MeterClockPreferences.shouldPrompt(meterDate: date, phoneDate: phoneDate, enabled: clockPromptsEnabled, threshold: clockPromptThreshold) {
                        clockDifference = ClockDifferencePrompt(meterID: peripheral.identifier, meterDate: date, phoneDate: phoneDate)
                        note("Meter clock differs from iOS by \(Int(drift)) seconds · awaiting choice")
                    } else {
                        finishInitialClockCheck()
                    }
                } else if !settingClock { clockStatus = "Meter: \(date.formatted(date: .abbreviated, time: .standard))" }
            } else if checkingClock {
                finishInitialClockCheck(message: "Invalid meter clock response; no time change made")
            } else { note("Invalid Current Time response") }
            return
        }
        if characteristic.uuid == measurementID, characteristic.service?.uuid == glucoseService, activeOpcode == 1 || (automaticEnabled && activeOpcode == nil && initialClockCheckFinished && clockDifference == nil) {
            receivedCount += 1
            do {
                let outcome = try GlucoseParser.parseOutcome(data, meter: peripheral.identifier.uuidString, timezone: timezone)
                switch outcome {
                case .bloodGlucose(let reading):
                    guard let onReading else { throw MeasurementError.invalid("Local storage handler unavailable") }
                    try onReading(reading)
                    sessionReadingIDsBySequence[reading.sequence] = reading.id
                    savedCount += 1
                    note("Stored sequence \(reading.sequence)")
                    if let pending = pendingContextsBySequence.removeValue(forKey: reading.sequence) {
                        try onGlucoseContext?(reading.id, pending)
                    }
                case .controlSolution(let test):
                    guard let onControlSolution else { throw MeasurementError.invalid("Control solution handler unavailable") }
                    try onControlSolution(test)
                    savedCount += 1
                    note("Stored control solution sequence \(test.sequence)")
                }
            } catch { rejectedCount += 1; note("Reading rejected: \(error.localizedDescription)") }
        } else if characteristic.uuid == contextID, characteristic.service?.uuid == glucoseService {
            do {
                let parsed = try GlucoseContextParser.parse(data)
                if let readingID = sessionReadingIDsBySequence[parsed.sequence] {
                    try onGlucoseContext?(readingID, parsed)
                } else {
                    if pendingContextsBySequence.count > 100 { pendingContextsBySequence.removeAll() }
                    pendingContextsBySequence[parsed.sequence] = parsed
                }
                note("Context received for sequence \(parsed.sequence)")
            } catch {
                note("Context ignored: \(error.localizedDescription)")
            }
        } else if characteristic.uuid == controlID, characteristic.service?.uuid == glucoseService {
            note("RACP RX: " + data.map { String(format: "%02X", $0) }.joined(separator: " "))
            guard let opcode = activeOpcode else {
                note("Unsolicited RACP indication ignored; no record request is active")
                return
            }
            do {
                let response = try RecordAccessResponse.parse(data, requestOpcode: opcode)
                let wasIncremental = usedIncrementalImport
                activeOpcode = nil; importing = false; usedIncrementalImport = false; importTimeout?.invalidate()
                switch response {
                case .count(let count):
                    status = "Meter reports \(count) stored records"
                    note(status)
                    if automaticEnabled && count > 0 {
                        if let highest = highestKnownSequence?(peripheral.identifier.uuidString), highest >= 0, highest < 65535 {
                            importRecords(fromSequence: UInt16(highest + 1))
                        } else {
                            importRecords()
                        }
                        return
                    }
                case .result(let code):
                    if opcode == 1 {
                        if wasIncremental && [3, 4, 5].contains(code) {
                            note("Incremental RACP unsupported (code \(code)); falling back to full import")
                            importRecords()
                            return
                        }
                        let summary = "\(receivedCount) received · \(savedCount) stored or already present · \(rejectedCount) rejected"
                        note(summary)
                        if wasIncremental && code == 6 && receivedCount == 0 {
                            status = "No new readings since last import"
                        } else {
                            status = code == 1 ? "Import finished · \(summary)" : code == 6 ? "Meter returned no matching records · \(receivedCount) received" : "Import failed · RACP code \(code)"
                        }
                    } else {
                        status = "Record count request returned RACP code \(code)"
                    }
                }
                note(status)
            } catch { note(error.localizedDescription) }
        }
    }
    var diagnosticText: String {
        "ContourSync diagnostic v7\n\(Date().ISO8601Format())\niOS \(ProcessInfo.processInfo.operatingSystemVersionString)\n\n" + log.joined(separator: "\n")
    }
}
