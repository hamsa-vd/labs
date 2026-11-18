import Foundation

/// Client for the Gulp Cloudflare Worker (gulp.the-dev.uk).
///
/// The Worker calls Cloudflare Workers AI and only does one narrow job — write
/// reminder messages — so the endpoint can't be used as a general-purpose AI proxy.
/// It stops for the day before Workers AI's free allowance runs out.
enum GulpServer {
    static var host: String? { infoValue("GulpAPIHost") }
    static var token: String? { infoValue("GulpAPIToken") }
    static var isConfigured: Bool { host != nil && token != nil }
    static var websiteURL: URL { URL(string: "https://\(host ?? "gulp.the-dev.uk")")! }

    struct CopyRequest: Encodable {
        var weekday: String
        var times: [String]
        var status: String
        var progressPercent: Int
        var goalLiters: Double
        /// Whether today's hot-day boost applies. Not the temperature itself: WeatherKit
        /// data isn't passed on to other services.
        var hotDay: Bool
        // No exercise minutes: they come from HealthKit, and HealthKit data is never
        // shared with a third party (Workers AI).
        var streakDays: Int
    }

    struct Message: Codable, Equatable {
        var title: String
        var body: String
    }

    enum ServerError: LocalizedError {
        case notConfigured, http(Int, String)
        var errorDescription: String? {
            switch self {
            case .notConfigured: "The Gulp server isn't set up in this build."
            case .http(let code, let msg): "Server error \(code): \(msg)"
            }
        }
    }

    static func reminderCopy(_ request: CopyRequest) async throws -> [Message] {
        guard let host, let token else { throw ServerError.notConfigured }
        var req = URLRequest(url: URL(string: "https://\(host)/api/reminder-copy")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder().encode(request)

        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw ServerError.http(code, String(data: data, encoding: .utf8)?.prefix(200).description ?? "")
        }
        struct Reply: Decodable { let messages: [Message] }
        return try JSONDecoder().decode(Reply.self, from: data).messages
    }

    private static func infoValue(_ key: String) -> String? {
        guard let v = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = v.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed.hasPrefix("$(") ? nil : trimmed
    }
}

/// Caches today's AI-written reminder messages and decides when to refresh them.
@MainActor
enum AIReminderCopy {
    struct Cache: Codable {
        var day: Date
        var status: String
        var messages: [GulpServer.Message]
        var fetchedAt: Date
        var fetchesToday: Int
    }

    private static let key = "aiCopy.v1"
    private static let maxFetchesPerDay = 8
    private static let minGap: TimeInterval = 90 * 60

    private(set) static var lastError: String?

    static var cache: Cache? {
        get {
            guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(Cache.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: key)
            }
        }
    }

    /// Today's messages, if we have any.
    static var todaysMessages: [GulpServer.Message]? {
        guard let c = cache, Calendar.current.isDateInToday(c.day), !c.messages.isEmpty else { return nil }
        return c.messages
    }

    static func refreshIfNeeded(store: WaterStore, force: Bool = false) async {
        let r = store.settings.reminders
        guard r.enabled, r.aiMessages, GulpServer.isConfigured else { return }

        let status = ReminderScheduler.status(store: store)
        let existing = cache.flatMap { Calendar.current.isDateInToday($0.day) ? $0 : nil }
        if !force, let c = existing {
            if c.status == status.rawValue { return }
            if Date.now.timeIntervalSince(c.fetchedAt) < minGap || c.fetchesToday >= maxFetchesPerDay { return }
        }

        let cal = Calendar.current
        let times = ReminderScheduler.slots(for: r, on: .now, calendar: cal)
            .filter { $0 > .now }
            .map { $0.formatted(date: .omitted, time: .shortened) }
        let request = GulpServer.CopyRequest(
            weekday: Date.now.formatted(.dateTime.weekday(.wide)),
            times: times.isEmpty ? ["later today"] : times,
            status: status.rawValue,
            progressPercent: Int((store.todayProgress * 100).rounded()),
            goalLiters: Double(store.dailyGoalML) / 1000,
            hotDay: (store.todayBoost?.weatherML ?? 0) > 0,
            streakDays: store.streak
        )
        do {
            let messages = try await GulpServer.reminderCopy(request)
                .filter { $0.body.contains("{amount}") && $0.body.count <= 160 && $0.title.count <= 50 }
            guard !messages.isEmpty else { return }
            cache = Cache(day: cal.startOfDay(for: .now), status: status.rawValue, messages: messages,
                          fetchedAt: .now, fetchesToday: (existing?.fetchesToday ?? 0) + 1)
            lastError = nil
            ReminderScheduler.shared.reschedule(store: store)
        } catch {
            lastError = error.localizedDescription
        }
    }
}
