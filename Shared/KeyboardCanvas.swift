import UIKit

enum ShiftState { case off, on, caps }

/// What the key area asks of its owner. The preview in the app has no owner and only draws.
protocol KeyboardCanvasHost: AnyObject {
    func canvasKeyDown(_ key: KeyModel)
    func canvasTick()
    func canvasCommit(_ key: KeyModel, text: String, offset: CGPoint?)
    func canvasDelete(count: Int)
    func canvasDeleteWords(_ n: Int)
    func canvasMoveCursor(_ steps: Int)
    func canvasNextLanguage(_ direction: Int)
    func canvasPickLanguage(_ id: String)
    func canvasGlide(_ points: [CGPoint], _ times: [Double], letters: [(Character, CGPoint)], keyWidth: CGFloat)
    func canvasStatus(_ text: String?)
    var canvasCanDelete: Bool { get }
}

private final class GlyphView: UIView {
    var glyph: Glyph? { didSet { if glyph != oldValue { setNeedsDisplay() } } }
    var color = RGBA.black { didSet { if color != oldValue { setNeedsDisplay() } } }
    override init(frame: CGRect) { super.init(frame: frame); isOpaque = false; backgroundColor = .clear; isUserInteractionEnabled = false }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func draw(_ r: CGRect) { if let g = glyph, let c = UIGraphicsGetCurrentContext() { g.draw(c, in: bounds, color) } }
}

private final class KeyCap: UIView {
    var key = KeyModel(label: "", kind: .spacer)
    var row = 0
    var cell = CGRect.zero          // touch area: the key plus half of the gaps around it
    var style: KeyStyle?
    let plate = KeyPlate()
    let label = UILabel()
    let hint = UILabel()
    let glyph = GlyphView()
    var fg = RGBA.black, pressedFg = RGBA.black
    var pressScale: CGFloat = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        hint.textAlignment = .right
        [plate, label, hint, glyph].forEach(addSubview)
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func colorize(_ down: Bool) {
        let c = down ? pressedFg : fg
        label.textColor = (key.kind == .space ? c.times(0.72) : c).ui
        glyph.color = down ? c : style?.iconColor ?? c
        hint.textColor = (style?.hintColor ?? c.times(0.55)).ui
        if let s = style {
            if let t = s.textShadow, t.a > 0.01 {
                label.layer.shadowColor = t.cg; label.layer.shadowOffset = CGSize(width: 1.6, height: 1.6); label.layer.shadowRadius = 0; label.layer.shadowOpacity = 1
            } else if let t = s.textGlow, t.a > 0.01, !down {
                label.layer.shadowColor = t.cg; label.layer.shadowOffset = .zero; label.layer.shadowRadius = 5; label.layer.shadowOpacity = 1
            } else { label.layer.shadowOpacity = 0 }
        } else { label.layer.shadowOpacity = 0 }
    }
}

/// Bubble with the letter, or the row of variants after a long press.
private final class PopupView: UIView {
    private let plate = KeyPlate()
    private let mark = KeyPlate()
    private var labels: [UILabel] = []
    private(set) var items: [String] = []
    private(set) var selected = -1
    private var slot: CGFloat = 44
    private var fg = RGBA.black, selFg = RGBA.white

