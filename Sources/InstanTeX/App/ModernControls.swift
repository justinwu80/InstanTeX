import AppKit

/// Sleek rounded pill button with hover/press feedback and semantic styles.
final class ModernButton: NSButton {
    enum Style {
        case primary
        case secondary   // Subtle bordered surface pill
        case ghost       // Transparent until hovered
        case onColor     // Translucent white pill on colored banners
    }

    var style: Style {
        didSet { updateAppearance() }
    }

    var horizontalPadding: CGFloat = 10
    var verticalPadding: CGFloat = 5
    var cornerRadius: CGFloat = 7

    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(
        title: String = "",
        symbol: String? = nil,
        style: Style = .secondary,
        target: AnyObject? = nil,
        action: Selector? = nil
    ) {
        self.style = style
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        self.isBordered = false
        self.wantsLayer = true
        self.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        self.setButtonType(.momentaryPushIn)
        self.focusRingType = .none

        if let symbol {
            setSymbol(symbol, description: title)
        }
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSymbol(_ name: String, description: String? = nil, pointSize: CGFloat = 11.5) {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        if let img = NSImage(systemSymbolName: name, accessibilityDescription: description ?? title)?
            .withSymbolConfiguration(config) {
            self.image = img
            self.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            self.imageHugsTitle = true
        }
    }

    override var title: String {
        didSet {
            if image != nil {
                imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            }
            updateAppearance()
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        let minWidth: CGFloat = title.isEmpty ? 26 : 0
        return NSSize(
            width: max(minWidth, base.width + horizontalPadding * 2),
            height: max(26, base.height + verticalPadding)
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        layer?.opacity = 0.78
        super.mouseDown(with: event)
        layer?.opacity = 1.0
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = cornerRadius
    }

    private func updateAppearance() {
        guard let layer else { return }
        layer.cornerRadius = cornerRadius

        let textColor: NSColor
        switch style {
        case .primary:
            let base = NSColor.controlAccentColor
            layer.backgroundColor = (isHovered ? base.blended(withFraction: 0.14, of: .white) ?? base : base).cgColor
            layer.borderWidth = 0
            textColor = .white
        case .secondary:
            layer.backgroundColor = (isHovered
                ? NSColor.labelColor.withAlphaComponent(0.09)
                : NSColor.labelColor.withAlphaComponent(0.045)).cgColor
            layer.borderWidth = 1
            layer.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
            textColor = .labelColor
        case .ghost:
            layer.backgroundColor = (isHovered
                ? NSColor.labelColor.withAlphaComponent(0.07)
                : NSColor.clear).cgColor
            layer.borderWidth = 0
            textColor = .secondaryLabelColor
        case .onColor:
            layer.backgroundColor = (isHovered
                ? NSColor.white.withAlphaComponent(0.28)
                : NSColor.white.withAlphaComponent(0.16)).cgColor
            layer.borderWidth = 0
            textColor = .white
        }

        contentTintColor = textColor
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: font ?? NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: textColor,
                .paragraphStyle: paragraph
            ]
        )
    }
}

/// Compact rounded status pill with a status dot and label.
final class StatusPillView: NSView {
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "Ready")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 11

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.translatesAutoresizingMaskIntoConstraints = false

        label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(dot)
        addSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),

            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        update(text: "Ready", color: .systemGray)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
    }

    func update(text: String, color: NSColor) {
        label.stringValue = text
        dot.layer?.backgroundColor = color.cgColor
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
    }
}
