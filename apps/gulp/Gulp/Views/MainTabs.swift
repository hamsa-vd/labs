import SwiftUI

/// Today / History / Settings, with the redesign's own tab bar under them.
struct MainTabs: View {
    enum Page: Hashable { case today, history, settings }

    @Environment(AppRouter.self) private var router
    @State private var page: Page = .today
    @State private var showsSunbreak = false
    @State private var update: UpdateCheck.Release?
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var router = router
        VStack(spacing: 0) {
            TabView(selection: $page) {
                HomeView(showsSunbreak: $showsSunbreak, isActive: page == .today)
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
        .task(id: UpdateCheck.shared.available) { await showUpdate() }
        .fullScreenCover(isPresented: $showsSunbreak) {
            SunbreakView(isObscured: router.logRequest != nil)
                .sheet(item: $router.logRequest) { req in
                    LogSheet(suggestedML: req.suggestedML, fromReminder: true)
                }
        }
        .sheet(item: Binding(get: { showsSunbreak ? nil : router.logRequest },
                             set: { if !showsSunbreak { router.logRequest = $0 } })) { req in
            LogSheet(suggestedML: req.suggestedML, fromReminder: true)
        }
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
        if !Task.isCancelled, router.logRequest == nil, !showsSunbreak {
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
