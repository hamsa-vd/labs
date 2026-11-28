import CoreLocation
import Foundation
import SwiftUI
import WeatherKit

/// Raises today's goal for hot weather and workouts.
@MainActor
enum BoostService {
    /// Re-check at most this often.
    private static let minInterval: TimeInterval = 45 * 60
    private static let weatherInterval: TimeInterval = 3 * 60 * 60
    private static let weatherTiers: [(threshold: Double, extraML: Int)] = [(35, 750), (30, 500), (26, 250)]
    private static let exerciseRate = 12
    private static let exerciseCapML = 1500

    static func refresh(store: WaterStore, allowPrompts: Bool, force: Bool = false) async {
        let s = store.settings
        guard s.weatherBoost || s.healthSync else {
            store.setBoost(nil)
            return
        }
        if !force, let b = store.todayBoost, Date.now.timeIntervalSince(b.updatedAt) < minInterval { return }

        var boost = store.todayBoost ?? DailyBoost(day: Calendar.current.startOfDay(for: .now))
        boost.updatedAt = .now

        if s.weatherBoost {
            // Today's max barely moves, so ask WeatherKit at most every 3 hours (< 8 calls a
            // day per user keeps well inside the 500,000 calls a month included with the
            // Developer Program).
            let due = boost.weatherCheckedAt.map { Date.now.timeIntervalSince($0) > weatherInterval } ?? true
            if (due || force),
               let feels = await HotDayWeather.feelsLikeMaxToday(store: store, allowPrompt: allowPrompts) {
                boost.feelsLikeC = feels
                boost.weatherML = weatherExtra(feelsLikeC: feels)
                boost.weatherCheckedAt = .now
            }
        } else {
            boost.weatherML = 0
            boost.feelsLikeC = nil
        }

        if s.healthSync {
            let minutes = await HealthService.shared.exerciseMinutesToday()
            boost.exerciseMinutes = minutes
            boost.exerciseML = exerciseExtra(minutes: minutes)
        } else {
            boost.exerciseMinutes = 0
            boost.exerciseML = 0
        }
        store.setBoost(boost)
    }

    /// Based on "feels like" (heat + humidity) max for the day.
    static func weatherExtra(feelsLikeC t: Double) -> Int {
        weatherTier(feelsLikeC: t)?.extraML ?? 0
    }

    private static func weatherTier(feelsLikeC t: Double) -> (threshold: Double, extraML: Int)? {
        weatherTiers.first { t >= $0.threshold }
    }

    static func explainWeather(_ boost: DailyBoost, feelsLikeC t: Double) -> [CalculationStep] {
        var steps = [CalculationStep("Feels like", "Today’s highest feels-like temperature is about \(HydrationCalculator.number(t)) °C.")]
        if let tier = weatherTier(feelsLikeC: t) {
            let threshold = Int(tier.threshold)
            let next = weatherTiers.last { $0.threshold > tier.threshold }
            let range = next.map { "\(threshold) to under \(Int($0.threshold)) °C" } ?? "\(threshold) °C and up"
            steps.append(.init("Hot-day tier", "That falls in the \(range) range."))
        }
        steps.append(.init("Gulp adds", Volume.format(boost.weatherML)))
        return steps
    }

    /// ~0.7 L per hour of exercise; ignores short bursts, capped at 1.5 L.
    static func exerciseExtra(minutes: Int) -> Int {
        guard minutes >= 10 else { return 0 }
        return min(HydrationCalculator.roundedTo50(exerciseVolume(minutes: minutes)), exerciseCapML)
    }

    private static func exerciseVolume(minutes: Int) -> Double {
        Double(minutes) * Double(exerciseRate)
    }

    static func explainExercise(_ boost: DailyBoost) -> [CalculationStep] {
        let ml = exerciseVolume(minutes: boost.exerciseMinutes)
        let rounded = HydrationCalculator.roundedTo50(ml)
        var steps = [
            CalculationStep("Exercise today", "\(boost.exerciseMinutes) min from Apple Health × \(exerciseRate) ml per min = \(HydrationCalculator.number(ml)) ml"),
            CalculationStep("Rounding", "To the nearest 50 ml, that’s \(Volume.format(rounded)).")
        ]
        if rounded > exerciseCapML {
            steps.append(.init("Workout cap", "The workout boost tops out at \(Volume.format(exerciseCapML))."))
        }
        steps.append(.init("Gulp adds", Volume.format(boost.exerciseML)))
        return steps
    }
}

/// Today's max "feels like" temperature from Apple WeatherKit (included with the Apple
/// Developer Program, 500,000 calls a month). Wherever it's shown, the app must also show
/// the Apple Weather attribution (`WeatherAttributionView`).
@MainActor
enum HotDayWeather {
    static func feelsLikeMaxToday(store: WaterStore, allowPrompt: Bool) async -> Double? {
        var lat = store.settings.lastLatitude
        var lon = store.settings.lastLongitude
        if allowPrompt || lat == nil, let loc = await LocationFetcher.shared.requestOnce(allowPrompt: allowPrompt) {
            // Round to ~1 km — plenty for weather, kinder to privacy.
            lat = (loc.coordinate.latitude * 100).rounded() / 100
            lon = (loc.coordinate.longitude * 100).rounded() / 100
            if lat != store.settings.lastLatitude || lon != store.settings.lastLongitude {
                store.settings.lastLatitude = lat
                store.settings.lastLongitude = lon
            }
        }
        guard let lat, let lon else { return nil }

        let cal = Calendar.current
        let start = cal.startOfDay(for: .now)
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return nil }
        do {
            let hours = try await WeatherService.shared.weather(
                for: CLLocation(latitude: lat, longitude: lon),
                including: .hourly(startDate: start, endDate: end)
            )
            return hours.forecast
                .map { $0.apparentTemperature.converted(to: .celsius).value }
                .max()
        } catch {
            return nil
        }
    }
}

/// The Apple Weather mark and legal link that WeatherKit's terms require next to weather data.
struct WeatherAttributionView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var attribution: WeatherAttribution?

    var body: some View {
        HStack(spacing: 6) {
            if let attribution {
                AsyncImage(url: colorScheme == .dark ? attribution.combinedMarkDarkURL : attribution.combinedMarkLightURL) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Text("Apple Weather").font(.caption2.weight(.semibold))
                }
                .frame(height: 11)
                .accessibilityLabel("Apple Weather")
                Link("Data sources", destination: attribution.legalPageURL)
                    .font(.caption2)
            }
        }
        .task { attribution = try? await WeatherService.shared.attribution }
    }
}

/// One-shot, reduced-accuracy location.
@MainActor
final class LocationFetcher: NSObject, CLLocationManagerDelegate {
    static let shared = LocationFetcher()

    private let manager = CLLocationManager()
    private var authContinuation: CheckedContinuation<Void, Never>?
    private var locationContinuation: CheckedContinuation<CLLocation?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
    }

    var isAuthorized: Bool {
        [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
    }

    func requestOnce(allowPrompt: Bool) async -> CLLocation? {
        if manager.authorizationStatus == .notDetermined {
            guard allowPrompt else { return nil }
            await withCheckedContinuation { c in
                authContinuation = c
                manager.requestWhenInUseAuthorization()
            }
        }
        guard isAuthorized, locationContinuation == nil else { return nil }
        return await withCheckedContinuation { c in
            locationContinuation = c
            manager.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard status != .notDetermined else { return }
            authContinuation?.resume()
            authContinuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in
            locationContinuation?.resume(returning: last)
            locationContinuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            locationContinuation?.resume(returning: nil)
            locationContinuation = nil
        }
    }
}
