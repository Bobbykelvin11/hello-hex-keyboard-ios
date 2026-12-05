import UIKit

protocol EmojiPanelDelegate: AnyObject {
    func emojiInsert(_ e: String)
    func emojiDelete()
    func emojiClose()
    func emojiFeedback()
}

/// Emoji data: Keyboard/emoji.txt, one category per line ("Name<TAB>😀 😃 ..."), generated from
/// Unicode emoji-test.txt 14.0 (fully-qualified, no skin-tone variants, so it all renders on iOS 16).
enum EmojiData {
    struct Category { let name: String; let icon: String; let emoji: [String] }
    static let icons: [String: String] = [
        "Smileys & People": "face.smiling", "Animals & Nature": "pawprint", "Food & Drink": "fork.knife",
        "Activity": "soccerball", "Travel & Places": "car", "Objects": "lightbulb", "Symbols": "number.square", "Flags": "flag",
    ]
    static let categories: [Category] = {
        guard let url = Bundle.main.url(forResource: "emoji", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            let name = String(parts[0])
            return Category(name: name, icon: icons[name] ?? "circle", emoji: parts[1].split(separator: " ").map(String.init))
        }
    }()

    static let tones: [Unicode.Scalar] = [0x1F3FB, 0x1F3FC, 0x1F3FD, 0x1F3FE, 0x1F3FF].compactMap { Unicode.Scalar($0) }

    /// True for single-person emoji that take a skin tone (👍, 👋, 🙋‍♀️ ...).
    static func takesTone(_ e: String) -> Bool {
        e.unicodeScalars.filter { $0.properties.isEmojiModifierBase }.count == 1
    }

    static func toned(_ e: String, _ tone: Unicode.Scalar) -> String {
        let s = Array(e.unicodeScalars)
        guard let i = s.firstIndex(where: { $0.properties.isEmojiModifierBase }), takesTone(e) else { return e }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: s[0...i])
        out.append(tone)
        var rest = s[(i + 1)...]
        if rest.first?.value == 0xFE0F { rest = rest.dropFirst() }
        out.append(contentsOf: rest)
        return String(out)
    }
}

final class EmojiCell: UICollectionViewCell {
    let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 31)
        contentView.addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds
    }
}

