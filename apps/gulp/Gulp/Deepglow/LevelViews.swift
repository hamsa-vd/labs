import SwiftUI

/// The three zones are the three levels. Each has its own colour, used for its marker, its banner and its
/// piece of the dive map.
extension Zone {
    var colour: Color {
        switch self {
        case .sunlit: Color(red: 0.38, green: 0.80, blue: 1.00)
        case .twilight: Color(red: 0.45, green: 0.52, blue: 1.00)
        case .midnight: Color(red: 0.66, green: 0.45, blue: 1.00)
        }
    }

    var shortName: String {
        switch self {
        case .sunlit: "Sunlit"
        case .twilight: "Twilight"
        case .midnight: "Midnight"
        }
    }

    var symbol: String {
        switch self {
        case .sunlit: "sun.max.fill"
        case .twilight: "moon.haze.fill"
        case .midnight: "moon.stars.fill"
        }
    }
}

/// Three level markers: ticked when done, glowing for the one you're in.
struct LevelTrack: View {
    let done: Int
    var size: CGFloat = 22

    var body: some View {
        HStack(spacing: size * 0.3) {
            ForEach(Zone.allCases, id: \.rawValue) { zone in
                let level = zone.rawValue
                let isDone = level < done
                let isCurrent = level == done
                ZStack {
                    Circle()
                        .fill(isDone ? zone.colour : Color.white.opacity(isCurrent ? 0.14 : 0.06))
                    Circle()
                        .strokeBorder(zone.colour.opacity(isCurrent ? 1 : isDone ? 0 : 0.3), lineWidth: size * 0.09)
                    if isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: size * 0.5, weight: .black))
                            .foregroundStyle(Color(red: 0.03, green: 0.07, blue: 0.13))
                    } else {
                        Text("\(level + 1)")
                            .font(.system(size: size * 0.5, weight: .heavy, design: .rounded))
                            .opacity(isCurrent ? 1 : 0.4)
                    }
                }
                .frame(width: size, height: size)
                .shadow(color: zone.colour.opacity(isCurrent || isDone ? 0.8 : 0), radius: isCurrent ? size * 0.35 : size * 0.15)
                if level < Zone.allCases.count - 1 {
                    Capsule()
                        .fill(isDone ? zone.colour.opacity(0.7) : Color.white.opacity(0.12))
                        .frame(width: size * 0.5, height: size * 0.1)
                }
            }
        }
        .animation(.spring(duration: 0.5, bounce: 0.4), value: done)
    }
}

/// The big moment when a lamp wakes: the level ticks over, and the choice it opens: home with the seeds
/// now, or deeper for a bigger multiplier.
struct LevelBanner: View {
    let level: Int
    let seeds: Int
    /// Lamps woken this dive, so what the seeds would be multiplied by going home now.
    let multiplier: Int
    @State private var shown = false

    private var finished: Zone { Zone(rawValue: level - 1) ?? .sunlit }
    private var next: Zone? { Zone(rawValue: level) }

    var body: some View {
        // Short, so it stays above Gulp: the HUD's level markers already tick over.
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(finished.colour)
                    .scaleEffect(shown ? 1 : 0.3)
                Text("Level \(level) complete")
                    .font(.system(size: 22, weight: .black, design: .rounded))
            }
            .font(.system(size: 22, weight: .bold))
            if let next {
                HStack(spacing: 10) {
                    choice("house.fill", "Home", seeds > 0 ? "keep ✦\(seeds * multiplier)" : "light full",
                           tint: HomeStyle.colour)
                    Text("or")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .opacity(0.5)
                    choice("arrow.down", next.shortName, "seeds ×\(multiplier + 1)", tint: next.colour)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(red: 0.05, green: 0.07, blue: 0.12).opacity(0.82), in: RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(finished.colour.opacity(0.5), lineWidth: 1.5))
        .shadow(color: finished.colour.opacity(0.5), radius: 30)
        .scaleEffect(shown ? 1 : 0.85)
        .task {
            try? await Task.sleep(for: .seconds(0.25))
            withAnimation(.spring(duration: 0.5, bounce: 0.4)) { shown = true }
        }
    }

