import SwiftUI
import UIKit

/// The app's opening, played once on a cold start over Today's own background (the launch screen's colour).
/// A little whale peeks up from the bottom, darts across, peeks down from the top right, then swims into its
/// place on Today, growing to full size, and the opening fades to show Today round it. A tap skips it.
struct OpeningWhale: View {
    /// Where Today's whale is, in global coordinates. The opening waits for it.
    var whale: CGRect
    /// Today's progress, so the little whale has the same water in it.
    var progress: Double
    var overfull: Bool
    let finished: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Theme.bg
            if !whale.isEmpty {
                OpeningWhaleLayer(target: whale, progress: progress, overfull: overfull, colorScheme: colorScheme,
                                  finished: finished)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture(perform: finished)
        .task(id: whale.isEmpty) {
            // If Today's whale never reports where it is, don't hold the app up. Restarts (and stops waiting)
            // once it does.
            guard whale.isEmpty else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { finished() }
        }
        .accessibilityHidden(true)
    }
}

/// The whale's moves, in Core Animation so they stay smooth while the app is still busy starting up.
private struct OpeningWhaleLayer: UIViewRepresentable {
    var target: CGRect
    var progress: Double
    var overfull: Bool
    var colorScheme: ColorScheme
    let finished: () -> Void

    func makeUIView(context _: Context) -> OpeningView {
        OpeningView(target: target, progress: progress, overfull: overfull, colorScheme: colorScheme,
                    finished: finished)
    }

    func updateUIView(_: OpeningView, context _: Context) {}

    final class OpeningView: UIView {
        private let whale = CALayer()
        private let target: CGRect
        private let finished: () -> Void
        private var started = false

        /// The little whale's width while it plays; it grows to Today's whale as it swims home.
        private static let smallWidth: CGFloat = 110

        init(target: CGRect, progress: Double, overfull: Bool, colorScheme: ColorScheme,
             finished: @escaping () -> Void) {
            self.target = target
            self.finished = finished
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            // Drawn at Today's size, so it's sharp when it gets there; shrunk while it plays.
            let scale = max(2, UITraitCollection.current.displayScale)
            whale.contents = WhaleSnapshot.image(progress: progress, width: target.width, scale: scale,
                                                 overfull: overfull, colorScheme: colorScheme)
            whale.contentsScale = scale
            whale.contentsGravity = .resizeAspect
            whale.bounds = CGRect(origin: .zero, size: target.size)
            whale.position = CGPoint(x: -target.width * 2, y: -target.width * 2)
            layer.addSublayer(whale)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard !started, bounds.width > 0 else { return }
            started = true
            play(in: bounds.size)
        }

        private struct Pose {
            var time: CFTimeInterval
            var x: CGFloat
            var y: CGFloat
            /// Radians, clockwise on screen.
            var angle: CGFloat = 0
            /// 1 is Today's size.
            var size: CGFloat
        }

        private func play(in screen: CGSize) {
            let small = Self.smallWidth / target.width
            let w = Self.smallWidth, h = Self.smallWidth * WhaleMascot.aspect
            let W = screen.width, H = screen.height
            let home = CGPoint(x: target.midX, y: target.midY)
            let scenes: [[Pose]] = [
                // Up from the bottom, nose first; a look round, then back down.
                [Pose(time: 0.00, x: W * 0.3, y: H + h * 0.7, angle: -0.35, size: small),
                 Pose(time: 0.35, x: W * 0.3, y: H - h * 0.05, angle: -0.3, size: small),
                 Pose(time: 0.65, x: W * 0.3, y: H - h * 0.02, angle: -0.18, size: small),
                 Pose(time: 0.90, x: W * 0.3, y: H + h * 0.7, angle: -0.3, size: small)],
                // A quick dart across, left to right.
                [Pose(time: 1.00, x: -w, y: H * 0.62, angle: 0.05, size: small),
                 Pose(time: 1.40, x: W + w, y: H * 0.58, angle: -0.05, size: small)],
                // Down from the top right corner, upside down, for a peek just below the status bar.
                [Pose(time: 1.50, x: W * 0.8, y: -h * 0.7, angle: .pi, size: small),
                 Pose(time: 1.80, x: W * 0.8, y: h * 0.9, angle: .pi - 0.12, size: small),
                 Pose(time: 2.00, x: W * 0.8, y: h * 0.95, angle: .pi + 0.1, size: small),
                 Pose(time: 2.25, x: W * 0.8, y: -h * 0.7, angle: .pi, size: small)],
                // In from the left and home, growing to Today's whale.
                [Pose(time: 2.35, x: -w, y: home.y + 90, angle: -0.25, size: small),
                 Pose(time: 3.00, x: home.x, y: home.y, angle: 0, size: 1)],
            ]
            // Each scene's last pose holds until just before the next starts, then it jumps, out of sight.
            var timeline: [Pose] = []
            for (i, scene) in scenes.enumerated() {
                timeline += scene
                if i + 1 < scenes.count {
                    var hold = scene[scene.count - 1]
                    hold.time = scenes[i + 1][0].time - 0.001
                    timeline.append(hold)
                }
            }
            let duration = timeline[timeline.count - 1].time

            let move = CAKeyframeAnimation(keyPath: "position")
            move.values = timeline.map { NSValue(cgPoint: CGPoint(x: $0.x, y: $0.y)) }
            let turn = CAKeyframeAnimation(keyPath: "transform")
            turn.values = timeline.map { pose in
                NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeRotation(pose.angle, 0, 0, 1),
                                                          pose.size, pose.size, 1))
            }
            let times = timeline.map { NSNumber(value: $0.time / duration) }
            let ease = CAMediaTimingFunction(name: .easeInEaseOut)
            for animation in [move, turn] {
                animation.keyTimes = times
                animation.timingFunctions = Array(repeating: ease, count: timeline.count - 1)
            }
            let opening = CAAnimationGroup()
            opening.animations = [move, turn]
            opening.duration = duration

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            whale.position = home
            whale.transform = CATransform3DIdentity
            CATransaction.setCompletionBlock { [weak self] in self?.finished() }
            whale.add(opening, forKey: "opening")
            CATransaction.commit()
        }
    }
}