/// Full emoji keyboard: categories, paged horizontal grid, recents, skin tones, ABC + delete.
final class EmojiKeyboardView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    weak var delegate: EmojiPanelDelegate?
    private let layout = UICollectionViewFlowLayout()
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let title = UILabel()
    private let bar = UIView()
    private let abc = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)
    private var tabButtons: [UIButton] = []
    private let toneStrip = UIView()
    private var toneButtons: [UIButton] = []
    private var toneBase = ""
    private var theme = KeyTheme(dark: false)
    private var recents: [String] = []
    private var savedTones: [String: String] = [:]
    private var deleteTimer: Timer?
    private var deleteCount = 0
    private var currentSection = -1

    private var sections: [EmojiData.Category] {
        [EmojiData.Category(name: "Recently Used", icon: "clock", emoji: recents)] + EmojiData.categories
    }
    private lazy var cachedSections: [EmojiData.Category] = sections

    override init(frame: CGRect) {
        super.init(frame: frame)
        layout.scrollDirection = .horizontal
        layout.minimumInteritemSpacing = 0
        layout.minimumLineSpacing = 0
        layout.sectionInset = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 14)
        collection.backgroundColor = .clear
        collection.showsHorizontalScrollIndicator = false
        collection.dataSource = self
        collection.delegate = self
        collection.register(EmojiCell.self, forCellWithReuseIdentifier: "e")
        collection.delaysContentTouches = false
        addSubview(collection)

        title.font = .systemFont(ofSize: 12, weight: .bold)
        addSubview(title)

        addSubview(bar)
        abc.setTitle("ABC", for: .normal)
        abc.titleLabel?.font = .systemFont(ofSize: 15, weight: .bold)
        abc.addTarget(self, action: #selector(tapABC), for: .touchUpInside)
        bar.addSubview(abc)
        for (i, s) in sections.enumerated() {
            let b = UIButton(type: .system)
            b.setImage(UIImage(systemName: s.icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)), for: .normal)
            b.tag = i
            b.addTarget(self, action: #selector(tapTab(_:)), for: .touchUpInside)
            bar.addSubview(b)
            tabButtons.append(b)
        }
        deleteButton.setImage(UIImage(systemName: "delete.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .bold)), for: .normal)
        deleteButton.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        deleteButton.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        bar.addSubview(deleteButton)

        let lp = UILongPressGestureRecognizer(target: self, action: #selector(longPress(_:)))
        lp.minimumPressDuration = 0.35
        collection.addGestureRecognizer(lp)

        toneStrip.isHidden = true
        toneStrip.layer.cornerRadius = 10
        toneStrip.layer.shadowColor = UIColor.black.cgColor
        toneStrip.layer.shadowOpacity = 0.25
        toneStrip.layer.shadowRadius = 4
        for i in 0..<6 {
            let b = UIButton(type: .custom)
            b.titleLabel?.font = .systemFont(ofSize: 30)
            b.tag = i
            b.addTarget(self, action: #selector(pickTone(_:)), for: .touchUpInside)
            toneStrip.addSubview(b)
            toneButtons.append(b)
        }
        addSubview(toneStrip)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Called each time the panel opens (fresh recents and skin tones).
    func reload(theme: KeyTheme) {
        self.theme = theme
        backgroundColor = theme.background
        title.textColor = theme.text.withAlphaComponent(0.55)
        abc.tintColor = theme.text
        deleteButton.tintColor = theme.text
        recents = SharedStore.shared.recentEmoji
        savedTones = SharedStore.shared.emojiTones
        cachedSections = sections
        toneStrip.backgroundColor = theme.key
        toneStrip.isHidden = true
        collection.reloadData()
        collection.layoutIfNeeded()
        let start = recents.isEmpty ? 1 : 0
        if collection.numberOfSections > start, collection.numberOfItems(inSection: start) > 0 {
            collection.scrollToItem(at: IndexPath(item: 0, section: start), at: .left, animated: false)
        }
        setSection(start)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let W = bounds.width, H = bounds.height
        let barH: CGFloat = 40
        title.frame = CGRect(x: 12, y: 4, width: W - 24, height: 16)
        collection.frame = CGRect(x: 0, y: 22, width: W, height: H - 22 - barH)
        let rows: CGFloat = 5
        let side = floor(collection.bounds.height / rows)
        if layout.itemSize.height != side, side > 0 {
            layout.itemSize = CGSize(width: max(side, W / 9), height: side)
            layout.invalidateLayout()
        }
        bar.frame = CGRect(x: 0, y: H - barH, width: W, height: barH)
        abc.frame = CGRect(x: 4, y: 0, width: 50, height: barH)
        deleteButton.frame = CGRect(x: W - 52, y: 0, width: 48, height: barH)
        let tabW = (W - 112) / CGFloat(max(1, tabButtons.count))
        for (i, b) in tabButtons.enumerated() {
            b.frame = CGRect(x: 56 + CGFloat(i) * tabW, y: 0, width: tabW, height: barH)
        }
    }

    private func setSection(_ i: Int) {
        guard i != currentSection, i >= 0, i < cachedSections.count else { return }
        currentSection = i
        title.text = cachedSections[i].name.uppercased()
        for (j, b) in tabButtons.enumerated() {
            b.tintColor = j == i ? theme.accent : theme.text.withAlphaComponent(0.45)
        }
    }

    private func display(_ e: String) -> String { savedTones[e] ?? e }

    // MARK: Data source

    func numberOfSections(in collectionView: UICollectionView) -> Int { cachedSections.count }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { cachedSections[section].emoji.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let c = collectionView.dequeueReusableCell(withReuseIdentifier: "e", for: indexPath) as! EmojiCell
        let e = cachedSections[indexPath.section].emoji[indexPath.item]
        c.label.text = indexPath.section == 0 ? e : display(e)
        return c
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let e = cachedSections[indexPath.section].emoji[indexPath.item]
        let out = indexPath.section == 0 ? e : display(e)
        delegate?.emojiFeedback()
        delegate?.emojiInsert(out)
        toneStrip.isHidden = true
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        toneStrip.isHidden = true
        let x = scrollView.contentOffset.x + 30
        let visible = collection.indexPathsForVisibleItems
        if let ip = visible.filter({ (collection.layoutAttributesForItem(at: $0)?.frame.minX ?? 0) <= x }).max(by: { ($0.section, $0.item) < ($1.section, $1.item) }) {
            setSection(ip.section)
        }
    }

    // MARK: Actions

    @objc private func tapABC() { delegate?.emojiFeedback(); delegate?.emojiClose() }

    @objc private func tapTab(_ b: UIButton) {
        delegate?.emojiFeedback()
        let i = b.tag
        guard i < collection.numberOfSections, collection.numberOfItems(inSection: i) > 0 else { return }
        collection.scrollToItem(at: IndexPath(item: 0, section: i), at: .left, animated: false)
        setSection(i)
    }

    @objc private func deleteDown() {
        delegate?.emojiFeedback()
        delegate?.emojiDelete()
        deleteCount = 0
        deleteTimer?.invalidate()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in self?.repeatDelete() }
    }

    private func repeatDelete() {
        deleteCount += 1
        delegate?.emojiDelete()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: deleteCount > 6 ? 0.055 : 0.09, repeats: false) { [weak self] _ in self?.repeatDelete() }
    }

    @objc private func deleteUp() { deleteTimer?.invalidate(); deleteTimer = nil }

    @objc private func longPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        let p = g.location(in: collection)
        guard let ip = collection.indexPathForItem(at: p), ip.section > 0,
              let cell = collection.cellForItem(at: ip) else { return }
        let base = cachedSections[ip.section].emoji[ip.item]
        guard EmojiData.takesTone(base) else { return }
        toneBase = base
        let options = [base] + EmojiData.tones.map { EmojiData.toned(base, $0) }
        let cellW: CGFloat = 44
        let w = cellW * CGFloat(options.count) + 8, h: CGFloat = 52
        let f = cell.convert(cell.bounds, to: self)
        var x = f.midX - w / 2
        x = max(4, min(bounds.width - w - 4, x))
        let y = max(0, f.minY - h - 2)
        toneStrip.frame = CGRect(x: x, y: y, width: w, height: h)
        for (i, b) in toneButtons.enumerated() {
            b.setTitle(options[i], for: .normal)
            b.frame = CGRect(x: 4 + CGFloat(i) * cellW, y: 4, width: cellW, height: h - 8)
        }
        toneStrip.isHidden = false
        bringSubviewToFront(toneStrip)
        delegate?.emojiFeedback()
    }

    @objc private func pickTone(_ b: UIButton) {
        guard let chosen = b.title(for: .normal), !toneBase.isEmpty else { return }
        if b.tag == 0 { savedTones.removeValue(forKey: toneBase) } else { savedTones[toneBase] = chosen }
        SharedStore.shared.emojiTones = savedTones
        toneStrip.isHidden = true
        delegate?.emojiFeedback()
        delegate?.emojiInsert(chosen)
        collection.reloadData()
    }
}
