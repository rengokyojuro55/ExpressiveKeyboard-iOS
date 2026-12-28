import UIKit

/// Background of one key. Plain keys use layer properties, so corner and colour animate with a spring;
/// themed keys (gradients, patterns, glow, bevel, glass, soft shadows) are drawn once per state.
final class KeyPlate: UIView {
    struct Look: Equatable {
        var bg = RGBA.clear, pressedBg = RGBA.clear, outline: RGBA?
        var rest: CGFloat = 8, down: CGFloat = 8
        var style: KeyStyle?
        var dark = false, active = false
    }
    private(set) var look = Look()
    private(set) var pressed = false
    private var pad: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        layer.cornerCurve = .continuous
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var drawn: Bool { look.style != nil }

    func place(_ key: CGRect, _ l: Look, _ down: Bool) {
        let old = look, oldPressed = pressed
        look = l
        pressed = down
        pad = 0
        if let s = l.style {
            pad = max(s.glow == nil ? 0 : 14, (s.shadow ?? (s.material == "neumorph" ? 5 : 0)) * 2 + abs(s.shadowY ?? 0), 1)
        }
        let f = key.insetBy(dx: -pad, dy: -pad)
        if bounds.size != f.size || center != CGPoint(x: f.midX, y: f.midY) {
            bounds = CGRect(origin: .zero, size: f.size)
            center = CGPoint(x: f.midX, y: f.midY)
        }
        if drawn {
            layer.backgroundColor = nil
            layer.borderWidth = 0
            if old != l || oldPressed != down { setNeedsDisplay() }
        } else {
            applyPlain()
            if old.style != nil { setNeedsDisplay() }
        }
    }

    func setPressed(_ down: Bool) {
        guard down != pressed else { return }
        pressed = down
        if drawn { setNeedsDisplay() } else { applyPlain() }
    }

    private func applyPlain() {
        let side = min(bounds.width, bounds.height)
        layer.cornerRadius = min(side / 2, pressed ? look.down : look.rest)
        layer.backgroundColor = (pressed ? look.pressedBg : look.bg).cg
        layer.borderWidth = look.outline == nil ? 0 : 1
        layer.borderColor = look.outline?.cg
    }

    override func draw(_ dirty: CGRect) {
        guard let st = look.style, let g = UIGraphicsGetCurrentContext() else { return }
        KeyPlate.draw(g, bounds.insetBy(dx: pad, dy: pad), st, look, pressed)
    }

