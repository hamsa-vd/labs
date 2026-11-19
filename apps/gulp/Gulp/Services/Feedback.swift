import AVFoundation
import CoreHaptics
import SwiftUI
import UserNotifications

/// Gulp's little sound effects. They're made by `tools/make_sounds.py`, so they're ours to ship.
///
/// They play through an `.ambient` audio session: the silent switch mutes them, and music or
/// podcasts carry on underneath instead of stopping. Settings › Sounds turns them off.
@MainActor
enum Sound: String, CaseIterable {
    case bubbleWobble = "bubble-wobble"
    case bubblePop = "bubble-pop"
    case bubbleSplit = "bubble-split"
    case whaleWiggle = "whale-wiggle"
    case whaleTurn = "whale-turn"
    case gulp
    case ungulp
    case goal
    case whaleCall = "whale-call"

    /// How loud each one plays, so the frequent ones stay in the background.
    private var volume: Float {
        switch self {
        case .bubbleWobble: 0.35
        case .bubblePop, .bubbleSplit: 0.5
        case .whaleWiggle: 0.45
        default: 0.6
        }
    }

    /// Sounds that repeat quickly (tapping bubbles) vary their pitch a touch, so they don't sound canned.
    private var varies: Bool { self == .bubbleWobble || self == .bubblePop || self == .whaleWiggle }

    /// How Settings › Sounds lists them.
    static let groups: [(title: String, sounds: [Sound], footer: String?)] = [
        ("Bubbles", [.bubbleWobble, .bubblePop, .bubbleSplit], nil),
        ("Whale", [.whaleWiggle, .whaleTurn], nil),
        ("Drinks", [.gulp, .ungulp, .goal], nil),
        ("Reminders", [.whaleCall], "Switched off, reminders use your iPhone's usual notification sound."),
    ]

    var title: String {
        switch self {
        case .bubbleWobble: "Tap"
        case .bubblePop: "Pop"
        case .bubbleSplit: "Split"
        case .whaleWiggle: "Wiggle"
        case .whaleTurn: "Turn to say hi"
        case .gulp: "Gulp"
        case .ungulp: "Ungulp"
        case .goal: "Goal reached"
        case .whaleCall: "Reminder"
        }
    }

    var detail: String {
        switch self {
        case .bubbleWobble: "A drip into a full glass"
        case .bubblePop: "A wet pop after three quick taps"
        case .bubbleSplit: "A finger swished through water"
        case .whaleWiggle: "A belly full of water, sloshing"
        case .whaleTurn: "Clears its blowhole after three taps"
        case .gulp: "A proper gulp when you log a drink"
        case .ungulp: "A spit take when you take one back"
        case .goal: "The whale blows it all out"
        case .whaleCall: "The whale blows bubbles to call you over"
        }
    }

    /// On if sounds are on and this one hasn't been switched off by itself.
    var isOn: Bool {
        let s = WaterStore.shared.settings
        return s.sounds && !s.mutedSounds.contains(rawValue)
    }

    func play() {
        guard isOn else { return }
        SoundPlayer.shared.play(self, volume: volume, varies: varies)
    }

    /// Loads every sound and sets up audio ahead of time, so the first one plays without a hitch.
    static func preload() {
        SoundPlayer.shared.preload()
    }

    /// What a reminder notification plays: the whale's call, or the usual iOS sound if that's off.
    static var reminder: UNNotificationSound {
        whaleCall.isOn ? UNNotificationSound(named: UNNotificationSoundName(whaleCall.rawValue + ".caf")) : .default
    }

    /// Plays it from Settings, even if it's switched off, so you can hear what you're choosing.
    func preview() {
        SoundPlayer.shared.play(self, volume: volume, varies: false)
    }
}

@MainActor
private final class SoundPlayer {
    static let shared = SoundPlayer()

    /// A few players per sound, so quick taps can overlap instead of cutting each other off.
    private var players: [Sound: [AVAudioPlayer]] = [:]
    private var sessionReady = false

    func play(_ sound: Sound, volume: Float, varies: Bool) {
        prepareSession()
        let pool = players[sound] ?? load(sound)
        guard let player = pool.first(where: { !$0.isPlaying }) ?? pool.first else { return }
        player.currentTime = 0
        player.volume = volume
        player.rate = varies ? Float.random(in: 0.92...1.1) : 1
        player.play()
    }

    func preload() {
        prepareSession()
        for sound in Sound.allCases where players[sound] == nil { _ = load(sound) }
    }

    private func load(_ sound: Sound) -> [AVAudioPlayer] {
        guard let url = Bundle.main.url(forResource: sound.rawValue, withExtension: "caf") else { return [] }
        let pool = (0..<3).compactMap { _ -> AVAudioPlayer? in
            let p = try? AVAudioPlayer(contentsOf: url)
            p?.enableRate = true
            p?.prepareToPlay()
            return p
        }
        players[sound] = pool
        return pool
    }

    private func prepareSession() {
        guard !sessionReady else { return }
        sessionReady = true
        // Ambient: obeys the silent switch and mixes with whatever else is playing.
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
    }
}

/// Richer haptic patterns than `.sensoryFeedback` can make, for the big moments.
/// Settings › Haptics turns them off, along with every `.haptic(…)` in the app.
@MainActor
enum HapticPattern {
    /// A swell that builds as the whale spins round, then a tap as it faces you.
    case whaleTurn
    /// Goal reached: a deep rumble as the whale blows, then light taps as the water rains down.
    case whaleBlow

    func play() {
        guard WaterStore.shared.settings.haptics else { return }
        HapticPlayer.shared.play(events)
    }

    private var events: [CHHapticEvent] {
        switch self {
        case .whaleTurn:
            [
                CHHapticEvent(eventType: .hapticContinuous, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.45),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.2),
                ], relativeTime: 0, duration: 0.38),
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.8),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.6),
                ], relativeTime: 0.4),
            ]
        case .whaleBlow:
            // The blow, fading out in three steps (0.25 s in, after the breath).
            [(0.0, 0.15, 1.0), (0.15, 0.15, 0.65), (0.3, 0.25, 0.35)].map { start, length, strength in
                CHHapticEvent(eventType: .hapticContinuous, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(strength)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.25),
                ], relativeTime: 0.25 + start, duration: length)
            }
            // The rain: light, crisp taps, thinning out.
            + [0.95, 1.05, 1.12, 1.24, 1.31, 1.42, 1.5, 1.63, 1.77, 1.95, 2.2].enumerated().map { i, at in
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(0.5 - Double(i) * 0.03)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.75),
                ], relativeTime: at)
            }
        }
    }
}

@MainActor
private final class HapticPlayer {
    static let shared = HapticPlayer()
    private var engine: CHHapticEngine?

    func play(_ events: [CHHapticEvent]) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            if engine == nil {
                let e = try CHHapticEngine()
                e.playsHapticsOnly = true
                e.isAutoShutdownEnabled = true
                e.resetHandler = { [weak e] in try? e?.start() }
                engine = e
            }
            try engine?.start()
            let player = try engine?.makePlayer(with: CHHapticPattern(events: events, parameters: []))
            try player?.start(atTime: CHHapticTimeImmediate)
        } catch {
            engine = nil
        }
    }
}

extension View {
    /// `.sensoryFeedback`, but quiet when Settings › Haptics is off.
    func haptic<T: Equatable>(_ feedback: SensoryFeedback, trigger: T) -> some View {
        sensoryFeedback(trigger: trigger) { _, _ in
            MainActor.assumeIsolated { WaterStore.shared.settings.haptics } ? feedback : nil
        }
    }
}
