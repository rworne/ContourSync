import Foundation
import Combine
import HealthKit
import ContourCore

@MainActor final class AppModel: ObservableObject {
    let bluetooth = MeterConnection()
    @Published var readings: [GlucoseReading] = []
    @Published var controlSolutions: [ControlSolutionReading] = []
    @Published var error: String?
    @Published var healthStatus = "Health sync is off"
    @Published var syncing = false
    private var store: ReadingStore?
    private let health = HKHealthStore()
    private let glucose = HKQuantityType(.bloodGlucose)

    init() {
        do {
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            var excluded = directory
            var values = URLResourceValues(); values.isExcludedFromBackup = true; try excluded.setResourceValues(values)
            store = try ReadingStore(path: directory.appendingPathComponent("readings.sqlite").path)
            if let count = try store?.queueHealthMetadataV2Update(), count > 0 {
                healthStatus = "\(count) readings queued for updated Health metadata"
            }
            try refresh()
        } catch { self.error = "Local storage unavailable: \(error.localizedDescription)" }
        bluetooth.onReading = { [weak self] reading in
            guard let self, let store = self.store else { throw MeasurementError.invalid("Local storage unavailable") }
            try store.insert(reading); try self.refresh(); self.scheduleHealthSync()
        }
        bluetooth.onControlSolution = { [weak self] test in
            guard let self, let store = self.store else { throw MeasurementError.invalid("Local storage unavailable") }
            try store.insertControlSolution(test)
            try self.refresh()
        }
        bluetooth.onGlucoseContext = { [weak self] readingID, context in
            guard let self, let store = self.store else { return }
            if try store.applyMealContextIfUnspecified(readingID, meal: context.meal, fasting: context.fasting) {
                try self.refresh()
                self.scheduleHealthSync()
            }
        }
        bluetooth.highestKnownSequence = { [weak self] meterID in
            try? self?.store?.highestSequence(for: meterID)
        }
    }
    private func refresh() throws {
        readings = try store?.readings() ?? []
        controlSolutions = try store?.controlSolutions(limit: 10) ?? []
    }
    @Published private(set) var healthEnabled = UserDefaults.standard.object(forKey: "automaticHealthSyncEnabled") as? Bool ?? true
    @Published private(set) var authorizingHealth = false
    private var healthReady = false
    private var healthTask: Task<Void, Never>?