    override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; addSubview(plate); addSubview(mark) }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ list: [String], selected sel: Int, anchor: CGRect, in area: CGRect, theme t: Theme) {
        items = list
        let single = list.count == 1
        let wide = list.contains { $0.count > 3 }
        slot = single ? max(anchor.width * 1.25, 46) : min(wide ? 96 : 46, (area.width - 8) / CGFloat(max(1, list.count)))
        let h: CGFloat = single ? 56 : 50
        let w = slot * CGFloat(list.count)
        let x = min(max(area.minX + 4, anchor.midX - w / 2), max(area.minX + 4, area.maxX - w - 4))
        frame = CGRect(x: x, y: max(area.minY, anchor.minY - h - 6), width: w, height: h)
        let st = t.skin?.popup
        let shape = single && st == nil && t.settings.shapeAmount == "FULL"
        let look = KeyPlate.Look(bg: single ? t.palette.accent : t.palette.panel, pressedBg: t.palette.accent, outline: st == nil && !single ? t.palette.outline : nil,
                                 rest: st == nil ? h / 2.4 : 12, down: h / 2.4, style: st ?? (shape ? PopupView.expressive(t) : nil), dark: t.dark)
        plate.place(shape ? CGRect(x: (w - h) / 2, y: 0, width: h, height: h) : bounds, look, false)
        fg = st?.text ?? (single ? t.palette.onAccent : t.palette.onLetter)
        selFg = st?.pressedText ?? t.palette.onAccent
        let markColor = st?.pressedFill?.main ?? t.palette.accent
        mark.isHidden = single
        mark.place(CGRect(x: 0, y: 5, width: slot - 4, height: h - 10), KeyPlate.Look(bg: markColor, pressedBg: markColor, rest: st?.radius.map { max(0, $0 - 3) } ?? 14, down: 14), false)
        labels.forEach { $0.removeFromSuperview() }
        labels = list.enumerated().map { i, s in
            let l = UILabel(frame: CGRect(x: slot * CGFloat(i) + 2, y: 0, width: slot - 4, height: h))
            l.text = s
            l.textAlignment = .center
            l.font = t.uiFont(single ? 27 : wide ? 14 : 22, 600)
            l.adjustsFontSizeToFitWidth = true
            l.minimumScaleFactor = 0.5
            addSubview(l)
            return l
        }
        selected = -1
        select(sel)
    }
    private static func expressive(_ t: Theme) -> KeyStyle {
        KeyStyle(["shape": "wavy", "shapePreset": t.decorShape, "background": t.palette.accent.hex], [:])
    }
    func select(_ i: Int) {
        guard i != selected else { return }
        let first = selected < 0
        selected = i
        for (k, l) in labels.enumerated() { l.textColor = (k == i && items.count > 1 ? selFg : fg).ui }
        guard items.count > 1, i >= 0 else { return }
        let to = CGPoint(x: slot * (CGFloat(i) + 0.5), y: bounds.midY)
        if first { mark.center = to; return }
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.mark.center = to }
    }
    func index(at x: CGFloat) -> Int { min(items.count - 1, max(0, Int((x - frame.minX) / slot))) }
}

final class KeyboardCanvas: UIView {
    weak var host: KeyboardCanvasHost?
    /// Popups may rise above the keys, over the header.
    weak var popupLayer: UIView?
    var onTouch: ((CGPoint) -> Void)?
    /// A mod that asked for raw touches (drawing on the keyboard).
    var capture: ((String, CGPoint) -> Void)?

    private(set) var theme = Theme.make(KBSettings(), systemDark: false)
    private var rows: [KeyRow] = []
    private var caps: [KeyCap] = []
    private var shift = ShiftState.off
    private var returnGlyph = Glyph.enter
    private var number = false
    private var stamp = -1
    private let popup = PopupView()
    private let trail = CAShapeLayer()
    private var tracks: [UITouch: Track] = [:]
    var interactive = true { didSet { isUserInteractionEnabled = interactive; accessibilityElementsHidden = !interactive } }

