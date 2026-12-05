import UIKit
import SwiftUI
import Combine

final class KeyboardViewController: UIInputViewController {
    let model = HHModel()
    private let grid = KeyGridView()
    private var topHost: UIHostingController<TopArea>!
    private var checkHost: UIHostingController<CheckStrip>!
    private var checkHeight: NSLayoutConstraint!
    private var overlayHost: UIHostingController<OverlayView>?
    private var emojiView: EmojiKeyboardView?
    private var topHeight: NSLayoutConstraint!
    private var totalHeight: NSLayoutConstraint!
    private var subs = Set<AnyCancellable>()

    static let barHeight: CGFloat = 48
    static let promptHeight: CGFloat = 46
    static let errorHeight: CGFloat = 76
    static let gridHeight: CGFloat = 228
    static let checkStripHeight: CGFloat = 36

    override func viewDidLoad() {
        super.viewDidLoad()
        model.controller = self
        model.grid = grid
        grid.delegate = model

        topHost = UIHostingController(rootView: TopArea(model: model, ui: model.ui))
        topHost.view.backgroundColor = .clear
        topHost.view.translatesAutoresizingMaskIntoConstraints = false
        if #available(iOS 16.4, *) { topHost.safeAreaRegions = [] }
        grid.translatesAutoresizingMaskIntoConstraints = false

        checkHost = UIHostingController(rootView: CheckStrip(model: model, st: model.checker.state))
        checkHost.view.backgroundColor = .clear
        checkHost.view.translatesAutoresizingMaskIntoConstraints = false
        if #available(iOS 16.4, *) { checkHost.safeAreaRegions = [] }

        addChild(topHost)
        view.addSubview(topHost.view)
        topHost.didMove(toParent: self)
        addChild(checkHost)
        view.addSubview(checkHost.view)
        checkHost.didMove(toParent: self)
        view.addSubview(grid)            // above the bar + strip so key pop-ups can overlap them

        topHeight = topHost.view.heightAnchor.constraint(equalToConstant: Self.barHeight)
        checkHeight = checkHost.view.heightAnchor.constraint(equalToConstant: Self.checkStripHeight)
        totalHeight = view.heightAnchor.constraint(equalToConstant: Self.barHeight + Self.checkStripHeight + Self.gridHeight)
        totalHeight.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            topHost.view.topAnchor.constraint(equalTo: view.topAnchor),
            topHost.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topHost.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topHeight,
            checkHost.view.topAnchor.constraint(equalTo: topHost.view.bottomAnchor),
            checkHost.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            checkHost.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            checkHeight,
            grid.topAnchor.constraint(equalTo: checkHost.view.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            grid.heightAnchor.constraint(equalToConstant: Self.gridHeight),
            totalHeight,
        ])
        grid.apply(theme: KeyTheme(dark: false))

        // Only these change the layout — never a keystroke.
        let ui = model.ui
        ui.$promptActive.removeDuplicates().sink { [weak self] _ in DispatchQueue.main.async { self?.layoutForState() } }.store(in: &subs)
        ui.$phase.removeDuplicates().sink { [weak self] _ in DispatchQueue.main.async { self?.layoutForState() } }.store(in: &subs)
        ui.$liveCheck.removeDuplicates().sink { [weak self] _ in DispatchQueue.main.async { self?.layoutForState() } }.store(in: &subs)
        ui.$overlay.removeDuplicates().sink { [weak self] o in DispatchQueue.main.async { self?.showOverlay(o != .none) } }.store(in: &subs)

        NotificationCenter.default.addObserver(forName: .NSExtensionHostDidBecomeActive, object: nil, queue: .main) { [weak self] _ in
            self?.model.checkWarmOnReturn()
        }
    }

    func layoutForState() {
        guard isViewLoaded, topHeight != nil else { return }
        let ui = model.ui
        var top = Self.barHeight
        if ui.promptActive { top += Self.promptHeight } else if ui.voiceError != nil { top += Self.errorHeight }
        let strip: CGFloat = (ui.liveCheck && !ui.promptActive && !ui.recording && ui.voiceError == nil) ? Self.checkStripHeight : 0
        if topHeight.constant != top || checkHeight.constant != strip {
            topHeight.constant = top
            checkHeight.constant = strip
            checkHost.view.isHidden = strip == 0
            totalHeight.constant = top + strip + Self.gridHeight
        }
    }

    /// History / settings panels cover the keys (created the first time they're opened).
    private func showOverlay(_ on: Bool) {
        if on {
            if overlayHost == nil {
                let h = UIHostingController(rootView: OverlayView(model: model, ui: model.ui))
                h.view.translatesAutoresizingMaskIntoConstraints = false
                h.view.backgroundColor = .clear
                if #available(iOS 16.4, *) { h.safeAreaRegions = [] }
                addChild(h)
                view.addSubview(h.view)
                h.didMove(toParent: self)
                NSLayoutConstraint.activate([
                    h.view.topAnchor.constraint(equalTo: grid.topAnchor),
                    h.view.bottomAnchor.constraint(equalTo: grid.bottomAnchor),
                    h.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                    h.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                ])
                overlayHost = h
            }
            if let ov = overlayHost?.view { view.bringSubviewToFront(ov) }
            overlayHost?.view.isHidden = false
        } else {
            overlayHost?.view.isHidden = true
        }
    }

    func showEmoji(_ on: Bool) {
        if on {
            let v: EmojiKeyboardView
            if let e = emojiView {
                v = e
            } else {
                v = EmojiKeyboardView()
                v.delegate = model
                v.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(v)
                NSLayoutConstraint.activate([
                    v.topAnchor.constraint(equalTo: grid.topAnchor),
                    v.bottomAnchor.constraint(equalTo: grid.bottomAnchor),
                    v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                    v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                ])
                emojiView = v
                view.layoutIfNeeded()
            }
            v.reload(theme: KeyTheme(dark: model.ui.isDark))
            v.isHidden = false
            view.bringSubviewToFront(v)
        } else {
            emojiView?.isHidden = true
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.willAppear()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // keys land on touch-down: don't let iOS's edge gestures hold touches back
        var v: UIView? = view
        while let cur = v {
            cur.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
            v = cur.superview
        }
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        model.warmUp()                   // word lists load in the background once the keyboard is visible
        model.scheduleCheck(delay: 0.05)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if model.ui.recording { model.cancelVoice() }
        model.releaseAudio()
        DispatchQueue.global(qos: .utility).async { UserBigrams.shared.save() }
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        model.hostTextChanged()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        model.hostTextChanged()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        model.refreshEnvironment()
    }

    /// Opens the HelloHex app (only from the voice fallback card).
    @discardableResult
    func openContainer(_ url: URL) -> Bool {
        let sel = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let r = responder {
            if r is UIApplication, r.responds(to: sel) {
                typealias OpenFn = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                let fn = unsafeBitCast(r.method(for: sel), to: OpenFn.self)
                fn(r, sel, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = r.next
        }
        extensionContext?.open(url, completionHandler: nil)
        return false
    }
}