    func setHealthEnabled(_ enabled: Bool) async {
        healthEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "automaticHealthSyncEnabled")
        if enabled { await prepareHealthSync() }
        else {
            healthTask?.cancel(); healthReady = false; healthStatus = "Health sync is off"
        }
    }
    func prepareHealthSync() async {
        guard healthEnabled, !authorizingHealth else { return }
        guard HKHealthStore.isHealthDataAvailable() else { healthStatus = "Apple Health is unavailable on this device"; return }
        if !healthReady {
            authorizingHealth = true; defer { authorizingHealth = false }
            do {
                try await health.requestAuthorization(toShare: [glucose], read: [glucose])
                guard healthEnabled else { return }
                guard health.authorizationStatus(for: glucose) == .sharingAuthorized else {
                    healthStatus = "Allow Blood Glucose read and write access in Health settings"; return
                }
                // HealthKit intentionally does not disclose whether read access was granted.
                healthReady = true
            } catch { healthStatus = "Health setup failed: \(error.localizedDescription)"; return }
        }
        scheduleHealthSync()
    }
    func addManualReading(mgdL: Double, date: Date, annotations: ReadingAnnotations) throws {
        guard let store else { throw MeasurementError.invalid("Local storage unavailable") }
        guard mgdL.isFinite, mgdL > 0, mgdL <= 1000 else {
            throw MeasurementError.invalid("Enter a valid glucose value between 1 and 1000 mg/dL")
        }
        guard date <= Date().addingTimeInterval(300) else {
            throw MeasurementError.invalid("Reading time cannot be in the future")
        }
        try AnnotationValidation.validate(annotations)
        let sequence = Int(date.timeIntervalSince1970.truncatingRemainder(dividingBy: 1_000_000))
        let reading = GlucoseReading(
            meter: "manual",
            sequence: sequence,
            date: date,
            mgdL: mgdL,
            timezone: TimeZone.current.identifier,
            annotations: annotations
        )
        guard try store.insert(reading) else {
            throw MeasurementError.invalid("A manual reading already exists for that timestamp")
        }
        try refresh()
        scheduleHealthSync()
    }
    func update(_ reading: GlucoseReading, annotations: ReadingAnnotations) throws {
        guard let store else { throw MeasurementError.invalid("Local storage unavailable") }
        try store.updateAnnotations(reading.id, annotations: annotations); try refresh(); scheduleHealthSync()
    }
    func delete(_ reading: GlucoseReading) {
        do { try store?.delete(reading.id); try refresh() } catch { self.error = error.localizedDescription }
    }
    func restoreDeleted() {
        do { try store?.restoreDeleted(); try refresh(); scheduleHealthSync() } catch { self.error = error.localizedDescription }
    }
    func syncHealth() async {
        await prepareHealthSync()
        await healthTask?.value
    }
    private func scheduleHealthSync() {
        guard healthEnabled, healthReady, healthTask == nil else { return }
        healthTask = Task { [weak self] in await self?.drainHealthQueue() }
    }
    private func drainHealthQueue() async {
        syncing = true
        defer { syncing = false; healthTask = nil }
        var attempted = Set<String>()
        var written = 0; var skipped = 0; var failures = 0
        while healthEnabled && !Task.isCancelled {
            let pending: [GlucoseReading]
            do {
                pending = try store?.readings().filter { !$0.synced && !attempted.contains("\($0.id):\($0.version)") } ?? []
            } catch { self.error = error.localizedDescription; break }
            guard !pending.isEmpty else { break }
            for reading in pending {
                guard healthEnabled && !Task.isCancelled else { break }
                attempted.insert("\(reading.id):\(reading.version)")
                do {
                    let result = try await HealthDuplicateCheck.transfer(reading, using: self) { [weak self] in
                        guard let self, self.healthEnabled, !Task.isCancelled,
                              let latest = try self.store?.readings().first(where: { $0.id == reading.id }) else { return false }
                        return latest.version == reading.version && !latest.synced
                    }
                    switch result {
                    case .written, .alreadyCurrent:
                        try store?.markSynced(reading.id, version: reading.version)
                        if result == .written { written += 1 } else { skipped += 1 }
                        bluetooth.note(result == .written ? "Health write accepted after duplicate check" : "Health sample already current · no write")
                    case .existingSample:
                        try store?.markExistingInHealth(reading.id, version: reading.version); skipped += 1
                        bluetooth.note("Matching Health sample exists · original preserved · write skipped")
                    case .noLongerPending: break
                    }
                } catch {
                    failures += 1; bluetooth.note("Health query/write failed; reading left pending: \(error.localizedDescription)")
                }
            }
            do { try refresh() } catch { self.error = error.localizedDescription }
        }
        if healthEnabled {
            healthStatus = "Health: \(written) saved · \(skipped) already present" + (failures > 0 ? " · \(failures) pending after errors" : "")
        }
    }
    func glucoseCandidates(for reading: GlucoseReading) async throws -> [HealthGlucoseCandidate] {
        let span = HealthDuplicateCheck.timeTolerance + 0.001
        let predicate = HKQuery.predicateForSamples(withStart: reading.date.addingTimeInterval(-span), end: reading.date.addingTimeInterval(span), options: .strictStartDate)
        let samples: [HKQuantitySample] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: glucose, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else if let samples = samples as? [HKQuantitySample] { continuation.resume(returning: samples) }
                else { continuation.resume(throwing: MeasurementError.invalid("Health returned an unexpected glucose query result")) }
            }
            health.execute(query)
        }
        return samples.map { sample in
            HealthGlucoseCandidate(date: sample.startDate, mgdL: sample.quantity.doubleValue(for: HKUnit(from: "mg/dL")), isFromThisApp: sample.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier, syncIdentifier: sample.metadata?[HKMetadataKeySyncIdentifier] as? String, syncVersion: (sample.metadata?[HKMetadataKeySyncVersion] as? NSNumber)?.intValue ?? 0)
        }
    }
    func saveGlucose(_ r: GlucoseReading) async throws {
        guard healthEnabled, !Task.isCancelled else { throw CancellationError() }
        let isManual = r.meter == "manual"
        var metadata: [String: Any] = [HKMetadataKeySyncIdentifier: HealthDuplicateCheck.syncIdentifier(r), HKMetadataKeySyncVersion: r.version, HKMetadataKeyTimeZone: r.timezone, HKMetadataKeyWasUserEntered: isManual, "originalUnit": "mg/dL"]
        switch r.annotations.meal {
        case .beforeMeal: metadata[HKMetadataKeyBloodGlucoseMealTime] = HKBloodGlucoseMealTime.preprandial.rawValue
        case .afterMeal: metadata[HKMetadataKeyBloodGlucoseMealTime] = HKBloodGlucoseMealTime.postprandial.rawValue
        case .unspecified: break
        }
        let prefix = (Bundle.main.bundleIdentifier ?? "com.contoursync.app") + "."
        if r.annotations.fasting != .unspecified { metadata[prefix + "fasting"] = r.annotations.fasting == .fasting }
        if !r.annotations.notes.isEmpty { metadata[prefix + "notes"] = r.annotations.notes }
        if !r.annotations.place.isEmpty { metadata[prefix + "place"] = r.annotations.place }
        if let latitude = r.annotations.latitude, let longitude = r.annotations.longitude, let captured = r.annotations.locationCapturedAt {
            metadata[prefix + "latitude"] = latitude; metadata[prefix + "longitude"] = longitude
            metadata[prefix + "locationCapturedAt"] = captured.ISO8601Format()
        }
        if let activity = r.annotations.activity { metadata[prefix + "activity"] = String(decoding: try JSONEncoder().encode(activity), as: UTF8.self) }
        if let meal = r.annotations.foodMeal { metadata[prefix + "meal"] = String(decoding: try JSONEncoder().encode(meal), as: UTF8.self) }
        if let medication = r.annotations.medication { metadata[prefix + "medication"] = String(decoding: try JSONEncoder().encode(medication), as: UTF8.self) }
        if let category = r.annotations.locationCategory { metadata[prefix + "locationCategory"] = category.rawValue }
        if let area = r.annotations.approximateLocation { metadata[prefix + "approximateLocation"] = area }
        if let captured = r.annotations.locationCapturedAt { metadata[prefix + "locationCapturedAt"] = captured.ISO8601Format() }
        let device: HKDevice?
        if isManual {
            device = nil
        } else {
            let details = bluetooth.details(for: r.meter)
            device = HKDevice(name: details["name"], manufacturer: details["manufacturer"], model: details["model"], hardwareVersion: details["hardware"], firmwareVersion: details["firmware"], softwareVersion: details["software"], localIdentifier: r.meter, udiDeviceIdentifier: nil)
        }
        let sample = HKQuantitySample(type: glucose, quantity: HKQuantity(unit: HKUnit(from: "mg/dL"), doubleValue: r.mgdL), start: r.date, end: r.date, device: device, metadata: metadata)
        try await health.save(sample)
    }
}

extension AppModel: GlucoseHealthGateway {}
