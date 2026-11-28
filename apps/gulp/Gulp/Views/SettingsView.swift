import AppIntents
import SwiftUI
import UserNotifications

/// The Settings tab: a short overview, with the details one tap away.
struct SettingsView: View {
    @Environment(WaterStore.self) private var store
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var aiStatus = ""
    @State private var askingAIConsent = false
    @State private var refreshingAI = false

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Settings")
                        .font(.display(34, .black))
                        .tracking(-0.5)
                        .foregroundStyle(Theme.ink)
                        .padding(.top, 10)

                    SiriCard(defaultML: store.settings.siriDefaultML)
                        .padding(.top, 16)

                    group("Daily goal", foot: "Your usual range before today’s boosts.") {
                        HStack(spacing: 0) {
                            navRow("Goal", value: goalValue, wrapsValue: true) { GoalSettings() }
                            CalculationInfoButton(title: "Daily goal and max", steps: store.explainBaseGoal() + limitSteps)
                        }
                        divider
                        navRow("About you", value: store.settings.profile == nil ? "Not set" : profileSummary) {
                            AboutYouSettings()
                        }
                    }

                    group("Reminders", foot: "Each reminder says how much to drink. Smart timing skips one if you drank in the last 45 min.") {
                        if notificationStatus == .denied {
                            Link(destination: URL(string: UIApplication.openNotificationSettingsURLString)!) {
                                Label("Notifications are off. Turn them on in Settings.", systemImage: "exclamationmark.triangle.fill")
                                    .font(.text(15, .medium))
                                    .foregroundStyle(Theme.behind)
                                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                                    .padding(.horizontal, 16)
                            }
                            divider
                        }
                        navRow("Schedule", value: scheduleValue) {
                            ScheduleSettings(notificationStatus: $notificationStatus)
                        }
                        divider
                        toggleRow("Smart timing", sub: "Skips, catches up, eases off before bed",
                                  isOn: $store.settings.reminders.smart)
                            .disabled(!store.settings.reminders.enabled)
                    }

                    group("Logging", foot: "Quick-add amounts also appear on widgets and Apple Watch.") {
                        navRow("Quick-add amounts", value: store.settings.quickAddOptions.map(String.init).joined(separator: " · ")) {
                            QuickAddSettings()
                        }
                        divider
                        navRow("“Record water” amount", value: Volume.format(store.settings.siriDefaultML)) {
                            SiriAmountSettings()
                        }
                    }

                    group("Adjust my goal", foot: "Uses rough location (about 1 km) and Apple Weather. Health data never leaves your iPhone.") {
                        toggleRow("Hot days", sub: "Up to +750 ml when it feels 26 °C or more", isOn: Binding(
                            get: { store.settings.weatherBoost },
                            set: { on in
                                store.settings.weatherBoost = on
                                Task { await BoostService.refresh(store: store, allowPrompts: true, force: true) }
                            }
                        ))
                        divider
                        toggleRow("Apple Health",
                                  sub: HealthService.shared.isAvailable ? "Save drinks, add water for workouts" : "Not available on this device",
                                  isOn: Binding(
                                    get: { store.settings.healthSync },
                                    set: { on in
                                        store.settings.healthSync = on
                                        guard on else { return }
                                        Task {
                                            _ = await HealthService.shared.requestAuthorization()
                                            await HealthService.shared.syncPending(store.todayEntries)
                                            await BoostService.refresh(store: store, allowPrompts: true, force: true)
                                        }
                                    }
                                  ))
                            .disabled(!HealthService.shared.isAvailable)
                    }

