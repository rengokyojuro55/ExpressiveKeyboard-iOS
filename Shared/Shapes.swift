import CoreText
import SwiftUI
import UIKit

/// Material 3 Expressive shapes, precomputed as unit polygons in Assets/shapes.json.
enum ShapeLibrary {
    static let order = ["COOKIE_12", "WAVY_8", "FLOWER_6", "CLOVER_4", "CIRCLE", "SQUARE", "SLANTED", "ARCH", "SEMICIRCLE", "OVAL", "PILL",
                        "TRIANGLE", "ARROW", "FAN", "DIAMOND", "CLAMSHELL", "PENTAGON", "GEM", "VERY_SUNNY", "COOKIE_4", "COOKIE_6", "COOKIE_7",
                        "COOKIE_9", "CLOVER_8", "BURST", "SOFT_BURST", "BOOM", "SOFT_BOOM", "PUFFY", "PUFFY_DIAMOND", "GHOSTISH",
                        "PIXEL_CIRCLE", "PIXEL_TRIANGLE", "BUN", "HEART"]
    static let decorative = ["COOKIE_12", "WAVY_8", "CLOVER_4", "COOKIE_6", "COOKIE_7", "COOKIE_9", "CLOVER_8", "SOFT_BURST", "PUFFY", "GEM", "PENTAGON"]

    private static let points: [String: [CGPoint]] = {
        guard let data = try? Data(contentsOf: AppGroup.asset("shapes.json")),
              let map = (try? JSONSerialization.jsonObject(with: data)) as? [String: [Double]] else { return [:] }
        return map.mapValues { v in stride(from: 0, to: v.count - 1, by: 2).map { CGPoint(x: v[$0], y: v[$0 + 1]) } }
    }()

    static func path(_ id: String, in rect: CGRect) -> CGPath {
        guard let p = points[id], p.count > 2 else { return CGPath(ellipseIn: rect, transform: nil) }
        let side = min(rect.width, rect.height), ox = rect.midX - side / 2, oy = rect.midY - side / 2
        let out = CGMutablePath()
        out.addLines(between: p.map { CGPoint(x: ox + $0.x * side, y: oy + $0.y * side) })
        out.closeSubpath()
        return out
    }

    /// Wave with a custom number and depth, as used by theme styles.
    static func wave(count: Int, depth: CGFloat, in rect: CGRect) -> CGPath {
        let side = min(rect.width, rect.height) / 2, amp = min(0.16, max(0, depth)), out = CGMutablePath()
        let steps = max(120, count * 20)
        for i in 0..<steps {
            let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
            let k = 1 - amp + amp * cos(CGFloat(count) * t), a = t - .pi / 2
            let p = CGPoint(x: rect.midX + side * k * cos(a), y: rect.midY + side * k * sin(a))
            if i == 0 { out.move(to: p) } else { out.addLine(to: p) }
        }
        out.closeSubpath()
        return out
    }
}

struct ExpressiveShape: Shape {
    var id: String
    func path(in rect: CGRect) -> Path { Path(ShapeLibrary.path(id, in: rect)) }
}

/// Bundled fonts, registered on first use in either process.
enum Fonts {
    static let names: [(id: String, title: String)] = [
        ("ROUNDED", T("Arrotondato", "Rounded")), ("SYSTEM", T("Di sistema", "System")), ("INTER", "Inter"), ("GEIST", "Geist"),
        ("TEKTUR", "Tektur"), ("PIXEL", "Pixelify"), ("MATRIX", "Matrix Mono"), ("SERIF", "Serif"), ("MONO", "Mono")]

    private static let register: Void = {
        for f in ["geist", "inter", "matrix_mono", "matrix_mono_sc", "pixelify", "tektur"] {
            CTFontManagerRegisterFontsForURL(AppGroup.asset("fonts/\(f).ttf") as CFURL, .process, nil)
        }
    }()

    private static var made: [String: UIFont] = [:]
    static func font(_ id: String, size: CGFloat, weight: Int, italic: Bool = false) -> UIFont {
        let key = "\(id)|\(size)|\(weight)|\(italic)"
        if let f = made[key] { return f }
        let f = build(id, size: size, weight: weight, italic: italic)
        if made.count > 200 { made.removeAll() }
        made[key] = f
        return f
    }

    private static func build(_ id: String, size: CGFloat, weight: Int, italic: Bool) -> UIFont {
        _ = register
        let w = uiWeight(weight)
        let system = UIFont.systemFont(ofSize: size, weight: w)
        func design(_ d: UIFontDescriptor.SystemDesign) -> UIFont {
            system.fontDescriptor.withDesign(d).map { UIFont(descriptor: $0, size: size) } ?? system
        }
        var out: UIFont
        switch id.uppercased() {
        case "ROUNDED": out = design(.rounded)
        case "SERIF": out = design(.serif)
        case "MONO": out = design(.monospaced)
        case "INTER": out = named("Inter-Regular", "Inter", size, weight) ?? system
        case "GEIST": out = named("Geist-Regular", "Geist", size, weight) ?? system
        case "TEKTUR": out = named("Tektur-Regular", "Tektur", size, weight) ?? system
        case "PIXEL": out = named("PixelifySans-Regular", "Pixelify Sans", size, weight) ?? system
        case "MATRIX", "NOTHING": out = UIFont(name: "MatrixMonoPrint-Regular", size: size) ?? design(.monospaced)
        case "MATRIX_SC", "NOTHING_SC": out = UIFont(name: "MatrixMonoPrintSC-Regular", size: size) ?? design(.monospaced)
        default: out = system
        }
        if italic, let d = out.fontDescriptor.withSymbolicTraits(.traitItalic) { out = UIFont(descriptor: d, size: size) }
        return out
    }

    /// Variable fonts: ask for the weight on the "wght" axis.
    private static func named(_ name: String, _ family: String, _ size: CGFloat, _ weight: Int) -> UIFont? {
        guard let base = UIFont(name: name, size: size) ?? UIFont.fontNames(forFamilyName: family).first.flatMap({ UIFont(name: $0, size: size) }) else { return nil }
        let axis = 0x77676874   // 'wght'
        let key = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
        return UIFont(descriptor: base.fontDescriptor.addingAttributes([key: [axis: weight]]), size: size)
    }

    private static func uiWeight(_ w: Int) -> UIFont.Weight {
        switch w {
        case ..<250: return .light
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        case ..<750: return .bold
        case ..<850: return .heavy
        default: return .black
        }
    }
}
