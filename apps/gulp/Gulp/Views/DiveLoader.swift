import SwiftUI
import UIKit

/// The little whale on the way into Deepglow, filling with water as the dive loads.
///
/// Loading the dive's models holds the main thread for a few hundred milliseconds at a time, which freezes any
/// SwiftUI animation. So this one is Core Animation: the bob and the slosh run in the render server and keep
/// moving through those stalls. It's two pictures of the whale, empty and full, with the full one seen through
/// a wavy mask that rises with `loaded`.
struct DiveLoader: UIViewRepresentable {
    /// 0 to 1: how full the whale is.
    var loaded: Double
    var size: CGFloat

    func makeUIView(context _: Context) -> LoaderView {
        LoaderView(size: size)
    }

    func updateUIView(_ view: LoaderView, context _: Context) {
        view.setLoaded(loaded)
    }

    func sizeThatFits(_: ProposedViewSize, uiView _: LoaderView, context _: Context) -> CGSize? {
        CGSize(width: size, height: size * WhaleMascot.aspect)
    }

    final class LoaderView: UIView {
        private let bob = CALayer()
        private let empty = CALayer()
        private let full = CALayer()
        private let water = CAShapeLayer()
        private let size: CGSize
        private var shownLoaded = -1.0

        /// Where the whale's water sits at empty and at full, as fractions of its height from the top.
        private static let emptyLine: CGFloat = 0.97
        private static let fullLine: CGFloat = 0.06
        private static let bobPeriod: CFTimeInterval = 2.8
        private static let sloshPeriod: CFTimeInterval = 1.6

        init(size width: CGFloat) {
            size = CGSize(width: width, height: width * WhaleMascot.aspect)
            super.init(frame: CGRect(origin: .zero, size: size))
            isUserInteractionEnabled = false
            backgroundColor = .clear

            let scale = max(2, UITraitCollection.current.displayScale)
            empty.contents = WhaleSnapshot.image(progress: 0, width: width, scale: scale, excited: true)
            // Just under full: a full whale also draws its spout, which the rising water would cut through.
            full.contents = WhaleSnapshot.image(progress: 0.995, width: width, scale: scale, excited: true)
            for picture in [empty, full] {
                picture.frame = CGRect(origin: .zero, size: size)
                picture.contentsScale = scale
                picture.contentsGravity = .resizeAspect
                bob.addSublayer(picture)
            }
            bob.frame = CGRect(origin: .zero, size: size)
            layer.addSublayer(bob)

            // Two wavelengths of wave, twice the whale's width, slid one wavelength over and over.
            let wave = width / 1.6
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 0, y: size.height * 2))
            var x: CGFloat = 0
            while x <= width * 2 + wave {
                path.addLine(to: CGPoint(x: x, y: 4 * sin(x / wave * 2 * .pi)))
                x += 3
            }
            path.addLine(to: CGPoint(x: x, y: size.height * 2))
            path.close()
            water.path = path.cgPath
            water.fillColor = UIColor.black.cgColor
            water.bounds = CGRect(x: 0, y: 0, width: width * 2 + wave, height: size.height * 2)
            water.anchorPoint = .zero
            full.mask = water
            setWaterLine(Self.emptyLine * size.height, animated: false)

            Self.loop(bob, "position.y", from: size.height / 2 - 5, to: size.height / 2 + 5, period: Self.bobPeriod,
                      reverses: true)
            Self.loop(water, "position.x", from: 0, to: -wave, period: Self.sloshPeriod, reverses: false)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func setLoaded(_ loaded: Double) {
            guard loaded != shownLoaded else { return }
            let animated = shownLoaded >= 0
            shownLoaded = loaded
            let line = Self.emptyLine + (Self.fullLine - Self.emptyLine) * CGFloat(min(1, max(0, loaded)))
            setWaterLine(line * size.height, animated: animated)
        }

        /// Moves the water's surface, easing in the render server so a stalled main thread can't stop it.
        private func setWaterLine(_ y: CGFloat, animated: Bool) {
            let from = water.presentation()?.position.y ?? water.position.y
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            water.position.y = y
            CATransaction.commit()
            guard animated else { return }
            let rise = CABasicAnimation(keyPath: "position.y")
            rise.fromValue = from
            rise.toValue = y
            rise.duration = 0.5
            rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
            water.add(rise, forKey: "rise")
        }

        /// A never-ending animation, phased by the clock so a new loader picks up where the last one was.
        private static func loop(_ layer: CALayer, _ keyPath: String, from: CGFloat, to: CGFloat,
                                 period: CFTimeInterval, reverses: Bool) {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = reverses ? period / 2 : period
            animation.autoreverses = reverses
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: reverses ? .easeInEaseOut : .linear)
            animation.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: period)
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: keyPath)
        }
    }
}

/// A still picture of the whale, for Core Animation to move about.
enum WhaleSnapshot {
    @MainActor
    static func image(progress: Double, width: CGFloat, scale: CGFloat, excited: Bool = false,
                      overfull: Bool = false, colorScheme: ColorScheme? = nil) -> CGImage? {
        let whale = WhaleMascot(progress: progress, size: width, animated: false, excited: excited,
                                overfull: overfull)
            .frame(width: width, height: width * WhaleMascot.aspect)
        let renderer: ImageRenderer<AnyView>
        if let colorScheme {
            renderer = ImageRenderer(content: AnyView(whale.environment(\.colorScheme, colorScheme)))
        } else {
            renderer = ImageRenderer(content: AnyView(whale))
        }
        renderer.scale = scale
        return renderer.cgImage
    }
}
