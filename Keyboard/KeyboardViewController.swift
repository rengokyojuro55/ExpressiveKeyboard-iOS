import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
    let model = KeyboardModel()
    let canvas = KeyboardCanvas()
    private let overlay = OverlayView()
    private let backdrop = BackdropView()
    private var header: UIHostingController<HeaderView>!
    private var body: UIHostingController<PanelHost>!
    private var height: NSLayoutConstraint?
    private var opened = false
    /// Colour of the sparks under the finger, when a mod asked for them.
    var sparks: RGBA?

    override func viewDidLoad() {
        super.viewDidLoad()
        model.controller = self
        canvas.host = model
        canvas.popupLayer = view
        canvas.onTouch = { [weak self] p in self?.spark(p) }
        view.addSubview(backdrop)
        header = UIHostingController(rootView: HeaderView(model: model))
        body = UIHostingController(rootView: PanelHost(model: model))
        if #available(iOS 16.4, *) { header.safeAreaRegions = []; body.safeAreaRegions = [] }
        let hosts: [UIViewController] = [header!, body!]
        for h in hosts {
            addChild(h)
            h.view.backgroundColor = .clear
            view.addSubview(h.view)
            h.didMove(toParent: self)
        }
        view.insertSubview(canvas, belowSubview: header.view)
        view.addSubview(overlay)
        let c = view.heightAnchor.constraint(equalToConstant: 300)
        c.priority = UILayoutPriority(999)
        c.isActive = true
        height = c
        updateLayout()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        opened = false
        model.appear()
        updateLayout()
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        model.insertVoice()
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        model.disappear()
    }
    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateReturnKey()
        model.hostChangedText()
    }
    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        model.hostChangedText()
    }
    override func traitCollectionDidChange(_ old: UITraitCollection?) {
        super.traitCollectionDidChange(old)
        updateLayout()
    }
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.updateLayout() }
    }
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        URLCache.shared.removeAllCachedResponses()
    }

    // MARK: layout

    private var landscape: Bool {
        let b = view.window?.windowScene?.screen.bounds ?? UIScreen.main.bounds
        return b.width > b.height
    }
    private var returnGlyph: Glyph {
        if model.target == .gifSearch || model.target == .emojiSearch { return .search }
        if model.target != .field { return .done }
        switch textDocumentProxy.returnKeyType ?? .default {
        case .search, .google, .yahoo: return .search
        case .send: return .send
        case .done: return .done
        case .go, .next, .join, .route, .continue: return .arrow
        default: return .enter
        }
    }
    private var lastGlyph = Glyph.enter
    private func updateReturnKey() { if returnGlyph != lastGlyph { updateLayout() } }

    private func rows() -> [KeyRow] {
        let s = model.s
        if model.target == .field, model.page == 0 {
            switch textDocumentProxy.keyboardType ?? .default {
            case .numberPad, .decimalPad, .asciiCapableNumberPad: return LayoutBuilder.numberPad(phone: false)
            case .phonePad: return LayoutBuilder.numberPad(phone: true)
            default: break
            }
        }
        let page = model.target == .field && model.page == 0 && textDocumentProxy.keyboardType == .numbersAndPunctuation ? 1 : model.page
        let r = LayoutBuilder.rows(model.language, page: page, settings: s)
        return landscape && s.splitLandscape ? LayoutBuilder.split(r) : r
    }

    func updateLayout() {
        guard isViewLoaded, header != nil else { return }
        model.resolveTheme(dark: traitCollection.userInterfaceStyle == .dark)
        let s = model.s, t = model.theme, list = rows(), wide = landscape
        lastGlyph = returnGlyph
        let keyH = wide ? max(34, CGFloat(s.keyHeight) * 0.7) : CGFloat(s.keyHeight)
        let keys = KeyboardCanvas.height(list, s, keyHeight: keyH)
        let head = s.showHeader ? CGFloat(s.headerHeight) - (wide ? 8 : 0) : 6
        let box: CGFloat
        switch model.target {
        case .translator: box = 104
        case .aiPrompt, .script, .gifSearch: box = 54
        case .emojiSearch: box = 100
        case .field: box = model.panel == .ai ? 60 : 0
        }
        let gap: CGFloat = wide ? 4 : 8
        let total = gap / 2 + box + head + gap / 2 + keys + gap / 2 + CGFloat(s.bottomPadding)
        height?.constant = total
        let w = view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width
        backdrop.frame = CGRect(x: 0, y: 0, width: w, height: max(total, view.bounds.height))
        backdrop.apply(t)
        header.view.frame = CGRect(x: 0, y: gap / 2, width: w, height: box + head)
        let area = CGRect(x: 0, y: gap / 2 + box + head + gap / 2, width: w, height: keys)
        let panelOpen = model.target == .field && ![.keyboard, .ai].contains(model.panel)
        canvas.isHidden = panelOpen
        body.view.isHidden = !panelOpen
        canvas.frame = area
        overlay.frame = area
        body.view.frame = CGRect(x: 0, y: area.minY, width: w, height: keys + gap / 2 + CGFloat(s.bottomPadding))
        canvas.show(list, theme: t, shift: model.shift, returnGlyph: lastGlyph)
        if !opened, view.window != nil { opened = true; canvas.playOpening(s.openAnimation) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if abs(canvas.frame.width - view.bounds.width) > 0.5 { updateLayout() }
    }

    func setOverlay(_ items: [JSONMap]) { overlay.items = items }

    private func spark(_ p: CGPoint) {
        guard let c = sparks, !UIAccessibility.isReduceMotionEnabled else { return }
        let e = CAEmitterLayer(), cell = CAEmitterCell()
        e.emitterPosition = p
        cell.contents = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { g in UIColor.white.setFill(); g.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: 6, height: 6)) }.cgImage
        cell.birthRate = 90
        cell.lifetime = 0.7
        cell.velocity = 160
        cell.velocityRange = 80
        cell.emissionRange = 2 * .pi
        cell.yAcceleration = 420
        cell.scale = 0.18
        cell.scaleSpeed = -0.2
        cell.color = c.cg
        e.emitterCells = [cell]
        overlay.layer.addSublayer(e)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { e.birthRate = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { e.removeFromSuperlayer() }
    }
}
