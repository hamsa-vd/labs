import Foundation
import HealthKit

/// Writes drinks to Apple Health and reads workouts / body measurements.
@MainActor
final class HealthService {
    static let shared = HealthService()

    private let health = HKHealthStore()
    private let water = HKQuantityType(.dietaryWater)
    private let exercise = HKQuantityType(.appleExerciseTime)
    private let bodyMass = HKQuantityType(.bodyMass)
    private let height = HKQuantityType(.height)

    /// Drinks already written, so widget/Watch drinks can be caught up later.
    private let syncedKey = "health.synced.v1"
    private var synced: Set<UUID> {
        get { Set((UserDefaults.standard.array(forKey: syncedKey) as? [String] ?? []).compactMap(UUID.init)) }
        set { UserDefaults.standard.set(newValue.map(\.uuidString).suffix(2000).map { $0 }, forKey: syncedKey) }
    }

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await health.requestAuthorization(toShare: [water], read: [exercise, bodyMass, height])
            return true
        } catch {
            return false
        }
    }

    func save(_ entry: DrinkEntry) async {
        guard isAvailable, health.authorizationStatus(for: water) == .sharingAuthorized else { return }
        let sample = HKQuantitySample(
            type: water,
            quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: Double(entry.amountML)),
            start: entry.date,
            end: entry.date,
            metadata: [
                // Same sync identifier + higher version = Health replaces the old sample on edit.
                HKMetadataKeySyncIdentifier: entry.id.uuidString,
                HKMetadataKeySyncVersion: NSNumber(value: Int(Date.now.timeIntervalSince1970)),
            ]
        )
        do {
            try await health.save(sample)
            synced.insert(entry.id)
        } catch {
            // Health is best-effort; the drink is safe in Gulp either way.
        }
    }

    func delete(_ entry: DrinkEntry) async {
        guard isAvailable, health.authorizationStatus(for: water) == .sharingAuthorized else { return }
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier,
                                                    allowedValues: [entry.id.uuidString])
        _ = try? await health.deleteObjects(of: water, predicate: predicate)
        synced.remove(entry.id)
    }

    /// Writes any drinks logged from the widget or Watch that Health hasn't seen yet.
    func syncPending(_ entries: [DrinkEntry]) async {
        let done = synced
        for entry in entries where !done.contains(entry.id) {
            await save(entry)
        }
    }

    func exerciseMinutesToday() async -> Int {
        guard isAvailable else { return 0 }
        let start = Calendar.current.startOfDay(for: .now)
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: exercise,
                                       predicate: HKQuery.predicateForSamples(withStart: start, end: .now)),
            options: .cumulativeSum
        )
        let minutes = try? await descriptor.result(for: health)?.sumQuantity()?.doubleValue(for: .minute())
        return Int(minutes ?? 0)
    }

    /// Most recent height (cm) and weight (kg) from Health, if any.
    func latestBody() async -> (heightCm: Double?, weightKg: Double?) {
        async let h = latest(height, unit: .meterUnit(with: .centi))
        async let w = latest(bodyMass, unit: .gramUnit(with: .kilo))
        return await (h, w)
    }

    private func latest(_ type: HKQuantityType, unit: HKUnit) async -> Double? {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )
        return try? await descriptor.result(for: health).first?.quantity.doubleValue(for: unit)
    }
}
