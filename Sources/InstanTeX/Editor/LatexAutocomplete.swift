import AppKit

struct LatexCommandCompletion: Equatable {
    let trigger: String
    let insertText: String
    let cursorOffset: Int
    let detail: String

    init(trigger: String, insertText: String? = nil, cursorOffset: Int? = nil, detail: String) {
        self.trigger = trigger
        let text = insertText ?? trigger
        self.insertText = text
        if let cursorOffset {
            self.cursorOffset = cursorOffset
        } else if let brace = text.firstIndex(of: "{") {
            self.cursorOffset = text.utf16.distance(from: text.startIndex, to: text.index(after: brace))
        } else {
            self.cursorOffset = text.utf16.count
        }
        self.detail = detail
    }

    static let catalog: [LatexCommandCompletion] = [
        // Document & Structure
        LatexCommandCompletion(trigger: "\\documentclass", insertText: "\\documentclass[11pt]{article}", cursorOffset: 28, detail: "Document class"),
        LatexCommandCompletion(trigger: "\\usepackage", insertText: "\\usepackage{}", detail: "Import package"),
        LatexCommandCompletion(trigger: "\\RequirePackage", insertText: "\\RequirePackage{}", detail: "Import package from a style or class"),
        LatexCommandCompletion(trigger: "\\title", insertText: "\\title{}", detail: "Document title"),
        LatexCommandCompletion(trigger: "\\author", insertText: "\\author{}", detail: "Document author"),
        LatexCommandCompletion(trigger: "\\date", insertText: "\\date{\\today}", cursorOffset: 13, detail: "Document date"),
        LatexCommandCompletion(trigger: "\\maketitle", detail: "Render title block"),
        LatexCommandCompletion(trigger: "\\tableofcontents", detail: "Insert TOC"),
        LatexCommandCompletion(trigger: "\\section", insertText: "\\section{}", detail: "Section heading"),
        LatexCommandCompletion(trigger: "\\subsection", insertText: "\\subsection{}", detail: "Subsection heading"),
        LatexCommandCompletion(trigger: "\\subsubsection", insertText: "\\subsubsection{}", detail: "Subsubsection heading"),
        LatexCommandCompletion(trigger: "\\paragraph", insertText: "\\paragraph{}", detail: "Paragraph heading"),
        LatexCommandCompletion(trigger: "\\label", insertText: "\\label{}", detail: "Reference label"),
        LatexCommandCompletion(trigger: "\\ref", insertText: "\\ref{}", detail: "Cross-reference"),
        LatexCommandCompletion(trigger: "\\eqref", insertText: "\\eqref{}", detail: "Equation reference"),
        LatexCommandCompletion(trigger: "\\cite", insertText: "\\cite{}", detail: "Bibliography citation"),
        LatexCommandCompletion(trigger: "\\input", insertText: "\\input{}", detail: "Include file inline"),
        LatexCommandCompletion(trigger: "\\include", insertText: "\\include{}", detail: "Include chapter"),

        // Environments
        LatexCommandCompletion(trigger: "\\begin{document}", insertText: "\\begin{document}\n\n\\end{document}", cursorOffset: 17, detail: "Document body"),
        LatexCommandCompletion(trigger: "\\begin{equation}", insertText: "\\begin{equation}\n  \n\\end{equation}", cursorOffset: 19, detail: "Numbered equation"),
        LatexCommandCompletion(trigger: "\\begin{align}", insertText: "\\begin{align}\n  \n\\end{align}", cursorOffset: 16, detail: "Aligned equations"),
        LatexCommandCompletion(trigger: "\\begin{align*}", insertText: "\\begin{align*}\n  \n\\end{align*}", cursorOffset: 17, detail: "Unnumbered align"),
        LatexCommandCompletion(trigger: "\\begin{itemize}", insertText: "\\begin{itemize}\n  \\item \n\\end{itemize}", cursorOffset: 24, detail: "Bulleted list"),
        LatexCommandCompletion(trigger: "\\begin{enumerate}", insertText: "\\begin{enumerate}\n  \\item \n\\end{enumerate}", cursorOffset: 26, detail: "Numbered list"),
        LatexCommandCompletion(trigger: "\\begin{figure}", insertText: "\\begin{figure}[htbp]\n  \\centering\n  \\caption{}\n\\end{figure}", cursorOffset: 44, detail: "Figure float"),
        LatexCommandCompletion(trigger: "\\begin{table}", insertText: "\\begin{table}[htbp]\n  \\centering\n  \\caption{}\n\\end{table}", cursorOffset: 43, detail: "Table float"),
        LatexCommandCompletion(trigger: "\\begin{tabular}", insertText: "\\begin{tabular}{ll}\n  \n\\end{tabular}", cursorOffset: 22, detail: "Table grid"),
        LatexCommandCompletion(trigger: "\\begin{proof}", insertText: "\\begin{proof}\n  \n\\end{proof}", cursorOffset: 16, detail: "Proof block"),
        LatexCommandCompletion(trigger: "\\begin{theorem}", insertText: "\\begin{theorem}\n  \n\\end{theorem}", cursorOffset: 18, detail: "Theorem block"),
        LatexCommandCompletion(trigger: "\\begin{verbatim}", insertText: "\\begin{verbatim}\n\n\\end{verbatim}", cursorOffset: 17, detail: "Verbatim block"),

        // Text & Formatting
        LatexCommandCompletion(trigger: "\\textbf", insertText: "\\textbf{}", detail: "Bold text"),
        LatexCommandCompletion(trigger: "\\textit", insertText: "\\textit{}", detail: "Italic text"),
        LatexCommandCompletion(trigger: "\\texttt", insertText: "\\texttt{}", detail: "Monospace text"),
        LatexCommandCompletion(trigger: "\\emph", insertText: "\\emph{}", detail: "Emphasized text"),
        LatexCommandCompletion(trigger: "\\underline", insertText: "\\underline{}", detail: "Underlined text"),
        LatexCommandCompletion(trigger: "\\footnote", insertText: "\\footnote{}", detail: "Footnote"),
        LatexCommandCompletion(trigger: "\\item", insertText: "\\item ", detail: "List item"),
        LatexCommandCompletion(trigger: "\\includegraphics", insertText: "\\includegraphics[width=\\linewidth]{}", cursorOffset: 35, detail: "Embed image"),
        LatexCommandCompletion(trigger: "\\caption", insertText: "\\caption{}", detail: "Float caption"),
        LatexCommandCompletion(trigger: "\\centering", detail: "Center float content"),
        LatexCommandCompletion(trigger: "\\newpage", detail: "Page break"),
        LatexCommandCompletion(trigger: "\\newline", detail: "Line break"),

        // Math
        LatexCommandCompletion(trigger: "\\frac", insertText: "\\frac{}{}", detail: "Fraction"),
        LatexCommandCompletion(trigger: "\\sqrt", insertText: "\\sqrt{}", detail: "Square root"),
        LatexCommandCompletion(trigger: "\\sum", insertText: "\\sum_{}^{}", cursorOffset: 6, detail: "Summation"),
        LatexCommandCompletion(trigger: "\\prod", insertText: "\\prod_{}^{}", cursorOffset: 7, detail: "Product"),
        LatexCommandCompletion(trigger: "\\int", insertText: "\\int_{}^{}", cursorOffset: 6, detail: "Integral"),
        LatexCommandCompletion(trigger: "\\lim", insertText: "\\lim_{}", cursorOffset: 6, detail: "Limit"),
        LatexCommandCompletion(trigger: "\\text", insertText: "\\text{}", detail: "Text in math"),
        LatexCommandCompletion(trigger: "\\mathbb", insertText: "\\mathbb{}", detail: "Blackboard bold"),
        LatexCommandCompletion(trigger: "\\mathcal", insertText: "\\mathcal{}", detail: "Calligraphic math"),
        LatexCommandCompletion(trigger: "\\mathbf", insertText: "\\mathbf{}", detail: "Bold math"),
        LatexCommandCompletion(trigger: "\\mathrm", insertText: "\\mathrm{}", detail: "Roman math"),
        LatexCommandCompletion(trigger: "\\left(", insertText: "\\left(  \\right)", cursorOffset: 7, detail: "Auto-sized parens"),
        LatexCommandCompletion(trigger: "\\left[", insertText: "\\left[  \\right]", cursorOffset: 7, detail: "Auto-sized brackets"),
        LatexCommandCompletion(trigger: "\\infty", detail: "Infinity ∞"),
        LatexCommandCompletion(trigger: "\\partial", detail: "Partial ∂"),
        LatexCommandCompletion(trigger: "\\nabla", detail: "Nabla ∇"),
        LatexCommandCompletion(trigger: "\\cdot", detail: "Dot product ·"),
        LatexCommandCompletion(trigger: "\\times", detail: "Cross product ×"),
        LatexCommandCompletion(trigger: "\\leq", detail: "Less or equal ≤"),
        LatexCommandCompletion(trigger: "\\geq", detail: "Greater or equal ≥"),
        LatexCommandCompletion(trigger: "\\neq", detail: "Not equal ≠"),
        LatexCommandCompletion(trigger: "\\approx", detail: "Approximately ≈"),
        LatexCommandCompletion(trigger: "\\equiv", detail: "Equivalent ≡"),
        LatexCommandCompletion(trigger: "\\in", detail: "Element of ∈"),
        LatexCommandCompletion(trigger: "\\notin", detail: "Not element ∉"),
        LatexCommandCompletion(trigger: "\\subset", detail: "Subset ⊂"),
        LatexCommandCompletion(trigger: "\\subseteq", detail: "Subset or equal ⊆"),
        LatexCommandCompletion(trigger: "\\cup", detail: "Union ∪"),
        LatexCommandCompletion(trigger: "\\cap", detail: "Intersection ∩"),
        LatexCommandCompletion(trigger: "\\forall", detail: "For all ∀"),
        LatexCommandCompletion(trigger: "\\exists", detail: "Exists ∃"),
        LatexCommandCompletion(trigger: "\\rightarrow", detail: "Right arrow →"),
        LatexCommandCompletion(trigger: "\\Rightarrow", detail: "Implies ⇒"),
        LatexCommandCompletion(trigger: "\\leftrightarrow", detail: "Bidirectional ↔"),
        LatexCommandCompletion(trigger: "\\mapsto", detail: "Maps to ↦"),

        // Greek letters
        LatexCommandCompletion(trigger: "\\alpha", detail: "α"),
        LatexCommandCompletion(trigger: "\\beta", detail: "β"),
        LatexCommandCompletion(trigger: "\\gamma", detail: "γ"),
        LatexCommandCompletion(trigger: "\\delta", detail: "δ"),
        LatexCommandCompletion(trigger: "\\epsilon", detail: "ϵ"),
        LatexCommandCompletion(trigger: "\\varepsilon", detail: "ε"),
        LatexCommandCompletion(trigger: "\\theta", detail: "θ"),
        LatexCommandCompletion(trigger: "\\lambda", detail: "λ"),
        LatexCommandCompletion(trigger: "\\mu", detail: "μ"),
        LatexCommandCompletion(trigger: "\\pi", detail: "π"),
        LatexCommandCompletion(trigger: "\\sigma", detail: "σ"),
        LatexCommandCompletion(trigger: "\\phi", detail: "φ"),
        LatexCommandCompletion(trigger: "\\omega", detail: "ω"),
        LatexCommandCompletion(trigger: "\\Gamma", detail: "Γ"),
        LatexCommandCompletion(trigger: "\\Delta", detail: "Δ"),
        LatexCommandCompletion(trigger: "\\Theta", detail: "Θ"),
        LatexCommandCompletion(trigger: "\\Lambda", detail: "Λ"),
        LatexCommandCompletion(trigger: "\\Sigma", detail: "Σ"),
        LatexCommandCompletion(trigger: "\\Omega", detail: "Ω")
    ]

