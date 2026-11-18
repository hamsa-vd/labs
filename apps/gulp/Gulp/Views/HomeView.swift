import AppIntents
import SwiftUI

struct HomeView: View {
    @Environment(WaterStore.self) private var store
    @Environment(AppRouter.self) private var router

    @State private var showSettings = false
    @State private var customLog: AppRouter.LogRequest?
    @State private var confettiStart: Date?
    @State private var splash: Splash?
    @State private var bounce = false

    struct Splash: Identifiable, Equatable {
        let id = UUID()
        let ml: Int
    }

    var body: some View {
        @Bindable var router = router
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    header.bubbleLens()
                    hero.bubbleLens()
                    quickAdd.bubbleLens()
                    SiriTipView(intent: RecordWaterIntent())
                        .siriTipViewStyle(.automatic)
                    WeekChart().bubbleLens()
                    TodayLog().bubbleLens()
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .background(BubbleBackground())
            .bubbleField()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $customLog) { req in LogSheet(suggestedML: req.suggestedML) }
            .sheet(item: $router.logRequest) { req in LogSheet(suggestedML: req.suggestedML, fromReminder: true) }
            .overlay {
                if let confettiStart { Confetti(start: confettiStart).id(confettiStart) }
            }
            .onChange(of: store.lastLogged) { _, entry in
                guard let entry else { return }
                celebrate(entry)
            }
        }
        .tint(Theme.waterBottom)
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(greeting)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.ink.opacity(0.7))
                Text("Stay splashy")
                    .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                    .foregroundStyle(Theme.ink)
            }
            Spacer()
            if store.streak > 0 {
                Label("\(store.streak)", systemImage: "flame.fill")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(.orange)
                    .accessibilityLabel("\(store.streak) day streak")
            }
        }
        .padding(.top, 4)
    }

    private var hero: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .top) {
                DropletMascot(progress: store.todayProgress, size: 210)
                    .scaleEffect(bounce ? 1.06 : 1)
                    .animation(.spring(response: 0.35, dampingFraction: 0.45), value: bounce)
                    .animation(.easeInOut(duration: 0.9), value: store.todayProgress)
                    .padding(.top, 8)
                if let splash {
                    Text("+\(Volume.format(splash.ml))")
                        .font(.system(.title2, design: .rounded, weight: .heavy))
                        .foregroundStyle(Theme.waterBottom)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(.white, in: Capsule())
                        .shadow(color: Theme.waterBottom.opacity(0.3), radius: 8, y: 4)
                        .transition(.asymmetric(insertion: .scale.combined(with: .offset(y: 60)).combined(with: .opacity),
                                                removal: .offset(y: -40).combined(with: .opacity)))
                        .id(splash.id)
                }
            }

            Text(DropletMascot.mood(for: store.todayProgress).line)
                .font(.system(.callout, design: .rounded, weight: .semibold))
                .foregroundStyle(Theme.ink.opacity(0.75))
                .contentTransition(.opacity)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Volume.liters(store.todayTotal))
                    .font(.system(size: 52, weight: .heavy, design: .rounded))
                    .contentTransition(.numericText(value: Double(store.todayTotal)))
                    .animation(.snappy, value: store.todayTotal)
                Text("/ \(Volume.liters(store.dailyGoalML)) L")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .foregroundStyle(Theme.ink.opacity(0.55))
            }
            .foregroundStyle(Theme.ink)

            Text(store.remainingToday == 0
                 ? "Goal reached 🎉"
                 : "\(Volume.format(store.remainingToday)) to go")
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(Theme.card, in: Capsule())
                .foregroundStyle(Theme.ink)

            if let boost = store.todayBoost, boost.totalML > 0 {
                HStack(spacing: 8) {
                    if boost.weatherML > 0, let t = boost.feelsLikeC {
                        boostChip("sun.max.fill", .orange, "Feels \(Int(t.rounded()))° · +\(Volume.format(boost.weatherML))")
                    }
                    if boost.exerciseML > 0 {
                        boostChip("figure.run", .green, "\(boost.exerciseMinutes) min · +\(Volume.format(boost.exerciseML))")
                    }
                }
                if boost.weatherML > 0, boost.feelsLikeC != nil {
                    WeatherAttributionView()
                        .foregroundStyle(Theme.ink.opacity(0.6))
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func boostChip(_ symbol: String, _ color: Color, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(.caption, design: .rounded, weight: .bold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private var quickAdd: some View {
        let options = store.settings.quickAddOptions
        return HStack(spacing: 12) {
            ForEach(options, id: \.self) { ml in
                Button { store.log(ml) } label: {
                    VStack(spacing: 6) {
                        GlassIllustration(fraction: min(Double(ml) / 1000, 1) * 0.9 + 0.1)
                            .frame(height: 38)
                        Text(Volume.format(ml))
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(SquishStyle())
                .accessibilityLabel("Add \(Volume.format(ml))")
            }
            Button { customLog = .init(suggestedML: 300) } label: {
                VStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .heavy))
                        .frame(height: 38)
                    Text("Other")
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(.white)
                .background(Theme.water, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(SquishStyle())
            .accessibilityLabel("Add a custom amount")
        }
        .foregroundStyle(Theme.ink)
        .sensoryFeedback(.impact(weight: .light), trigger: store.lastLogged)
    }

    // MARK: Helpers

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }

    private func celebrate(_ entry: DrinkEntry) {
        withAnimation(.spring) { splash = Splash(ml: entry.amountML) }
        bounce = true
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            bounce = false
            try? await Task.sleep(for: .milliseconds(1100))
            withAnimation(.easeOut) { if splash?.ml == entry.amountML { splash = nil } }
        }
        let before = store.todayTotal - entry.amountML
        if before < store.dailyGoalML, store.todayTotal >= store.dailyGoalML {
            confettiStart = .now
        }
    }
}

struct SquishStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Rounded translucent card used across the home screen.
struct Card<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(.headline, design: .rounded, weight: .bold))
                .foregroundStyle(Theme.ink)
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

#Preview {
    HomeView()
        .environment(WaterStore.shared)
        .environment(AppRouter.shared)
}
