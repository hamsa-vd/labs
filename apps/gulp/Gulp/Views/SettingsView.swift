import AppIntents
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Environment(WaterStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var refreshingAI = false
    @State private var aiStatus = ""
    @State private var askingAIConsent = false

    var body: some View {
        NavigationStack {
            Form {
                siriSection
                goalSection
                extrasSection
                remindersSection
                aiSection
                quickAddSection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(Theme.sky.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task {
                notificationStatus = await ReminderScheduler.shared.authorizationStatus()
                updateAIStatus()
            }
        }
    }

    // MARK: Siri

    private var siriSection: some View {
        @Bindable var store = store
        return Section {
            Stepper(value: $store.settings.siriDefaultML, in: 50...3000, step: 50) {
                LabeledContent("Amount per “Record Water”", value: Volume.format(store.settings.siriDefaultML))
            }
            ShortcutsLink()
                .shortcutsLinkStyle(.automaticOutline)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
        } header: {
            Label("Siri", systemImage: "waveform")
        } footer: {
            Text("Say “Hey Siri, Record Water” (or “Record water in Gulp”) to log this amount. Name an amount — “Record 500 ml of water”, “Record half a litre of water” — or say “Record a custom amount of water” and Siri will ask. “Hey Siri, Check Gulp” tells you today's total.")
        }
    }

    // MARK: Goal

    private var goalSection: some View {
        @Bindable var store = store
        let usingManual = Binding(
            get: { store.settings.manualGoalML != nil },
            set: { store.settings.manualGoalML = $0 ? store.baseGoalML : nil }
        )
        return Section {
            LabeledContent("Today's goal") {
                Text(Volume.format(store.dailyGoalML))
                    .font(.system(.body, design: .rounded, weight: .bold))
                    .foregroundStyle(Theme.waterBottom)
            }
            if let boost = store.todayBoost, boost.totalML > 0 {
                LabeledContent("Base goal", value: Volume.format(store.baseGoalML))
                if boost.weatherML > 0, let t = boost.feelsLikeC {
                    LabeledContent("Hot day (feels \(Int(t.rounded()))°C)", value: "+\(Volume.format(boost.weatherML))")
                    WeatherAttributionView()
                }
                if boost.exerciseML > 0 {
                    LabeledContent("Workout (\(boost.exerciseMinutes) min)", value: "+\(Volume.format(boost.exerciseML))")
                }
            }
            NavigationLink {
                ProfileEditor(profile: Binding(
                    get: { store.settings.profile ?? UserProfile() },
                    set: { store.settings.profile = $0 }
                ))
                .navigationTitle("About you")
            } label: {
                LabeledContent("About you", value: store.settings.profile == nil ? "Not set" : profileSummary)
            }
            Toggle("Set goal manually", isOn: usingManual)
            if let manual = store.settings.manualGoalML {
                Stepper(value: Binding(get: { manual }, set: { store.settings.manualGoalML = $0 }),
                        in: 500...6000, step: 100) {
                    LabeledContent("Manual goal", value: Volume.format(manual))
                }
            }
        } header: {
            Label("Daily goal", systemImage: "target")
        } footer: {
            if let calc = store.calculatedGoalML {
                Text("Based on your details we recommend \(Volume.format(calc)) a day. This is a general estimate, not medical advice — follow your doctor's guidance if you have kidney, heart or other conditions.")
            } else {
                Text("Add your height, weight and activity to get a personalised goal.")
            }
        }
    }

    private var profileSummary: String {
        guard let p = store.settings.profile else { return "" }
        return "\(Int(p.heightCm)) cm · \(Int(p.weightKg)) kg"
    }

    // MARK: Health + weather

    private var extrasSection: some View {
        @Bindable var store = store
        return Section {
            Toggle(isOn: Binding(
                get: { store.settings.weatherBoost },
                set: { on in
                    store.settings.weatherBoost = on
                    Task { await BoostService.refresh(store: store, allowPrompts: true, force: true) }
                }
            )) {
                Label("Hot-day boost", systemImage: "sun.max.fill")
            }
            Toggle(isOn: Binding(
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
            )) {
                Label("Apple Health", systemImage: "heart.fill")
            }
            .disabled(!HealthService.shared.isAvailable)
            if store.settings.healthSync {
                Button("Import height & weight from Health", systemImage: "arrow.down.heart") {
                    Task {
                        let body = await HealthService.shared.latestBody()
                        var p = store.settings.profile ?? UserProfile()
                        if let h = body.heightCm { p.heightCm = h.rounded() }
                        if let w = body.weightKg { p.weightKg = w.rounded() }
                        store.settings.profile = p
                    }
                }
            }
        } header: {
            Label("Smart goal", systemImage: "sparkles")
        } footer: {
            Text("Hot-day boost adds up to 750 ml when it feels 26 °C or hotter, using your rough location (about 1 km) and Apple Weather. Apple Health saves every drink to Health and adds about 0.7 L per hour of exercise.")
        }
    }

    // MARK: Reminders

    private var remindersSection: some View {
        @Bindable var store = store
        let r = $store.settings.reminders
        return Section {
            if notificationStatus == .denied {
                Button {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                } label: {
                    Label("Notifications are off — open Settings", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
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
                Stepper(value: r.intervalHours, in: 1...6) {
                    LabeledContent("Every", value: "\(store.settings.reminders.intervalHours) hour\(store.settings.reminders.intervalHours == 1 ? "" : "s")")
                }
                Picker("From", selection: r.startHour) {
                    ForEach(0..<24, id: \.self) { Text(hourLabel($0)).tag($0) }
                }
                Picker("Until", selection: r.endHour) {
                    ForEach(0..<24, id: \.self) { Text(hourLabel($0)).tag($0) }
                }
                LabeledContent("Reminders per day", value: "\(slotsPerDay)")
                Toggle("Smart timing", isOn: r.smart)
            }
        } header: {
            Label("Reminders", systemImage: "bell.fill")
        } footer: {
            Text("Each reminder tells you how much to drink: what's left of today's goal split across the remaining reminders. Smart timing skips a reminder if you drank in the last 45 minutes, adds a catch-up nudge when you fall behind, and asks for less close to bedtime. Long-press a reminder to mark it done, type a different amount or snooze.")
        }
    }

    private var aiSection: some View {
        @Bindable var store = store
        return Section {
            Toggle(isOn: Binding(
                get: { store.settings.reminders.aiMessages },
                set: { on in
                    // Turning it on always asks first; turning it off is immediate.
                    if on { askingAIConsent = true } else { store.settings.reminders.aiMessages = false }
                }
            )) {
                Label("AI-written messages", systemImage: "wand.and.stars")
            }
            .disabled(!GulpServer.isConfigured)
            .alert("Share with Cloudflare AI?", isPresented: $askingAIConsent) {
                Button("Not now", role: .cancel) {}
                Button("Allow") {
                    store.settings.reminders.aiMessages = true
                    Task {
                        await AIReminderCopy.refreshIfNeeded(store: store, force: true)
                        updateAIStatus()
                    }
                }
            } message: {
                Text("To write your reminder messages, Gulp sends the Gulp server today's weekday, reminder times, progress (%), daily goal (litres), streak and whether it's a hot day. The server passes them to an AI model run by Cloudflare (Workers AI).\n\nYour name, height, weight, age, location, Apple Health data and drink history are never sent. You can turn this off at any time.")
            }
            if store.settings.reminders.aiMessages, GulpServer.isConfigured {
                LabeledContent("Status", value: aiStatus)
                Button {
                    refreshingAI = true
                    Task {
                        await AIReminderCopy.refreshIfNeeded(store: store, force: true)
                        refreshingAI = false
                        updateAIStatus()
                    }
                } label: {
                    HStack {
                        Text("Write new messages now")
                        if refreshingAI { Spacer(); ProgressView() }
                    }
                }
                .disabled(refreshingAI)
            }
        } header: {
            Label("Gulp AI", systemImage: "sparkle")
        } footer: {
            Text(GulpServer.isConfigured
                 ? "Optional. An AI model run by Cloudflare (via the Gulp server) writes fresh, playful reminder messages a few times a day. Only today's progress, goal, streak, reminder times and whether it's a hot day are sent — never your name, body details, location or Apple Health data. When it's off, or the day's AI allowance is used up, Gulp uses its built-in messages."
                 : "This build isn't connected to the Gulp server yet, so reminders use Gulp's built-in messages.")
        }
    }

    private func updateAIStatus() {
        if let error = AIReminderCopy.lastError {
            aiStatus = "Couldn't reach the Gulp server (\(error)). Using built-in messages for now."
        } else if let c = AIReminderCopy.cache, Calendar.current.isDateInToday(c.day) {
            aiStatus = "\(c.messages.count) messages · \(c.fetchedAt.formatted(date: .omitted, time: .shortened))"
        } else {
            aiStatus = "Not fetched yet today"
        }
    }

    private var slotsPerDay: Int {
        ReminderScheduler.slots(for: store.settings.reminders, on: .now, calendar: .current).count
    }

    private func hourLabel(_ h: Int) -> String {
        let d = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: .now) ?? .now
        return d.formatted(date: .omitted, time: .shortened)
    }

    // MARK: Quick add / about

    private var quickAddSection: some View {
        @Bindable var store = store
        return Section {
            ForEach(store.settings.quickAddOptions.indices, id: \.self) { i in
                Stepper(value: $store.settings.quickAddOptions[i], in: 50...2000, step: 50) {
                    LabeledContent("Button \(i + 1)", value: Volume.format(store.settings.quickAddOptions[i]))
                }
            }
        } header: {
            Label("Quick-add buttons", systemImage: "square.grid.2x2.fill")
        } footer: {
            Text("Also used by the widget and Apple Watch.")
        }
    }

    private var aboutSection: some View {
        Section {
            Link(destination: GulpServer.websiteURL) {
                Label("Gulp website", systemImage: "globe")
            }
            Link(destination: GulpServer.websiteURL.appending(path: "privacy")) {
                Label("Privacy", systemImage: "hand.raised.fill")
            }
        }
    }
}

/// Height, weight and lifestyle — shared by onboarding and settings.
struct ProfileEditor: View {
    @Binding var profile: UserProfile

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
                LabeledContent("Recommended") {
                    Text(Volume.format(HydrationCalculator.dailyGoalML(for: profile)))
                        .font(.system(.title3, design: .rounded, weight: .heavy))
                        .foregroundStyle(Theme.waterBottom)
                        .contentTransition(.numericText())
                        .animation(.snappy, value: profile)
                }
            } footer: {
                Text("About 33 ml per kg of body weight (30 ml if 65+), adjusted for height when BMI is over 30, plus extra for activity, heat and pregnancy. With Hot-day boost on, live weather replaces the climate setting.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.sky.ignoresSafeArea())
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