                    group("Gulp AI", foot: GulpServer.isConfigured
                          ? "Sends only progress, goal, streak and reminder times. Never your name, body details, location or Health data."
                          : "This build isn’t connected to the Gulp server, so reminders use Gulp’s built-in messages.") {
                        toggleRow("AI-written reminders", sub: aiSub, isOn: Binding(
                            get: { store.settings.reminders.aiMessages },
                            set: { on in
                                // Turning it on always asks first; turning it off is immediate.
                                if on { askingAIConsent = true } else { store.settings.reminders.aiMessages = false }
                            }
                        ))
                        .disabled(!GulpServer.isConfigured)
                        if store.settings.reminders.aiMessages, GulpServer.isConfigured {
                            divider
                            Button(action: rewriteAI) {
                                HStack {
                                    Text("Write new messages now")
                                        .font(.text(16, .medium))
                                        .foregroundStyle(Theme.primary)
                                    Spacer()
                                    if refreshingAI { ProgressView() }
                                }
                                .padding(.horizontal, 16)
                                .frame(minHeight: 56)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(RowPressStyle())
                            .disabled(refreshingAI)
                        }
                    }

                    group("Sound & feel", foot: "Sounds follow the silent switch and play over your music.") {
                        navRow("Appearance", value: store.settings.appearance.title) { AppearanceSettings() }
                        divider
                        navRow("Sounds", value: soundsValue) { SoundSettings() }
                        divider
                        toggleRow("Haptics", sub: "Little taps on iPhone and Apple Watch",
                                  isOn: $store.settings.haptics)
                    }

                    group("About", foot: "Gulp \(appVersion)") {
                        linkRow("Website", value: GulpServer.websiteURL.host() ?? "", url: GulpServer.websiteURL)
                        divider
                        linkRow("Privacy", value: "", url: GulpServer.websiteURL.appending(path: "privacy"))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .tint(Theme.primary)
            .task {
                notificationStatus = await ReminderScheduler.shared.authorizationStatus()
                updateAIStatus()
            }
            .alert("Share with Cloudflare AI?", isPresented: $askingAIConsent) {
                Button("Not now", role: .cancel) {}
                Button("Allow") {
                    store.settings.reminders.aiMessages = true
                    rewriteAI()
                }
            } message: {
                Text("To write your reminder messages, Gulp sends the Gulp server today's weekday, reminder times, progress (%), daily goal (litres), streak and whether it's a hot day. The server passes them to an AI model run by Cloudflare (Workers AI).\n\nYour name, height, weight, age, location, Apple Health data and drink history are never sent. You can turn this off at any time.")
            }
        }
    }

    // MARK: Values

    private var goalValue: String {
        let range = "\(Volume.format(store.baseGoalML))–\(Volume.format(store.limitML(forGoal: store.baseGoalML)))"
        let mine = store.settings.manualGoalML != nil || store.settings.manualLimitML != nil
        return mine ? "\(range) · set by you" : "\(range) · suggested"
    }

    private var limitSteps: [CalculationStep] {
        HydrationCalculator.explainLimit(forGoal: store.baseGoalML, manual: store.settings.manualLimitML)
    }

    private var profileSummary: String {
        guard let p = store.settings.profile else { return "" }
        return "\(Int(p.heightCm)) cm · \(Int(p.weightKg)) kg"
    }

    private var scheduleValue: String {
        let r = store.settings.reminders
        guard r.enabled else { return "Off" }
        return "Every \(r.intervalHours) h, \(String(format: "%02d", r.startHour))–\(String(format: "%02d", r.endHour))"
    }

    private var soundsValue: String {
        guard store.settings.sounds else { return "Off" }
        let all = Sound.allCases.count
        let on = Sound.allCases.filter { !store.settings.mutedSounds.contains($0.rawValue) }.count
        return on == all ? "All on" : "\(on) of \(all) on"
    }