    static func tokenPrefix(in text: NSString, cursorLocation: Int) -> (range: NSRange, query: String)? {
        guard cursorLocation > 0 && cursorLocation <= text.length else { return nil }
        var start = cursorLocation
        while start > 0 {
            let ch = text.character(at: start - 1)
            if ch == 92 { // '\'
                let tokenStart = start - 1
                let range = NSRange(location: tokenStart, length: cursorLocation - tokenStart)
                return (range, text.substring(with: range))
            }
            let isIdent = (ch >= 65 && ch <= 90)
                || (ch >= 97 && ch <= 122)
                || (ch >= 48 && ch <= 57)
                || ch == 123 // '{'
                || ch == 42  // '*'
            if !isIdent {
                return nil
            }
            start -= 1
        }
        return nil
    }

    static func matches(for query: String) -> [LatexCommandCompletion] {
        guard query.hasPrefix("\\") else { return [] }
        if query == "\\" {
            return Array(catalog.prefix(12))
        }
        let q = query.lowercased()
        let prefixMatches = catalog.filter { $0.trigger.lowercased().hasPrefix(q) }
        let substringMatches = catalog.filter {
            !$0.trigger.lowercased().hasPrefix(q) && $0.trigger.lowercased().contains(q.dropFirst())
        }
        return Array((prefixMatches + substringMatches).prefix(10))
    }
}

