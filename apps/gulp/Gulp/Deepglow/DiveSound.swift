import AudioToolbox
import AVFoundation
import Synchronization

@MainActor
final class DiveSound {
    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled { startFailed = false } else { silence() }
        }
    }

    nonisolated private static let sampleRate = 24_000.0
    private static let mixGain: Float = 0.80
    private static let voicePeakBudget: Float = 0.70
    private static let voiceCount = 6

    private let engine = AVAudioEngine()
    private let motionCues = MotionCues()
    private var observers: [NSObjectProtocol] = []
    private var voices: [Voice] = []
    private var buffers: [Cue: AVAudioPCMBuffer] = [:]
    private var graphReady = false
    private var startFailed = false
    private var paused = false
    private var interrupted = false

    private let timeOrigin = ContinuousClock.now
    private var diveID: Int?
    private var lastEffectTime = -TimeInterval.infinity
    private var lastEffectCount = 0
    private var endFadeStartsAt: TimeInterval?

    private struct Voice {
        let player: AVAudioPlayerNode
        var freeAt: TimeInterval = 0
        var priority = 0
        var peak: Float = 0
        var volume: Float = 1
    }

    init() {
        buildGraph()
        observeAudio()
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    func update(sim: DiveSim, dt _: TimeInterval) {
        guard graphReady, sim.unit > 0 else { return }
        let newDive = diveID != sim.diveID
        if newDive {
            if diveID != nil { silence() }
            diveID = sim.diveID
            lastEffectTime = -.infinity
            lastEffectCount = 0
            endFadeStartsAt = nil
        }

        let now = timeOrigin.duration(to: .now) / .seconds(1)
        let justEnded = !sim.isPlaying && endFadeStartsAt == nil
        if justEnded { endFadeStartsAt = now }
        let endProgress = (now - (endFadeStartsAt ?? now)) / 2
        let gain = Self.mixGain * Float(1 - Self.smoothstep(endProgress))
        let audible = isEnabled && !paused && !interrupted && !sim.isPaused && gain > 0
        if audible {
            updateMotionCues(sim)
            engine.mainMixerNode.outputVolume = gain
            startIfNeeded()
        } else if engine.isRunning {
            silence()
        }

        let canPlay = audible && engine.isRunning
        let finalLamp = playEffects(sim, now: now, audible: canPlay)
        guard canPlay else { return }
        if justEnded && sim.lampReached && !finalLamp { play(.lamp, now: now) }
    }

    func pause() {
        paused = true
        silence()
    }

    func resume() {
        paused = false
        startFailed = false
    }

    private func buildGraph() {
        // AVAudioNode initializers can raise an exception if system audio components are unavailable.
        var mixer = AudioComponentDescription(componentType: kAudioUnitType_Mixer,
                                              componentSubType: kAudioUnitSubType_MultiChannelMixer,
                                              componentManufacturer: kAudioUnitManufacturer_Apple,
                                              componentFlags: 0, componentFlagsMask: 0)
        guard AudioComponentFindNext(nil, &mixer) != nil else {
            print("[Deepglow audio] System audio components are unavailable")
            return
        }
        guard let mono = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1),
              let stereo = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 2) else {
            print("[Deepglow audio] Couldn't create the synthesis formats")
            return
        }

        let source = AVAudioSourceNode(format: mono) { [motionCues] _, _, frameCount, audio in
            let buffer = UnsafeMutableAudioBufferListPointer(audio)[0]
            guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { return -50 }
            motionCues.render(into: samples, count: Int(frameCount))
            return noErr
        }
        let room = AVAudioUnitReverb()
        room.loadFactoryPreset(.mediumHall)
        room.wetDryMix = 13

        // One shared wet/dry path, with the main mixer downstream so it also fades the reverb tail.
        let cueMix = AVAudioMixerNode()
        engine.attach(source)
        engine.attach(cueMix)
        engine.attach(room)
        engine.connect(source, to: cueMix, format: mono)
        for _ in 0..<Self.voiceCount {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: cueMix, format: mono)
            voices.append(Voice(player: player))
        }
        engine.connect(cueMix, to: room, format: stereo)
        engine.connect(room, to: engine.mainMixerNode, format: stereo)
        engine.mainMixerNode.outputVolume = 0

        let sparkles = Cue.pentatonic.indices.flatMap { note in
            Cue.detunes.indices.map { Cue.sparkle(note: note, variant: $0) }
        }
        let homeCues = (0...Cue.homeChimes.count).map { Cue.home(tally: $0) }
        let cues: [Cue] = [.dart, .puff, .bounce, .jelly, .grab, .release, .seed, .lamp,
                           .bite, .ink, .swallow, .spit, .glow, .bump, .deeper] + sparkles + homeCues
        // Synthesising every cue takes a good half second, so it runs off the main thread: the dive's loading
        // animation keeps moving, and the sound comes in a moment later.
        // Made once: later dives reuse them (a buffer is only data, so any player can play it).
        if let made = Self.madeBuffers {
            buffers = made
            graphReady = true
            return
        }
        let job = CueJob(cues: cues, format: mono)
        Task { [weak self] in
            let made = await Task.detached(priority: .userInitiated) { job.run() }.value
            Self.madeBuffers = made.buffers
            guard let self else { return }
            self.buffers = made.buffers
            self.graphReady = true
        }
    }

    /// The synthesised cues, kept for the next dive.
    private static var madeBuffers: [Cue: AVAudioPCMBuffer]?

    /// The cues to synthesise and the buffers made, carried to and from the background thread. Nothing else
    /// touches them while it runs.
    private struct CueJob: @unchecked Sendable {
        let cues: [Cue]
        let format: AVAudioFormat
        var buffers: [Cue: AVAudioPCMBuffer] = [:]

        func run() -> CueJob {
            var done = self
            for cue in cues {
                done.buffers[cue] = cue.makeBuffer(format: format)
                if done.buffers[cue] == nil { print("[Deepglow audio] Couldn't allocate cue \(cue)") }
            }
            return done
        }
    }

    private func startIfNeeded() {
        guard graphReady, !engine.isRunning, !startFailed else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient)
            try session.setActive(true)
            let output = engine.outputNode.outputFormat(forBus: 0)
            guard output.channelCount > 0, output.sampleRate > 0 else {
                startFailed = true
                print("[Deepglow audio] No output route")
                return
            }
            try engine.start()
        } catch {
            startFailed = true
            print("[Deepglow audio] Couldn't start: \(error)")
        }
    }

    private func silence() {
        guard graphReady else { return }
        engine.mainMixerNode.outputVolume = 0
        engine.pause()
        for index in voices.indices {
            voices[index].player.stop()
            voices[index].freeAt = 0
        }
        engine.reset()
        motionCues.resetOnNextRender()
    }

    private func observeAudio() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: AVAudioSession.sharedInstance(), queue: nil) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch type {
                case .began:
                    self.interrupted = true
                    self.silence()
                case .ended:
                    self.interrupted = false
                    self.startFailed = false
                @unknown default:
                    break
                }
            }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange,
                                            object: engine, queue: nil) { [weak self] _ in
            // This notification can originate inside Core Audio. Defer engine calls to the next turn.
            Task { @MainActor [weak self] in
                guard let self, !self.engine.isRunning else { return }
                self.silence()
                self.startFailed = false
            }
        })
    }

    private func updateMotionCues(_ sim: DiveSim) {
        guard sim.isPlaying else {
            motionCues.set(swing: nil, danger: 0, urgency: 0)
            return
        }
        let swing = sim.swing.map {
            let progress = Double($0.turned) / max(0.01, sim.tuning.swingTurns * 2 * .pi)
            return Float(min(1, max(0, progress)))
        }

        let warningRadius = sim.unit * 0.34
        var closest = warningRadius
        for angler in sim.anglers where angler.darkUntil <= sim.clock {
            let dy = abs(angler.lure.y - sim.gulp.y)
            if dy < closest { closest = min(closest, hypot(angler.lure.x - sim.gulp.x, dy)) }
        }
        let danger = Self.smoothstep(1 - Double(closest / warningRadius))
        let urgency = min(1, max(0, (0.20 - sim.light) / 0.20))
        motionCues.set(swing: swing, danger: Float(danger), urgency: Float(urgency))
    }

    private func playEffects(_ sim: DiveSim, now: TimeInterval, audible: Bool) -> Bool {
        var time = -TimeInterval.infinity
        var count = 0
        var sparkles = 0
        var finalLamp = false
        for effect in sim.effects where effect.start >= lastEffectTime {
            if effect.start != time {
                time = effect.start
                count = 0
            }
            count += 1
            // Multiple effects can share one sim tick, including input between frames.
            guard time > lastEffectTime || count > lastEffectCount else { continue }
            guard audible, sim.clock - time <= 0.20 else { continue }

            let cue = Cue(effect.kind)
            let offset = (effect.position.x - sim.gulp.x) / sim.unit
            let pan = Float(max(-0.35, min(0.35, offset)))
            if case let .sparkle(_, gain) = effect.kind {
                let delay = Double(min(sparkles, 5)) * 0.038
                sparkles += 1
                let variation = Float.random(in: -0.16...0.16)
                play(cue, now: now, pan: max(-0.42, min(0.42, pan + variation)),
                     delay: delay, volume: Self.sparkleVolume(gain))
            } else {
                play(cue, now: now, pan: pan)
            }
            if case .home = cue, !sim.isPlaying {
                // Give the tally and the shared reverb time to finish before fading the mixer.
                endFadeStartsAt = now + cue.duration + 0.45
            }
            if cue == .lamp && effect.position == sim.course.lamps.last { finalLamp = true }
        }
        if time > lastEffectTime {
            lastEffectTime = time
            lastEffectCount = count
        } else {
            lastEffectCount = max(lastEffectCount, count)
        }
        return finalLamp
    }

    private static func sparkleVolume(_ gain: Double) -> Float {
        0.86 + 0.14 * Float(smoothstep((gain - 0.02) / 0.06))
    }

    private func play(_ cue: Cue, now: TimeInterval, pan: Float = 0, delay: TimeInterval = 0,
                      volume: Float = 1) {
        guard let buffer = buffers[cue] else { return }
        let index = voices.firstIndex { $0.freeAt <= now }
            ?? voices.indices.min { voices[$0].priority < voices[$1].priority }
        guard let index, voices[index].freeAt <= now || voices[index].priority < cue.priority else { return }

        let player = voices[index].player
        player.stop()
        player.pan = pan
        voices[index].freeAt = now + delay + cue.duration + 0.045
        voices[index].priority = cue.priority
        voices[index].peak = cue.peak
        voices[index].volume = volume
        balanceVoices(now: now)
        player.scheduleBuffer(buffer)
        if delay > 0, let renderTime = engine.outputNode.lastRenderTime, renderTime.isHostTimeValid {
            let hostTime = renderTime.hostTime + AVAudioTime.hostTime(forSeconds: delay)
            player.play(at: AVAudioTime(hostTime: hostTime))
        } else {
            player.play()
        }
    }

    private func balanceVoices(now: TimeInterval) {
        // Budget coincident peaks before the reverb. The lamp keeps its original gain.
        var lampPeak: Float = 0
        var actionPeak: Float = 0
        for voice in voices where voice.freeAt > now {
            let peak = voice.peak * voice.volume
            if voice.priority == Cue.lamp.priority { lampPeak += peak } else { actionPeak += peak }
        }
        let trim = min(1, max(0, Self.voicePeakBudget - lampPeak) / max(0.0001, actionPeak))
        for voice in voices where voice.freeAt > now {
            voice.player.volume = voice.volume * (voice.priority == Cue.lamp.priority ? 1 : trim)
        }
    }

    private static func smoothstep(_ value: Double) -> Double {
        let x = min(1, max(0, value))
        return x * x * (3 - 2 * x)
    }
}

