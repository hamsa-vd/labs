import SwiftUI

/// Deepglow, the dive game, opened from Today by tapping the whale and then "Play a game?".
struct DeepglowView: View {
    /// Something covers the game (a reminder's log sheet): the dive waits.
    let isObscured: Bool
    /// When the sea started rising on Today, so the curtain here carries on from where Today's left off.
    let seaStart: Date?
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DiveView.soundKey) private var soundOn = true
    @State private var model: DeepglowModel
    @State private var tuning: TuningStore
    @State private var sim: DiveSim
    @State private var showsTuning = false
    @State private var showsNotice = false
    @State private var showsLevel = false
    /// The sea from Today, over the dive until it has loaded. 0 up, 1 cleared.
    @State private var curtain = 0.0
    /// Gone once it has cleared.
    @State private var curtainUp = true
    /// How much of the dive has loaded, for the loading bar on the curtain.
    @State private var loaded = 0.0
    @State private var showsDive = false
    /// The dive waits under the sea, and starts as the sea clears.
    private var loading: Bool { curtain == 0 }

    init(isObscured: Bool = false, seaStart: Date? = nil) {
        self.isObscured = isObscured
        self.seaStart = seaStart
        let model = DeepglowModel()
        let tuning = TuningStore()
        _model = State(initialValue: model)
        _tuning = State(initialValue: tuning)
        _sim = State(initialValue: DiveSim(model: model, tuning: tuning))
    }

    var body: some View {
        ZStack {
            // Made a moment after the screen is up: setting up the stage holds the main thread, and the sea
            // should be on screen first, not a blank page.
            if showsDive {
                DiveView(sim: sim, onReady: clearCurtain, onProgress: { p in
                    withAnimation(.easeOut(duration: 0.35)) { loaded = p }
                })
            }

            hud

            if let stats = model.ended {
                ResultCard(stats: stats, runCount: model.runs.count,
                           glowseeds: model.glowseeds, lampsReached: model.lampsReached,
                           retry: { sim.retry(level: stats.levelsDone) },
                           start: { sim.start(at: $0) })
                    .padding(20)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else if showsLevel, model.completedLevel < Zone.allCases.count {
                // Up under the HUD, behind Gulp, so it never hides what's ahead.
                VStack {
                    LevelBanner(level: model.completedLevel, seeds: model.seeds, multiplier: model.multiplier)
                        .id(model.completedCount)
                    Spacer()
                }
                .padding(.top, 118)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 1.1)))
            }
        }
        .background(Color.black)
        // Until the first frame draws, the page is the sea's own deep blue, never white.
        .presentationBackground(Color(red: 0.03, green: 0.11, blue: 0.27))
        .foregroundStyle(.white)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .animation(.easeOut(duration: 0.2), value: model.ended)
        .overlay {
            if curtainUp {
                DiveCurtain(start: seaStart, clearing: curtain, target: gulpFrame, loaded: loaded, close: { dismiss() })
                    .allowsHitTesting(curtain == 0)
            }
        }
        .onChange(of: showsTuning) { _, open in sim.isPaused = open || isObscured || loading }
        .onChange(of: isObscured) { _, covered in sim.isPaused = covered || showsTuning || loading }
        .onChange(of: loading) { _, waiting in sim.isPaused = waiting || isObscured || showsTuning }
        .task {
            // One frame with the sea and the little whale up before the stage is made.
            try? await Task.sleep(for: .milliseconds(60))
            showsDive = true
        }
        .task {
            // If the reef is slow (or a model fails), don't keep the sea up for ever.
            try? await Task.sleep(for: .seconds(8))
            clearCurtain()
        }
        .onAppear {
            sim.isPaused = true
            #if DEBUG
            CourseCheck.runFromLaunch()
            #endif
        }
        #if DEBUG
        .sheet(isPresented: $showsTuning, onDismiss: { sim.newDive() }) {
            TuningSheet(store: tuning)
        }
        #endif
        .task(id: model.completedCount) {
            guard model.completedCount > 0 else { return }
            withAnimation(.spring(duration: 0.4)) { showsLevel = true }
            // Long enough to read the choice, and gone early if Gulp makes it.
            for tick in 0..<32 {
                try? await Task.sleep(for: .seconds(0.1))
                if tick >= 15, !model.homeOpen { break }
            }
            withAnimation(.easeIn(duration: 0.4)) { showsLevel = false }
        }
        .task(id: model.noticeCount) {
            guard model.notice != nil else { return }
            showsNotice = true
            try? await Task.sleep(for: .seconds(1.2))
            showsNotice = false
        }
    }

    /// Where Gulp is on screen, about as wide as the 3D whale with its tail.
    private var gulpFrame: CGRect? {
        guard sim.unit > 0 else { return nil }
        let p = sim.viewPoint(fromWorld: sim.gulp)
        let width = sim.radius * 2.7
        return CGRect(x: p.x - width / 2, y: p.y - width * WhaleMascot.aspect / 2,
                      width: width, height: width * WhaleMascot.aspect)
    }

    /// The dive is in: the sea clears and the little whale glides into Gulp's place.
    private func clearCurtain() {
        guard curtain == 0 else { return }
        Task {
            // A beat for the first frame with the reef in to draw.
            try? await Task.sleep(for: .seconds(0.15))
            withAnimation(.easeInOut(duration: 0.9)) {
                curtain = 1
            } completion: {
                curtainUp = false
            }
        }
    }

    private var hud: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(model.depth) m")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        if model.seeds > 0 {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Label("\(model.seeds)", systemImage: "sparkle")
                                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                                    .contentTransition(.numericText())
                                // What they'd be worth taken home now: one more for every lamp woken.
                                if model.multiplier > 1 {
                                    Text("×\(model.multiplier)")
                                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                                        .opacity(0.8)
                                }
                            }
                            .foregroundStyle(Color(red: 1, green: 0.79, blue: 0.30))
                        }
                    }
                    LightGauge(light: model.light)
                    HStack(spacing: 8) {
                        LevelTrack(done: model.levelsDone, size: 18)
                        Text(model.zone)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .opacity(0.7)
                            .contentTransition(.opacity)
                            .animation(.easeInOut(duration: 0.4), value: model.zone)
                    }
                    .padding(.top, 2)
                }
                .fixedSize()
                .allowsHitTesting(false)
                .animation(.spring(duration: 0.3), value: model.seeds)
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 8) {
                        #if DEBUG
                        hudButton("slider.horizontal.3", "Tuning") { showsTuning = true }
                        #endif
                        hudButton(soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill", soundOn ? "Sound on" : "Sound off") {
                            soundOn.toggle()
                        }
                        hudButton("xmark", "Leave the dive") { dismiss() }
                    }
                    // The chain sits under the buttons, where there is room, rather than squeezed between them and the depth.
                    if model.chain >= 2 {
                        VStack(spacing: 0) {
                            Text("Chain ×\(model.chain)")
                                .font(.system(size: 17, weight: .heavy, design: .rounded))
                            Text(String(format: "+%.0f%% light", model.chainLight * 100))
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .opacity(0.85)
                        }
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color(red: 1, green: 0.88, blue: 0.54).opacity(0.25), in: Capsule())
                        .contentTransition(.numericText())
                        .animation(.spring(duration: 0.25), value: model.chain)
                        .allowsHitTesting(false)
                        .transition(.scale(scale: 0.8, anchor: .topTrailing).combined(with: .opacity))
                    }
                }
                .animation(.spring(duration: 0.3), value: model.chain >= 2)
            }
            Spacer()
            if showsNotice, let notice = model.notice {
                Text(notice)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.white.opacity(0.18), in: Capsule())
                    .padding(.bottom, 10)
                    .allowsHitTesting(false)
            }
            if tuning.value.showGestures {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.lastGesture.isEmpty ? "Drag · flick · tap" : model.lastGesture)
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .id(model.gestureCount)
                            .transition(.opacity)
                        Text("darts \(model.live.darts) · glows \(model.live.glows) · drags \(model.live.drags) · misreads \(model.live.misreads)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .opacity(0.6)
                    }
                    Spacer()
                }
                .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func hudButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.12), in: Circle())
        }
        .accessibilityLabel(label)
    }
}