    private final class Track {
        let cap: KeyCap
        let start: CGPoint
        let time: TimeInterval
        var last: CGPoint
        var points: [CGPoint]
        var times: [Double]
        var timer: Timer?
        var mode = Mode.pending
        var steps = 0
        var repeats = 0
        enum Mode { case pending, variants, glide, cursor, language, words, repeating, done }
        init(_ c: KeyCap, _ p: CGPoint, _ t: TimeInterval) { cap = c; start = p; last = p; time = t; points = [p]; times = [t * 1000] }
        deinit { timer?.invalidate() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        trail.fillColor = nil
        trail.lineWidth = 6
        trail.lineCap = .round
        trail.lineJoin = .round
        layer.addSublayer(trail)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: content

    func show(_ rows: [KeyRow], theme: Theme, shift: ShiftState, returnGlyph: Glyph, number: Bool = false) {
        let same = rows == self.rows && caps.count == rows.reduce(0) { $0 + $1.keys.count }
        if same, theme.stamp == stamp, shift == self.shift, returnGlyph == self.returnGlyph, number == self.number { layoutIfNeeded(); return }
        stamp = theme.stamp
        self.rows = rows
        self.theme = theme
        self.shift = shift
        self.returnGlyph = returnGlyph
        self.number = number
        let wave = !same && interactive && window != nil && !isHidden && !caps.isEmpty && Motion.on(theme.settings)
        if !same {
            cancelTouches()
            if wave { sendAway(caps); caps = [] }
            let need = rows.reduce(0) { $0 + $1.keys.count }
            while caps.count > need { caps.removeLast().removeFromSuperview() }
            while caps.count < need { let c = spare.popLast() ?? KeyCap(); caps.append(c); addSubview(c) }
            var i = 0
            for (r, row) in rows.enumerated() { for k in row.keys { caps[i].key = k; caps[i].row = r; i += 1 } }
        }
        trail.strokeColor = (theme.skin?.trail ?? theme.palette.accent.alpha(0.55)).cg
        setNeedsLayout()
        layoutIfNeeded()
        if wave { play(caps, leaving: false) }
    }

    // MARK: pages that come and go

    /// Keys of the previous page: they fade out under the new ones, then wait here to be used again.
    private var spare: [KeyCap] = []
    private var rowCount = 1

    private func play(_ list: [KeyCap], leaving: Bool) {
        if !leaving { rowCount = rows.count }
        for c in list where !c.isHidden {
            Motion.key(c.layer, row: rowCount > 1 ? CGFloat(c.row) / CGFloat(rowCount - 1) : 0, col: c.center.x / max(1, bounds.width), leaving: leaving, theme.settings)
        }
    }

    private func sendAway(_ old: [KeyCap]) {
        play(old, leaving: true)
        for c in old { c.isAccessibilityElement = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.leaveTime(theme.settings) + 0.02) { [weak self] in
            for c in old { c.removeFromSuperview(); c.layer.removeAllAnimations(); c.transform = .identity }
            guard let self = self, self.spare.count < 50 else { return }
            self.spare += old
        }
    }

    /// The keys give their place to a panel, or take it back.
    func conceal() {
        cancelTouches()
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        guard !isHidden, window != nil, Motion.on(theme.settings) else { isHidden = true; return }
        play(caps, leaving: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.leaveTime(theme.settings) + 0.02) { [weak self] in
            guard let self = self, !self.isUserInteractionEnabled else { return }
            self.isHidden = true
            self.caps.forEach { Motion.clear($0.layer) }
        }
    }
    func reveal() {
        isUserInteractionEnabled = interactive
        accessibilityElementsHidden = !interactive
        isHidden = false
        caps.forEach { Motion.clear($0.layer) }
        if window != nil, Motion.on(theme.settings) { play(caps, leaving: false) }
    }

    func setShift(_ s: ShiftState) {
        guard s != shift else { return }
        shift = s
        for c in caps {
            if c.key.kind == .shift { look(c); text(c) } else if c.key.kind == .character { text(c) }
        }
    }

    static func height(_ rows: [KeyRow], _ s: KBSettings, keyHeight: CGFloat) -> CGFloat {
        rows.reduce(0) { $0 + $1.height } * keyHeight + CGFloat(max(0, rows.count - 1)) * CGFloat(s.rowSpacing)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !rows.isEmpty, bounds.width > 20, bounds.height > 20 else { return }
        let s = theme.settings
        var area = bounds.insetBy(dx: CGFloat(s.sidePadding), dy: 0)
        var width = area.width * CGFloat(min(1, max(0.6, s.keyboardWidth)))
        if s.oneHanded != "OFF" { width = area.width * CGFloat(s.oneHandedWidth) }
        area = CGRect(x: s.oneHanded == "LEFT" ? area.minX : s.oneHanded == "RIGHT" ? area.maxX - width : area.midX - width / 2, y: 0, width: width, height: area.height)
        let gy = CGFloat(s.rowSpacing), total = rows.reduce(0) { $0 + $1.height }
        let unit = (area.height - gy * CGFloat(rows.count - 1)) / total
        var y: CGFloat = 0, i = 0
        for row in rows {
            let h = unit * row.height
            let gx = min(CGFloat(s.keySpacing), area.width / CGFloat(row.keys.count) * 0.2)
            let weight = row.keys.reduce(0) { $0 + $1.weight }
            let free = area.width - gx * CGFloat(row.keys.count - 1)
            var x = area.minX
            for k in row.keys {
                let w = free * k.weight / weight, c = caps[i]
                let f = CGRect(x: x, y: y, width: w, height: h)
                c.transform = .identity
                c.frame = f
                c.cell = f.insetBy(dx: -gx / 2, dy: -gy / 2)
                look(c)
                text(c)
                x += w + gx
                i += 1
            }
            y += h + gy
        }
        trail.frame = bounds
        trail.zPosition = 10
    }

    private func look(_ c: KeyCap) {
        let k = c.key.kind, t = theme, s = t.settings
        c.isHidden = k == .spacer
        c.isAccessibilityElement = k != .spacer
        guard k != .spacer else { return }
        let on = k == .shift && shift != .off
        let col = t.keyColors(k, shiftOn: on)
        var st = t.skin?.style(for: c.key, row: c.row)
        if !s.keyPlates, k != .enter, !on { st?.material = "none"; st?.fill = nil; st?.shadow = 0; st?.glow = nil; st?.border = nil; st?.borderWidth = 0 }
        c.style = st
        let side = min(c.bounds.width, c.bounds.height)
        let part: (CGFloat, CGFloat)
        switch k {
        case .character, .shift: part = (0.38, 0.5)
        case .backspace: part = (0.5, 0.28)
        case .enter: part = (0.42, 0.24)
        case .space: part = (0.4, 0.5)
        case .mode, .page: part = (0.3, 0.5)
        default: part = (0.33, 0.5)
        }
        var rest = s.cornerUser ? min(side / 2, CGFloat(s.cornerRadius)) : part.0 * side
        if k == .character, !s.cornerUser { rest = min(rest, CGFloat(s.cornerRadius)) }
        if s.shapeAmount == "NONE", !s.cornerUser { rest = min(side / 2, CGFloat(s.cornerRadius)) }
        if s.cornerUser { st?.radius = rest; st?.pressedRadius = rest }
        let look = KeyPlate.Look(bg: col.bg, pressedBg: col.pressedBg, outline: s.keyBorders ? t.palette.outline : nil, rest: rest, down: part.1 * side, style: st, dark: t.dark, active: on)
        c.plate.place(c.bounds, look, false)
        c.fg = on ? st?.activeText ?? (st == nil ? col.fg : st?.pressedText ?? col.fg) : st?.text ?? col.fg
        c.pressedFg = st?.pressedText ?? (st?.pressedFill != nil ? st?.text : nil) ?? col.pressedFg
        c.pressScale = !s.pressAnimation ? 1 : st?.press == "none" ? 1 : st?.press == "sink" ? 0.97 : st?.pressScale ?? 0.92
        c.colorize(false)
    }

    private func text(_ c: KeyCap) {
        let k = c.key, t = theme, s = t.settings, up = shift != .off, st = c.style, scale = st?.fontScale ?? 1
        let b = c.bounds
        c.label.frame = b.insetBy(dx: 2, dy: 0)
        c.label.isHidden = false
        c.glyph.isHidden = true
        c.hint.isHidden = true
        func icon(_ g: Glyph, _ size: CGFloat) {
            let d = size * scale
            c.label.isHidden = true
            c.glyph.isHidden = false
            c.glyph.glyph = g
            c.glyph.frame = CGRect(x: b.midX - d / 2, y: b.midY - d / 2, width: d, height: d)
        }
        switch k.kind {
        case .shift: icon(shift == .caps ? .caps : .shift, 22); c.accessibilityLabel = T("Maiuscole", "Shift")
        case .backspace: icon(t.skin == nil ? .backspace : .backspaceTag, 22); c.accessibilityLabel = T("Cancella", "Delete")
        case .globe: icon(.globe, 24); c.accessibilityLabel = T("Lingua", "Language")
        case .emoji: icon(.emoji, 26); c.accessibilityLabel = "Emoji"
        case .enter: icon(returnGlyph, returnGlyph == .done ? 26 : 24); c.accessibilityLabel = T("Invio", "Return")
        case .space:
            c.label.text = k.label
            c.label.font = t.uiFont(13 * scale, nil, name: st?.font)
            c.accessibilityLabel = T("Spazio", "Space")
        case .mode, .page:
            c.label.text = st?.label ?? k.label
            c.label.font = t.uiFont(15 * scale, nil, name: st?.font)
            c.accessibilityLabel = k.label
        case .character:
            let shown = st?.label ?? k.shown(up)
            c.label.text = shown
            c.accessibilityLabel = shown
            let size = min(25, max(14, CGFloat(s.keyHeight) * 0.4)) * CGFloat(s.labelScale) * scale
            c.label.font = t.uiFont(size, nil, name: st?.font, italic: st?.italic == true)
            if s.showHints, st?.hideHint != true, c.bounds.height > 34, let h = k.hint(up), !(s.numberRow && h.first?.isNumber == true) {
                let pad = 2 + CGFloat(s.cornerRadius) * 0.25
                c.hint.isHidden = false
                c.hint.text = h
                c.hint.font = t.uiFont(9, 700, name: st?.font)
                c.hint.frame = CGRect(x: pad, y: pad - 1, width: b.width - 2 * pad, height: 12)
            }
        case .spacer: c.label.isHidden = true
        }
    }

    /// Opening animation, key by key.
    func playOpening(_ mode: String) {
        guard mode != "NONE", !UIAccessibility.isReduceMotionEnabled, bounds.width > 0 else { return }
        for c in caps where !c.isHidden {
            let rx = c.center.x / bounds.width, ry = c.center.y / max(1, bounds.height)
            var delay: Double, from: CGAffineTransform
            switch mode {
            case "DOMINO": delay = Double(0.16 * ry + 0.16 * rx); from = CGAffineTransform(scaleX: 0.55, y: 0.55).rotated(by: -0.25)
            case "RIPPLE":
                let dx = rx * 2 - 1, dy = ry * 2 - 1
                delay = Double(min(1, sqrt(dx * dx + dy * dy) / 1.42)) * 0.24
                from = CGAffineTransform(translationX: -dx * 42, y: -dy * 30).scaledBy(x: 0.24, y: 0.24)
            case "CASCADE": delay = Double(0.24 * (1 - ry) + 0.04 * rx); from = CGAffineTransform(translationX: 0, y: 66).scaledBy(x: 0.72, y: 0.65)
            default: delay = Double(0.14 * (1 - ry)); from = CGAffineTransform(translationX: 0, y: 26).scaledBy(x: 0.82, y: 0.82)
            }
            c.transform = from
            c.alpha = 0
            UIView.animate(withDuration: 0.45, delay: delay, usingSpringWithDamping: 0.62, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
                c.transform = .identity
                c.alpha = 1
            }
        }
    }

    // MARK: pressing

    private func setDown(_ c: KeyCap, _ down: Bool) {
        c.colorize(down)
        let change = {
            c.plate.setPressed(down)
            c.transform = down && c.pressScale != 1 ? CGAffineTransform(scaleX: c.pressScale, y: c.pressScale) : .identity
        }
        guard theme.settings.pressAnimation else { UIView.performWithoutAnimation(change); return }
        if down { UIView.animate(withDuration: 0.06, delay: 0, options: [.beginFromCurrentState, .curveEaseOut], animations: change) }
        else { UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.52, initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: change) }
    }