extension DiveSound {
    /// Only the render callback advances the phases and envelopes.
    private final class MotionCues: @unchecked Sendable {
        private let swing = Atomic<Float>(-1)
        private let danger = Atomic<Float>(0)
        private let urgency = Atomic<Float>(0)
        private let needsReset = Atomic<Bool>(false)

        private var swingLevel: Float = 0
        private var swingProgress: Float = 0
        private var dangerLevel: Float = 0
        private var heartLevel: Float = 0
        private var whirl = Oscillator()
        private var whirlOvertone = Oscillator()
        private var spin = Oscillator()
        private var warningTime: Float = 0
        private var heartTime: Float = 0

        func set(swing: Float?, danger: Float, urgency: Float) {
            self.swing.store(swing ?? -1, ordering: .relaxed)
            self.danger.store(danger, ordering: .relaxed)
            self.urgency.store(urgency, ordering: .relaxed)
        }

        func resetOnNextRender() { needsReset.store(true, ordering: .relaxed) }

        func render(into samples: UnsafeMutablePointer<Float>, count: Int) {
            if needsReset.exchange(false, ordering: .relaxed) {
                swingLevel = 0
                swingProgress = 0
                dangerLevel = 0
                heartLevel = 0
                warningTime = 0
                heartTime = 0
            }

            let swingTarget = swing.load(ordering: .relaxed)
            let swingGain: Float = swingTarget >= 0 ? 1 : 0
            let progress = swingTarget >= 0 ? swingTarget : swingProgress
            let dangerTarget = danger.load(ordering: .relaxed)
            let heartTarget = urgency.load(ordering: .relaxed)
            if swingGain == 0 && dangerTarget == 0 && heartTarget == 0
                && swingLevel == 0 && dangerLevel == 0 && heartLevel == 0 {
                samples.update(repeating: 0, count: count)
                return
            }

            let dt = Float(1 / sampleRate)
            for frame in 0..<count {
                swingLevel = Self.chase(swingLevel, swingGain, by: dt / 0.023)
                swingProgress += (progress - swingProgress) * (dt / 0.031)
                dangerLevel = Self.chase(dangerLevel, dangerTarget, by: dt / 0.055)
                heartLevel = Self.chase(heartLevel, heartTarget, by: dt / 0.055)

                var sample: Float = 0
                if swingLevel > 0 {
                    let hz = 235 + 375 * swingProgress
                    let orbit = spin.next(3.7 + 5.5 * swingProgress)
                    let core = whirl.next(hz * (1 + 0.055 * orbit))
                    let edge = whirlOvertone.next(hz * 1.49)
                    let swirl = (0.7 * core + 0.3 * edge) * (0.66 + 0.34 * orbit)
                    sample += swingLevel * (0.077 + 0.034 * swingProgress) * swirl
                }
                if dangerLevel > 0 {
                    let first = Self.warning(warningTime)
                    let echo = Self.warning(warningTime - 0.22)
                    sample += 0.041 * dangerLevel * (first + 0.42 * echo)
                    warningTime += dt
                    if warningTime >= 1.04 { warningTime -= 1.04 }
                } else {
                    warningTime = 0
                }
                if heartLevel > 0 {
                    let rate = 0.83 + 0.67 * heartLevel
                    let t = heartTime / rate
                    let beat = Self.beat(t) + 0.59 * Self.beat(t - 0.148)
                    sample += 0.086 * sqrtf(heartLevel) * beat
                    heartTime += rate * dt
                    if heartTime >= 1 { heartTime -= 1 }
                } else {
                    heartTime = 0
                }
                samples[frame] = sample
            }
        }

