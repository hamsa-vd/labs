import Foundation

enum AppGroup {
    static let id = "group.com.hamsa.gulp"
}

struct DrinkEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var amountML: Int
    var source: Source = .app

    enum Source: String, Codable {
        case app, siri, reminder, widget, watch
    }
}

enum BiologicalSex: String, Codable, CaseIterable, Identifiable {
    case female, male, other
    var id: String { rawValue }
    var label: String {
        switch self {
        case .female: "Female"
        case .male: "Male"
        case .other: "Prefer not to say"
        }
    }
}

enum ActivityLevel: String, Codable, CaseIterable, Identifiable {
    case sedentary, light, active, athlete
    var id: String { rawValue }
    var label: String {
        switch self {
        case .sedentary: "Mostly sitting"
        case .light: "Lightly active"
        case .active: "Active (daily workouts)"
        case .athlete: "Very active / athlete"
        }
    }
    /// Extra water for sweat loss, in ml.
    var extraML: Double {
        switch self {
        case .sedentary: 0
        case .light: 300
        case .active: 600
        case .athlete: 1000
        }
    }
}

enum Climate: String, Codable, CaseIterable, Identifiable {
    case cool, temperate, hot
    var id: String { rawValue }
    var label: String {
        switch self {
        case .cool: "Cool"
        case .temperate: "Mild"
        case .hot: "Hot / humid"
        }
    }
    var extraML: Double {
        switch self {
        case .cool: -100
        case .temperate: 0
        case .hot: 500
        }
    }
}

struct UserProfile: Codable, Equatable {
    var heightCm: Double = 170
    var weightKg: Double = 70
    var age: Int = 30
    var sex: BiologicalSex = .other
    var activity: ActivityLevel = .light
    var climate: Climate = .temperate
    var isPregnantOrNursing = false
}

struct ReminderSettings: Codable, Equatable {
    var enabled = true
    var showLiveActivity = true
    var intervalHours = 3
    /// Hour of day (0–23) reminders begin.
    var startHour = 8
    /// Hour of day (0–23) after which no reminder is sent.
    var endHour = 22
    /// Skip reminders right after a drink, add catch-up nudges, go easy before bed.
    var smart = true
    /// Let Workers AI (via the Gulp server) write the reminder messages. Off until the user
    /// agrees in the consent prompt (App Review guideline 5.1.2(i): third-party AI).
    var aiMessages = false
}

/// Light, dark, or whatever the iPhone is set to.
enum Appearance: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }
    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

struct AppSettings: Codable, Equatable {
    /// Amount logged when the user says "Record Water" to Siri.
    var siriDefaultML = 1000
    var quickAddOptions = [250, 500, 750]
    var profile: UserProfile?
    /// When set, overrides the calculated goal.
    var manualGoalML: Int?
    /// When set, the top of the healthy range on a normal day, instead of the suggested one.
    /// Hot days and workouts add to it just as they add to the goal.
    var manualLimitML: Int?
    var reminders = ReminderSettings()
    var hasOnboarded = false
    /// Write drinks to Apple Health and read workouts.
    var healthSync = false
    /// Raise the goal on hot days using local weather.
    var weatherBoost = false
    /// Last known rough location (2 decimals ≈ 1 km) so background refresh can fetch weather.
    var lastLatitude: Double?
    var lastLongitude: Double?
    /// Little sound effects when you play with the whale and bubbles or log a drink.
    var sounds = true
    /// Sounds switched off one by one in Settings › Sounds (by file name).
    var mutedSounds: Set<String> = []
    /// Taps and buzzes to go with them.
    var haptics = true
    var appearance = Appearance.system

    init() {}

    // Tolerant decoding so new fields never wipe old settings.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        siriDefaultML = try c.decodeIfPresent(Int.self, forKey: .siriDefaultML) ?? d.siriDefaultML
        quickAddOptions = try c.decodeIfPresent([Int].self, forKey: .quickAddOptions) ?? d.quickAddOptions
        profile = try c.decodeIfPresent(UserProfile.self, forKey: .profile)
        manualGoalML = try c.decodeIfPresent(Int.self, forKey: .manualGoalML)
        manualLimitML = try c.decodeIfPresent(Int.self, forKey: .manualLimitML)
        reminders = (try? c.decodeIfPresent(ReminderSettings.self, forKey: .reminders)) ?? d.reminders
        hasOnboarded = try c.decodeIfPresent(Bool.self, forKey: .hasOnboarded) ?? false
        healthSync = try c.decodeIfPresent(Bool.self, forKey: .healthSync) ?? false
        weatherBoost = try c.decodeIfPresent(Bool.self, forKey: .weatherBoost) ?? false
        lastLatitude = try c.decodeIfPresent(Double.self, forKey: .lastLatitude)
        lastLongitude = try c.decodeIfPresent(Double.self, forKey: .lastLongitude)
        sounds = try c.decodeIfPresent(Bool.self, forKey: .sounds) ?? d.sounds
        mutedSounds = try c.decodeIfPresent(Set<String>.self, forKey: .mutedSounds) ?? d.mutedSounds
        haptics = try c.decodeIfPresent(Bool.self, forKey: .haptics) ?? d.haptics
        appearance = (try? c.decodeIfPresent(Appearance.self, forKey: .appearance)) ?? d.appearance
    }
}

extension ReminderSettings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ReminderSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        showLiveActivity = try c.decodeIfPresent(Bool.self, forKey: .showLiveActivity) ?? d.showLiveActivity
        intervalHours = try c.decodeIfPresent(Int.self, forKey: .intervalHours) ?? d.intervalHours
        startHour = try c.decodeIfPresent(Int.self, forKey: .startHour) ?? d.startHour
        endHour = try c.decodeIfPresent(Int.self, forKey: .endHour) ?? d.endHour
        smart = try c.decodeIfPresent(Bool.self, forKey: .smart) ?? d.smart
        aiMessages = try c.decodeIfPresent(Bool.self, forKey: .aiMessages) ?? d.aiMessages
    }
}

/// Extra water added to today's goal from live data. Resets every day.
struct DailyBoost: Codable, Equatable {
    var day: Date
    var weatherML = 0
    var feelsLikeC: Double?
    var exerciseML = 0
    var exerciseMinutes = 0
    var updatedAt: Date = .now
    /// Last WeatherKit call. Optional so older saved boosts still decode.
    var weatherCheckedAt: Date?

    var totalML: Int { weatherML + exerciseML }
}