/// Gulp's light as a glowing bar. It flashes gold and swells when light comes in, so a sparkle visibly
/// helps, and dips red-ish when light goes out in a lump (a bump, a dart, a glow).
private struct LightGauge: View {
    let light: Double
    @State private var shown: Double = 1
    @State private var gain: Double = 0
    @State private var loss: Double = 0

    private static let water = LinearGradient(colors: [Color(red: 0.08, green: 0.40, blue: 0.91),
                                                       Color(red: 0.36, green: 0.75, blue: 1)],
                                              startPoint: .leading, endPoint: .trailing)
    private static let gold = Color(red: 1, green: 0.79, blue: 0.30)

    var body: some View {
        HStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule().fill(Self.water)
                        .frame(width: max(8, geo.size.width * shown))
                        .shadow(color: Color(red: 0.36, green: 0.75, blue: 1).opacity(0.8), radius: 6)
                    Capsule().fill(Self.gold.opacity(gain))
                        .frame(width: max(8, geo.size.width * shown))
                    Capsule().stroke(Color(red: 1, green: 0.45, blue: 0.4).opacity(loss), lineWidth: 2)
                }
            }
            .frame(width: 132, height: 10)
            .scaleEffect(x: 1, y: 1 + 0.5 * gain, anchor: .center)
            Text("\(Int((light * 100).rounded()))%")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(gain > 0.05 ? Self.gold : .white.opacity(0.8))
        }
        .onAppear { shown = light }
        .onChange(of: light) { old, new in
            withAnimation(.spring(duration: 0.35, bounce: 0.3)) { shown = new }
            if new > old + 0.004 {
                gain = 1
                withAnimation(.easeOut(duration: 0.6)) { gain = 0 }
            } else if new < old - 0.02 {
                loss = 1
                withAnimation(.easeOut(duration: 0.5)) { loss = 0 }
            }
        }
    }
}