    private func nearest(_ p: CGPoint) -> KeyCap? {
        let live = caps.filter { !$0.isHidden }
        if let hit = live.first(where: { $0.cell.contains(p) }) { return hit }
        func d(_ c: KeyCap) -> CGFloat {
            let dx = max(c.cell.minX - p.x, 0, p.x - c.cell.maxX), dy = max(c.cell.minY - p.y, 0, p.y - c.cell.maxY)
            return dx * dx + dy * dy
        }
        guard let best = live.min(by: { d($0) < d($1) }), d(best) < 40 * 40 else { return nil }
        return best
    }

    private var letters: [(Character, CGPoint)] {
        caps.compactMap { c in
            guard c.key.kind == .character, c.key.output == nil, let ch = c.key.label.lowercased().first, c.key.label.count == 1, ch.isLetter else { return nil }
            return (ch, CGPoint(x: c.cell.midX, y: c.cell.midY))
        }
    }

    private func bubble(_ c: KeyCap, _ items: [String], _ sel: Int) {
        guard let area = popupLayer else { return }
        if popup.superview !== area { area.addSubview(popup) }
        area.bringSubviewToFront(popup)
        let fresh = popup.isHidden || items.count == 1
        popup.isHidden = false
        if fresh, theme.settings.pressAnimation, !UIAccessibility.isReduceMotionEnabled {
            popup.layer.add(Motion.layerSpring("transform.scale", from: 0.5, to: 1, 1500, 0.65, 1 / Motion.slow), forKey: "pop")
        }
        popup.show(items, selected: sel, anchor: area.convert(c.cell, from: self), in: area.bounds, theme: theme)
    }