    private var aiSub: String {
        guard GulpServer.isConfigured else { return "Not available in this build" }
        return store.settings.reminders.aiMessages ? aiStatus : "Fresh, playful reminder messages"
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private func updateAIStatus() {
        if AIReminderCopy.lastError != nil {
            aiStatus = "Couldn’t reach the server · using built-in messages"
        } else if let c = AIReminderCopy.cache, Calendar.current.isDateInToday(c.day) {
            aiStatus = "\(c.messages.count) ready · last written \(c.fetchedAt.formatted(date: .omitted, time: .shortened))"
        } else {
            aiStatus = "Not written yet today"
        }
    }

    private func rewriteAI() {
        refreshingAI = true
        Task {
            await AIReminderCopy.refreshIfNeeded(store: store, force: true)
            refreshingAI = false
            updateAIStatus()
        }
    }

    // MARK: Building blocks

    private func group<Content: View>(_ title: String, foot: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.text(13, .semibold))
                .tracking(0.4)
                .foregroundStyle(Theme.muted)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            Text(foot)
                .font(.text(13))
                .foregroundStyle(Theme.muted)
                .lineSpacing(2)
                .padding(.horizontal, 6)
        }
        .padding(.top, 22)
    }

    private var divider: some View {
        Rectangle().fill(Theme.divider).frame(height: 1)
    }

    private func navRow<Destination: View>(_ label: String, value: String, wrapsValue: Bool = false,
                                           @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            rowLabel(label, value: value, wrapsValue: wrapsValue)
        }
        .buttonStyle(RowPressStyle())
    }

    private func linkRow(_ label: String, value: String, url: URL) -> some View {
        Link(destination: url) {
            rowLabel(label, value: value, symbol: "arrow.up.right")
        }
        .buttonStyle(RowPressStyle())
    }

    private func rowLabel(_ label: String, value: String, symbol: String = "chevron.right", wrapsValue: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.text(16, .medium))
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            Text(value)
                .font(.text(15))
                .foregroundStyle(Theme.muted)
                .lineLimit(wrapsValue ? nil : 1)
                .multilineTextAlignment(.trailing)
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.muted.opacity(0.6))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }

    private func toggleRow(_ label: String, sub: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.text(16, .medium))
                    .foregroundStyle(Theme.ink)
                Text(sub)
                    .font(.text(13))
                    .foregroundStyle(Theme.muted)
            }
        }
        .toggleStyle(GulpToggleStyle())
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
    }
}

/// Rows tint slightly while pressed, like a system list.
private struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Theme.chip : .clear)
    }
}

/// The design's switch: 52×32, primary when on.
struct GulpToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 8)
                Capsule()
                    .fill(configuration.isOn ? Theme.primary : Theme.toggleOff)
                    .frame(width: 52, height: 32)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(.white)
                            .shadow(color: Theme.ink.opacity(0.25), radius: 1.5, y: 1)
                            .padding(2)
                    }
                    .animation(.snappy(duration: 0.2), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .haptic(.selection, trigger: configuration.isOn)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

// MARK: - Siri card

private struct SiriCard: View {
    let defaultML: Int
    @Environment(\.openURL) private var openURL
    @State private var showingPhrases = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "waveform")
                    .font(.system(size: 16, weight: .bold))
                    .frame(width: 36, height: 36)
                    .background(Theme.siriChip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                Text("Log without opening Gulp")
                    .font(.text(15, .semibold))
            }
            Text("“Hey Siri, record 500 ml of water”")
                .font(.display(20, .heavy))
                .lineSpacing(3)
                .padding(.top, 12)
            Text("Or just “Record water” to log \(Volume.format(defaultML)). “Check Gulp” reads today’s total.")
                .font(.text(14))
                .foregroundStyle(Theme.siriSub)
                .padding(.top, 6)
            HStack(spacing: 8) {
                Button("All phrases") { showingPhrases = true }
                    .buttonStyle(SiriPillStyle(fill: Theme.siriChip))
                Button("Open Shortcuts") {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
                .buttonStyle(SiriPillStyle(fill: Theme.siriSecondary))
            }
            .padding(.top, 14)
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.siriCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .sheet(isPresented: $showingPhrases) { SiriPhrases(defaultML: defaultML) }
    }
}

