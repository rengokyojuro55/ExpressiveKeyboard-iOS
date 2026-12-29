import UIKit

/// Keyboard background: theme fill, soft light spots, or the user's picture with a tint.
final class BackdropView: UIView {
    private let picture = UIImageView()
    private let paint = Paint()
    private var version = -1
    private var stamp = -1
    /// Set by the keyboard: iOS paints its own material behind it and in the strip below, so a colour of ours ends in a hard line.
    var blends = false
    private let fade = CAGradientLayer()

    private final class Paint: UIView {
        var theme: Theme? { didSet { setNeedsDisplay() } }
        override init(frame: CGRect) { super.init(frame: frame); isOpaque = false; backgroundColor = .clear; contentMode = .redraw }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
        override func draw(_ rect: CGRect) {
            guard let t = theme, let g = UIGraphicsGetCurrentContext() else { return }
            let all = CGPath(rect: bounds, transform: nil), sk = t.skin
            if t.settings.bgImage > 0 { g.fill(all, with: .solid(t.palette.background.alpha(CGFloat(t.settings.bgDim)))); return }
            if t.translucent { g.fill(all, with: .solid(sk?.blurTint ?? t.palette.background.alpha(0.55))) }
            else {
                // a colour chosen by the user wins over the theme's own background
                let own = t.settings.colors.background.isEmpty ? sk?.background : nil
                g.fill(all, with: own ?? .solid(t.palette.background))
            }
            for o in sk?.orbs ?? [] {
                let r = o.r * bounds.width
                g.fill(CGPath(ellipseIn: CGRect(x: o.x * bounds.width - r, y: o.y * bounds.height - r, width: 2 * r, height: 2 * r), transform: nil),
                       with: .gradient([o.color, o.color.alpha(0)], angle: 0, radial: true))
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        addSubview(picture)
        addSubview(paint)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
        paint.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        let h = max(bounds.height, 1)
        fade.locations = [0, NSNumber(value: Double(min(0.4, 12 / h))), NSNumber(value: Double(max(0.5, 1 - 64 / h))), 1]
        CATransaction.commit()
    }

    func apply(_ t: Theme) {
        guard t.stamp != stamp else { return }
        stamp = t.stamp
        if version != t.settings.bgImage {
            version = t.settings.bgImage
            picture.image = version > 0 ? UIImage(contentsOfFile: AppGroup.file("background.jpg").path) : nil
        }
        picture.isHidden = picture.image == nil
        paint.theme = t
        let blend = blends && t.settings.seamless
        // plain and glass themes let the material of iOS through; the others keep their background and fade out at the bottom
        let sameMode = t.dark == (traitCollection.userInterfaceStyle == .dark) && t.settings.themeMode != "AMOLED"
        let plain = sameMode && t.settings.bgImage == 0 && (t.translucent || (t.settings.colors.background.isEmpty && t.skin?.background == nil))
        paint.isHidden = blend && plain
        // iOS does not deliver touches on fully transparent areas
        backgroundColor = blend ? UIColor(white: t.dark ? 0 : 1, alpha: 0.02) : .clear
        let solid = UIColor.black.cgColor, thin = UIColor.black.withAlphaComponent(0.02).cgColor
        fade.colors = [thin, solid, solid, thin]
        layer.mask = blend && !plain ? fade : nil
    }
}