    static func shape(_ st: KeyStyle, _ rect: CGRect, _ radius: CGFloat) -> CGPath {
        let side = min(rect.width, rect.height)
        switch st.shape ?? "rounded" {
        case "pill": return UIBezierPath(roundedRect: rect, cornerRadius: side / 2).cgPath
        case "circle": return CGPath(ellipseIn: CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side), transform: nil)
        case "wavy": return ShapeLibrary.path(st.shapePreset ?? "COOKIE_12", in: rect)
        case "cut":
            let c = min(radius, side / 2), p = CGMutablePath()
            p.addLines(between: [CGPoint(x: rect.minX + c, y: rect.minY), CGPoint(x: rect.maxX - c, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY + c),
                                 CGPoint(x: rect.maxX, y: rect.maxY - c), CGPoint(x: rect.maxX - c, y: rect.maxY), CGPoint(x: rect.minX + c, y: rect.maxY),
                                 CGPoint(x: rect.minX, y: rect.maxY - c), CGPoint(x: rect.minX, y: rect.minY + c)])
            p.closeSubpath()
            return p
        default: return UIBezierPath(roundedRect: rect, cornerRadius: min(radius, side / 2)).cgPath
        }
    }

    static func draw(_ g: CGContext, _ key: CGRect, _ st: KeyStyle, _ look: Look, _ down: Bool) {
        let inset = st.inset ?? 0
        let rect = key.insetBy(dx: inset, dy: inset)
        guard rect.width > 1, rect.height > 1 else { return }
        let material = st.material ?? "solid"
        let radius = down ? st.pressedRadius ?? st.radius ?? look.down : st.radius ?? look.rest
        let path = shape(st, rect, radius)
        let rest = look.active ? st.activeFill ?? st.pressedFill ?? .solid(look.bg) : st.fill ?? .solid(look.bg)
        let fill = down ? st.pressedFill ?? .solid(look.pressedBg) : rest
        let dark = look.dark
        let size = st.shadow ?? (material == "neumorph" ? 5 : 0)
        let shade = st.shadowColor ?? (material == "neumorph" ? RGBA(dark ? 0xD915181F : 0x8FB2B9C5) : RGBA.black.alpha(0.3))
        let light = RGBA(dark ? 0x9E4A5366 : 0xE8FFFFFF)

        // shadows are cast by an opaque copy of the key and clipped to the outside
        func cast(_ dx: CGFloat, _ dy: CGFloat, _ blur: CGFloat, _ c: RGBA) {
            guard c.a > 0.01 else { return }
            g.saveGState()
            g.addRect(rect.insetBy(dx: -60, dy: -60))
            g.addPath(path)
            g.clip(using: .evenOdd)
            g.setShadow(offset: CGSize(width: dx, height: dy), blur: blur, color: c.cg)
            g.addPath(path)
            g.setFillColor(UIColor.black.cgColor)
            g.fillPath()
            g.restoreGState()
        }
        if material == "neumorph", size > 0, !down {
            let d = st.shadowY ?? size * 0.46
            cast(d, d, size * 1.4, shade)
            cast(-d, -d, size * 1.4, light)
        } else if size > 0 {
            cast(0, (st.shadowY ?? size * 0.45) * (down ? 0.3 : 1), size * (down ? 0.6 : 1.2), shade)
        }
        if let glow = st.glow { cast(0, 0, 11, glow.times(down ? 1 : 0.68)) }

        switch material {
        case "none":
            if let f = st.fill { g.fill(path, with: f) }
            if down { g.fill(path, with: fill, alpha: 0.6) }
        case "outline":
            if let f = look.active ? rest : st.fill { g.fill(path, with: f) }
            if down { g.fill(path, with: fill, alpha: st.pressedFill == nil ? 0.4 : 1) }
        case "glass":
            let glass = st.glass ?? Glass()
            let tint = glass.tint ?? RGBA(dark ? 0x3DFFFFFF : 0xB0FFFFFF)
            g.fill(path, with: down || look.active ? fill : .solid(tint))
            if glass.frost > 0 { g.fill(path, with: .solid(RGBA.white.alpha(glass.frost * 0.12))) }
            g.saveGState()
            g.addPath(path)
            g.clip()
            let top = RGBA.white.alpha(glass.highlight * (dark ? 0.16 : 0.45))
            g.fill(path, with: .gradient([top, .white.alpha(0), .white.alpha(glass.highlight * 0.05)], angle: 90, radial: false))
            g.addPath(path)
            g.setStrokeColor(RGBA.white.alpha(glass.rim * (dark ? 0.55 : 0.9)).cg)
            g.setLineWidth(1.2)
            g.strokePath()
            g.restoreGState()
        case "bevel":
            g.fill(path, with: fill)
            let b = min(st.bevel ?? 2, rect.height / 4)
            g.saveGState()
            g.addPath(path)
            g.clip()
            let hi = RGBA.white.alpha(down ? 0.12 : 0.34), lo = RGBA.black.alpha(down ? 0.18 : 0.36)
            g.setFillColor((down ? lo : hi).cg)
            g.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: b * 0.7))
            g.fill(CGRect(x: rect.minX, y: rect.minY + b * 0.7, width: b * 0.7, height: rect.height))
            g.setFillColor((down ? hi : lo).cg)
            g.fill(CGRect(x: rect.minX, y: rect.maxY - b, width: rect.width, height: b))
            g.fill(CGRect(x: rect.maxX - b * 0.7, y: rect.minY, width: b * 0.7, height: rect.height - b))
            g.restoreGState()
        default:
            g.fill(path, with: fill)
            if material == "neumorph" {
                g.saveGState()
                g.addPath(path)
                g.clip()
                if down {   // pressed in: the shadow falls inside
                    let hole = CGMutablePath()
                    hole.addRect(rect.insetBy(dx: -40, dy: -40))
                    hole.addPath(path)
                    for (c, d) in [(shade, CGFloat(2)), (light, CGFloat(-2))] {
                        g.saveGState()
                        g.setShadow(offset: CGSize(width: d, height: d), blur: 5, color: c.cg)
                        g.addPath(hole)
                        g.setFillColor(UIColor.black.cgColor)
                        g.fillPath(using: .evenOdd)
                        g.restoreGState()
                    }
                } else {
                    g.addPath(path)
                    g.setLineWidth(1.4)
                    g.replacePathWithStrokedPath()
                    if let edge = g.path {
                        g.beginPath()
                        g.fill(edge, with: .gradient([dark ? RGBA(0x5C5C667B) : .white.alpha(0.78), .white.alpha(0), dark ? RGBA(0x700E1117) : RGBA(0x529EA8B8)], angle: 45, radial: false))
                    }
                }
                g.restoreGState()
            }
        }

        let bw = st.borderWidth ?? (material == "outline" ? 1.5 : st.border != nil ? 1 : 0)
        if bw > 0.01 || look.outline != nil {
            let c = bw > 0.01 ? st.border?.main ?? look.bg.content.alpha(0.55) : look.outline ?? .clear
            g.saveGState()
            g.addPath(path)
            g.setStrokeColor(c.cg)
            g.setLineWidth(max(bw, 0.5))
            if st.borderStyle == "dots" { g.setLineCap(.round); g.setLineDash(phase: 0, lengths: [0.01, bw * 2.6]) }
            if st.borderStyle == "dashed" { g.setLineDash(phase: 0, lengths: [bw * 3, bw * 2.4]) }
            g.strokePath()
            g.restoreGState()
        }
    }
}

