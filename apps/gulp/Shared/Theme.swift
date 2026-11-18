import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum Theme {
    static let waterTop = Color(red: 0.36, green: 0.82, blue: 0.98)
    static let waterBottom = Color(red: 0.10, green: 0.47, blue: 0.95)
    static let deep = Color(red: 0.05, green: 0.27, blue: 0.62)
    static let blush = Color(red: 1.0, green: 0.55, blue: 0.62)

    static let water = LinearGradient(colors: [waterTop, waterBottom], startPoint: .top, endPoint: .bottom)

    static let skyTop = adaptive(light: UIColor(red: 0.90, green: 0.97, blue: 1.0, alpha: 1),
                                 dark: UIColor(red: 0.03, green: 0.09, blue: 0.20, alpha: 1))
    static let skyBottom = adaptive(light: UIColor(red: 0.78, green: 0.91, blue: 1.0, alpha: 1),
                                    dark: UIColor(red: 0.02, green: 0.16, blue: 0.33, alpha: 1))
    static let card = adaptive(light: UIColor.white.withAlphaComponent(0.75),
                               dark: UIColor.white.withAlphaComponent(0.08))
    /// The empty, glassy part of the droplet / glass.
    static let glass = adaptive(light: UIColor.white.withAlphaComponent(0.6),
                                dark: UIColor(red: 0.45, green: 0.75, blue: 1.0, alpha: 0.16))
    static let ink = adaptive(light: UIColor(red: 0.04, green: 0.20, blue: 0.40, alpha: 1),
                              dark: UIColor(red: 0.85, green: 0.94, blue: 1.0, alpha: 1))

    static var sky: LinearGradient {
        LinearGradient(colors: [skyTop, skyBottom], startPoint: .top, endPoint: .bottom)
    }

    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        #if os(watchOS)
        return Color(uiColor: dark) // watchOS is always dark
        #else
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
        #endif
    }
}

/// Soft sky gradient. The floating bubbles live in the app (`bubbleField()` / `bubbleLens()`),
/// above the content, so they can magnify what they pass over.
struct BubbleBackground: View {
    var body: some View {
        Theme.sky.ignoresSafeArea()
    }
}
