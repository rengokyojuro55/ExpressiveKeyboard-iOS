import SwiftUI
import UIKit

/// Movements of the Android app (KeyboardBodyMotion, headerSwap, CookieButton), with the same curves and times.
enum Motion {
    /// The test run makes everything slower to photograph the frames in between.
    static let slow = 1.0

    static func on(_ s: KBSettings) -> Bool { s.panelAnimations && s.animPanel != "NONE" && !UIAccessibility.isReduceMotionEnabled }
    static func speed(_ s: KBSettings) -> Double { min(2, max(0.5, s.panelAnimSpeed)) / slow }

    /// Compose springs are given as stiffness and damping ratio.
    static func spring(_ stiffness: Double, _ damping: Double, _ s: KBSettings? = nil) -> Animation {
        .spring(response: 2 * .pi / stiffness.squareRoot() / (s.map(speed) ?? 1 / slow), dampingFraction: damping)
    }
    static func layerSpring(_ key: String, from: Any, to: Any, _ stiffness: Double, _ damping: Double, _ speed: Double) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.mass = 1
        a.stiffness = CGFloat(stiffness)
        a.damping = CGFloat(2 * damping * stiffness.squareRoot())
        a.duration = a.settlingDuration
        a.speed = Float(speed)
        return a
    }

    private static let slowIn = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)    // FastOutSlowIn
    private static let fastOut = CAMediaTimingFunction(controlPoints: 0.4, 0, 1, 1)     // FastOutLinearIn

    /// One key of the page that comes or goes. `row` and `col` run from 0 to 1.
    static func key(_ layer: CALayer, row: CGFloat, col: CGFloat, leaving: Bool, _ s: KBSettings) {
        let x = col * 2 - 1, y = row * 2 - 1, far = max(abs(x), abs(y)), side: CGFloat = col < 0.5 ? -1 : 1
        let style = s.animPanel, v = speed(s)
        var start: CGFloat, dy: CGFloat = 0, shape = CATransform3DIdentity
        if leaving { start = style == "CENTER" ? (1 - far) * 0.39 : 0.24 * (1 - row) + 0.16 * (1 - col) }
        else {
            switch style {
            case "CENTER": start = 0.03 + 0.32 * far
            case "SPLIT": start = 0.03 + 0.24 * (1 - abs(x)) + 0.07 * row
            case "FOLD": start = 0.03 + 0.30 * (1 - row)
            default: start = 0.02 + 0.22 * row + 0.14 * col
            }
        }
        switch style {
        case "CENTER":
            shape = CATransform3DScale(CATransform3DMakeTranslation(-x * 24, -y * 16, 0), leaving ? 0.8 : 0.64, leaving ? 0.8 : 0.64, 1)
        case "SPLIT":
            shape = CATransform3DRotate(CATransform3DMakeTranslation(side * (leaving ? 22 : 36), 0, 0), side * (leaving ? 5 : 9) * .pi / 180, 0, 0, 1)
        case "FOLD":
            shape.m34 = -1 / 400
            shape = CATransform3DRotate(shape, (leaving ? -48 : 76) * .pi / 180, 1, 0, 0)
            dy = leaving ? 0 : 10
        case "FADE": start = 0
        default:
            dy = leaving ? -7 : 14
            if style == "WAVE_SCALE" { let k: CGFloat = leaving ? 0.88 : 0.70; shape = CATransform3DMakeScale(k, k, 1) }
        }
        let total = leaving ? 0.150 : 0.340, length = total * (leaving ? 0.60 : 0.34)
        let begin = layer.convertTime(CACurrentMediaTime(), from: nil) + Double(start) * total / v
        func add(_ path: String, _ out: Any, _ rest: Any, additive: Bool = false) {
            let a = CABasicAnimation(keyPath: path)
            a.fromValue = leaving ? rest : out
            a.toValue = leaving ? out : rest
            a.isAdditive = additive
            a.duration = length
            a.beginTime = begin
            a.speed = Float(v)
            a.timingFunction = leaving ? fastOut : slowIn
            a.fillMode = leaving ? .both : .backwards
            a.isRemovedOnCompletion = !leaving
            layer.add(a, forKey: "page." + path)
        }
        add("opacity", 0, 1)
        // additive, so a key pressed while it arrives keeps its own movement
        if dy != 0 { add("position.y", dy, 0, additive: true) }
        if !CATransform3DIsIdentity(shape) { add("transform", NSValue(caTransform3D: shape), NSValue(caTransform3D: CATransform3DIdentity)) }
    }
    static func leaveTime(_ s: KBSettings) -> Double { 0.150 / speed(s) }

    static func clear(_ layer: CALayer) { for k in ["opacity", "position.y", "transform"] { layer.removeAnimation(forKey: "page." + k) } }

    /// A panel (emoji, GIF, clipboard, plugins) that takes the place of the keys.
    static func panelIn(_ layer: CALayer, height: CGFloat, _ s: KBSettings) {
        let v = speed(s), fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.145
        fade.speed = Float(v)
        layer.add(fade, forKey: "panel.opacity")
        guard s.animPanel != "FADE" else { return }
        layer.add(layerSpring("transform.scale", from: 0.94, to: 1, 520, 0.82, v), forKey: "panel.scale")
        layer.add(layerSpring("transform.translation.y", from: height / 14, to: 0, 520, 0.82, v), forKey: "panel.y")
    }
}

extension AnyTransition {
    /// Toolbar and suggestions trading places in the header.
    static func headerSwap(_ s: KBSettings) -> AnyTransition {
        guard Motion.on(s) else { return .identity }
        let v = Motion.speed(s)
        return .asymmetric(insertion: AnyTransition.opacity.animation(.easeInOut(duration: 0.140 / v)).combined(with: AnyTransition.scale(scale: 0.95).animation(Motion.spring(560, 0.78, s))),
                           removal: AnyTransition.opacity.animation(.easeInOut(duration: 0.085 / v)))
    }
    /// Translator, AI and search boxes above the keys.
    static func boxIn(_ s: KBSettings) -> AnyTransition {
        guard Motion.on(s) else { return .identity }
        return .asymmetric(insertion: AnyTransition.modifier(active: BoxPose(p: 0), identity: BoxPose(p: 1)).animation(Motion.spring(460, 0.72, s)), removal: .identity)
    }
}

private struct BoxPose: ViewModifier, Animatable {
    var p: CGFloat
    var animatableData: CGFloat { get { p } set { p = newValue } }
    func body(content: Content) -> some View {
        content.scaleEffect(x: 0.94 + 0.06 * p, y: 0.88 + 0.12 * p, anchor: .bottom).offset(y: (1 - p) * 14).opacity(Double(min(1, max(0, p))))
    }
}
