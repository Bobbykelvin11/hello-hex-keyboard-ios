import UIKit
import os

enum KBPage { case letters, numbers, symbols }
enum ShiftState { case off, on, locked }

enum KeyKind: Equatable {
    case char(String)
    case shift, delete, page, symbols, globe, emoji, space, ret
}

protocol KeyGridDelegate: AnyObject {
    func gridInsert(_ s: String)
    func gridReplaceLast(with s: String)
    func gridDelete()
    func gridDeleteWord()
    func gridSpace()
    func gridReturn()
    func gridShift()
    func gridPageToggle()
    func gridSymbolsToggle()
    func gridGlobe()
    /// Long-press on the globe: the quick language / layout switch.
    func gridGlobeLong()
    func gridEmoji()
    func gridMoveCursor(_ offset: Int)
    func gridFeedback()
    /// Swipe typing: the finger left the first key on a glide (the touch-down letter is removed).
    func gridSwipeBegan()
    /// Swipe typing finished: the path and the letter-key centres (grid coordinates).
    func gridSwipeEnded(_ path: [CGPoint], keys: [Character: CGPoint], keyWidth: CGFloat)
}

struct KeyTheme {
    let dark: Bool
    // HelloHex look: soft light-grey tray (#ECEEF1), clean white rounded keys with a hairline
    // border + soft shadow, grey function keys, blue accent #3366FF. Dark: graphite tray.
    var background: UIColor { dark ? UIColor(red: 0.106, green: 0.110, blue: 0.118, alpha: 1) : UIColor(red: 0.945, green: 0.953, blue: 0.969, alpha: 1) }
    var key: UIColor { dark ? UIColor(red: 0.267, green: 0.271, blue: 0.282, alpha: 1) : .white }
    var special: UIColor { dark ? UIColor(red: 0.180, green: 0.184, blue: 0.196, alpha: 1) : UIColor(red: 0.827, green: 0.843, blue: 0.867, alpha: 1) }
    var pressed: UIColor { dark ? UIColor(red: 0.36, green: 0.365, blue: 0.38, alpha: 1) : UIColor(red: 0.886, green: 0.898, blue: 0.914, alpha: 1) }
    var specialPressed: UIColor { dark ? UIColor(red: 0.267, green: 0.271, blue: 0.282, alpha: 1) : .white }
    var border: UIColor { dark ? UIColor(white: 1, alpha: 0.06) : UIColor(white: 0, alpha: 0.07) }
    var shadowOpacity: Float { dark ? 0.45 : 0.16 }
    var text: UIColor { dark ? .white : UIColor(red: 0.07, green: 0.08, blue: 0.09, alpha: 1) }
    var accent: UIColor { UIColor(red: 0.200, green: 0.400, blue: 1.000, alpha: 1) }   // #3366FF HelloHex blue
}

/// A single key cap: lightweight UIView, no Auto Layout, not interactive (the grid handles touches).
final class KeyCapView: UIView {
    let kind: KeyKind
    let label = UILabel()
    let icon = UIImageView()
    var isSpecial: Bool {
        if case .char = kind { return false }
        return kind != .space
    }

    init(kind: KeyKind) {
        self.kind = kind
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.cornerRadius = KeyCapView.radius
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.16
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0.6
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        icon.contentMode = .center
        addSubview(label)
        addSubview(icon)
    }

    static let radius: CGFloat = 7

    required init?(coder: NSCoder) { fatalError() }

    private var shadowSize = CGSize.zero
    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 2, dy: 0)
        icon.frame = bounds
        if bounds.size != shadowSize {              // only rebuilt when the key's size changes
            shadowSize = bounds.size
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: KeyCapView.radius).cgPath
        }
    }
}

final class KeyGridView: UIView, UIInputViewAudioFeedback {
    weak var delegate: KeyGridDelegate?

    var enableInputClicksWhenVisible: Bool { true }

