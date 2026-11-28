import SwiftUI

struct OnboardingView: View {
    @Environment(WaterStore.self) private var store
    @State private var step = 0
    @State private var profile = UserProfile()
    @State private var demoProgress = 0.1

    var body: some View {
        ZStack {
            BubbleBackground()
            switch step {
            case 0: welcome
            case 1: aboutYou
            default: reminders
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: step)
    }

    private var welcome: some View {
        VStack(spacing: 24) {
            Spacer()
            WhaleMascot(progress: demoProgress, size: 240)
                .task {
                    // Little "fill me up" demo
                    for target in [0.35, 0.7, 1.0] {
                        try? await Task.sleep(for: .milliseconds(900))
                        withAnimation(.easeInOut(duration: 0.9)) { demoProgress = target }
                    }
                }
            VStack(spacing: 10) {
                Text("Hi, I'm Gulp!")
                    .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                Text("Keep me full and I'll keep you happy. Tell me a bit about yourself and I'll work out how much water you need each day.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.ink.opacity(0.7))
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 28)
            Spacer()
            primaryButton("Let's go") { step = 1 }
                .padding(.horizontal, 24)
            Button("Skip, use \(Volume.format(HydrationCalculator.defaultGoalML)) a day") { finish(withProfile: false) }
                .font(.subheadline.weight(.semibold))
                .padding(.bottom)
        }
        .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity)))
    }

    private var aboutYou: some View {
        VStack(spacing: 0) {
            Text("About you")
                .font(.system(.title, design: .rounded, weight: .heavy))
                .foregroundStyle(Theme.ink)
                .padding(.top, 24)
            ProfileEditor(profile: $profile)
            Text("A general estimate, not medical advice.")
                .font(.footnote)
                .foregroundStyle(Theme.ink.opacity(0.6))
                .padding(.top, 4)
            primaryButton("Use \(Volume.format(HydrationCalculator.dailyGoalML(for: profile))) a day") { step = 2 }
                .padding(.horizontal, 24)
                .padding(.bottom)
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    private var reminders: some View {
        VStack(spacing: 24) {
            Spacer()
            ZStack {
                WhaleMascot(progress: 0.6, size: 180)
                Image(systemName: "bell.badge.fill")
                    .font(.system(size: 40))
                    .symbolRenderingMode(.multicolor)
                    .symbolEffect(.wiggle, options: .repeating)
                    .offset(x: 80, y: -70)
            }
            VStack(spacing: 10) {
                Text("Gentle nudges")
                    .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                Text("I'll remind you every 3 hours between 8 AM and 10 PM and tell you exactly how much to drink. Mark it done right from the notification. You can change all of this in Settings.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.ink.opacity(0.7))
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 28)
            Spacer()
            primaryButton("Turn on reminders") {
                Task {
                    _ = await ReminderScheduler.shared.requestAuthorization()
                    finish(withProfile: true)
                }
            }
            .padding(.horizontal, 24)
            Button("Not now") {
                store.settings.reminders.enabled = false
                finish(withProfile: true)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.bottom)
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(.headline, design: .rounded, weight: .bold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Theme.water, in: Capsule())
                .foregroundStyle(.white)
        }
        .buttonStyle(SquishStyle())
    }

    private func finish(withProfile: Bool) {
        if withProfile { store.settings.profile = profile }
        store.settings.hasOnboarded = true
    }
}
