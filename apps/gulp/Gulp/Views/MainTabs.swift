import SwiftUI

/// Today / History / Settings, with the redesign's own tab bar under them.
struct MainTabs: View {
    enum Page: Hashable { case today, history, settings }

    @Environment(AppRouter.self) private var router
    @State private var page: Page = .today
    @State private var pearlTideLaunch: PearlTideLaunch?
    @State private var whaleHidden = false

    var body: some View {
        @Bindable var router = router
        VStack(spacing: 0) {
            TabView(selection: $page) {
                HomeView(pearlTideLaunch: $pearlTideLaunch, isActive: page == .today, whaleHidden: whaleHidden)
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
        .allowsHitTesting(pearlTideLaunch == nil)
        .accessibilityHidden(pearlTideLaunch != nil)
        .overlay {
            if let pearlTideLaunch {
                PearlTidePresentation(launch: pearlTideLaunch, isObscured: router.logRequest != nil) {
                    whaleHidden = true
                } close: {
                    withAnimation(.easeOut(duration: 0.22)) {
                        self.pearlTideLaunch = nil
                        whaleHidden = false
                    }
                }
                .transition(.opacity)
            }
        }
        // A tapped reminder asks how much was drunk, whichever tab is open.
        .sheet(item: $router.logRequest) { req in LogSheet(suggestedML: req.suggestedML, fromReminder: true) }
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