#if DEBUG
private struct TuningSheet: View {
    @Bindable var store: TuningStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DiveView.soundKey) private var soundOn = true

    var body: some View {
        NavigationStack {
            Form {
                Section("Movement") {
                    slider("Swim speed", \.swimSpeed, 120...480, "%.0f")
                    slider("Swim response", \.swimResponse, 2...14, "%.1f")
                    slider("Glide drag", \.waterDrag, 0.4...4, "%.2f")
                    slider("Dart speed", \.dartSpeed, 400...1600, "%.0f")
                    slider("Dart time (s)", \.dartTime, 0.1...0.8, "%.2f")
                }
                Section {
                    slider("Tap: longest (s)", \.tapMaxTime, 0.1...0.4, "%.2f")
                    slider("Tap: furthest (pt)", \.tapSlop, 4...30, "%.0f")
                    slider("Flick: slowest (pt/s)", \.flickSpeed, 300...1600, "%.0f")
                } header: {
                    Text("Gestures")
                } footer: {
                    Text("If taps become drags, raise Tap: furthest. If drags become darts, raise Flick: slowest.")
                }
                Section {
                    Toggle("Flick must push Gulp", isOn: $store.value.pushToDart)
                    slider("Push zone (pt)", \.pushZone, 60...260, "%.0f")
                    slider("Push angle (°)", \.pushAngle, 30...120, "%.0f")
                    slider("Gulp above centre", \.cameraLead, -0.25...0.3, "%.2f")
                } header: {
                    Text("Push")
                } footer: {
                    Text("On: a flick only darts if the thumb lands on Gulp or behind it, inside the lit zone, like pushing. Off: flick anywhere. Lower Gulp on screen to bring it nearer the thumb.")
                }
                Section("Light") {
                    slider("Drain per second", \.drainPerSecond, 0...0.06, "%.3f")
                    slider("Dart cost", \.dartCost, 0...0.1, "%.3f")
                    slider("Glow cost", \.glowCost, 0...0.15, "%.3f")
                    slider("Bump cost", \.bumpCost, 0...0.25, "%.3f")
                    slider("Sparkle refill", \.sparkleRefill, 0...0.05, "%.3f")
                    slider("Chain bonus per link", \.chainBonus, 0...0.03, "%.3f")
                    slider("Most refill per sparkle", \.chainMaxRefill, 0.01...0.12, "%.3f")
                    slider("Chain speed (pt/s)", \.chainSpeed, 100...700, "%.0f")
                    slider("Chain grace (s)", \.chainGrace, 0.1...1, "%.2f")
                    slider("Bump speed (pt/s)", \.bumpImpulse, 150...900, "%.0f")
                }
                Section {
                    slider("Puffed for (s)", \.puffTime, 1...8, "%.1f")
                    slider("Bounce speed (pt/s)", \.bounceSpeed, 400...1400, "%.0f")
                    slider("Seahorse holds for (s)", \.holdTime, 1...10, "%.1f")
                    slider("Swing (turns)", \.swingTurns, 0.25...2, "%.2f")
                    slider("Swing speed (pt/s)", \.swingSpeed, 300...1200, "%.0f")
                    slider("Jelly light", \.jellyRefill, 0...0.2, "%.3f")
                    slider("Jelly glows again after (s)", \.jellyRecharge, 2...30, "%.0f")
                    slider("Jelly bounce (pt/s)", \.jellyBounce, 300...1200, "%.0f")
                    slider("Anglerfish bite", \.anglerBite, 0...0.5, "%.2f")
                    slider("Lure dark after a bite (s)", \.anglerRest, 1...15, "%.0f")
                } header: {
                    Text("Creatures")
                } footer: {
                    Text("Touch a pufferfish and it puffs into a bumper: bouncing off costs no light and keeps the chain. Touch a seahorse and Gulp swings round it; glow first and it reaches out from further. A glowing jelly is a trampoline that gives light. Glowing also puffs pufferfish from a distance and draws jellies in. In the midnight zone, an anglerfish's lure looks like sparkle: swim into it and it bites. Glowing shows the fish behind the lure.")
                }
                Section {
                    slider("Twilight chunks", \.twilightChunks, 2...20, "%.0f")
                    slider("Midnight chunks", \.midnightChunks, 2...24, "%.0f")
                    slider("Midnight drain ×", \.deepDrain, 1...3, "%.2f")
                    slider("Midnight sparkle kept", \.deepSparkle, 0.2...1, "%.2f")
                    Picker("Start at", selection: $store.value.startZone) {
                        Text("Surface").tag(0)
                        Text("Twilight").tag(1)
                        Text("Midnight").tag(2)
                    }
                    Toggle("Sound", isOn: $soundOn)
                    Toggle("Haptics", isOn: $store.value.haptics)
                    Toggle("Show gestures", isOn: $store.value.showGestures)
                } header: {
                    Text("Dive")
                } footer: {
                    Text("Closing this sheet starts a new dive with these numbers.")
                }
                Section {
                    Button("Reset to defaults", role: .destructive) { store.reset() }
                }
            }
            .navigationTitle("Tuning")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }

    private func slider(_ title: String, _ key: WritableKeyPath<Tuning, Double>,
                        _ range: ClosedRange<Double>, _ format: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, store.value[keyPath: key]))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { store.value[keyPath: key] },
                                  set: { store.value[keyPath: key] = $0 }),
                   in: range)
        }
    }
}
#endif
