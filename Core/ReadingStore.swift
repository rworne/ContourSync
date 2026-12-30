import Foundation
import SQLite3

public final class ReadingStore {
    private var db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    public init(path: String) throws {
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw MeasurementError.invalid("Cannot open reading database") }
        do {
            try execute("PRAGMA journal_mode=WAL")
            try execute("CREATE TABLE IF NOT EXISTS readings (id TEXT PRIMARY KEY, meter TEXT NOT NULL, sequence INTEGER NOT NULL, timestamp REAL NOT NULL, mgdl REAL NOT NULL, timezone TEXT NOT NULL, synced INTEGER NOT NULL DEFAULT 0)")
            // Additive migration preserves existing imported readings and Health sync markers.
            let columns = try prepare("PRAGMA table_info(readings)")
            var names = Set<String>()
            while sqlite3_step(columns) == SQLITE_ROW { names.insert(String(cString: sqlite3_column_text(columns, 1))) }
            sqlite3_finalize(columns)
            if !names.contains("annotations") { try execute("ALTER TABLE readings ADD COLUMN annotations TEXT NOT NULL DEFAULT '{}'") }
            if !names.contains("version") { try execute("ALTER TABLE readings ADD COLUMN version INTEGER NOT NULL DEFAULT 1") }
            if !names.contains("health_existing") { try execute("ALTER TABLE readings ADD COLUMN health_existing INTEGER NOT NULL DEFAULT 0") }
            if !names.contains("deleted") { try execute("ALTER TABLE readings ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0") }
            try execute("CREATE TABLE IF NOT EXISTS control_solutions (id TEXT PRIMARY KEY, meter TEXT NOT NULL, sequence INTEGER NOT NULL, timestamp REAL NOT NULL, mgdl REAL NOT NULL, timezone TEXT NOT NULL)")
        } catch { sqlite3_close(db); db = nil; throw error }
    }
    deinit { sqlite3_close(db) }
    private func check(_ result: Int32) throws {
        guard result == SQLITE_OK || result == SQLITE_DONE else { throw MeasurementError.invalid(String(cString: sqlite3_errmsg(db))) }
    }
    private func execute(_ sql: String) throws { try check(sqlite3_exec(db, sql, nil, nil, nil)) }
    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?; try check(sqlite3_prepare_v2(db, sql, -1, &statement, nil))
        guard let statement else { throw MeasurementError.invalid("Cannot prepare database statement") }; return statement
    }
    private func bind(_ text: String, to s: OpaquePointer, at index: Int32) throws {
        try check(sqlite3_bind_text(s, index, text, -1, transient))
    }
    @discardableResult public func insert(_ r: GlucoseReading) throws -> Bool {
        let s = try prepare("INSERT OR IGNORE INTO readings (id, meter, sequence, timestamp, mgdl, timezone, synced) VALUES (?, ?, ?, ?, ?, ?, 0)"); defer { sqlite3_finalize(s) }
        try bind(r.id, to: s, at: 1); try bind(r.meter, to: s, at: 2)
        try check(sqlite3_bind_int(s, 3, Int32(r.sequence))); try check(sqlite3_bind_double(s, 4, r.date.timeIntervalSince1970))
        try check(sqlite3_bind_double(s, 5, r.mgdL)); try bind(r.timezone, to: s, at: 6)
        try check(sqlite3_step(s)); return sqlite3_changes(db) > 0
    }
    public func readings() throws -> [GlucoseReading] {
        let s = try prepare("SELECT meter, sequence, timestamp, mgdl, timezone, synced, annotations, version, health_existing FROM readings WHERE deleted=0 ORDER BY timestamp DESC, sequence DESC"); defer { sqlite3_finalize(s) }
        var result: [GlucoseReading] = []
        while true {
            let status = sqlite3_step(s); if status == SQLITE_DONE { break }; guard status == SQLITE_ROW else { try check(status); break }
            let json = String(cString: sqlite3_column_text(s, 6))
            let annotations = json == "{}" ? ReadingAnnotations() : try JSONDecoder().decode(ReadingAnnotations.self, from: Data(json.utf8))
            result.append(GlucoseReading(meter: String(cString: sqlite3_column_text(s, 0)), sequence: Int(sqlite3_column_int(s, 1)), date: Date(timeIntervalSince1970: sqlite3_column_double(s, 2)), mgdL: sqlite3_column_double(s, 3), timezone: String(cString: sqlite3_column_text(s, 4)), synced: sqlite3_column_int(s, 5) != 0, annotations: annotations, version: Int(sqlite3_column_int(s, 7)), existingHealthSample: sqlite3_column_int(s, 8) != 0))
        }; return result
    }
    public func markSynced(_ id: String, version: Int = 1) throws {
        let s = try prepare("UPDATE readings SET synced=1, health_existing=0 WHERE id=? AND version=?"); defer { sqlite3_finalize(s) }
        try bind(id, to: s, at: 1); try check(sqlite3_bind_int(s, 2, Int32(version))); try check(sqlite3_step(s))
    }
    public func markExistingInHealth(_ id: String, version: Int) throws {
        let s = try prepare("UPDATE readings SET synced=1, health_existing=1 WHERE id=? AND version=?")
        defer { sqlite3_finalize(s) }
        try bind(id, to: s, at: 1); try check(sqlite3_bind_int(s, 2, Int32(version))); try check(sqlite3_step(s))
    }
    public func updateAnnotations(_ id: String, annotations: ReadingAnnotations) throws {
        try AnnotationValidation.validate(annotations)
        let json = String(decoding: try JSONEncoder().encode(annotations), as: UTF8.self)
        let s = try prepare("UPDATE readings SET annotations=?, version=version+1, synced=CASE WHEN health_existing=1 THEN 1 ELSE 0 END WHERE id=? AND deleted=0")
        defer { sqlite3_finalize(s) }
        try bind(json, to: s, at: 1); try bind(id, to: s, at: 2); try check(sqlite3_step(s))
    }
    public func delete(_ id: String) throws {
        let s = try prepare("UPDATE readings SET deleted=1 WHERE id=?")
        defer { sqlite3_finalize(s) }
        try bind(id, to: s, at: 1); try check(sqlite3_step(s))
    }
    /// Queue existing Health samples once for the new provenance metadata, keeping stable sample IDs.
    @discardableResult public func queueHealthMetadataV2Update() throws -> Int {
        try execute("CREATE TABLE IF NOT EXISTS app_migrations (name TEXT PRIMARY KEY)")
        try execute("BEGIN IMMEDIATE")
        do {
            let query = try prepare("SELECT 1 FROM app_migrations WHERE name='health-metadata-v2'")
            let status = sqlite3_step(query)
            sqlite3_finalize(query)
            if status == SQLITE_ROW { try execute("COMMIT"); return 0 }
            guard status == SQLITE_DONE else { throw MeasurementError.invalid("Could not read Health metadata migration state") }
            // Include pending rows: a previous Health save may have succeeded before its local marker was committed.
            try execute("UPDATE readings SET version=version+1, synced=0")
            let count = Int(sqlite3_changes(db))
            try execute("INSERT INTO app_migrations (name) VALUES ('health-metadata-v2')")
            try execute("COMMIT")
            return count
        } catch { try? execute("ROLLBACK"); throw error }
    }
    public func restoreDeleted() throws { try execute("UPDATE readings SET deleted=0 WHERE deleted=1") }

    public func highestSequence(for meter: String) throws -> Int? {
        let s = try prepare("SELECT MAX(seq) FROM (SELECT sequence AS seq FROM readings WHERE meter=? UNION ALL SELECT sequence AS seq FROM control_solutions WHERE meter=?)")
        defer { sqlite3_finalize(s) }
        try bind(meter, to: s, at: 1)
        try bind(meter, to: s, at: 2)
        let status = sqlite3_step(s)
        guard status == SQLITE_ROW else { try check(status); return nil }
        guard sqlite3_column_type(s, 0) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int(s, 0))
    }

    /// Applies meter-reported meal/fasting context only to fields the user has not already set.
    @discardableResult public func applyMealContextIfUnspecified(_ id: String, meal: MealTiming, fasting: FastingStatus) throws -> Bool {
        guard meal != .unspecified || fasting != .unspecified else { return false }
        let s = try prepare("SELECT annotations FROM readings WHERE id=? AND deleted=0")
        defer { sqlite3_finalize(s) }
        try bind(id, to: s, at: 1)
        let status = sqlite3_step(s)
        guard status == SQLITE_ROW else {
            if status != SQLITE_DONE { try check(status) }
            return false
        }
        let json = String(cString: sqlite3_column_text(s, 0))
        var annotations = json == "{}" ? ReadingAnnotations() : try JSONDecoder().decode(ReadingAnnotations.self, from: Data(json.utf8))
        var changed = false
        if annotations.meal == .unspecified && meal != .unspecified {
            annotations.meal = meal
            changed = true
        }
        if annotations.fasting == .unspecified && fasting != .unspecified {
            annotations.fasting = fasting
            changed = true
        }
        guard changed else { return false }
        try updateAnnotations(id, annotations: annotations)
        return true
    }

    /// Stores a control solution test separately from blood glucose and keeps only the latest 10.
    @discardableResult public func insertControlSolution(_ r: ControlSolutionReading, keepLatest limit: Int = 10) throws -> Bool {
        let s = try prepare("INSERT OR IGNORE INTO control_solutions (id, meter, sequence, timestamp, mgdl, timezone) VALUES (?, ?, ?, ?, ?, ?)")
        defer { sqlite3_finalize(s) }
        try bind(r.id, to: s, at: 1)
        try bind(r.meter, to: s, at: 2)
        try check(sqlite3_bind_int(s, 3, Int32(r.sequence)))
        try check(sqlite3_bind_double(s, 4, r.date.timeIntervalSince1970))
        try check(sqlite3_bind_double(s, 5, r.mgdL))
        try bind(r.timezone, to: s, at: 6)
        try check(sqlite3_step(s))
        let inserted = sqlite3_changes(db) > 0
        let prune = try prepare("DELETE FROM control_solutions WHERE id NOT IN (SELECT id FROM control_solutions ORDER BY timestamp DESC, sequence DESC LIMIT ?)")
        defer { sqlite3_finalize(prune) }
        try check(sqlite3_bind_int(prune, 1, Int32(max(1, limit))))
        try check(sqlite3_step(prune))
        return inserted
    }

    public func controlSolutions(limit: Int = 10) throws -> [ControlSolutionReading] {
        let s = try prepare("SELECT meter, sequence, timestamp, mgdl, timezone FROM control_solutions ORDER BY timestamp DESC, sequence DESC LIMIT ?")
        defer { sqlite3_finalize(s) }
        try check(sqlite3_bind_int(s, 1, Int32(max(1, limit))))
        var result: [ControlSolutionReading] = []
        while true {
            let status = sqlite3_step(s)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else { try check(status); break }
            result.append(ControlSolutionReading(
                meter: String(cString: sqlite3_column_text(s, 0)),
                sequence: Int(sqlite3_column_int(s, 1)),
                date: Date(timeIntervalSince1970: sqlite3_column_double(s, 2)),
                mgdL: sqlite3_column_double(s, 3),
                timezone: String(cString: sqlite3_column_text(s, 4))
            ))
        }
        return result
    }
}