    private func choice(_ symbol: String, _ title: String, _ caption: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Label(title, systemImage: symbol)
                .font(.system(size: 15, weight: .heavy, design: .rounded))
            Text(caption)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .opacity(0.8)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// The way home's warm daylight colour, shared by the banner, the card and the reef.
enum HomeStyle {
    static let colour = Color(red: 1.00, green: 0.90, blue: 0.66)
}

/// The end of a dive: how far Gulp got on a map of the three levels, three numbers, the glowseeds it
/// brought home, and what to do next.
struct ResultCard: View {
    let stats: RunStats
    let runCount: Int
    /// Every glowseed brought home so far, this dive's included.
    let glowseeds: Int
    /// The most lamps ever woken in one reef: a new reef can start at any of them.
    let lampsReached: Int
    let retry: () -> Void
    /// Starts a new reef at a level: 0 is the surface.
    let start: (Int) -> Void
    @State private var showsDetails = false

    private static let gold = Color(red: 1, green: 0.79, blue: 0.30)
    private static let ink = Color(red: 0.03, green: 0.07, blue: 0.13)

    /// The level Gulp ran out of light in, 0 to 2.
    private var failedLevel: Int { min(stats.levelsDone, Zone.allCases.count - 1) }
    private var outOfLight: Bool { !stats.reachedLamp && !stats.wentHome }
    private var canRetryLevel: Bool { outOfLight && stats.levelsDone > 0 }

    var body: some View {
        VStack(spacing: 18) {
            header

            DiveMap(stats: stats)

            HStack(spacing: 10) {
                tile("timer", String(format: "%.0f s", stats.seconds), "time")
                if outOfLight {
                    tile("sparkle", "\(stats.seeds)", stats.seeds == 0 ? "glowseeds" : "seeds lost",
                         tint: Self.gold, struck: stats.seeds > 0)
                } else {
                    tile("sparkle", "+\(stats.banked)", "brought home", tint: Self.gold)
                }
                tile("link", "×\(stats.longestChain)", "best chain")
            }

            if !outOfLight { bankLine }

            VStack(spacing: 12) {
                if canRetryLevel, let zone = Zone(rawValue: failedLevel) {
                    button("Retry Level \(failedLevel + 1)", systemImage: "arrow.counterclockwise",
                           fill: zone.colour, action: retry)
                } else {
                    button(stats.reachedLamp || stats.wentHome ? "Dive again" : "Try again",
                           systemImage: "arrow.down.circle.fill", fill: Zone.sunlit.colour) { start(0) }
                }
                if lampsReached > 0 { starts }
            }

            #if DEBUG
            Button { withAnimation(.easeOut(duration: 0.2)) { showsDetails.toggle() } } label: {
                Label(showsDetails ? "Hide details" : "Details", systemImage: showsDetails ? "chevron.up" : "chevron.down")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .opacity(0.5)
            }
            if showsDetails { details }
            #endif
        }
        .padding(22)
        .background(Color(red: 0.06, green: 0.08, blue: 0.13).opacity(0.95), in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.08), lineWidth: 1))
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(systemName: stats.reachedLamp ? "trophy.fill" : stats.wentHome ? "house.fill" : "drop.halffull")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(stats.reachedLamp ? Self.gold : stats.wentHome ? HomeStyle.colour : Zone.midnight.colour)
                .symbolRenderingMode(.hierarchical)
            Text(stats.reachedLamp ? "All levels done!" : stats.wentHome ? "Home safe" : "Out of light")
                .font(.system(size: 30, weight: .black, design: .rounded))
            if stats.wentHome, let zone = Zone(rawValue: stats.levelsDone - 1) {
                Text("after Level \(stats.levelsDone) · \(zone.name)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(zone.colour)
            } else if outOfLight, let zone = Zone(rawValue: failedLevel) {
                Text("in Level \(failedLevel + 1) · \(zone.name)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(zone.colour)
            }
        }
    }

    /// How the seeds were multiplied, and the total brought home so far.
    private var bankLine: some View {
        HStack(spacing: 6) {
            if stats.seeds > 0 {
                Text("✦\(stats.seeds) × \(stats.multiplier) \(stats.multiplier == 1 ? "lamp" : "lamps")")
                    .monospacedDigit()
                Text("·").opacity(0.4)
            }
            Label("\(glowseeds) at home", systemImage: "house.fill")
                .monospacedDigit()
                .foregroundStyle(HomeStyle.colour)
        }
        .font(.system(size: 14, weight: .bold, design: .rounded))
        .opacity(0.9)
    }

    /// A new reef from any lamp woken before. Deeper is quicker but passes fewer lamps, so seeds multiply less.
    private var starts: some View {
        VStack(spacing: 8) {
            Text("NEW REEF FROM")
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .tracking(2)
                .opacity(0.45)
            HStack(spacing: 8) {
                ForEach(Zone.allCases, id: \.rawValue) { zone in
                    // The surface only when the big button isn't already it.
                    if zone.rawValue > 0 || canRetryLevel {
                        startChip(zone)
                    }
                }
            }
        }
    }

    private func startChip(_ zone: Zone) -> some View {
        let open = zone.rawValue <= lampsReached
        return Button { start(zone.rawValue) } label: {
            VStack(spacing: 2) {
                Label(zone.shortName, systemImage: open ? zone.symbol : "lock.fill")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                Text(open ? "seeds up to ×\(Zone.allCases.count - zone.rawValue)" : "wake lamp \(zone.rawValue)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .opacity(0.75)
            }
            .foregroundStyle(open ? zone.colour : .white.opacity(0.35))
            .frame(maxWidth: .infinity, minHeight: 50)
            .background((open ? zone.colour : .white).opacity(open ? 0.14 : 0.05), in: RoundedRectangle(cornerRadius: 14))
        }
        .disabled(!open)
    }

    private func tile(_ symbol: String, _ value: String, _ caption: String, tint: Color = .white,
                      struck: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(tint.opacity(0.9))
            Text(value)
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .strikethrough(struck, color: .white.opacity(0.6))
            Text(caption)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .opacity(0.55)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }

    private func button(_ title: String, systemImage: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(fill, in: RoundedRectangle(cornerRadius: 16))
                .foregroundStyle(Self.ink)
                .shadow(color: fill.opacity(0.5), radius: 12)
        }
    }

    /// The numbers for testers, folded away.
    private var details: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
            row("Puffers · seahorses · jellies", "\(stats.bounces) · \(stats.swings) · \(stats.jellies)")
            row("Sparkle · from chains", String(format: "%d · +%.0f%%", stats.sparkles, stats.chainBonusLight * 100))
            row("Darts · glows · bumps", "\(stats.darts) · \(stats.glows) · \(stats.bumps)")
            if stats.bites > 0 { row("Anglerfish bites", "\(stats.bites)") }
            row("Misreads · missed pushes", "\(stats.misreadText) · \(stats.missedPushes)")
            row("Dive", "\(runCount)")
        }
        .font(.system(size: 13, weight: .medium, design: .rounded))
        .transition(.opacity)
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).opacity(0.6)
            Text(value).monospacedDigit().bold()
        }
    }
}

