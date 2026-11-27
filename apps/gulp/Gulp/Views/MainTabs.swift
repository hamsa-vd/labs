import SwiftUI

/// Today / History / Settings, with the redesign's own tab bar under them.
struct MainTabs: View {
    enum Page: Hashable { case today, history, settings }

    @Environment(AppRouter.self) private var router
    @State private var page: Page = .today
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Today asked for the game: the sea rises, then the game opens under it.
    @State private var showsGame = false
    @State private var presentsGame = false
    /// When the sea started rising over Today. The game's curtain carries on from the same moment.
    @State private var seaStart: Date?
    /// Today's sea shows until the game is up over it.
    @State private var seaOnToday = false
    /// Where Today's whale is, for the opening's little whale to swim home to.
    @State private var whaleFrame: CGRect = .zero
    /// The opening plays once, on a cold start.
    @State private var opening = !MainTabs.openingPlayed
    @MainActor private static var openingPlayed = false
    @Environment(WaterStore.self) private var store
    @State private var update: UpdateCheck.Release?
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var router = router
        VStack(spacing: 0) {
            TabView(selection: $page) {
                HomeView(showsGame: $showsGame, whaleFrame: $whaleFrame, isActive: page == .today)
                    .tag(Page.today)
                    .toolbar(.hidden, for: .tabBar)
                HistoryView()
                    .tag(Page.history)
                    .toolbar(.hidden, for: .tabBar)
                SettingsView()
                    .tag(Page.settings)
                    .toolbar(.hidden, for: .tabBar)
            }
            GulpTabBar(page: $page)
        }
        .background(Theme.bg.ignoresSafeArea())
        .overlay(alignment: .top) { updateToast }
        .overlay {
            if opening {
                OpeningWhale(whale: whaleFrame, progress: min(store.todayProgress, 1),
                             overfull: store.isOverLimitToday, finished: endOpening)
                    .transition(.opacity)
            }
        }
        .onAppear {
            // Not over a reminder's log sheet, and not for those who'd rather have less motion.
            if reduceMotion || router.logRequest != nil { opening = false }
            MainTabs.openingPlayed = true
        }
        .overlay {
            if seaOnToday {
                DiveCurtain(start: seaStart, loaded: 0, close: cancelDive)
                    .transition(.opacity)
            }
        }
        #if DEBUG
        .task {
            // `-openGame 1` (or a number of seconds to wait) opens the game as if "Play a game?" were tapped, for testing the way in.
            let delay = UserDefaults.standard.double(forKey: "openGame")
            guard delay > 0 else { return }
            try? await Task.sleep(for: .seconds(max(1.5, delay)))
            showsGame = true
        }
        #endif
        .onChange(of: showsGame) { _, show in
            if show { Task { await diveIn() } }
        }
        .onChange(of: presentsGame) { _, shown in
            if !shown { showsGame = false }
        }
        .task(id: UpdateCheck.shared.available) { await showUpdate() }
        .fullScreenCover(isPresented: $presentsGame) {
            DeepglowView(isObscured: router.logRequest != nil, seaStart: seaStart)
                .sheet(item: $router.logRequest) { req in
                    LogSheet(suggestedML: req.suggestedML, fromReminder: true)
                }
        }
        .sheet(item: Binding(get: { showsGame ? nil : router.logRequest },
                             set: { if !showsGame { router.logRequest = $0 } })) { req in
            LogSheet(suggestedML: req.suggestedML, fromReminder: true)
        }
    }

    /// The ✕ while the sea rises on Today: it drains away and the game never opens.
    private func cancelDive() {
        seaStart = nil
        withAnimation(.easeOut(duration: 0.35)) { seaOnToday = false }
        showsGame = false
    }

    private func endOpening() {
        guard opening else { return }
        withAnimation(.easeOut(duration: 0.35)) { opening = false }
    }

    /// The sea rises up Today, then the game opens under it with no slide, still covered
    /// by the same sea until it has loaded (see `DeepglowView`).
    private func diveIn() async {
        let start: Date? = reduceMotion ? nil : .now
        seaStart = start
        if !reduceMotion {
            seaOnToday = true
            try? await Task.sleep(for: .seconds(DiveCurtain.riseTime))
        }
        // Left with the ✕ while the sea rose (or asked again since): this way in is over.
        guard showsGame, seaStart == start else { return }
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { presentsGame = true }
        // Once the game is up over it, Today's sea can go.
        try? await Task.sleep(for: .seconds(0.5))
        seaOnToday = false
    }

    /// At the top, clear of Today's buttons and its undo bar.
    private var updateToast: some View {
        ZStack {
            if let update {
                ToastBar(text: "A new Gulp is out", actionTitle: "Update") {
                    self.update = nil
                    openURL(update.url)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .gesture(DragGesture(minimumDistance: 10).onEnded { drag in
                    if drag.translation.height < 0 { self.update = nil }
                })
                .transition(.offset(y: -8).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.25), value: update)
    }

    private func showUpdate() async {
        guard let release = UpdateCheck.shared.available else { return }
        // Let the app settle first. A tapped reminder's sheet or a game comes before this: it
        // tries again the next time the app opens.
        try? await Task.sleep(for: .seconds(1))
        if !Task.isCancelled, router.logRequest == nil, !showsGame {
            update = release
            UpdateCheck.shared.markShown()
            AccessibilityNotification.Announcement("A new Gulp is out").post()
            try? await Task.sleep(for: .seconds(6))
            update = nil
        }
        UpdateCheck.shared.clear()
    }
}

private struct GulpTabBar: View {
    @Binding var page: MainTabs.Page

    var body: some View {
        HStack(spacing: 0) {
            item(.today, "Today", "drop", "drop.fill")
            item(.history, "History", "chart.bar", "chart.bar.fill")
            item(.settings, "Settings", "gearshape", "gearshape.fill")
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background {
            Theme.tabBg
                .overlay(alignment: .top) { Theme.tabBorder.frame(height: 1) }
                .ignoresSafeArea(edges: .bottom)
        }
        .haptic(.selection, trigger: page)
    }

    private func item(_ p: MainTabs.Page, _ title: String, _ symbol: String, _ activeSymbol: String) -> some View {
        let active = page == p
        return Button { page = p } label: {
            VStack(spacing: 3) {
                Image(systemName: active ? activeSymbol : symbol)
                    .font(.system(size: 21, weight: active ? .semibold : .regular))
                    .frame(height: 26)
                Text(title)
                    .font(.text(11, .semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(active ? Theme.primary : Theme.tabIdle)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }
}
