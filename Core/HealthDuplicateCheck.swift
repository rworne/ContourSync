import Foundation

public struct HealthGlucoseCandidate: Sendable {
    public let date: Date
    public let mgdL: Double
    public let isFromThisApp: Bool
    public let syncIdentifier: String?
    public let syncVersion: Int
    public init(date: Date, mgdL: Double, isFromThisApp: Bool, syncIdentifier: String? = nil, syncVersion: Int = 0) {
        self.date = date; self.mgdL = mgdL; self.isFromThisApp = isFromThisApp
        self.syncIdentifier = syncIdentifier; self.syncVersion = syncVersion
    }
}
public enum HealthTransferResult: Equatable { case written, alreadyCurrent, existingSample, noLongerPending }

@MainActor public protocol GlucoseHealthGateway {
    func glucoseCandidates(for reading: GlucoseReading) async throws -> [HealthGlucoseCandidate]
    func saveGlucose(_ reading: GlucoseReading) async throws
}

public enum HealthDuplicateCheck {
    public static let timeTolerance: TimeInterval = 1
    public static let glucoseTolerance = 0.5
    public static func syncIdentifier(_ reading: GlucoseReading) -> String { "ContourSync:\(reading.id)" }
    public static func matches(_ candidate: HealthGlucoseCandidate, reading: GlucoseReading) -> Bool {
        candidate.mgdL.isFinite && abs(candidate.date.timeIntervalSince(reading.date)) <= timeTolerance && abs(candidate.mgdL - reading.mgdL) <= glucoseTolerance + 1e-9
    }
    @MainActor public static func transfer(_ reading: GlucoseReading, using gateway: GlucoseHealthGateway, stillPending: () throws -> Bool = { true }) async throws -> HealthTransferResult {
        // A failed query must never be treated as an empty result.
        let candidates = try await gateway.glucoseCandidates(for: reading)
        guard try stillPending() else { return .noLongerPending }
        let matching = candidates.filter { matches($0, reading: reading) }
        let identifier = syncIdentifier(reading)
        if matching.contains(where: { !$0.isFromThisApp || $0.syncIdentifier != identifier }) { return .existingSample }
        if matching.contains(where: { $0.isFromThisApp && $0.syncIdentifier == identifier && $0.syncVersion >= reading.version }) { return .alreadyCurrent }
        // An older sample from this app is replaced by HealthKit's existing identifier/version mechanism.
        try await gateway.saveGlucose(reading)
        return .written
    }
}