    private(set) var page: KBPage = .letters
    private(set) var shift: ShiftState = .on
    private var showGlobe = true
    private var returnTitle = "return"
    private var returnAccent = false
    private var theme = KeyTheme(dark: false)
    /// Bolder labels/symbols (Settings > Bold keys, on by default).
    var boldKeys = true { didSet { if oldValue != boldKeys { updateLabels() } } }
    private var letterWeight: UIFont.Weight { boldKeys ? .semibold : .regular }
    private var specialWeight: UIFont.Weight { boldKeys ? .semibold : .regular }
    private var symbolWeight: UIImage.SymbolWeight { boldKeys ? .bold : .regular }
    private var letterFontBold = UIFont.systemFont(ofSize: 26, weight: .semibold)
    private var letterFontRegular = UIFont.systemFont(ofSize: 24, weight: .regular)
    /// Key caps show capitals like the reference keyboard; what's typed still follows shift.
    private var uppercaseLabels = true

    func configureLook(letterSize: CGFloat, uppercaseLabels: Bool) {
        let changed = letterFontBold.pointSize != letterSize || uppercaseLabels != self.uppercaseLabels
        letterFontBold = UIFont.systemFont(ofSize: letterSize, weight: .semibold)
        letterFontRegular = UIFont.systemFont(ofSize: letterSize - 2, weight: .regular)
        self.uppercaseLabels = uppercaseLabels
        if changed { updateLabels(); setNeedsLayout() }
    }

    private var keys: [KeyCapView] = []
    private var hitRects: [CGRect] = []
    private var builtFor: (KBPage, Bool, Bool)?

    // Popups
    private let bubble = UIView()
    private let bubbleLabel = UILabel()
    private let accentStrip = UIView()
    private var accentLabels: [UILabel] = []
    private var accentPool: [UILabel] = []
    private var accentOptions: [String] = []
    private var accentIndex = -1

    private struct TouchInfo {
        var key: KeyCapView
        var upper = false
        let start: CGPoint
        var lastX: CGFloat
        var trackpad = false
        var swipeDeleted = 0
        var longPressTimer: Timer?
        var accentShown = false
        var globeLong = false
        // swipe typing
        var trail: [CGPoint] = []
        var travel: CGFloat = 0
        var swiping = false
    }

    // MARK: Options (Settings)
    var swipeTyping = true
    var deleteSwipeByWord = true
    var characterPreview = true
    var showEmojiKey = true { didSet { if oldValue != showEmojiKey { builtFor = nil; setNeedsLayout() } } }
    private let trailLayer = CAShapeLayer()
    private var letterCentres: [Character: CGPoint] = [:]
    private var touchesInfo: [ObjectIdentifier: TouchInfo] = [:]
    private var repeatTimer: Timer?
    private var repeatCount = 0
    private var trackpadOn = false { didSet { if trackpadOn != oldValue { updateLabels() } } }

    /// Letter rows of the chosen layout (HelloHex 1.2.0) and the long-press accents of the typing language.
    private var layoutRows: [[String]] = KeyLayoutID.qwerty.rows
    private(set) var layoutID: KeyLayoutID = .qwerty
    private var accentMap: [String: [String]] = KeyGridView.accents

    /// Switch layout and accents. Rebuilds the keys once; nothing changes per keystroke.
    func setLayout(_ id: KeyLayoutID, accents: [String: [String]]) {
        accentMap = accents
        guard id != layoutID else { return }
        layoutID = id
        layoutRows = id.rows
        builtFor = nil
        setNeedsLayout()
    }

