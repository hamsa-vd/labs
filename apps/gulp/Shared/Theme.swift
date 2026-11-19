import CoreText
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Colours from the "Gulp redesign" canvas. Each adaptive token has a light and a dark value;
/// watchOS always uses the dark one.
enum Theme {
    // MARK: Water

    static let waterTop = Color(hex: 0x5BBEFF)
    static let waterBottom = Color(hex: 0x1565E8)
    /// Whale eye and mouth.
    static let deep = Color(hex: 0x0B3A8C)
    static let blush = Color(hex: 0xFF8FB1)
    /// The whale's cheeks when it's had too much: a little green about the gills.
    static let queasy = Color(hex: 0x8FD18F)

    static let water = LinearGradient(colors: [waterTop, waterBottom], startPoint: .top, endPoint: .bottom)

    // MARK: Surfaces and text

    static let bg = adaptive(0xEEF5FF, 0x061226)
    static let surface = adaptive(0xFFFFFF, 0x0F2140)
    static let ink = adaptive(0x0A2540, 0xEAF3FF)
    static let muted = adaptive(0x4A6385, 0xA3B8D6)
    static let track = adaptive(0xDCE8F7, 0x1C3358)
    static let divider = adaptive(0xE6EEF8, 0x1A2E50)
    /// Small tinted chips: the drink-row icon, the "When" button.
    static let chip = adaptive(0xE3EEFC, 0x16305A)

    // MARK: Accent

    static let primary = adaptive(0x1565E8, 0x4C9AFF)
    static let primaryInk = adaptive(0xFFFFFF, 0x03122B)
    static let primaryShadow = adaptive(0x1565E8, 0x4C9AFF, lightAlpha: 0.28, darkAlpha: 0.25)

    // MARK: Whale

    static let whaleEmpty = adaptive(0xD5E6FB, 0x142B4D)
    static let whaleStroke = adaptive(0x8EC2FF, 0x2F6FD0)
    static let whaleTail = adaptive(0x8EC2FF, 0x2F6FD0)
    static let bubbleEdge = adaptive(0x1565E8, 0x8EC2FF, lightAlpha: 0.55, darkAlpha: 0.75)
    static let bubbleFill = adaptive(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.4, darkAlpha: 0.12)

    // MARK: Status

    static let streakBg = adaptive(0xFFEBD6, 0x3A2412)
    static let streakInk = adaptive(0x8A3700, 0xFFB46B)
    static let ahead = adaptive(0x1565E8, 0x6AACFF)
    static let behind = adaptive(0xA34A00, 0xF5B14C)
    /// Drunk more than the healthy range.
    static let over = adaptive(0xD12B3A, 0xFF6B76)
    static let toastBg = adaptive(0x0A2540, 0xEAF3FF)
    static let toastInk = adaptive(0xFFFFFF, 0x0A2540)
    static let toastLink = adaptive(0x8EC2FF, 0x1565E8)

    // MARK: Chart

    static let barMet = primary
    static let barToday = adaptive(0x8EC2FF, 0x3D7BD6)
    static let barMissed = adaptive(0xB8D3F2, 0x274A7A)
    static let goalLine = adaptive(0x8DA6C6, 0x5A7398)

    // MARK: Tab bar

    static let tabBg = adaptive(0xF8FBFF, 0x081630)
    static let tabBorder = adaptive(0xD9E5F4, 0x1A2E50)
    static let tabIdle = adaptive(0x55698A, 0x8DA3C4)

    // MARK: Settings

    static let toggleOff = adaptive(0xB7C7DC, 0x2A4468)
    static let siriCard = adaptive(0x0A2540, 0x0F2140)
    static let siriSub = Color(hex: 0xB9CCE6)
    static let siriSecondary = Color(hex: 0x1B3A63)
    static let siriChip = Color(hex: 0x1565E8)

    // MARK: Older names, kept so every view compiles while screens move to the new tokens

    static let skyTop = bg
    static let skyBottom = bg
    static let card = surface
    /// The empty, glassy part of the whale / glass.
    static let glass = whaleEmpty

    static var sky: LinearGradient {
        LinearGradient(colors: [skyTop, skyBottom], startPoint: .top, endPoint: .bottom)
    }

    private static func adaptive(_ light: UInt32, _ dark: UInt32,
                                 lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        let l = UIColor(hex: light, alpha: lightAlpha)
        let d = UIColor(hex: dark, alpha: darkAlpha)
        #if os(watchOS)
        return Color(uiColor: d) // watchOS is always dark
        #else
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? d : l })
        #endif
    }
}

/// The design's two typefaces, bundled in `Shared/Fonts` (SIL Open Font License):
/// Nunito for numbers, titles and buttons, Inter for everything else.
/// Both are variable fonts; each weight is picked by its named instance.
enum GulpFonts {
    /// Registers the bundled fonts for this process once. Touched by every font helper below,
    /// so the app, the widget and the Watch app don't need an Info.plist entry.
    static let registered: Bool = {
        for name in ["Nunito-Variable", "Inter-Variable"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return true
    }()

    fileprivate static func style(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<12.5: .caption
        case ..<14.5: .footnote
        case ..<15.5: .subheadline
        case ..<17.5: .body
        case ..<21: .title3
        case ..<26: .title2
        case ..<30: .title
        default: .largeTitle
        }
    }
}

extension Font {
    /// Nunito. Weights: `.bold` 700, `.heavy` 800, `.black` 900.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .heavy) -> Font {
        _ = GulpFonts.registered
        let instance = switch weight {
        case .black: "Black"
        case .heavy: "ExtraBold"
        case .bold: "Bold"
        case .semibold: "SemiBold"
        default: "Regular"
        }
        return .custom("Nunito-\(instance)", size: size, relativeTo: GulpFonts.style(for: size))
    }

    /// Inter. Weights: `.regular` 400, `.medium` 500, `.semibold` 600, `.bold` 700.
    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        _ = GulpFonts.registered
        let instance = switch weight {
        case .medium: "Medium"
        case .semibold: "SemiBold"
        case .bold, .heavy, .black: "Bold"
        default: "Regular"
        }
        return .custom("Inter-\(instance)", size: size, relativeTo: GulpFonts.style(for: size))
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

/// Flat page background. The floating bubbles live in the app (`bubbleField()` / `bubbleLens()`),
/// above the content, so they can magnify what they pass over.
struct BubbleBackground: View {
    var body: some View {
        Theme.bg.ignoresSafeArea()
    }
}
