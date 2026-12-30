import XCTest
import SQLite3
@testable import ContourCore

final class ContourCoreTests: XCTestCase {
    let zone = TimeZone(secondsFromGMT: 0)!
    // 2024-06-15 12:30:00, concentration 120 * 10^-5 kg/L = 120 mg/dL.
    var packet: [UInt8] { [2, 42, 0, 0xE8, 7, 6, 15, 12, 30, 0, 120, 0xB0, 0x11] }
    func testMassUnitsAndTime() throws {
        let r = try GlucoseParser.parse(Data(packet), meter: "meter", timezone: zone)
        XCTAssertEqual(r.mgdL, 120, accuracy: 0.0001)
        XCTAssertEqual(r.sequence, 42)
        XCTAssertEqual(ISO8601DateFormatter().string(from: r.date), "2024-06-15T12:30:00Z")
    }
    func testMolarUnitsAndSignedOffset() throws {
        var p = packet; p[0] = 7
        p.insert(contentsOf: [0xC4, 0xFF], at: 10) // -60 minutes
        p[12] = 0x37; p[13] = 0xD0 // 55 * 10^-3 mol/L
        let r = try GlucoseParser.parse(Data(p), meter: "m", timezone: zone)
        XCTAssertEqual(r.mgdL, 0.055 * 18015.588, accuracy: 0.0001)
        XCTAssertEqual(ISO8601DateFormatter().string(from: r.date), "2024-06-15T11:30:00Z")
    }
    func testRejectTruncatedAndInvalidPackets() {
        for count in 0..<packet.count {
            XCTAssertThrowsError(try GlucoseParser.parse(Data(packet.prefix(count)), meter: "m", timezone: zone))
        }
        var p = packet; p[5] = 13
        XCTAssertThrowsError(try GlucoseParser.parse(Data(p), meter: "m", timezone: zone))
        p = packet; p[12] = 0x1A // control solution
        XCTAssertThrowsError(try GlucoseParser.parse(Data(p), meter: "m", timezone: zone))
        for raw: UInt16 in [0x07FE, 0x07FF, 0x0800, 0x0801, 0x0802] {
            p = packet; p[10] = UInt8(raw & 255); p[11] = UInt8(raw >> 8)
            XCTAssertThrowsError(try GlucoseParser.parse(Data(p), meter: "m", timezone: zone))
        }
        p = packet; p[0] |= 8; p += [1, 0]
        XCTAssertThrowsError(try GlucoseParser.parse(Data(p), meter: "m", timezone: zone))
    }
    func testUnavailableSampleLocationAndControlSolutionExclusion() throws {
        for location: UInt8 in [1, 2, 3, 15] {
            var p = packet; p[12] = location << 4 | 1
            let reading = try GlucoseParser.parse(Data(p), meter: "meter", timezone: zone)
            XCTAssertEqual(reading.mgdL, 120, accuracy: 0.0001)
        }
        for field: UInt8 in [0x41, 0xFA, 0x1A, 0x01, 0x51, 0xF0, 0xFB] {
            var p = packet; p[12] = field
            XCTAssertThrowsError(try GlucoseParser.parse(Data(p), meter: "meter", timezone: zone))
        }
    }
    func testRecordCountAndResponseMatching() throws {
        XCTAssertEqual(try RecordAccessResponse.parse(Data([5, 0, 4, 0]), requestOpcode: 4), .count(4))
        XCTAssertEqual(try RecordAccessResponse.parse(Data([5, 0, 1, 2]), requestOpcode: 4), .count(513))
        XCTAssertEqual(try RecordAccessResponse.parse(Data([6, 0, 1, 6]), requestOpcode: 1), .result(6))
        XCTAssertEqual(try RecordAccessResponse.parse(Data([6, 0, 1, 1]), requestOpcode: 1), .result(1))
        XCTAssertThrowsError(try RecordAccessResponse.parse(Data([6, 0, 1, 6]), requestOpcode: 4))
        XCTAssertThrowsError(try RecordAccessResponse.parse(Data([5, 0, 4, 0]), requestOpcode: 1))
        XCTAssertThrowsError(try RecordAccessResponse.parse(Data([5, 0, 4]), requestOpcode: 4))
        XCTAssertThrowsError(try RecordAccessResponse.parse(Data([6, 1, 1, 1]), requestOpcode: 1))
    }
    func testAnnotationsVersionsDeletionAndRestore() throws {
        let store = try ReadingStore(path: ":memory:")
        let reading = try GlucoseParser.parse(Data(packet), meter: "m", timezone: zone)
        try store.insert(reading); try store.markSynced(reading.id)
        var annotations = ReadingAnnotations()
        annotations.meal = .beforeMeal; annotations.fasting = .fasting
        annotations.notes = "Breakfast; \"quoted\" note"; annotations.place = "Home"
        annotations.latitude = 34.1; annotations.longitude = -118.2; annotations.locationCapturedAt = Date(timeIntervalSince1970: 1700000000)
        try store.updateAnnotations(reading.id, annotations: annotations)
        try store.markSynced(reading.id, version: 1) // An older in-flight save must not mark this edit synced.
        let edited = try XCTUnwrap(store.readings().first)
        XCTAssertEqual(edited.annotations, annotations); XCTAssertEqual(edited.version, 2); XCTAssertFalse(edited.synced)
        XCTAssertFalse(try store.insert(reading))
        XCTAssertEqual(try store.readings().first?.annotations, annotations)
        try store.markSynced(reading.id, version: 2)
        try store.delete(reading.id); XCTAssertTrue(try store.readings().isEmpty)
        XCTAssertFalse(try store.insert(reading)); XCTAssertTrue(try store.readings().isEmpty)
        try store.restoreDeleted()
        let restored = try XCTUnwrap(store.readings().first)
        XCTAssertEqual(restored.annotations, annotations); XCTAssertTrue(restored.synced); XCTAssertEqual(restored.version, 2)
    }
    func testOriginalDatabaseMigrationPreservesReadings() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE readings (id TEXT PRIMARY KEY, meter TEXT NOT NULL, sequence INTEGER NOT NULL, timestamp REAL NOT NULL, mgdl REAL NOT NULL, timezone TEXT NOT NULL, synced INTEGER NOT NULL DEFAULT 0)", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO readings VALUES ('m:42:1718454600', 'm', 42, 1718454600, 120, 'GMT', 1)", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let store = try ReadingStore(path: path)
        let migrated = try XCTUnwrap(store.readings().first)
        XCTAssertEqual(migrated.mgdL, 120); XCTAssertTrue(migrated.synced)
        XCTAssertEqual(migrated.annotations, ReadingAnnotations()); XCTAssertEqual(migrated.version, 1)
    }
    func testMeterClockUsesIOSWallTimeAndWeekday() throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-06-16T02:30:45Z"))
        let local = try XCTUnwrap(TimeZone(secondsFromGMT: -7 * 3600))
        let data = MeterClock.payload(date: date, timezone: local)
        XCTAssertEqual(Array(data), [0xE8, 7, 6, 15, 19, 30, 45, 6, 0, 2])
        XCTAssertEqual(MeterClock.date(data, timezone: local), date)
        XCTAssertNil(MeterClock.date(Data([1, 2]), timezone: local))
        var invalid = Array(data); invalid[2] = 13
        XCTAssertNil(MeterClock.date(Data(invalid), timezone: local))
    }
    func testLegacyAnnotationsStillDecode() throws {
        let legacy = Data(#"{"meal":"Before meal","fasting":"Fasting","notes":"Existing note","place":"Home"}"#.utf8)
        let annotations = try JSONDecoder().decode(ReadingAnnotations.self, from: legacy)
        XCTAssertEqual(annotations.notes, "Existing note"); XCTAssertEqual(annotations.meal, .beforeMeal)
        XCTAssertNil(annotations.activity); XCTAssertNil(annotations.foodMeal); XCTAssertNil(annotations.medication)
        XCTAssertNil(annotations.foodPhotoFilename); XCTAssertNil(annotations.approximateLocation)
    }
    func testExtendedAnnotationsPersistWithUnits() throws {
        let store = try ReadingStore(path: ":memory:")
        let reading = try GlucoseParser.parse(Data(packet), meter: "m", timezone: zone)
        try store.insert(reading)
        var annotations = ReadingAnnotations()
        var activity = ActivityDetails(); activity.description = "Walking"; activity.durationMinutes = 25.5; activity.intensity = .moderate
        annotations.activity = activity
        var meal = MealDetails(); meal.description = "Lunch"; meal.carbUnit = .breadUnits; meal.carbohydrateAmount = 2; meal.otherCarbsGrams = 7.5
        annotations.foodMeal = meal
        var medication = MedicationDetails(); medication.description = "User-entered medication"; medication.insulinKind = .bolus
        annotations.medication = medication
        annotations.foodPhotoFilename = "photo.jpg"; annotations.locationCategory = .gym; annotations.approximateLocation = "Downtown, City"
        try store.updateAnnotations(reading.id, annotations: annotations)
        let saved = try XCTUnwrap(store.readings().first)
        XCTAssertEqual(saved.annotations, annotations)
        XCTAssertEqual(saved.annotations.foodMeal?.carbUnit, .breadUnits)
        XCTAssertEqual(saved.annotations.foodMeal?.otherCarbsGrams, 7.5)
    }
    func testDescriptionLimitsAndInvalidAmounts() throws {
        let long = String(repeating: "🍽️", count: 101)
        XCTAssertEqual(AnnotationValidation.limited(long).count, 100)
        var annotations = ReadingAnnotations()
        var activity = ActivityDetails(); activity.description = long; annotations.activity = activity
        XCTAssertThrowsError(try AnnotationValidation.validate(annotations))
        activity.description = AnnotationValidation.limited(long); activity.durationMinutes = -1; annotations.activity = activity
        XCTAssertThrowsError(try AnnotationValidation.validate(annotations))
        activity.durationMinutes = 0; annotations.activity = activity
        XCTAssertNoThrow(try AnnotationValidation.validate(annotations))
        var meal = MealDetails(); meal.carbohydrateAmount = 2; annotations.foodMeal = meal
        XCTAssertThrowsError(try AnnotationValidation.validate(annotations))
        meal.carbUnit = .carbChoice; meal.otherCarbsGrams = .infinity; annotations.foodMeal = meal
        XCTAssertThrowsError(try AnnotationValidation.validate(annotations))
        meal.otherCarbsGrams = 3; annotations.foodMeal = meal
        XCTAssertNoThrow(try AnnotationValidation.validate(annotations))
        var medication = MedicationDetails(); medication.description = String(repeating: "a", count: 101); annotations.medication = medication
        XCTAssertThrowsError(try AnnotationValidation.validate(annotations))
    }
    func testApproximateAreaUsesOnlyAreaComponents() {
        XCTAssertEqual(ApproximateArea.label(neighborhood: " Downtown ", city: "City", region: "CA", postalCode: "90000", country: "US"), "Downtown, City, CA, 90000, US")
        XCTAssertEqual(ApproximateArea.label(neighborhood: "City", city: "City", region: nil, postalCode: nil, country: "US"), "City, US")
        XCTAssertEqual(ApproximateArea.label(neighborhood: nil, city: nil, region: nil, postalCode: nil, country: nil), "")
    }
    func testContourClockPayloadMatchesCapturedRequests() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let formatter = ISO8601DateFormatter()
        let first = try XCTUnwrap(formatter.date(from: "2026-12-21T03:20:30Z"))
        XCTAssertEqual(Array(try MeterClock.contourPayload(date: first, timezone: zone)), [0x44, 0xEA, 7, 12, 21, 3, 20, 30, 0x20, 0xFE, 0, 0])
        let second = try XCTUnwrap(formatter.date(from: "2026-12-21T03:20:45Z"))
        XCTAssertEqual(Array(try MeterClock.contourPayload(date: second, timezone: zone)), [0x44, 0xEA, 7, 12, 21, 3, 20, 45, 0x20, 0xFE, 0, 0])
        let summer = try XCTUnwrap(formatter.date(from: "2026-07-01T03:20:30Z"))
        XCTAssertThrowsError(try MeterClock.contourPayload(date: summer, timezone: zone))
        let halfHour = try XCTUnwrap(TimeZone(secondsFromGMT: 330 * 60))
        let offset = Array(try MeterClock.contourPayload(date: first, timezone: halfHour))
        XCTAssertEqual(Array(offset[8...9]), [0x4A, 1])
    }
    func testClockPromptThresholdBothDirectionsAndSuppression() {
        let now = Date(timeIntervalSince1970: 1700000000)
        XCTAssertFalse(MeterClockPreferences.shouldPrompt(meterDate: now.addingTimeInterval(119), phoneDate: now, enabled: true, threshold: 120))
        XCTAssertTrue(MeterClockPreferences.shouldPrompt(meterDate: now.addingTimeInterval(120), phoneDate: now, enabled: true, threshold: 120))
        XCTAssertTrue(MeterClockPreferences.shouldPrompt(meterDate: now.addingTimeInterval(-120), phoneDate: now, enabled: true, threshold: 120))
        XCTAssertFalse(MeterClockPreferences.shouldPrompt(meterDate: now.addingTimeInterval(7200), phoneDate: now, enabled: false, threshold: 120))
        XCTAssertFalse(MeterClockPreferences.shouldPrompt(meterDate: now.addingTimeInterval(240), phoneDate: now, enabled: true, threshold: 300))
    }
    func testClockPromptPreferencesPersistPerMeterAndCanBeReenabled() throws {
        let suite = "ContourSyncTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = MeterClockPreferences(defaults: defaults, meterID: "first")
        XCTAssertTrue(first.promptsEnabled); XCTAssertEqual(first.threshold, 120)
        first.promptsEnabled = false; first.threshold = 300
        let restored = MeterClockPreferences(defaults: defaults, meterID: "first")
        XCTAssertFalse(restored.promptsEnabled); XCTAssertEqual(restored.threshold, 300)
        let second = MeterClockPreferences(defaults: defaults, meterID: "second")
        XCTAssertTrue(second.promptsEnabled); XCTAssertEqual(second.threshold, 120)
        restored.promptsEnabled = true
        XCTAssertTrue(first.promptsEnabled)
        first.threshold = -1
        XCTAssertEqual(first.threshold, 120)
    }
    func testContourIdentityMapsAllKnownHardwareVersions() {
        for (hardware, expectedModel) in ["7902H": "Contour Next Gen", "7901H": "Contour Next Gen", "7802H": "Contour Next One", "7801H": "Contour Next One"] {
            let raw = ["model": hardware, "manufacturer": "AscensiaDiabetesCare", "firmware": "0400", "software": "0213"]
            let result = ContourMeterIdentity.normalized(raw)
            XCTAssertEqual(result["name"], "CONTOUR™"); XCTAssertEqual(result["model"], expectedModel)
            XCTAssertEqual(result["hardware"], hardware)
            XCTAssertEqual(result["firmware"], "0400"); XCTAssertEqual(result["software"], "0213")
            XCTAssertEqual(raw["model"], hardware)
        }
    }
    func testContourIdentityUsesKnownAdvertisingWithoutGuessingUnknownModels() {
        let result = ContourMeterIdentity.normalized([:], advertisedName: "Contour7902H0000001")
        XCTAssertEqual(result["hardware"], "7902H"); XCTAssertEqual(result["model"], "Contour Next Gen")
        XCTAssertEqual(ContourMeterIdentity.normalized(["hardware": "7801H"])["model"], "Contour Next One")
        let unknown = ["name": "Other meter", "model": "9999H", "hardware": "v2"]
        XCTAssertEqual(ContourMeterIdentity.normalized(unknown, advertisedName: "Other7902Hdevice"), unknown)
        XCTAssertTrue(ContourMeterIdentity.normalized([:], advertisedName: "Contour7902Hunexpected").isEmpty)
    }
    func testHealthMetadataUpdateQueuesOnceWithStableIdentifier() throws {
        let store = try ReadingStore(path: ":memory:")
        let reading = try GlucoseParser.parse(Data(packet), meter: "m", timezone: zone)
        try store.insert(reading); try store.markSynced(reading.id)
        let pending = GlucoseReading(meter: "m", sequence: 43, date: reading.date.addingTimeInterval(-60), mgdL: 121, timezone: zone.identifier)
        try store.insert(pending) // May represent an interrupted save with no local success marker.
        XCTAssertEqual(try store.queueHealthMetadataV2Update(), 2)
        XCTAssertEqual(try store.readings().first(where: { $0.id == pending.id })?.version, 2)
        let queued = try XCTUnwrap(store.readings().first)
        XCTAssertEqual(queued.id, reading.id); XCTAssertEqual(queued.date, reading.date)
        XCTAssertEqual(queued.mgdL, reading.mgdL); XCTAssertEqual(queued.version, 2); XCTAssertFalse(queued.synced)
        try store.markSynced(reading.id, version: 1)
        XCTAssertFalse(try XCTUnwrap(store.readings().first).synced)
        XCTAssertEqual(try store.queueHealthMetadataV2Update(), 0)
        try store.markSynced(reading.id, version: 2)
        XCTAssertEqual(try store.queueHealthMetadataV2Update(), 0)
        XCTAssertTrue(try XCTUnwrap(store.readings().first).synced)
        XCTAssertEqual(try store.readings().first?.version, 2)
    }
    func testHealthDuplicateMatchingTimeAndUnitRoundingBounds() throws {
        let r = try GlucoseParser.parse(Data(packet), meter: "m", timezone: zone)
        XCTAssertTrue(HealthDuplicateCheck.matches(.init(date: r.date.addingTimeInterval(1), mgdL: 120.5, isFromThisApp: false), reading: r))
        XCTAssertTrue(HealthDuplicateCheck.matches(.init(date: r.date.addingTimeInterval(-1), mgdL: 119.5, isFromThisApp: false), reading: r))
        XCTAssertFalse(HealthDuplicateCheck.matches(.init(date: r.date.addingTimeInterval(1.01), mgdL: 120, isFromThisApp: false), reading: r))
        XCTAssertFalse(HealthDuplicateCheck.matches(.init(date: r.date, mgdL: 120.51, isFromThisApp: false), reading: r))
        XCTAssertFalse(HealthDuplicateCheck.matches(.init(date: r.date, mgdL: .nan, isFromThisApp: false), reading: r))
    }
    @MainActor func testExistingExternalHealthSampleIsNeverWrittenOrChanged() async throws {
        let r = try GlucoseParser.parse(Data(packet), meter: "m", timezone: zone)
        let gateway = TestHealthGateway()
        gateway.candidates = [.init(date: r.date, mgdL: 200, isFromThisApp: false), .init(date: r.date, mgdL: r.mgdL, isFromThisApp: false)]
        let result = try await HealthDuplicateCheck.transfer(r, using: gateway)
        XCTAssertEqual(result, .existingSample); XCTAssertEqual(gateway.events, ["query"])
        gateway.events = []
        gateway.candidates = [.init(date: r.date, mgdL: r.mgdL, isFromThisApp: true, syncIdentifier: "old-import-identity", syncVersion: 1)]
        let oldIdentity = try await HealthDuplicateCheck.transfer(r, using: gateway)
        XCTAssertEqual(oldIdentity, .existingSample); XCTAssertEqual(gateway.events, ["query"])
    }
    @MainActor func testHealthQueryFailureNeverFallsThroughToSave() async throws {
        let r = try GlucoseParser.parse(Data(packet), meter: "m", timezone: zone)
        let gateway = TestHealthGateway(); gateway.readError = MeasurementError.invalid("Health query failed")
        do { _ = try await HealthDuplicateCheck.transfer(r, using: gateway); XCTFail("Expected query failure") } catch {}
        XCTAssertEqual(gateway.events, ["query"])
    }
    @MainActor func testHealthWritesOnlyAbsentReadingsAndUpdatesOwnOlderVersion() async throws {
        var r = try GlucoseParser.parse(Data(packet), meter: "m", timezone: zone)
        let gateway = TestHealthGateway()
        let new = try await HealthDuplicateCheck.transfer(r, using: gateway)
        XCTAssertEqual(new, .written); XCTAssertEqual(gateway.events, ["query", "save"])
        r.version = 2; gateway.events = []
        gateway.candidates = [.init(date: r.date, mgdL: r.mgdL, isFromThisApp: true, syncIdentifier: HealthDuplicateCheck.syncIdentifier(r), syncVersion: 1)]
        let update = try await HealthDuplicateCheck.transfer(r, using: gateway)
        XCTAssertEqual(update, .written); XCTAssertEqual(gateway.events, ["query", "save"])
        gateway.events = []
        gateway.candidates = [.init(date: r.date, mgdL: r.mgdL, isFromThisApp: true, syncIdentifier: HealthDuplicateCheck.syncIdentifier(r), syncVersion: 2)]
        let current = try await HealthDuplicateCheck.transfer(r, using: gateway)
        XCTAssertEqual(current, .alreadyCurrent); XCTAssertEqual(gateway.events, ["query"])
    }
    @MainActor func testHealthReadingDeletedOrEditedDuringQueryIsNotWritten() async throws {
        let r = try GlucoseParser.parse(Data(packet), meter: "m", timezone: zone)
        let gateway = TestHealthGateway()
        let result = try await HealthDuplicateCheck.transfer(r, using: gateway, stillPending: { false })
        XCTAssertEqual(result, .noLongerPending); XCTAssertEqual(gateway.events, ["query"])
    }
    func testExistingHealthMarkerPersistsAcrossAnnotationsAndRestore() throws {
        let store = try ReadingStore(path: ":memory:")
        let r = try GlucoseParser.parse(Data(packet), meter: "m", timezone: zone)
        try store.insert(r); try store.markExistingInHealth(r.id, version: 1)
        var annotations = ReadingAnnotations(); annotations.notes = "Local note; keep the external Health sample unchanged"
        try store.updateAnnotations(r.id, annotations: annotations)
        var saved = try XCTUnwrap(store.readings().first)
        XCTAssertTrue(saved.synced); XCTAssertTrue(saved.existingHealthSample); XCTAssertEqual(saved.version, 2)
        try store.delete(r.id); try store.restoreDeleted()
        saved = try XCTUnwrap(store.readings().first)
        XCTAssertTrue(saved.existingHealthSample); XCTAssertEqual(saved.annotations, annotations)
    }
    func testPersistenceDeduplicationAndSync() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("readings.sqlite").path
        let r = try GlucoseParser.parse(Data(packet), meter: "meter", timezone: zone)
        do {
            let store = try ReadingStore(path: path)
            XCTAssertTrue(try store.insert(r)); XCTAssertFalse(try store.insert(r))
            try store.markSynced(r.id)
        }
        let reopened = try ReadingStore(path: path)
        XCTAssertEqual(try reopened.readings().count, 1)
        XCTAssertTrue(try XCTUnwrap(reopened.readings().first).synced)
        XCTAssertFalse(try reopened.insert(r))
        XCTAssertTrue(try XCTUnwrap(reopened.readings().first).synced)
    }
    func testGlucoseZonesAndGraphBandsBoundaries() {
        XCTAssertEqual(GlucoseRanges.zone(for: 69.9), .hypoglycemic)
        XCTAssertEqual(GlucoseRanges.zone(for: 70), .normal)
        XCTAssertEqual(GlucoseRanges.zone(for: 139.9), .normal)
        XCTAssertEqual(GlucoseRanges.zone(for: 140), .elevated)

        XCTAssertEqual(GlucoseRanges.graphBand(for: 69.9), .hypoglycemic)
        XCTAssertEqual(GlucoseRanges.graphBand(for: 70), .normal)
        XCTAssertEqual(GlucoseRanges.graphBand(for: 99.9), .normal)
        XCTAssertEqual(GlucoseRanges.graphBand(for: 100), .highNormal)
        XCTAssertEqual(GlucoseRanges.graphBand(for: 139.9), .highNormal)
        XCTAssertEqual(GlucoseRanges.graphBand(for: 140), .hyperglycemic)
    }
    func testLatestReadingTodayAndRangeFiltering() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-22T18:00:00Z"))
        let morning = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-22T08:00:00Z"))
        let afternoon = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-22T14:00:00Z"))
        let yesterday = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-21T22:00:00Z"))
        let tenDaysAgo = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-12T10:00:00Z"))

        let rMorning = GlucoseReading(meter: "m", sequence: 1, date: morning, mgdL: 65, timezone: zone.identifier)
        let rAfternoon = GlucoseReading(meter: "m", sequence: 2, date: afternoon, mgdL: 115, timezone: zone.identifier)
        let rYesterday = GlucoseReading(meter: "m", sequence: 3, date: yesterday, mgdL: 160, timezone: zone.identifier)
        let rOld = GlucoseReading(meter: "m", sequence: 4, date: tenDaysAgo, mgdL: 90, timezone: zone.identifier)
        let all = [rMorning, rAfternoon, rYesterday, rOld]

        XCTAssertEqual(GlucoseAnalytics.latestReadingToday(from: all, now: now, calendar: calendar)?.id, rAfternoon.id)
        XCTAssertNil(GlucoseAnalytics.latestReadingToday(from: [rYesterday, rOld], now: now, calendar: calendar))

        let daily = GlucoseAnalytics.filter(all, range: .daily, now: now, calendar: calendar)
        XCTAssertEqual(daily.map(\.id), [rMorning.id, rAfternoon.id])

        let sevenDay = GlucoseAnalytics.filter(all, range: .sevenDay, now: now, calendar: calendar)
        XCTAssertEqual(sevenDay.map(\.id), [rYesterday.id, rMorning.id, rAfternoon.id])

        let allSorted = GlucoseAnalytics.filter(all, range: GraphRange.all, now: now, calendar: calendar)
        XCTAssertEqual(allSorted.map(\.id), [rOld.id, rYesterday.id, rMorning.id, rAfternoon.id])

        let summary = GlucoseAnalytics.summarize(GlucoseAnalytics.filter(all, range: AveragesRange.seven, now: now, calendar: calendar))
        XCTAssertEqual(summary.hypoglycemicCount, 1)
        XCTAssertEqual(summary.normalCount, 1)
        XCTAssertEqual(summary.elevatedCount, 1)
        XCTAssertEqual(summary.totalCount, 3)
        XCTAssertEqual(try XCTUnwrap(summary.averageMgdL), (65 + 115 + 160) / 3.0, accuracy: 0.0001)

        let empty = GlucoseAnalytics.summarize([])
        XCTAssertEqual(empty.totalCount, 0)
        XCTAssertNil(empty.averageMgdL)

        let widths = GlucoseAnalytics.segmentWidths(counts: [0, 3, 1], totalWidth: 200, minWidth: 30)
        XCTAssertEqual(widths.reduce(0, +), 200, accuracy: 0.0001)
        XCTAssertEqual(widths[0], 30, accuracy: 0.0001)
        XCTAssertGreaterThan(widths[1], widths[2])
    }
    func testPnPIDFormatting() {
        XCTAssertEqual(
            PnPID.format(Data([0x01, 0x34, 0x12, 0x78, 0x56, 0x02, 0x01])),
            "Bluetooth SIG · VID 0x1234 · PID 0x5678 · v0102"
        )
        XCTAssertEqual(
            PnPID.format(Data([0x02, 0xEF, 0xBE, 0x01, 0x00, 0x10, 0x00])),
            "USB-IF · VID 0xBEEF · PID 0x0001 · v0010"
        )
        XCTAssertNil(PnPID.format(Data([0x01, 0x02, 0x03])))
    }
    func testGlucoseContextParserDecodesMealAndFastingAndValidatesLength() throws {
        // Meal-only flag (0x02), seq 42 (0x2A, 0x00), preprandial (1)
        let pre = try GlucoseContextParser.parse(Data([0x02, 0x2A, 0x00, 0x01]))
        XCTAssertEqual(pre.sequence, 42)
        XCTAssertEqual(pre.meal, .beforeMeal)
        XCTAssertEqual(pre.fasting, .unspecified)

        // Postprandial (2) + carb (0x01) + tester/health (0x04)
        let post = try GlucoseContextParser.parse(Data([0x07, 0x05, 0x01, 0x01, 0x00, 0x00, 0x02, 0x10]))
        XCTAssertEqual(post.sequence, 261)
        XCTAssertEqual(post.meal, .afterMeal)
        XCTAssertEqual(post.fasting, .unspecified)

        // Fasting (3)
        let fasting = try GlucoseContextParser.parse(Data([0x02, 0x07, 0x00, 0x03]))
        XCTAssertEqual(fasting.meal, .unspecified)
        XCTAssertEqual(fasting.fasting, .fasting)

        // Invalid truncated/trailing payloads
        XCTAssertThrowsError(try GlucoseContextParser.parse(Data([0x02, 0x01])))
        XCTAssertThrowsError(try GlucoseContextParser.parse(Data([0x02, 0x01, 0x00])))
        XCTAssertThrowsError(try GlucoseContextParser.parse(Data([0x02, 0x01, 0x00, 0x01, 0xFF])))
    }
    func testRecordAccessRequestsEncodeIncrementalSequence() {
        XCTAssertEqual(Array(RecordAccessRequest.countAll()), [0x04, 0x01])
        XCTAssertEqual(Array(RecordAccessRequest.reportAll()), [0x01, 0x01])
        XCTAssertEqual(Array(RecordAccessRequest.reportFromSequence(0x012A)), [0x01, 0x03, 0x01, 0x2A, 0x01])
    }
    func testControlSolutionStorageKeepsLatestTenAndTracksHighestSequence() throws {
        var csPacket = packet
        csPacket[12] = 0x41 // control solution location
        let outcome = try GlucoseParser.parseOutcome(Data(csPacket), meter: "m", timezone: zone)
        guard case .controlSolution(let sample) = outcome else {
            return XCTFail("Expected control solution outcome")
        }
        XCTAssertEqual(sample.mgdL, 120, accuracy: 0.0001)
        // Legacy parse() still excludes control solution readings.
        XCTAssertThrowsError(try GlucoseParser.parse(Data(csPacket), meter: "m", timezone: zone))

        let store = try ReadingStore(path: ":memory:")
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for seq in 1...12 {
            let cs = ControlSolutionReading(meter: "m", sequence: seq, date: base.addingTimeInterval(Double(seq) * 60), mgdL: 100 + Double(seq), timezone: zone.identifier)
            XCTAssertTrue(try store.insertControlSolution(cs))
        }
        let stored = try store.controlSolutions()
        XCTAssertEqual(stored.count, 10)
        XCTAssertEqual(stored.first?.sequence, 12)
        XCTAssertEqual(stored.last?.sequence, 3)
        XCTAssertTrue(try store.readings().isEmpty)
        XCTAssertEqual(try store.highestSequence(for: "m"), 12)
        XCTAssertNil(try store.highestSequence(for: "other"))
    }
    func testApplyMealContextPreservesUserAnnotations() throws {
        let store = try ReadingStore(path: ":memory:")
        let r = try GlucoseParser.parse(Data(packet), meter: "m", timezone: zone)
        try store.insert(r)
        XCTAssertTrue(try store.applyMealContextIfUnspecified(r.id, meal: .afterMeal, fasting: .unspecified))
        XCTAssertEqual(try store.readings().first?.annotations.meal, .afterMeal)
        // Does not overwrite already-specified meal timing, while filling unspecified fasting.
        XCTAssertTrue(try store.applyMealContextIfUnspecified(r.id, meal: .beforeMeal, fasting: .fasting))
        let updated = try XCTUnwrap(store.readings().first)
        XCTAssertEqual(updated.annotations.meal, .afterMeal)
        XCTAssertEqual(updated.annotations.fasting, .fasting)
        // No-op when nothing changes.
        XCTAssertFalse(try store.applyMealContextIfUnspecified(r.id, meal: .beforeMeal, fasting: .notFasting))
    }
}

@MainActor private final class TestHealthGateway: GlucoseHealthGateway {
    var candidates: [HealthGlucoseCandidate] = []
    var events: [String] = []
    var readError: Error?
    func glucoseCandidates(for reading: GlucoseReading) async throws -> [HealthGlucoseCandidate] {
        events.append("query")
        if let readError { throw readError }
        return candidates
    }
    func saveGlucose(_ reading: GlucoseReading) async throws { events.append("save") }
}