    func cancelTouches() {
        for (_, t) in tracks { t.timer?.invalidate(); setDown(t.cap, false) }
        tracks.removeAll()
        popup.isHidden = true
        trail.path = nil
        host?.canvasStatus(nil)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let p = touch.location(in: self)
            if let cap = capture { cap("down", p); continue }
            guard let c = nearest(p) else { continue }
            onTouch?(p)
            // rolling over: the previous key is finished as soon as the next one is touched
            for (_, t) in tracks where t.mode == .pending { finish(t, at: t.last, rolled: true) }
            let t = Track(c, p, touch.timestamp)
            tracks[touch] = t
            setDown(c, true)
            host?.canvasKeyDown(c.key)
            begin(t)
        }
    }

    private func after(_ t: Track, _ s: Double, repeats: Bool = false, _ run: @escaping () -> Void) {
        t.timer?.invalidate()
        t.timer = Timer.scheduledTimer(withTimeInterval: s, repeats: repeats) { _ in run() }
    }

    private func begin(_ t: Track) {
        let k = t.cap.key, s = theme.settings, up = shift != .off, hold = max(0.15, s.longPressMs / 1000)
        switch k.kind {
        case .shift: host?.canvasCommit(k, text: "", offset: nil); t.mode = .done
        case .character:
            if s.popupPreview { bubble(t.cap, [k.shown(up)], 0) }
            if k.variants.count > 1 { after(t, hold) { [weak self, weak t] in if let t = t { self?.openVariants(t, k.variants.map { up ? $0.uppercased() : $0 }) } } }
        case .mode where k.variants.count > 1: after(t, hold) { [weak self, weak t] in if let t = t { self?.openVariants(t, k.variants) } }
        case .backspace:
            after(t, 0.42) { [weak self, weak t] in if let t = t, t.mode == .pending { t.mode = .repeating; self?.repeatDelete(t) } }
        case .space, .globe:
            let langs = LanguageStore.shared.enabled(s)
            after(t, 0.5) { [weak self, weak t] in
                guard let t = t, t.mode == .pending else { return }
                self?.openVariants(t, langs.map(\.space) + ["🌐 iOS"], at: langs.firstIndex { $0.id == s.currentLanguage } ?? 0)
            }
        default: break
        }
    }

