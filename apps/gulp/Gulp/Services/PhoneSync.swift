import Foundation
import WatchConnectivity

/// Phone side of the Watch link: sends today's drinks + goal to the Watch and
/// receives drinks logged on the Watch.
final class PhoneSync: NSObject, WCSessionDelegate {
    static let shared = PhoneSync()

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor
    func push(store: WaterStore) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        guard let today = try? JSONEncoder().encode(store.todayEntries) else { return }
        let context: [String: Any] = [
            "today": today,
            "goal": store.dailyGoalML,
            "limit": store.dailyLimitML,
            "quick": store.settings.quickAddOptions,
            "haptics": store.settings.haptics,
            "sent": Date.now.timeIntervalSince1970,
        ]
        try? session.updateApplicationContext(context)
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.push(store: WaterStore.shared) }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Switching to a different watch: reactivate for the new one.
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        receive(userInfo)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    private func receive(_ payload: [String: Any]) {
        guard let data = payload["entry"] as? Data,
              let entry = try? JSONDecoder().decode(DrinkEntry.self, from: data) else { return }
        Task { @MainActor in
            WaterStore.shared.insertIfMissing(entry)
        }
    }
}