final class CompletionClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        bounds.origin.x = 0
        return bounds
    }
}

final class LatexAutocompleteController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var onSelect: ((LatexCommandCompletion) -> Void)?

    private(set) var isVisible = false
    private(set) var items: [LatexCommandCompletion] = []

    private let panel: NSPanel
    private let table = NSTableView()
    private let scroll = NSScrollView()

    override init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = true

        super.init()

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 8
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.autoresizingMask = [.width]
        table.allowsColumnResizing = false
        table.style = .plain
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 24
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .regular
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.target = self
        table.action = #selector(rowClicked)

        scroll.contentView = CompletionClipView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.horizontalScrollElasticity = .none
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        effect.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -4),
            scroll.topAnchor.constraint(equalTo: effect.topAnchor, constant: 4),
            scroll.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -4)
        ])

        panel.contentView = effect
    }

    func show(matches: [LatexCommandCompletion], at screenRect: NSRect, parentWindow: NSWindow) {
        guard !matches.isEmpty else {
            dismiss()
            return
        }
        items = matches
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        table.scrollRowToVisible(0)

        let rowCount = min(matches.count, 8)
        let height = CGFloat(rowCount) * 26 + 10
        let width: CGFloat = 320
        var origin = NSPoint(x: screenRect.minX, y: screenRect.minY - height - 4)
        if let screen = parentWindow.screen?.visibleFrame {
            origin.x = max(screen.minX, min(origin.x, screen.maxX - width))
            if origin.y < screen.minY { origin.y = min(screenRect.maxY + 4, screen.maxY - height) }
        }
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
        table.setFrameSize(NSSize(width: scroll.contentSize.width, height: table.frame.height))
        table.sizeLastColumnToFit()
        scroll.contentView.scroll(to: .zero)

        if panel.parent !== parentWindow {
            panel.parent?.removeChildWindow(panel)
            parentWindow.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
        isVisible = true
    }

    func dismiss() {
        guard isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        isVisible = false
        items = []
    }

    func moveSelection(delta: Int) {
        guard isVisible, !items.isEmpty else { return }
        let current = table.selectedRow
        let next = max(0, min(items.count - 1, (current < 0 ? 0 : current) + delta))
        table.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        table.scrollRowToVisible(next)
    }

    func selectedCompletion() -> LatexCommandCompletion? {
        guard isVisible, table.selectedRow >= 0, table.selectedRow < items.count else { return nil }
        return items[table.selectedRow]
    }

    @objc private func rowClicked() {
        guard let item = selectedCompletion() else { return }
        onSelect?(item)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        items.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let cmd = NSTextField(labelWithString: item.trigger)
        cmd.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
        cmd.textColor = .labelColor
        cmd.lineBreakMode = .byTruncatingTail

        let detail = NSTextField(labelWithString: item.detail)
        detail.font = NSFont.systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .right
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [cmd, NSView(), detail])
        stack.orientation = .horizontal
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        return stack
    }
}