/// Key symbols drawn like the Android app (KeyPalette.kt, drawGlyph).
enum Glyph: Hashable {
    case shift, caps, backspace, backspaceTag, arrow, enter, globe, emoji, search, send, done

    func draw(_ g: CGContext, in r: CGRect, _ color: RGBA) {
        let u = min(r.width, r.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * u, y: r.minY + y * u) }
        func line(_ pts: [CGPoint], _ w: CGFloat, close: Bool = false) {
            g.addLines(between: pts)
            if close { g.closePath() }
            g.setLineWidth(w * u)
            g.strokePath()
        }
        g.saveGState()
        defer { g.restoreGState() }
        g.setLineCap(.round)
        g.setLineJoin(.round)
        g.setStrokeColor(color.cg)
        g.setFillColor(color.cg)
        switch self {
        case .shift, .caps:
            let a = [p(12, 3.5), p(20.5, 12), p(15.5, 12), p(15.5, 18), p(8.5, 18), p(8.5, 12), p(3.5, 12)]
            g.addLines(between: a); g.closePath(); g.fillPath()
            line(a, 2.6, close: true)
            if self == .caps { line([p(8, 21.6), p(16, 21.6)], 2.6) }
        case .backspace:
            line([p(6.5, 6.5), p(17.5, 17.5)], 3.4); line([p(17.5, 6.5), p(6.5, 17.5)], 3.4)
        case .backspaceTag:
            g.move(to: p(8.2, 5)); g.addLine(to: p(19.5, 5)); g.addQuadCurve(to: p(22, 7.5), control: p(22, 5)); g.addLine(to: p(22, 16.5))
            g.addQuadCurve(to: p(19.5, 19), control: p(22, 19)); g.addLine(to: p(8.2, 19)); g.addLine(to: p(2, 12)); g.closePath()
            g.setLineWidth(2.2 * u); g.strokePath()
            line([p(11.5, 9), p(17.5, 15)], 2.2); line([p(17.5, 9), p(11.5, 15)], 2.2)
        case .arrow:
            line([p(4.5, 12), p(18.5, 12)], 3.4); line([p(12.5, 6), p(18.8, 12), p(12.5, 18)], 3.4)
        case .enter:
            line([p(19, 5), p(19, 13), p(5.5, 13)], 3.2); line([p(10, 8.5), p(5.5, 13), p(10, 17.5)], 3.2)
        case .globe:
            g.setLineWidth(2.6 * u)
            g.strokeEllipse(in: CGRect(origin: p(3, 3), size: CGSize(width: 18 * u, height: 18 * u)))
            g.strokeEllipse(in: CGRect(origin: p(8.1, 3), size: CGSize(width: 7.8 * u, height: 18 * u)))
            line([p(3, 12), p(21, 12)], 2.6)
        case .emoji:
            // eyes and smile are holes in the disc (even-odd fill)
            g.addEllipse(in: CGRect(origin: p(1.5, 1.5), size: CGSize(width: 21 * u, height: 21 * u)))
            g.addEllipse(in: CGRect(origin: p(6.9, 7.5), size: CGSize(width: 3.4 * u, height: 3.4 * u)))
            g.addEllipse(in: CGRect(origin: p(13.7, 7.5), size: CGSize(width: 3.4 * u, height: 3.4 * u)))
            g.move(to: p(6.8, 13.4)); g.addLine(to: p(17.2, 13.4)); g.addCurve(to: p(6.8, 13.4), control1: p(16.8, 20), control2: p(7.2, 20)); g.closePath()
            g.fillPath(using: .evenOdd)
        case .search:
            g.setLineWidth(3 * u); g.strokeEllipse(in: CGRect(origin: p(4, 4), size: CGSize(width: 11.5 * u, height: 11.5 * u)))
            line([p(14.4, 14.4), p(20, 20)], 3.2)
        case .send:
            g.addLines(between: [p(3, 20.5), p(22, 12), p(3, 3.5), p(3, 10), p(15.5, 12), p(3, 14)]); g.closePath(); g.fillPath()
        case .done: line([p(4.5, 12.5), p(9.8, 17.8), p(19.8, 7)], 3.2)
        }
    }
}