    static let accents: [String: [String]] = [
        "e": ["e", "é", "è", "ê", "ë", "ē"], "a": ["a", "à", "á", "â", "ä", "æ", "ã", "å"],
        "o": ["o", "ô", "ö", "ò", "ó", "œ", "ø", "õ"], "u": ["u", "û", "ü", "ù", "ú", "ū"],
        "i": ["i", "î", "ï", "í", "ī", "ì"], "c": ["c", "ç", "ć", "č"], "n": ["n", "ñ", "ń"],
        "s": ["s", "ß", "ś", "š"], "y": ["y", "ÿ"], "z": ["z", "ž", "ź", "ż"], "l": ["l", "ł"],
        "-": ["-", "–", "—", "•"], "$": ["$", "€", "£", "¥", "₦", "₹"], "?": ["?", "¿"], "!": ["!", "¡"],
        "'": ["'", "’", "‘", "`"], "\"": ["\"", "”", "“", "„"], "0": ["0", "°"], "&": ["&", "§"], ".": [".", "…"],
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        clipsToBounds = false
        trailLayer.fillColor = nil
        trailLayer.lineWidth = 6
        trailLayer.lineCap = .round
        trailLayer.lineJoin = .round
        trailLayer.strokeColor = UIColor(red: 0.082, green: 0.769, blue: 0.494, alpha: 0.55).cgColor
        trailLayer.zPosition = 50
        layer.addSublayer(trailLayer)
        bubble.isUserInteractionEnabled = false
        bubble.layer.cornerRadius = 9
        bubble.layer.cornerCurve = .continuous
        bubble.layer.shadowColor = UIColor.black.cgColor
        bubble.layer.shadowOpacity = 0.22
        bubble.layer.shadowRadius = 3
        bubble.layer.shadowOffset = CGSize(width: 0, height: 1)
        bubble.isHidden = true
        bubbleLabel.textAlignment = .center
        bubbleLabel.font = .systemFont(ofSize: 34, weight: .regular)
        bubble.addSubview(bubbleLabel)
        accentStrip.isUserInteractionEnabled = false
        accentStrip.layer.cornerRadius = 9
        accentStrip.layer.shadowColor = UIColor.black.cgColor
        accentStrip.layer.shadowOpacity = 0.22
        accentStrip.layer.shadowRadius = 4
        accentStrip.isHidden = true
        // preallocated accent cells: nothing is allocated while you type
        for _ in 0..<8 {
            let l = UILabel()
            l.textAlignment = .center
            l.layer.cornerRadius = 6
            l.clipsToBounds = true
            l.isHidden = true
            accentStrip.addSubview(l)
            accentPool.append(l)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Public state

    func configure(page: KBPage? = nil, shift: ShiftState? = nil, showGlobe: Bool? = nil, returnTitle: String? = nil, returnAccent: Bool? = nil) {
        var rebuild = false
        var relabel = false
        if let p = page, p != self.page { self.page = p; rebuild = true }
        if let g = showGlobe, g != self.showGlobe { self.showGlobe = g; rebuild = true }
        var shiftOnly = false
        if let s = shift, s != self.shift { self.shift = s; shiftOnly = true }
        if let r = returnTitle, r != self.returnTitle { self.returnTitle = r; relabel = true }
        if let a = returnAccent, a != self.returnAccent { self.returnAccent = a; relabel = true }
        if rebuild { builtFor = nil; setNeedsLayout() } else if relabel { updateLabels() } else if shiftOnly { updateShiftLabels() }
    }

    func apply(theme: KeyTheme) {
        guard theme.dark != self.theme.dark || keys.isEmpty else { return }
        self.theme = theme
        backgroundColor = theme.background
        bubble.backgroundColor = theme.key
        bubble.layer.borderWidth = 0.5
        bubble.layer.borderColor = theme.border.cgColor
        bubbleLabel.textColor = theme.text
        accentStrip.backgroundColor = theme.key
        updateLabels()
    }

    // MARK: Layout

    private func rows() -> [[KeyKind]] {
        func chars(_ s: [String]) -> [KeyKind] { s.map { KeyKind.char($0) } }
        switch page {
        case .letters:
            return [chars(layoutRows[0]),
                    chars(layoutRows[1]),
                    [.shift] + chars(layoutRows[2]) + [.delete],
                    bottomRow()]
        case .numbers:
            return [chars(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]),
                    chars(["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""]),
                    [.symbols] + chars([".", ",", "?", "!", "'"]) + [.delete],
                    bottomRow()]
        case .symbols:
            return [chars(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="]),
                    chars(["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"]),
                    [.symbols] + chars([".", ",", "?", "!", "'"]) + [.delete],
                    bottomRow()]
        }
    }

    private func bottomRow() -> [KeyKind] {
        var row: [KeyKind] = [.page]
        if showEmojiKey { row.append(.emoji) }
        if showGlobe { row.append(.globe) }
        return row + [.space, .ret]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if builtFor == nil || builtFor! != (page, showGlobe, showEmojiKey) || keys.isEmpty {
            keys.forEach { $0.removeFromSuperview() }
            keys = rows().flatMap { $0 }.map { KeyCapView(kind: $0) }
            keys.forEach { addSubview($0) }
            if bubble.superview == nil { addSubview(bubble) }
            bringSubviewToFront(bubble)
            if accentStrip.superview == nil { addSubview(accentStrip) }
            bringSubviewToFront(accentStrip)
            builtFor = (page, showGlobe, showEmojiKey)
            updateLabels()
        }
        layoutKeys()
    }

    private func layoutKeys() {
        let W = bounds.width, H = bounds.height
        guard W > 0, H > 0 else { return }
        let rowsK = rows()
        let rowH = (H - 4) / 4          // 55 pt rows at 224 pt height -> 44 pt keys + 11 pt gaps
        let unit = W / 10
        hitRects = []
        var idx = 0
        for (r, row) in rowsK.enumerated() {
            let y = 2 + CGFloat(r) * rowH
            var widths: [CGFloat] = []
            switch r {
            case 0:
                widths = Array(repeating: unit, count: row.count)
            case 1:
                widths = Array(repeating: unit, count: row.count)
            case 2:
                let n = CGFloat(row.count - 2)
                // 6-7 letters: wide shift/delete; 9 letters (Dvorak): narrower keys so everything still fits
                let side = page == .letters ? max(unit, min(unit * 1.4, (W - n * unit) / 2)) : unit * 1.4
                let mid = page == .letters ? min(unit, (W - 2 * side) / n) : (W - 2 * side) / n
                widths = [side] + Array(repeating: mid, count: row.count - 2) + [side]
            default:
                let pageW = unit * 1.25, emojiW = unit * 1.15, globeW = unit * 1.1, retW = unit * 2.2
                let space = W - pageW - (showEmojiKey ? emojiW : 0) - retW - (showGlobe ? globeW : 0)
                widths = [pageW]
                if showEmojiKey { widths.append(emojiW) }
                if showGlobe { widths.append(globeW) }
                widths += [space, retW]
            }
            let total = widths.reduce(0, +)
            var x = (W - total) / 2
            if r == 2 && page == .letters {
                // shift at left edge, delete at right edge, letters centered
                x = 0
            }
            var slots: [CGRect] = []
            for (i, w) in widths.enumerated() {
                var slotX = x
                if r == 2 && page == .letters {
                    if i == 0 { slotX = 0 } else if i == widths.count - 1 { slotX = W - w } else {
                        let lettersW = CGFloat(widths.count - 2) * widths[1]
                        slotX = (W - lettersW) / 2 + CGFloat(i - 1) * widths[1]
                    }
                }
                slots.append(CGRect(x: slotX, y: y, width: w, height: rowH))
                x = slotX + w
            }
            for (i, slot) in slots.enumerated() {
                let key = keys[idx]
                // bounds + center (not frame) so a key mid press-animation still lays out correctly
                let cap = slot.insetBy(dx: W < 360 ? 2.5 : 3, dy: rowH >= 58 ? 5 : 5.5)
                key.bounds = CGRect(origin: .zero, size: cap.size)
                key.center = CGPoint(x: cap.midX, y: cap.midY)
                // Hit areas cover the gaps: extend to midpoints between neighbours and to edges.
                let left = i == 0 ? 0 : (slots[i - 1].maxX + slot.minX) / 2
                let right = i == slots.count - 1 ? W : (slot.maxX + slots[i + 1].minX) / 2
                let top = r == 0 ? -40 : y
                let bottom = r == rowsK.count - 1 ? H + 20 : y + rowH
                hitRects.append(CGRect(x: left, y: top, width: right - left, height: bottom - top))
                idx += 1
            }
        }
        refreshLetterCentres()
    }

    private func refreshLetterCentres() {
        var c: [Character: CGPoint] = [:]
        for k in keys {
            if case .char(let s) = k.kind, s.count == 1, let ch = s.first, ch >= "a" && ch <= "z" { c[ch] = k.center }
        }
        letterCentres = c
    }

    private func keyIndex(at p: CGPoint) -> Int? {
        if let i = hitRects.firstIndex(where: { $0.contains(p) }) { return i }
        var best: Int?
        var bestD = CGFloat.greatestFiniteMagnitude
        for (i, r) in hitRects.enumerated() {
            let dx = max(r.minX - p.x, 0, p.x - r.maxX), dy = max(r.minY - p.y, 0, p.y - r.maxY)
            let d = dx * dx + dy * dy
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    func display(_ s: String) -> String {
        (page == .letters && shift != .off) ? s.uppercased() : s
    }

    /// What the key cap shows (capitals when "Uppercase key labels" is on).
    func capLabel(_ s: String) -> String {
        (page == .letters && uppercaseLabels) ? s.uppercased() : display(s)
    }

    /// SF Symbols are looked up once per (name, size, weight), not on every relabel.
    private var symbolCache: [String: UIImage] = [:]
    private func symbol(_ name: String, _ size: CGFloat) -> UIImage? {
        let key = "\(name)|\(size)|\(boldKeys)"
        if let i = symbolCache[key] { return i }
        let i = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: symbolWeight))
        if let i = i { symbolCache[key] = i }
        return i
    }

    /// Shift changed (first letter of every sentence): only the shift key and, when key caps
    /// follow the shift, the letter labels change. Same result as updateLabels(), less work.
    private func updateShiftLabels() {
        for k in keys {
            switch k.kind {
            case .char(let s):
                guard page == .letters, !uppercaseLabels else { continue }
                let t = capLabel(s)
                if k.label.text != t { k.label.text = t }
            case .shift:
                k.backgroundColor = k.isSpecial ? theme.special : theme.key
                k.icon.tintColor = theme.text
                let name = shift == .off ? "shift" : (shift == .on ? "shift.fill" : "capslock.fill")
                k.icon.image = symbol(name, 18)
                if shift != .off { k.backgroundColor = theme.key; k.icon.tintColor = theme.accent }
            default:
                continue
            }
        }
    }

    func updateLabels() {
        bubbleLabel.font = .systemFont(ofSize: 34, weight: letterWeight)
        for k in keys {
            let special = k.isSpecial
            k.backgroundColor = special ? theme.special : theme.key
            k.layer.borderColor = theme.border.cgColor
            k.layer.shadowOpacity = theme.shadowOpacity
            k.label.textColor = theme.text
            k.icon.tintColor = theme.text
            k.icon.image = nil
            k.label.text = nil
            k.alpha = 1
            switch k.kind {
            case .char(let s):
                k.label.text = capLabel(s)
                k.label.font = page == .letters ? (boldKeys ? letterFontBold : letterFontRegular)
                    : UIFont.systemFont(ofSize: letterFontBold.pointSize - 1, weight: letterWeight)
                k.alpha = trackpadOn ? 0.15 : 1
            case .shift:
                let name = shift == .off ? "shift" : (shift == .on ? "shift.fill" : "capslock.fill")
                k.icon.image = symbol(name, 18)
                if shift != .off { k.backgroundColor = theme.key; k.icon.tintColor = theme.accent }
            case .delete:
                k.icon.image = symbol("delete.left", 18)
            case .page:
                k.label.text = page == .letters ? "123" : "ABC"
                k.label.font = .systemFont(ofSize: 16, weight: specialWeight)
            case .symbols:
                k.label.text = page == .numbers ? "#+=" : "123"
                k.label.font = .systemFont(ofSize: 16, weight: specialWeight)
            case .globe:
                k.icon.image = symbol("globe", 18)
            case .emoji:
                k.icon.image = symbol("face.smiling", 20)
            case .space:
                k.label.text = trackpadOn ? "" : "space"
                k.label.font = .systemFont(ofSize: 16, weight: specialWeight)
            case .ret:
                if returnAccent {
                    k.label.text = returnTitle
                    k.label.font = .systemFont(ofSize: 16, weight: .semibold)
                } else {
                    k.icon.image = symbol("return.left", 18)
                }
                // green return key (white label/icon) in every field
                k.backgroundColor = theme.accent
                k.label.textColor = .white
                k.icon.tintColor = .white
            }
        }
    }

    private func setPressed(_ k: KeyCapView, _ on: Bool) {
        if on {
            switch k.kind {
            case .char: return // the pop-up bubble shows the press
            case .space: k.backgroundColor = theme.pressed
            case .ret: k.backgroundColor = theme.accent.withAlphaComponent(0.72)
            default: k.backgroundColor = theme.specialPressed
            }
            // quick press-in (animations never delay the key action, which already ran)
            UIView.animate(withDuration: 0.07, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut]) {
                k.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            }
        } else {
            updateKeyColor(k)
            if k.transform != .identity {
                UIView.animate(withDuration: 0.18, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0.8,
                               options: [.allowUserInteraction, .beginFromCurrentState]) { k.transform = .identity }
            }
        }
    }

    private func updateKeyColor(_ k: KeyCapView) {
        k.backgroundColor = k.isSpecial ? theme.special : theme.key
        if k.kind == .shift && shift != .off { k.backgroundColor = theme.key }
        if k.kind == .ret { k.backgroundColor = theme.accent }
    }

    // MARK: Popups

    private func showBubble(for k: KeyCapView, text: String) {
        guard characterPreview else { return }
        let f = k.frame
        let w = f.width + 20, top: CGFloat = 54, h = f.height + top
        var x = f.midX - w / 2
        x = max(0, min(bounds.width - w, x))
        bubble.frame = CGRect(x: x, y: f.maxY - h, width: w, height: h)
        bubbleLabel.frame = CGRect(x: 0, y: 2, width: w, height: top)
        bubbleLabel.text = text
        // explicit shadow path: no offscreen shadow pass, so the balloon never drops a frame
        // (built once per bubble size, not on every key)
        if bubble.bounds.size != bubbleShadowSize {
            bubbleShadowSize = bubble.bounds.size
            bubble.layer.shadowPath = UIBezierPath(roundedRect: bubble.bounds, cornerRadius: 9).cgPath
        }
        bubble.isHidden = false
        bringSubviewToFront(bubble)
    }

    private var bubbleShadowSize = CGSize.zero
    private func hideBubble() { bubble.isHidden = true }

    private func showAccents(for k: KeyCapView, options: [String]) {
        hideBubble()
        accentOptions = Array(options.prefix(accentPool.count))
        let cellW = max(32, k.frame.width + 2), h = k.frame.height + 8
        let w = cellW * CGFloat(accentOptions.count) + 8
        var x = k.frame.midX - cellW / 2 - 4
        if x + w > bounds.width { x = bounds.width - w }
        x = max(0, x)
        accentStrip.frame = CGRect(x: x, y: k.frame.minY - h - 6, width: w, height: h)
        accentStrip.layer.shadowPath = UIBezierPath(roundedRect: accentStrip.bounds, cornerRadius: 9).cgPath
        accentLabels = Array(accentPool.prefix(accentOptions.count))
        for (i, l) in accentPool.enumerated() {
            guard i < accentOptions.count else { l.isHidden = true; continue }
            l.frame = CGRect(x: 4 + CGFloat(i) * cellW, y: 4, width: cellW, height: h - 8)
            l.text = accentOptions[i]
            l.font = .systemFont(ofSize: 24, weight: letterWeight)
            l.textColor = theme.text
            l.isHidden = false
        }
        accentStrip.isHidden = false
        bringSubviewToFront(accentStrip)
        selectAccent(0)
    }

    private func selectAccent(_ i: Int) {
        accentIndex = i
        for (j, l) in accentLabels.enumerated() {
            l.backgroundColor = j == i ? theme.accent : .clear
            l.textColor = j == i ? .white : theme.text
        }
    }

    private func hideAccents() {
        accentStrip.isHidden = true
        accentIndex = -1
    }

    // MARK: Touches (fire on touch-down, no gesture-recognizer delay)

    /// Letters are typed on touch-down (instant). When another finger lands, any letter still
    /// held is released, so fast two-thumb typing never waits on the previous finger.
    private func releaseHeldLetters() {
        for (id, info) in touchesInfo {
            guard case .char = info.key.kind, !info.accentShown, !info.swiping else { continue }
            info.longPressTimer?.invalidate()
            setPressed(info.key, false)
            touchesInfo.removeValue(forKey: id)
        }
        hideBubble()
    }

    // Per-key timing (os_signpost for Instruments + running stats for the diagnostics screen)
    private static let signposter = OSSignposter(subsystem: "com.bobbymedia.hellohex.keyboard", category: "typing")
    private(set) var keyCount = 0
    private(set) var maxKeyMs: Double = 0
    private var totalKeyMs: Double = 0
    var avgKeyMs: Double { keyCount == 0 ? 0 : totalKeyMs / Double(keyCount) }

    private func recordKey(_ start: CFTimeInterval) {
        let ms = (CACurrentMediaTime() - start) * 1000
        keyCount += 1
        totalKeyMs += ms
        if ms > maxKeyMs { maxKeyMs = ms }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: self)
            guard let i = keyIndex(at: p), i < keys.count else { continue }
            let k = keys[i]
            let t0 = CACurrentMediaTime()
            let sp = KeyGridView.signposter.beginInterval("key")
            var info = TouchInfo(key: k, start: p, lastX: p.x)
            // Typing keys: the text goes in FIRST, before any haptic, highlight or pop-up work.
            var typed: String?
            switch k.kind {
            case .char(let s):
                let text = display(s)
                typed = text
                delegate?.gridInsert(text)           // instant: typed on touch-down
            case .delete:
                delegate?.gridDelete()
            default:
                break
            }
            releaseHeldLetters()
            delegate?.gridFeedback()                // one prepared light haptic, on touch-down
            setPressed(k, true)
            switch k.kind {
            case .char(let s):
                let text = typed ?? display(s)
                info.upper = text != s
                showBubble(for: k, text: text)
                info.longPressTimer = accentTimer(for: t, key: k, char: s)
            case .shift:
                delegate?.gridShift()
            case .delete:
                startRepeat()
            case .page:
                delegate?.gridPageToggle()
            case .symbols:
                delegate?.gridSymbolsToggle()
            case .space:
                info.longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
                    guard let self = self, var cur = self.touchesInfo[ObjectIdentifier(t)] else { return }
                    cur.trackpad = true
                    self.touchesInfo[ObjectIdentifier(t)] = cur
                    self.trackpadOn = true
                    self.delegate?.gridFeedback()
                }
            case .emoji:
                delegate?.gridEmoji()
            case .globe:
                info.longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.40, repeats: false) { [weak self] _ in
                    guard let self = self, var cur = self.touchesInfo[ObjectIdentifier(t)] else { return }
                    cur.globeLong = true
                    self.touchesInfo[ObjectIdentifier(t)] = cur
                    self.delegate?.gridFeedback()
                    self.delegate?.gridGlobeLong()
                }
            case .ret:
                break
            }
            touchesInfo[ObjectIdentifier(t)] = info
            KeyGridView.signposter.endInterval("key", sp)
            recordKey(t0)
        }
    }

    private func accentTimer(for t: UITouch, key k: KeyCapView, char s: String) -> Timer? {
        guard let opts = accentMap[s.lowercased()] else { return nil }
        return Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in
            guard let self = self, var cur = self.touchesInfo[ObjectIdentifier(t)], cur.key === k else { return }
            cur.accentShown = true
            self.touchesInfo[ObjectIdentifier(t)] = cur
            self.hideBubble()
            self.showAccents(for: k, options: cur.upper ? opts.map { $0.uppercased() } : opts)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard var info = touchesInfo[ObjectIdentifier(t)] else { continue }
            let p = t.location(in: self)
            switch info.key.kind {
            case .char:
                if swipeTyping, page == .letters, !info.accentShown {
                    let last = info.trail.last ?? info.start
                    info.travel += hypot(p.x - last.x, p.y - last.y)
                    info.trail.append(p)
                    if !info.swiping, info.travel > bounds.width / 10 * 1.5 {
                        // a glide, not a tap: drop the touch-down letter and draw the trail
                        info.swiping = true
                        info.longPressTimer?.invalidate()
                        info.longPressTimer = nil
                        hideBubble()
                        setPressed(info.key, false)
                        delegate?.gridSwipeBegan()
                        trailLayer.removeAllAnimations()
                        trailLayer.opacity = 1
                    }
                    if info.swiping {
                        let path = UIBezierPath()
                        path.move(to: info.start)
                        for q in info.trail { path.addLine(to: q) }
                        trailLayer.path = path.cgPath
                        touchesInfo[ObjectIdentifier(t)] = info
                        continue
                    }
                }
                if info.accentShown, !accentLabels.isEmpty {
                    let local = p.x - accentStrip.frame.minX - 4
                    let cellW = accentLabels[0].frame.width
                    let i = max(0, min(accentLabels.count - 1, Int(local / cellW)))
                    if i != accentIndex { selectAccent(i) }
                } else if let i = keyIndex(at: p), i < keys.count, keys[i] !== info.key, case .char(let s) = keys[i].kind {
                    // slid onto another key: the balloon follows and the typed letter is swapped
                    let nk = keys[i]
                    let text = info.upper ? s.uppercased() : s
                    info.longPressTimer?.invalidate()
                    setPressed(info.key, false)
                    info.key = nk
                    setPressed(nk, true)
                    showBubble(for: nk, text: text)
                    delegate?.gridReplaceLast(with: text)
                    info.longPressTimer = accentTimer(for: t, key: nk, char: s)
                }
            case .space:
                if !info.trackpad && abs(p.x - info.start.x) > 12 {
                    info.trackpad = true
                    info.longPressTimer?.invalidate()
                    trackpadOn = true
                    info.lastX = p.x
                }
                if info.trackpad {
                    let step: CGFloat = 8
                    let n = Int((p.x - info.lastX) / step)
                    if n != 0 {
                        delegate?.gridMoveCursor(n)
                        info.lastX += CGFloat(n) * step
                    }
                }
            case .delete:
                let dx = info.start.x - p.x
                if deleteSwipeByWord, dx > 28 {
                    stopRepeat()
                    let want = Int((dx - 28) / 34) + 1
                    while info.swipeDeleted < want {
                        delegate?.gridDeleteWord()
                        delegate?.gridFeedback()
                        info.swipeDeleted += 1
                    }
                }
            default:
                break
            }
            touchesInfo[ObjectIdentifier(t)] = info
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, commit: true)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, commit: false)
    }

    private func finish(_ touches: Set<UITouch>, commit: Bool) {
        for t in touches {
            guard let info = touchesInfo.removeValue(forKey: ObjectIdentifier(t)) else { continue }
            info.longPressTimer?.invalidate()
            let k = info.key
            switch k.kind {
            case .char where info.swiping:
                let pts = [info.start] + info.trail
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1
                fade.toValue = 0
                fade.duration = 0.25
                trailLayer.opacity = 0
                trailLayer.add(fade, forKey: "fade")
                if commit { delegate?.gridSwipeEnded(pts, keys: letterCentres, keyWidth: bounds.width / 10) }
            case .char:
                if info.accentShown {
                    if commit, accentIndex > 0, accentIndex < accentOptions.count {
                        delegate?.gridReplaceLast(with: accentOptions[accentIndex])
                    }
                    hideAccents()
                }
                hideBubble()
            case .space:
                if info.trackpad {
                    trackpadOn = false
                } else if commit {
                    delegate?.gridSpace()
                }
            case .ret:
                if commit { delegate?.gridReturn() }
            case .globe:
                if commit && !info.globeLong { delegate?.gridGlobe() }
            case .delete:
                stopRepeat()
            default:
                break
            }
            setPressed(k, false)
        }
    }

    // MARK: Accelerating delete

    private func startRepeat() {
        stopRepeat()
        repeatCount = 0
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in
            self?.repeatTick()
        }
    }

    private func repeatTick() {
        repeatCount += 1
        let wordMode = repeatCount > 14
        if wordMode { delegate?.gridDeleteWord() } else { delegate?.gridDelete() }
        let interval: TimeInterval = wordMode ? 0.20 : (repeatCount > 6 ? 0.055 : 0.085)
        repeatTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            self?.repeatTick()
        }
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }
}