        private static func chase(_ level: Float, _ target: Float, by coefficient: Float) -> Float {
            if target == 0 && level < 0.0001 { return 0 }
            return level + (target - level) * coefficient
        }

        private static func warning(_ time: Float) -> Float {
            guard time >= 0, time < 0.19 else { return 0 }
            let envelope = sinf(.pi * time / 0.19)
            let phase = 2 * Float.pi * time * (213 - 104 * time)
            return (0.84 * sinf(phase) + 0.16 * sinf(phase * 1.5)) * envelope * envelope
        }

        private static func beat(_ time: Float) -> Float {
            guard time >= 0, time < 0.112 else { return 0 }
            let attack = min(1, time / 0.013)
            let tail = 1 - time / 0.112
            let phase = 2 * Float.pi * time * (103 - 186 * time)
            return (0.85 * sinf(phase) + 0.15 * sinf(phase * 2)) * attack * tail * tail
        }

        private struct Oscillator {
            var phase: Float = 0

            mutating func next(_ frequency: Float) -> Float {
                phase += frequency * Float(1 / sampleRate)
                if phase >= 1 { phase -= 1 }
                return sinf(2 * .pi * phase)
            }
        }
    }

    private struct Noise {
        var state: UInt32 = 0x16A3_B9F5

        mutating func next() -> Float {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state >> 8) * (2 / 16_777_216) - 1
        }
    }

    private enum Cue: Hashable {
        case dart, sparkle(note: Int, variant: Int), puff, bounce, jelly, grab, release, seed, lamp, bite, glow, bump
        case home(tally: Int), deeper, ink, swallow, spit

        // Two rising octaves of the major pentatonic. Long chains hold the upper tonic.
        static let pentatonic: [Double] = [0, 2, 4, 7, 9, 12, 14, 16, 19, 21, 24]
        static let detunes: [Double] = [-0.08, 0, 0.08]
        static let homeChimes: [(onset: Double, hz: Double)] = [
            (1.32, 659.25), (1.48, 739.99), (1.625, 830.61), (1.755, 987.77),
            (1.87, 1_108.73), (1.97, 1_318.51), (2.055, 1_479.98), (2.125, 1_661.22),
        ]
        private static let homeBubbles: [(onset: Double, hz: Double, level: Double)] = [
            (0.035, 285, 0.62), (0.103, 356, 0.47), (0.181, 332, 0.76),
            (0.264, 467, 0.58), (0.313, 525, 0.43), (0.389, 498, 0.81),
            (0.462, 641, 0.57), (0.527, 719, 0.69), (0.588, 806, 0.51),
            (0.643, 913, 0.77), (0.702, 1_140, 0.55), (0.758, 1_301, 0.68),
        ]

        init(_ effect: DiveSim.Effect.Kind) {
            switch effect {
            case .dart: self = .dart
            case let .sparkle(chain, _):
                let note = min(max(1, chain), Self.pentatonic.count) - 1
                self = .sparkle(note: note, variant: .random(in: Self.detunes.indices))
            case .puff: self = .puff
            case .bounce: self = .bounce
            case .jelly: self = .jelly
            case .grab: self = .grab
            case .release: self = .release
            case .seed: self = .seed
            case .lamp: self = .lamp
            case let .home(seeds, banked):
                self = .home(tally: seeds > 0 ? min(max(0, banked), Self.homeChimes.count) : 0)
            case .deeper: self = .deeper
            case .bite: self = .bite
            case .ink: self = .ink
            case .swallow: self = .swallow
            case .spit: self = .spit
            case .glow: self = .glow
            case .bump: self = .bump
            }
        }

        var duration: TimeInterval {
            switch self {
            case .dart, .bump: 0.14
            case .sparkle: 0.33
            case .puff: 0.27
            case .grab: 0.32
            case .bounce, .bite: 0.35
            case .spit: 0.40
            case .swallow: 0.45
            case .release: 0.46
            case .jelly: 0.61
            case .glow: 0.73
            case .seed: 0.85
            case .ink: 1.25
            case .lamp: 1.90
            case let .home(tally): tally == 0 ? 2.12 : Self.homeChimes[tally - 1].onset + 0.67
            case .deeper: 0.80
            }
        }

        var priority: Int {
            switch self {
            case .home: 4
            case .lamp: 3
            case .bite: 2
            case .sparkle: 0
            default: 1
            }
        }

        var peak: Float {
            switch self {
            case .sparkle: 0.123
            case .bump: 0.205
            case .puff, .grab: 0.197
            case .dart: 0.230
            case .bounce: 0.238
            case .release: 0.241
            case .jelly: 0.214
            case .glow: 0.207
            case .seed: 0.179
            case .bite: 0.259
            case .ink: 0.195
            case .swallow: 0.215
            case .spit: 0.235
            case .lamp: 0.143
            case .home: 0.220
            case .deeper: 0.180
            }
        }

        func makeBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
            let length = duration
            let frames = Int(length * format.sampleRate)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
                  let output = buffer.floatChannelData?[0] else { return nil }
            buffer.frameLength = AVAudioFrameCount(frames)

            let dt = 1 / format.sampleRate
            let attack = self == .bite ? 0.00065 : 0.004
            var noise = Noise()
            var low = 0.0
            var high = 0.0
            var maximum: Float = 0
            for frame in 0..<frames {
                let t = Double(frame) * dt
                let white = Double(noise.next())
                low += 0.075 * (white - low)
                high += 0.44 * (white - high)
                let raw = sample(t, length: length, low: low, air: high - low)
                let edge = ramp(t / attack) * ramp(Double(frames - 1 - frame) * dt / min(0.09, length * 0.23))
                let value = Float(raw * edge)
                output[frame] = value
                maximum = max(maximum, abs(value))
            }

            let gain = peak / max(0.0001, maximum)
            for frame in 0..<frames { output[frame] *= gain }
            return buffer
        }

        private func sample(_ t: Double, length: Double, low: Double, air: Double) -> Double {
            switch self {
            case .dart:
                let zip = drop(t, 265, bend: 1_050, settle: 0.036)
                let whistle = wave(zip + 0.13 * wave(zip * 1.49))
                return (whistle + 0.56 * air) * ramp(t / 0.015) * exp(-t / 0.038)
            case let .sparkle(note, variant):
                let hz = 329.63 * pow(2, (Self.pentatonic[note] + Self.detunes[variant]) / 12)
                let pluck = struckKey(t, hz)
                let dust = 0.14 * ring(t - 0.022, hz * 3.01, attack: 0.012, decay: 0.066)
                let fifth = note >= 2 ? min(0.34, 0.17 + 0.025 * Double(note)) : 0
                return pluck + dust + fifth * struckKey(t - 0.018, hz * 1.4983)
            case .puff:
                let stretch = t / length
                let inflate = t * (108 + 155 * stretch * stretch)
                let rubber = wave(inflate + 0.28 * wave(2 * inflate)) + 0.18 * wave(3 * inflate)
                let squeakTime = max(0, t - 0.061)
                let squeak = wave(squeakTime * (330 + 2_350 * squeakTime)
                    + 0.15 * wave(24 * squeakTime))
                let squeakEnvelope = ramp(squeakTime / 0.081) * ramp((length - t) / 0.077)
                let body = (0.69 * rubber + 0.29 * low) * ramp(t / 0.088) * ramp((length - t) / 0.16)
                return body + 0.64 * squeak * squeakEnvelope
            case .bounce:
                let wobble = 0.57 * wave(15 * t) * exp(-t / 0.15)
                let spring = drop(t, 152, bend: 268, settle: 0.047) + wobble
                let boing = wave(spring) + 0.28 * wave(spring * 2) + 0.12 * wave(spring * 3)
                let rebound = 0.26 * ring(t - 0.072, 244, attack: 0.022, decay: 0.069)
                return boing * ramp(t / 0.013) * exp(-t / 0.12) + rebound
            case .jelly:
                let flex = 0.32 * wave(8.2 * t) * exp(-t / 0.19)
                let body = drop(t, 81, bend: 97, settle: 0.079) + flex
                let bwomp = (wave(body) + 0.33 * wave(body * 2)) * ramp(t / 0.046) * exp(-t / 0.145)
                let glass = 0.24 * ring(t - 0.064, 554.37, attack: 0.031, decay: 0.18)
                    + 0.17 * ring(t - 0.099, 831, attack: 0.025, decay: 0.15)
                    + 0.06 * ring(t - 0.133, 1_270, attack: 0.019, decay: 0.105)
                return bwomp + glass
            case .grab:
                let scoop = drop(t, 219, bend: 520, settle: 0.031) + 1_440 * t * t * t
                let swirl = wave(scoop + 0.23 * wave(scoop * 1.47))
                let spin = 0.69 + 0.31 * wave(12 * t)
                let breath = 0.94 * air + 0.36 * low
                return (0.76 * swirl * spin + breath) * ramp(t / 0.062) * ramp((length - t) / 0.235)
            case .release:
                let fling = drop(t, 1_265, bend: -915, settle: 0.078)
                let whoosh = (wave(fling + 0.18 * wave(fling * 1.5)) + 0.9 * air)
                    * ramp(t / 0.028) * exp(-t / 0.082)
                let trail = 0.32 * ring(t - 0.058, 659.25, attack: 0.017, decay: 0.105)
                    + 0.24 * ring(t - 0.127, 987.77, attack: 0.022, decay: 0.12)
                return whoosh + trail
            case .seed:
                let bell = struckBell(t, 587.33, decay: 0.235)
                let arpeggio = 0.63 * struckBell(t - 0.065, 880, decay: 0.16)
                    + 0.65 * struckBell(t - 0.132, 1_174.66, decay: 0.193)
                    + 0.36 * struckBell(t - 0.213, 1_479.98, decay: 0.19)
                return bell + arpeggio
            case .lamp:
                let chord = wave(196 * t) + 0.72 * wave(246.94 * t) + 0.65 * wave(293.66 * t)
                let upper = 0.31 * wave(392 * t) + 0.15 * wave(493.88 * t) + 0.13 * wave(587.32 * t)
                let swell = ramp(t / 0.39) * ramp((length - t) / 1.15)
                return (chord + upper) * swell + 0.33 * ring(t - 0.17, 783.99, attack: 0.12, decay: 0.44)
            case let .home(tally):
                return home(t, low: low, air: air, tally: tally)
            case .deeper:
                let descent = drop(t, 77, bend: 118, settle: 0.118)
                let current = (0.81 * wave(descent) + 0.28 * wave(2 * descent) + 0.73 * low + 0.20 * air)
                    * ramp(t / 0.095) * exp(-t / 0.16)
                let gong = 0.53 * ring(t - 0.17, 110, attack: 0.095, decay: 0.21)
                    + 0.24 * ring(t - 0.18, 165.2, attack: 0.084, decay: 0.17)
                    + 0.10 * ring(t - 0.19, 232.1, attack: 0.071, decay: 0.12)
                    + 0.05 * ring(t - 0.21, 315.7, attack: 0.058, decay: 0.085)
                return current + gong
            case .bite:
                let teeth = 0.75 * wave(1_230 * t) + 0.41 * wave(2_070 * t) + 1.6 * air
                let snap = teeth * exp(-t / 0.008)
                let crushTime = max(0, t - 0.005)
                let crush = drop(crushTime, 65, bend: 142, settle: 0.020)
                let crunch = (0.95 * wave(crush + 0.29 * wave(crush)) + 1.05 * low + 0.37 * air)
                    * ramp(crushTime / 0.007) * exp(-crushTime / 0.043)
                let growlTime = max(0, t - 0.048)
                let growl = drop(growlTime, 60, bend: 28, settle: 0.084)
                let menace = (wave(growl) + 0.37 * wave(2 * growl) + 0.18 * wave(2.13 * growl))
                    * ramp(growlTime / 0.035) * exp(-growlTime / 0.081)
                return snap + crunch + 0.44 * menace
            case .ink:
                let squirtLength = 0.25
                let wet = drop(t, 86, bend: 178, settle: 0.044)
                let squirt = (1.65 * low + 0.46 * air + 0.13 * wave(wet))
                    * ramp(t / 0.017) * exp(-t / 0.10) * ramp((squirtLength - t) / 0.11)
                let rollTime = max(0, t - squirtLength)
                let tumble = 0.68 + 0.32 * wave(drop(rollTime, 3.4, bend: 4.8, settle: 0.30))
                let rumble = 1.25 * low * tumble * ramp(rollTime / 0.045) * exp(-rollTime / 0.42)
                let knocks = 0.36 * rollKnock(rollTime - 0.033, 136)
                    + 0.27 * rollKnock(rollTime - 0.187, 117)
                    + 0.18 * rollKnock(rollTime - 0.401, 103)
                    + 0.10 * rollKnock(rollTime - 0.698, 91)
                return squirt + rumble + knocks
            case .swallow:
                let pitch = drop(t, 67, bend: 189, settle: 0.054)
                let wobble = 0.17 * wave(13 * t) * exp(-t / 0.084)
                let body = wave(pitch + wobble) + 0.27 * wave(pitch * 2) + 0.07 * wave(pitch * 3)
                let gulp = (body + 0.36 * low) * ramp(t / 0.037) * exp(-t / 0.103)
                let pouchTime = max(0, t - 0.103)
                let pouch = drop(pouchTime, 54, bend: 54, settle: 0.032)
                let burble = (wave(pouch) + 0.19 * wave(pouch * 2))
                    * ramp(pouchTime / 0.028) * exp(-pouchTime / 0.073)
                return gulp + 0.42 * burble
            case .spit:
                let pressure = (wave(drop(t, 92, bend: 125, settle: 0.014)) + 0.85 * low + 0.28 * air)
                    * exp(-t / 0.012)
                let popTime = max(0, t - 0.008)
                let pitch = drop(popTime, 740, bend: -555, settle: 0.024)
                let pop = (wave(pitch) + 0.19 * wave(pitch * 2))
                    * ramp(popTime / 0.014) * exp(-popTime / 0.037)
                let airTime = max(0, t - 0.039)
                let whoosh = (0.53 * low + 0.78 * air) * ramp(airTime / 0.026) * exp(-airTime / 0.083)
                return 0.65 * pressure + pop + whoosh
            case .glow:
                let chord = bloom(t, 293.66)
                    + 0.77 * bloom(t - 0.034, 440)
                    + 0.56 * bloom(t - 0.071, 587.33)
                    + 0.48 * bloom(t - 0.107, 739.99)
                let light = 0.27 * struckKey(t - 0.191, 1_318.51)
                    + 0.17 * struckKey(t - 0.255, 1_760)
                return chord + light
            case .bump:
                let stone = drop(t, 78, bend: 36, settle: 0.017)
                let knock = wave(stone) + 0.28 * wave(stone * 2.28) + 0.33 * low
                return knock * ramp(t / 0.010) * exp(-t / 0.036)
            }
        }

        private func rollKnock(_ t: Double, _ hz: Double) -> Double {
            ring(t, hz, attack: 0.009, decay: 0.040)
                + 0.31 * ring(t, hz * 2.47, attack: 0.005, decay: 0.019)
        }

        private func home(_ t: Double, low: Double, air: Double, tally: Int) -> Double {
            var ascent = 0.0
            if t < 1.02 {
                let sweep = t * (137 + t * (78 + 356 * t))
                let flow = ramp(t / 0.21) * ramp((1.02 - t) / 0.33)
                let flutter = 0.78 + 0.22 * wave(t * (6 + 6 * t))
                ascent = flow * flutter * (0.32 * wave(sweep) + 0.43 * low + 0.85 * air)
                for (onset, hz, level) in Self.homeBubbles {
                    let local = t - onset
                    if local < 0 { break }
                    guard local < 0.19 else { continue }
                    let pitch = drop(local, hz, bend: -0.40 * hz, settle: 0.027)
                    let bubble = wave(pitch) + 0.25 * wave(2.06 * pitch)
                    let envelope = ramp(local / 0.009) * exp(-local / 0.039) * ramp((0.19 - local) / 0.045)
                    ascent += level * bubble * envelope
                }
            }

            let resolve = 0.46 * ring(t - 0.80, 164.81, attack: 0.11, decay: 0.35)
                + 0.38 * ring(t - 0.84, 246.94, attack: 0.093, decay: 0.31)
                + 0.30 * ring(t - 0.88, 329.63, attack: 0.085, decay: 0.29)
                + 0.28 * ring(t - 0.93, 415.30, attack: 0.074, decay: 0.25)
                + 0.18 * ring(t - 0.98, 493.88, attack: 0.068, decay: 0.23)
                + 0.14 * ring(t - 1.03, 659.25, attack: 0.058, decay: 0.19)
            guard tally > 0, t >= Self.homeChimes[0].onset else { return ascent + resolve }

            var coins = 0.0
            for (onset, hz) in Self.homeChimes.prefix(tally) {
                let local = t - onset
                if local < 0 { break }
                coins += 0.35 * ring(local, hz, attack: 0.008, decay: 0.080)
                    + 0.12 * ring(local, hz * 2.02, attack: 0.005, decay: 0.042)
                    + 0.05 * ring(local, hz * 2.73, attack: 0.004, decay: 0.023)
            }
            let finish = t - Self.homeChimes[tally - 1].onset - 0.10
            let sparkle = 0.24 * ring(finish, 1_318.51, attack: 0.023, decay: 0.16)
                + 0.14 * ring(finish - 0.012, 2_637.02, attack: 0.025, decay: 0.10)
                + 0.07 * ring(finish - 0.027, 3_955.53, attack: 0.028, decay: 0.068)
            return ascent + resolve + coins + sparkle
        }

        private func struckKey(_ t: Double, _ hz: Double) -> Double {
            guard t >= 0 else { return 0 }
            let phase = hz * t
            let fm = 0.19 * wave(phase * 2.015) * exp(-t / 0.038)
            let tine = wave(phase + fm) + 0.24 * wave(phase * 2) * exp(-t / 0.061)
            let glass = 0.13 * wave(phase * 2.75) * exp(-t / 0.033)
            return (tine + glass) * ramp(t / 0.009) * exp(-t / 0.094)
        }

        private func struckBell(_ t: Double, _ hz: Double, decay: Double) -> Double {
            ring(t, hz, attack: 0.005, decay: decay)
                + 0.39 * ring(t, hz * 2.012, attack: 0.005, decay: decay * 0.59)
                + 0.21 * ring(t, hz * 2.71, attack: 0.004, decay: decay * 0.30)
                + 0.09 * ring(t, hz * 3.79, attack: 0.003, decay: decay * 0.19)
        }

        private func bloom(_ t: Double, _ hz: Double) -> Double {
            guard t >= 0 else { return 0 }
            let drift = drop(t, hz, bend: -25, settle: 0.086)
            let chorus = 0.24 * wave(drift + 2.2 * t) + 0.13 * wave(drift * 2.01)
            return (wave(drift) + chorus) * ramp(t / 0.19) * exp(-t / 0.19)
        }

        private func wave(_ cycles: Double) -> Double { sin(2 * .pi * cycles) }

        private func ramp(_ fraction: Double) -> Double {
            let t = min(1, max(0, fraction))
            return t * t * (3 - 2 * t)
        }

        private func drop(_ t: Double, _ hz: Double, bend: Double, settle: Double) -> Double {
            hz * t + bend * settle * (1 - exp(-t / settle))
        }

        private func ring(_ t: Double, _ hz: Double, attack: Double = 0.006, decay: Double) -> Double {
            guard t >= 0 else { return 0 }
            return wave(hz * t) * ramp(t / attack) * exp(-t / decay)
        }
    }
}