    private func openVariants(_ t: Track, _ items: [String], at: Int? = nil) {
        guard t.mode == .pending else { return }
        t.mode = .variants
        host?.canvasTick()
        bubble(t.cap, items, at ?? items.count / 2)
    }

    private func repeatDelete(_ t: Track) {
        guard t.mode == .repeating else { return }
        if host?.canvasCanDelete == true {
            t.repeats += 1
            if t.repeats >= 22 { host?.canvasDeleteWords(1) } else { host?.canvasDelete(count: 1) }
        }
        after(t, t.repeats >= 22 ? 0.13 : t.repeats >= 10 ? 0.035 : 0.06) { [weak self, weak t] in if let t = t { self?.repeatDelete(t) } }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let p = touch.location(in: self)
            if let cap = capture { cap("move", p); continue }
            guard let t = tracks[touch] else { continue }
            let k = t.cap.key, s = theme.settings, dx = p.x - t.start.x, dy = p.y - t.start.y
            t.last = p
            switch t.mode {
            case .variants:
                if let area = popupLayer {
                    let i = popup.index(at: area.convert(p, from: self).x)
                    if i != popup.selected { popup.select(i); host?.canvasTick() }
                }
            case .glide: addTrail(t, event?.coalescedTouches(for: touch) ?? [touch])
            case .cursor:
                let n = Int(dx / 11)
                if n != t.steps { host?.canvasMoveCursor(n - t.steps); t.steps = n }
            case .words:
                let n = max(0, Int((-dx - 24) / 36) + 1)
                if n != t.steps { t.steps = n; host?.canvasTick(); host?.canvasStatus(n == 0 ? T("Rilascia per annullare", "Release to cancel") : T("Elimina \(n) parole", "Delete \(n) words")) }
            case .pending:
                if k.kind == .space, abs(dx) > 14, s.spaceSwipe != "OFF" {
                    t.timer?.invalidate()
                    t.mode = s.spaceSwipe == "LANGUAGE" ? .language : .cursor
                    t.steps = Int(dx / 11)
                    host?.canvasTick()
                } else if k.kind == .backspace, s.backspaceSwipe, dx < -24 {
                    t.timer?.invalidate()
                    t.mode = .words
                    t.steps = 1
                    host?.canvasTick()
                    host?.canvasStatus(T("Elimina 1 parola", "Delete 1 word"))
                } else if k.kind == .character {
                    if hypot(dx, dy) > 10 { t.timer?.fireDate = Date(timeIntervalSinceNow: s.longPressMs / 1000) }
                    let far = !t.cap.cell.insetBy(dx: -t.cap.cell.width * 0.35, dy: -t.cap.cell.height * 0.3).contains(p)
                    t.points.append(p)
                    t.times.append(touch.timestamp * 1000)
                    if far, s.glide, k.label.first?.isLetter == true, let c = nearest(p), c !== t.cap, c.key.kind == .character, letters.count >= 8, tracks.count == 1 {
                        t.timer?.invalidate()
                        t.mode = .glide
                        popup.isHidden = true
                        setDown(t.cap, false)
                        addTrail(t, [])
                    }
                }
            default: break
            }
        }
    }

    private func addTrail(_ t: Track, _ touches: [UITouch]) {
        for u in touches { t.points.append(u.location(in: self)); t.times.append(u.timestamp * 1000) }
        guard theme.settings.glideTrail else { return }
        let path = UIBezierPath()
        let tail = t.points.suffix(60)
        for (i, p) in tail.enumerated() { if i == 0 { path.move(to: p) } else { path.addLine(to: p) } }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trail.path = path.cgPath
        CATransaction.commit()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let p = touch.location(in: self)
            if let cap = capture { cap("up", p); continue }
            guard let t = tracks[touch] else { continue }
            finish(t, at: p, rolled: false, up: touch.timestamp)
            tracks[touch] = nil
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if capture != nil { capture?("cancel", .zero); return }
        for touch in touches { if let t = tracks.removeValue(forKey: touch) { t.timer?.invalidate(); setDown(t.cap, false) } }
        popup.isHidden = true
        trail.path = nil
        host?.canvasStatus(nil)
    }

    private func finish(_ t: Track, at p: CGPoint, rolled: Bool, up: TimeInterval = 0) {
        t.timer?.invalidate()
        setDown(t.cap, false)
        if t.mode == .done { return }   // already typed by rolling over to the next key
        let mode = t.mode, k = t.cap.key, s = theme.settings, high = shift != .off
        t.mode = .done
        popup.isHidden = true
        let dx = p.x - t.start.x, dy = p.y - t.start.y
        switch mode {
        case .variants:
            let i = popup.selected
            guard popup.items.indices.contains(i) else { return }
            if k.kind == .space || k.kind == .globe {
                let langs = LanguageStore.shared.enabled(s)
                host?.canvasPickLanguage(i < langs.count ? langs[i].id : "")
            } else { host?.canvasCommit(KeyModel(label: popup.items[i], output: popup.items[i]), text: popup.items[i], offset: nil) }
        case .glide:
            trail.path = nil
            host?.canvasGlide(t.points, t.times, letters: letters, keyWidth: t.cap.cell.width)
        case .language: if abs(dx) > 36 { host?.canvasNextLanguage(dx > 0 ? 1 : -1) }
        case .words:
            host?.canvasStatus(nil)
            if t.steps > 0 { host?.canvasDeleteWords(t.steps) }
        case .pending:
            switch k.kind {
            case .character:
                // quick upward flick types the small corner symbol
                if !rolled, s.swipeUpSymbols, dy < -t.cap.cell.height * 0.45, abs(dx) < -dy * 0.7, up - t.time > 0.05, let h = k.hint(high) {
                    host?.canvasCommit(KeyModel(label: h, output: h), text: h, offset: nil)
                } else {
                    let c = t.cap.cell
                    host?.canvasCommit(k, text: k.text(high), offset: CGPoint(x: (t.start.x - c.midX) / c.width, y: (t.start.y - c.midY) / c.height))
                }
            case .backspace: host?.canvasDelete(count: 1)
            case .space: host?.canvasCommit(k, text: " ", offset: nil)
            case .shift, .spacer: break
            default: host?.canvasCommit(k, text: k.label, offset: nil)
            }
        default: break
        }
    }
}
