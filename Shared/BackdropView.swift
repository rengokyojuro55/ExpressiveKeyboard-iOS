import UIKit

/// Keyboard background: theme fill, soft light spots, or the user's picture with a tint.
final class BackdropView: UIView {
    private let picture = UIImageView()
    private let paint = Paint()
    private var version = -1
    private var stamp = -1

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
    }
}