private struct SiriPill: ViewModifier {
    let fill: Color
    func body(content: Content) -> some View {
        content
            .font(.text(14, .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct SiriPillStyle: ButtonStyle {
    let fill: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(SiriPill(fill: fill))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Everything you can say to Siri.
private struct SiriPhrases: View {
    let defaultML: Int
    @Environment(\.dismiss) private var dismiss

    private var phrases: [(String, String)] {
        [
            ("“Hey Siri, record water”", "Logs \(Volume.format(defaultML)). Change it under “Record water” amount."),
            ("“Record 500 ml of water”", "Name any amount. “Record half a litre of water” works too."),
            ("“Record a custom amount of water”", "Siri asks how much."),
            ("“I drank 500 ml of water”", "“Drank” works instead of “record”."),
            ("“Record water in Gulp”", "If another app also answers to “record water”."),
            ("“Hey Siri, check Gulp”", "Tells you today’s total."),
        ]
    }

    var body: some View {
        NavigationStack {
            List(phrases, id: \.0) { phrase, detail in
                VStack(alignment: .leading, spacing: 4) {
                    Text(phrase).font(.display(17, .heavy)).foregroundStyle(Theme.ink)
                    Text(detail).font(.text(14)).foregroundStyle(Theme.muted)
                }
                .padding(.vertical, 4)
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Siri phrases")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(Theme.primary)
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Detail pages

/// Shared look for the pages behind each row.
private struct DetailForm<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        Form { content }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .tint(Theme.primary)
    }
}

private struct GoalSettings: View {
    @Environment(WaterStore.self) private var store

    var body: some View {
        let usingManual = Binding(
            get: { store.settings.manualGoalML != nil },
            set: { store.settings.manualGoalML = $0 ? store.baseGoalML : nil }
        )
        DetailForm(title: "Goal") {
            Section {
                HStack(spacing: 0) {
                    LabeledContent("Today’s goal") {
                        Text(Volume.format(store.dailyGoalML))
                            .font(.display(17, .black))
                            .foregroundStyle(Theme.primary)
                    }
                    if store.settings.profile != nil || store.settings.manualGoalML != nil || (store.todayBoost?.totalML ?? 0) > 0 {
                        CalculationInfoButton(title: "Today’s goal", steps: todayGoalSteps)
                    }
                }
                if let boost = store.todayBoost, boost.totalML > 0 {
                    LabeledContent("Base goal", value: Volume.format(store.baseGoalML))
                    if boost.weatherML > 0, let t = boost.feelsLikeC {
                        HStack(spacing: 0) {
                            LabeledContent("Hot day (feels \(Int(t.rounded())) °C)", value: "+\(Volume.format(boost.weatherML))")
                            CalculationInfoButton(title: "Hot-day boost", steps: BoostService.explainWeather(boost, feelsLikeC: t),
                                                  showsWeatherAttribution: true)
                        }
                        WeatherAttributionView()
                    }
                    if boost.exerciseML > 0 {
                        HStack(spacing: 0) {
                            LabeledContent("Workout (\(boost.exerciseMinutes) min)", value: "+\(Volume.format(boost.exerciseML))")
                            CalculationInfoButton(title: "Workout boost", steps: BoostService.explainExercise(boost))
                        }
                    }
                }
            }
            Section {
                Toggle("Set goal myself", isOn: usingManual)
                if let manual = store.settings.manualGoalML {
                    Stepper(value: Binding(get: { manual }, set: { store.settings.manualGoalML = $0 }),
                            in: 500...6000, step: 100) {
                        LabeledContent("My goal", value: Volume.format(manual))
                    }
                }
            } footer: {
                if store.settings.profile != nil {
                    Text("Gulp suggests a goal based on your details. This is a general estimate, not medical advice. Follow your doctor’s guidance if you have kidney, heart or other conditions.")
                } else {
                    Text("Add your height, weight and activity under About you to get a suggested goal.")
                }
            }
            Section {
                Toggle("Set my own max", isOn: usingManualLimit)
                if let manual = store.settings.manualLimitML {
                    Stepper(value: Binding(get: { manual }, set: { store.settings.manualLimitML = $0 }),
                            in: limitRange, step: 100) {
                        LabeledContent("My max", value: Volume.format(manual))
                    }
                }
                let max = store.limitML(forGoal: store.baseGoalML)
                if max != store.settings.manualLimitML {
                    HStack(spacing: 0) {
                        LabeledContent("Max a day", value: Volume.format(max))
                        CalculationInfoButton(title: "Daily max",
                                              steps: HydrationCalculator.explainLimit(forGoal: store.baseGoalML, manual: store.settings.manualLimitML))
                    }
                }
            } header: {
                Text("Healthy range")
            } footer: {
                Text("Your goal is the bottom of the range. Past the max, Today, History and Apple Watch turn red and Gulp gets too full. Hot days and workouts can raise today’s range.")
            }
        }
    }

    private var todayGoalSteps: [CalculationStep] {
        var steps = store.explainBaseGoal()
        if let boost = store.todayBoost, boost.totalML > 0 {
            let base = Volume.format(store.baseGoalML)
            var parts = ["\(base) base goal"]
            if boost.weatherML > 0 { parts.append("\(Volume.format(boost.weatherML)) for heat") }
            if boost.exerciseML > 0 { parts.append("\(Volume.format(boost.exerciseML)) for workouts") }
            steps.append(.init("Today’s goal", "\(parts.joined(separator: " + ")) = \(Volume.format(store.dailyGoalML))"))
        }
        return steps
    }

    private var usingManualLimit: Binding<Bool> {
        Binding(
            get: { store.settings.manualLimitML != nil },
            set: { on in
                let suggested = HydrationCalculator.upperLimitML(forGoal: store.baseGoalML)
                store.settings.manualLimitML = on ? Int((Double(suggested) / 100).rounded()) * 100 : nil
            }
        )
    }

    /// From a little above the goal to 7 L: more than that in a day isn't safe for anyone.
    private var limitRange: ClosedRange<Int> {
        let low = Int((Double(store.baseGoalML + 250) / 100).rounded(.up)) * 100
        return low...max(7000, low)
    }
}

private struct AppearanceSettings: View {
    @Environment(WaterStore.self) private var store

    var body: some View {
        @Bindable var store = store
        DetailForm(title: "Appearance") {
            Section {
                Picker("Appearance", selection: $store.settings.appearance) {
                    ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } footer: {
                Text("System follows your iPhone’s light and dark setting.")
            }
        }
    }
}

private struct AboutYouSettings: View {
    @Environment(WaterStore.self) private var store

    var body: some View {
        ProfileEditor(profile: Binding(
            get: { store.settings.profile ?? UserProfile() },
            set: { store.settings.profile = $0 }
        ), manualGoalML: store.settings.manualGoalML)
        .navigationTitle("About you")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .tint(Theme.primary)
        .toolbar {
            if store.settings.healthSync {
                ToolbarItem(placement: .primaryAction) {
                    Button("Import from Health", systemImage: "arrow.down.heart") {
                        Task {
                            let body = await HealthService.shared.latestBody()
                            var p = store.settings.profile ?? UserProfile()
                            if let h = body.heightCm { p.heightCm = h.rounded() }
                            if let w = body.weightKg { p.weightKg = w.rounded() }
                            store.settings.profile = p
                        }
                    }
                }
            }
        }
    }
}

/// Sounds on or off, all at once or one by one, with a button to hear each.
private struct SoundSettings: View {
    @Environment(WaterStore.self) private var store

    var body: some View {
        @Bindable var store = store
        DetailForm(title: "Sounds") {
            Section {
                Toggle("Sounds", isOn: $store.settings.sounds)
            } footer: {
                Text("Made for Gulp from real water physics. They follow the silent switch and play over your music.")
            }
            ForEach(Sound.groups, id: \.title) { group in
                Section {
                    ForEach(group.sounds, id: \.self) { row($0) }
                } header: {
                    Text(group.title)
                } footer: {
                    if let footer = group.footer { Text(footer) }
                }
            }
            .disabled(!store.settings.sounds)
        }
    }

    private func row(_ sound: Sound) -> some View {
        HStack(spacing: 12) {
            Button {
                sound.preview()
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.primary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Play \(sound.title)")
            Toggle(isOn: Binding(
                get: { !store.settings.mutedSounds.contains(sound.rawValue) },
                set: { on in
                    if on { store.settings.mutedSounds.remove(sound.rawValue) } else { store.settings.mutedSounds.insert(sound.rawValue) }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sound.title)
                    Text(sound.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct ScheduleSettings: View {
    @Environment(WaterStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Binding var notificationStatus: UNAuthorizationStatus

    var body: some View {
        @Bindable var store = store
        let r = $store.settings.reminders
        DetailForm(title: "Schedule") {
            Section {
                if notificationStatus == .denied {
                    Button {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    } label: {
                        Label("Notifications are off. Open Settings", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.behind)
                    }
                }
                Toggle("Reminders", isOn: r.enabled)
                    .onChange(of: store.settings.reminders.enabled) { _, on in
                        guard on else { return }
                        Task {
                            _ = await ReminderScheduler.shared.requestAuthorization()
                            notificationStatus = await ReminderScheduler.shared.authorizationStatus()
                            ReminderScheduler.shared.reschedule(store: store)
                        }
                    }
                if store.settings.reminders.enabled {
                    if #available(iOS 26.0, *) {
                        Toggle("Show in Dynamic Island", isOn: r.showLiveActivity)
                    }
                    Stepper(value: r.intervalHours, in: 1...6) {
                        LabeledContent("Every", value: "\(store.settings.reminders.intervalHours) hour\(store.settings.reminders.intervalHours == 1 ? "" : "s")")
                    }
                    Picker("From", selection: r.startHour) {
                        ForEach(0..<24, id: \.self) { Text(hourLabel($0)).tag($0) }
                    }
                    Picker("Until", selection: r.endHour) {
                        ForEach(0..<24, id: \.self) { Text(hourLabel($0)).tag($0) }
                    }
                    let now = Date.now
                    let slots = ReminderScheduler.slots(for: store.settings.reminders, on: now, calendar: .current)
                    HStack(spacing: 0) {
                        LabeledContent("Reminders per day", value: "\(slots.count)")
                        CalculationInfoButton(title: "Reminders per day", steps: scheduleSteps(slots: slots))
                    }
                    TimelineView(.everyMinute) { context in
                        if let next = ReminderScheduler.nextReminderEstimate(store: store, now: context.date) {
                            HStack(spacing: 0) {
                                LabeledContent("Next reminder estimate", value: Volume.format(next.amountML))
                                CalculationInfoButton(title: "Next reminder amount", steps: next.steps)
                            }
                        }
                    }
                }
            } footer: {
                Text("Each reminder tells you how much to drink: what’s left of today’s goal split across the remaining reminders. Long-press a reminder to mark it done, type a different amount or snooze.")
            }
        }
    }

    private func scheduleSteps(slots: [Date]) -> [CalculationStep] {
        let r = store.settings.reminders
        let from = hourLabel(r.startHour)
        let until = hourLabel(r.endHour)
        if r.endHour < r.startHour {
            return [.init("Reminder hours", "\(until) is before \(from), so Gulp plans 0 reminders.")]
        }
        let hours = max(r.intervalHours, 1)
        let interval = hours == 1 ? "hour" : "\(hours) hours"
        let times = slots.map { $0.formatted(date: .omitted, time: .shortened) }.joined(separator: ", ")
        var steps = [
            CalculationStep("Your schedule", "Gulp starts at \(from) and counts every \(interval) through \(until)."),
            CalculationStep("Planned reminders (\(slots.count))", times)
        ]
        if r.smart {
            steps.append(.init("Smart timing", "Gulp may skip one after a drink or add a catch-up reminder."))
        }
        return steps
    }

    private func hourLabel(_ h: Int) -> String {
        let d = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: .now) ?? .now
        return d.formatted(date: .omitted, time: .shortened)
    }
}

private struct QuickAddSettings: View {
    @Environment(WaterStore.self) private var store

    var body: some View {
        @Bindable var store = store
        DetailForm(title: "Quick-add amounts") {
            Section {
                ForEach(store.settings.quickAddOptions.indices, id: \.self) { i in
                    Stepper(value: $store.settings.quickAddOptions[i], in: 50...2000, step: 50) {
                        LabeledContent(i == 1 ? "Your usual glass" : "Button \(i + 1)",
                                       value: Volume.format(store.settings.quickAddOptions[i]))
                    }
                }
            } footer: {
                Text("The middle one is your usual glass: the big button on Today. All three also appear on the widget and Apple Watch.")
            }
        }
    }
}

private struct SiriAmountSettings: View {
    @Environment(WaterStore.self) private var store

    var body: some View {
        @Bindable var store = store
        DetailForm(title: "“Record water” amount") {
            Section {
                Stepper(value: $store.settings.siriDefaultML, in: 50...3000, step: 50) {
                    LabeledContent("Amount", value: Volume.format(store.settings.siriDefaultML))
                }
            } footer: {
                Text("What “Hey Siri, record water” logs when you don’t name an amount.")
            }
        }
    }
}

/// Height, weight and lifestyle — shared by onboarding and settings.
struct ProfileEditor: View {
    @Binding var profile: UserProfile
    var manualGoalML: Int?

    var body: some View {
        Form {
            Section("Body") {
                numberRow("Height", value: $profile.heightCm, unit: "cm", range: 100...230)
                numberRow("Weight", value: $profile.weightKg, unit: "kg", range: 30...250)
                Stepper(value: $profile.age, in: 10...110) {
                    LabeledContent("Age", value: "\(profile.age)")
                }
                Picker("Sex", selection: $profile.sex) {
                    ForEach(BiologicalSex.allCases) { Text($0.label).tag($0) }
                }
            }
            Section("Lifestyle") {
                Picker("Activity", selection: $profile.activity) {
                    ForEach(ActivityLevel.allCases) { Text($0.label).tag($0) }
                }
                Picker("Climate", selection: $profile.climate) {
                    ForEach(Climate.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Pregnant or breastfeeding", isOn: $profile.isPregnantOrNursing)
            }
            Section {
                HStack(spacing: 0) {
                    LabeledContent("Suggested") {
                        Text(Volume.format(HydrationCalculator.dailyGoalML(for: profile)))
                            .font(.display(20, .black))
                            .foregroundStyle(Theme.primary)
                            .contentTransition(.numericText())
                            .animation(.snappy, value: profile)
                    }
                    CalculationInfoButton(title: "Suggested goal",
                                          steps: HydrationCalculator.explainGoal(for: profile, manualGoalML: manualGoalML))
                }
            } footer: {
                Text("With Hot days on, live weather replaces the climate setting in your daily goal.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
    }

    private func numberRow(_ title: String, value: Binding<Double>, unit: String, range: ClosedRange<Double>) -> some View {
        let clamped = Binding(
            get: { value.wrappedValue },
            set: { value.wrappedValue = min(max($0, range.lowerBound), range.upperBound) }
        )
        return LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(unit, value: clamped, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 80)
                Text(unit).foregroundStyle(.secondary)
            }
        }
    }
}
