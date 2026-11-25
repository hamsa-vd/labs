import Foundation
import UIKit

/// Asks the App Store, when the app opens, whether a newer Gulp is out.
///
/// Uses Apple's public lookup: it's sent the app's bundle ID and the iPhone's region, nothing
/// about the user. Any failure (offline, no reply) simply means no toast.
@MainActor
@Observable
final class UpdateCheck {
    static let shared = UpdateCheck()

    /// What the App Store has.
    struct Release: Codable, Equatable {
        var bundleId: String
        var version: String
        var minimumOsVersion: String
        var trackId: Int

        /// Opens in whichever country's App Store the user has.
        var url: URL { URL(string: "https://apps.apple.com/app/id\(trackId)")! }
    }

    private struct Cache: Codable {
        var release: Release
        var fetchedAt: Date
    }

    /// Set while there's an update to tell the user about; the toast clears it.
    private(set) var available: Release?

    @ObservationIgnored private var checking = false
    private static let cacheKey = "update.release.v1"
    private static let shownKey = "update.shownAt"
    /// A new version can take a day to reach the lookup anyway.
    private static let fetchInterval: TimeInterval = 6 * 60 * 60

    /// Shows at most once a day, so opening Gulp for every drink doesn't nag.
    func check() async {
        if let shown = UserDefaults.standard.object(forKey: Self.shownKey) as? Date,
           Calendar.current.isDateInToday(shown) { return }
        guard !checking, available == nil else { return }
        checking = true
        defer { checking = false }

        guard let release = await latest(),
              let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              Self.isNewer(release.version, than: current),
              !Self.isNewer(release.minimumOsVersion, than: UIDevice.current.systemVersion) else { return }
        available = release
    }

    func markShown() {
        UserDefaults.standard.set(Date.now, forKey: Self.shownKey)
    }

    /// The toast went away, or couldn't show this time.
    func clear() {
        available = nil
    }

    private func latest() async -> Release? {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.cacheKey),
           let cache = try? JSONDecoder().decode(Cache.self, from: data),
           abs(cache.fetchedAt.timeIntervalSinceNow) < Self.fetchInterval {
            return cache.release
        }
        guard let release = await fetch() else { return nil }
        if let data = try? JSONEncoder().encode(Cache(release: release, fetchedAt: .now)) {
            defaults.set(data, forKey: Self.cacheKey)
        }
        return release
    }

    private func fetch() async -> Release? {
        guard let bundleID = Bundle.main.bundleIdentifier,
              var url = URLComponents(string: "https://itunes.apple.com/lookup") else { return nil }
        url.queryItems = [URLQueryItem(name: "bundleId", value: bundleID)]
        // Without a country the lookup only searches the US App Store.
        if let region = Locale.current.region?.identifier, region.count == 2 {
            url.queryItems?.append(URLQueryItem(name: "country", value: region.lowercased()))
        }
        guard let address = url.url else { return nil }
        // The reply allows caching for a day, which would hide a new version that long.
        let request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)

        struct Reply: Decodable { let results: [Release] }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        return reply.results.first { $0.bundleId == bundleID }
    }

    /// Compares versions number by number, so 1.10 is newer than 1.9 and 1.0.0 is the same as 1.0.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}