/// The dive as three bars, one per level, filled as far as Gulp got, with Gulp's depth marked.
private struct DiveMap: View {
    let stats: RunStats
    @State private var grown = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                ForEach(Zone.allCases, id: \.rawValue) { zone in
                    VStack(spacing: 6) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.08))
                                Capsule()
                                    .fill(zone.colour)
                                    .frame(width: max(0, geo.size.width * (grown ? fill(zone) : 0)))
                                    .shadow(color: zone.colour.opacity(0.7), radius: 6)
                            }
                        }
                        .frame(height: 10)
                        HStack(spacing: 4) {
                            Image(systemName: zone.rawValue < stats.levelsDone ? "checkmark.circle.fill" : zone.symbol)
                                .font(.system(size: 11, weight: .bold))
                            Text(zone.shortName)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(fill(zone) > 0 ? zone.colour : .white.opacity(0.35))
                    }
                }
            }
            HStack(spacing: 6) {
                Text("\(stats.depth.formatted()) m")
                    .font(.system(size: 34, weight: .black, design: .rounded))
                    .monospacedDigit()
                if stats.deepest {
                    Text("NEW BEST")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(red: 1, green: 0.79, blue: 0.30), in: Capsule())
                        .foregroundStyle(Color(red: 0.03, green: 0.07, blue: 0.13))
                }
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(0.15))
            withAnimation(.easeOut(duration: 0.9)) { grown = true }
        }
    }

    /// How much of `zone`'s bar to fill: all of it once its lamp is woken, part of it where Gulp stopped.
    private func fill(_ zone: Zone) -> CGFloat {
        if zone.rawValue < stats.levelsDone { return 1 }
        if zone.rawValue > stats.levelsDone { return 0 }
        let range = zone.metres
        return CGFloat(min(1, max(0.03, (Double(stats.depth) - range.top) / (range.bottom - range.top))))
    }
}
