import AppKit

final class EditorViewController: NSViewController, NSTextViewDelegate, NSTextStorageDelegate {
    weak var workspace: WorkspaceController?
    var onTextSelected: ((Int) -> Void)?

    private var textView: NSTextView!
    private let tabBar = NSView()
    private let tabSeparator = NSBox()
    private var tabBarHeightConstraint: NSLayoutConstraint!
    private var tabButtons: [NSButton] = []
    private var tabAppearance: [TabAppearance] = []
    private let emptyHint = PassthroughLabel(labelWithString: "Type LaTeX here (full document or snippet) — auto-compiles as you pause…")
    private var isApplyingExternalUpdate = false
    private var lastDocumentID: UUID?
    private var scrollView: NSScrollView!
    private var lineGutter: LineNumberGutterView!
    private let lineIndex = SourceLineIndex()
    private let highlighter = LatexHighlighter()
    private let autocomplete = LatexAutocompleteController()
    private var activeCompletionCursorLocation: Int?
    private var activeCompletionRange: NSRange?
    private var selectionJump: DispatchWorkItem?

    var focusableTextView: NSTextView { textView }
    var selectedLine: Int { currentLine() }

    private struct TabAppearance: Equatable {
        let id: UUID
        let title: String
        let dirty: Bool
        let temporary: Bool
        let active: Bool
    }

    override func loadView() {
        let root = NSView()
        view = root

        tabBar.wantsLayer = true
        tabBar.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        tabBar.translatesAutoresizingMaskIntoConstraints = false

        tabSeparator.boxType = .separator
        tabSeparator.translatesAutoresizingMaskIntoConstraints = false
        tabBar.addSubview(tabSeparator)

        scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let textStorage = NSTextStorage()
        textStorage.delegate = self
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(containerSize: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)

        textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 600), textContainer: textContainer)
        textView.delegate = self
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        let editorFont = NSFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
        textView.font = editorFont
        textView.textColor = .labelColor
        textView.backgroundColor = .textBackgroundColor
        textView.insertionPointColor = .labelColor
        textView.typingAttributes = [
            .font: editorFont,
            .foregroundColor: NSColor.labelColor
        ]
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.usesFindBar = true
        scrollView.documentView = textView

        autocomplete.onSelect = { [weak self] item in
            self?.applyCompletion(item)
        }

        lineGutter = LineNumberGutterView(textView: textView, scrollView: scrollView, lineIndex: lineIndex)
        lineGutter.translatesAutoresizingMaskIntoConstraints = false

        emptyHint.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        emptyHint.textColor = .placeholderTextColor
        emptyHint.isBordered = false
        emptyHint.isEditable = false
        emptyHint.drawsBackground = false
        emptyHint.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(tabBar)
        root.addSubview(lineGutter)
        root.addSubview(scrollView)
        root.addSubview(emptyHint)

        tabBarHeightConstraint = tabBar.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            tabBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabBar.topAnchor.constraint(equalTo: root.topAnchor),
            tabBarHeightConstraint,

            tabSeparator.leadingAnchor.constraint(equalTo: tabBar.leadingAnchor),
            tabSeparator.trailingAnchor.constraint(equalTo: tabBar.trailingAnchor),
            tabSeparator.bottomAnchor.constraint(equalTo: tabBar.bottomAnchor),
            tabSeparator.heightAnchor.constraint(equalToConstant: 1),

            lineGutter.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            lineGutter.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            lineGutter.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            lineGutter.widthAnchor.constraint(equalToConstant: 38),

            scrollView.leadingAnchor.constraint(equalTo: lineGutter.trailingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            emptyHint.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 13),
            emptyHint.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 10),
            emptyHint.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.trailingAnchor, constant: -16)
        ])
    }

    func reload() {
        guard let workspace else { return }
        rebuildTabs(workspace)
        guard let doc = workspace.activeDocument else {
            isApplyingExternalUpdate = true
            textView.string = ""
            emptyHint.isHidden = false
            isApplyingExternalUpdate = false
            return
        }

        emptyHint.isHidden = !doc.content.isEmpty

        if lastDocumentID != doc.id || textView.string != doc.content {
            dismissAutocomplete()
            isApplyingExternalUpdate = true
            let selected = textView.selectedRanges
            textView.string = doc.content
            if lastDocumentID == doc.id {
                textView.selectedRanges = selected
            }
            isApplyingExternalUpdate = false
            lastDocumentID = doc.id
            lineGutter.needsDisplay = true
        }

        if let line = workspace.jumpToLine {
            workspace.jumpToLine = nil
            scroll(toLine: line)
        }
    }

    private func rebuildTabs(_ workspace: WorkspaceController) {
        let appearance = workspace.openDocuments.map { doc in
            TabAppearance(id: doc.id, title: doc.displayName, dirty: doc.isDirty,
                          temporary: doc.isTemporary, active: doc.id == workspace.activeDocumentID)
        }
        guard appearance != tabAppearance else { return }
        tabAppearance = appearance
        tabButtons.forEach { $0.removeFromSuperview() }
        tabButtons.removeAll()
        let showTabs = workspace.openDocuments.count > 1
        tabBar.isHidden = !showTabs
        tabBarHeightConstraint.constant = showTabs ? 32 : 0
        guard showTabs else { return }

        var x: CGFloat = 8
        for doc in workspace.openDocuments {
            let title = doc.displayName + (doc.isDirty ? " •" : "")
            let isActive = doc.id == workspace.activeDocumentID
            let btn = ModernButton(
                title: title,
                symbol: doc.isTemporary ? "square.and.pencil" : "doc.text",
                style: isActive ? .secondary : .ghost,
                target: self,
                action: #selector(tabClicked(_:))
            )
            btn.font = NSFont.systemFont(ofSize: 11.5, weight: isActive ? .semibold : .regular)
            btn.horizontalPadding = 8
            btn.verticalPadding = 2
            btn.cornerRadius = 6
            btn.identifier = NSUserInterfaceItemIdentifier(doc.id.uuidString)
            let btnWidth = max(96, btn.intrinsicContentSize.width)
            btn.frame = NSRect(x: x, y: 4, width: btnWidth, height: 24)
            tabBar.addSubview(btn)
            tabButtons.append(btn)
            x += btnWidth + 2

            let closeBtn = ModernButton(symbol: "xmark", style: .ghost, target: self, action: #selector(closeTabClicked(_:)))
            closeBtn.setSymbol("xmark", description: "Close Tab", pointSize: 9.5)
            closeBtn.horizontalPadding = 3
            closeBtn.verticalPadding = 2
            closeBtn.cornerRadius = 5
            closeBtn.identifier = NSUserInterfaceItemIdentifier(doc.id.uuidString)
            closeBtn.frame = NSRect(x: x, y: 6, width: 20, height: 20)
            tabBar.addSubview(closeBtn)
            tabButtons.append(closeBtn)
            x += 26
        }
    }

    @objc private func tabClicked(_ sender: NSButton) {
        guard let idString = sender.identifier?.rawValue,
              let id = UUID(uuidString: idString) else { return }
        workspace?.setActiveDocument(id)
    }

    @objc private func closeTabClicked(_ sender: NSButton) {
        guard let idString = sender.identifier?.rawValue,
              let id = UUID(uuidString: idString) else { return }
        workspace?.closeDocument(id)
    }

    func textDidChange(_ notification: Notification) {
        guard !isApplyingExternalUpdate else { return }
        selectionJump?.cancel()
        emptyHint.isHidden = !textView.string.isEmpty
        lineGutter.needsDisplay = true
        workspace?.updateActiveContent(textView.string, selectionLine: currentLine())
        updateAutocomplete()
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        lineIndex.update(in: textStorage.string as NSString, editedRange: editedRange, changeInLength: delta)
        // Covers typing, paste, undo, and replacing the whole document.
        highlighter.process(textStorage, lineIndex: lineIndex, editedRange: editedRange, changeInLength: delta)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !isApplyingExternalUpdate, let workspace, let doc = workspace.activeDocument else { return }
        selectionJump?.cancel()
        let selection = textView.selectedRange()
        if autocomplete.isVisible {
            if selection.length > 0 || selection.location != activeCompletionCursorLocation {
                dismissAutocomplete()
            }
        }
        if selection.length == 0 {
            workspace.syncLiveFromEditor(doc, line: currentLine())
        } else {
            scheduleSelectionJump(for: selection, documentID: doc.id)
        }
    }

    private func scheduleSelectionJump(for selection: NSRange, documentID: UUID) {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.workspace?.activeDocumentID == documentID,
                  self.textView.selectedRange() == selection else { return }
            if NSEvent.pressedMouseButtons & 1 != 0 {
                self.scheduleSelectionJump(for: selection, documentID: documentID)
                return
            }
            let source = self.textView.string as NSString
            guard NSMaxRange(selection) <= source.length else { return }
            let firstText = source.rangeOfCharacter(
                from: CharacterSet.whitespacesAndNewlines.inverted, range: selection
            ).location
            guard firstText != NSNotFound else { return }
            self.onTextSelected?(self.lineIndex.line(at: firstText))
        }
        selectionJump = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if autocomplete.isVisible {
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)):
                autocomplete.moveSelection(delta: -1)
                return true
            case #selector(NSResponder.moveDown(_:)):
                autocomplete.moveSelection(delta: 1)
                return true
            case #selector(NSResponder.insertTab(_:)),
                 #selector(NSResponder.insertNewline(_:)):
                if let item = autocomplete.selectedCompletion() {
                    applyCompletion(item)
                    return true
                }
            case #selector(NSResponder.cancelOperation(_:)):
                dismissAutocomplete()
                return true
            default:
                break
            }
        }
        let text = textView.string as NSString
        let selection = textView.selectedRange()
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            perform(LatexEditing.newline(in: text, selection: selection))
            return true
        case #selector(NSResponder.insertTab(_:)):
            if selection.length > 0, text.substring(with: selection).contains("\n") {
                perform(LatexEditing.indent(in: text, selection: selection))
            } else {
                let caret = NSRange(location: selection.location + LatexEditing.indentUnit.count, length: 0)
                perform(LatexEditing.Edit(range: selection, replacement: LatexEditing.indentUnit, selection: caret))
            }
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            perform(LatexEditing.outdent(in: text, selection: selection))
            return true
        default:
            return false
        }
    }

    /// Replaces text through the text view so the change is undoable and
    /// reaches the workspace like typing.
    private func perform(_ edit: LatexEditing.Edit) {
        guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        textView.textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        textView.didChangeText()
        textView.setSelectedRange(edit.selection)
        textView.scrollRangeToVisible(edit.selection)
    }

    @objc func toggleComment(_ sender: Any?) {
        perform(LatexEditing.toggleComment(in: textView.string as NSString, selection: textView.selectedRange()))
    }

    @objc func makeBold(_ sender: Any?) {
        perform(LatexEditing.wrap("textbf", in: textView.string as NSString, selection: textView.selectedRange()))
    }

    @objc func makeItalic(_ sender: Any?) {
        perform(LatexEditing.wrap("textit", in: textView.string as NSString, selection: textView.selectedRange()))
    }

    @objc func showWordCount(_ sender: Any?) {
        guard let window = view.window else { return }
        let text = textView.string as NSString
        let selection = textView.selectedRange()
        let total = LatexEditing.wordCount(text as String)
        let alert = NSAlert()
        alert.messageText = "\(total.formatted()) words"
        var detail = "Counts body text in this file. Commands, comments, math, and the preamble are left out."
        if selection.length > 0 {
            detail = "Selection: \(LatexEditing.wordCount(text.substring(with: selection)).formatted()) words.\n\n" + detail
        }
        alert.informativeText = detail
        alert.beginSheetModal(for: window)
    }

    private func updateAutocomplete() {
        let sel = textView.selectedRange()
        guard sel.length == 0, let window = view.window else {
            dismissAutocomplete()
            return
        }
        let ns = textView.string as NSString
        let matches: [LatexCommandCompletion]
        let range: NSRange
        let query: String
        if let token = LatexPackageCompletion.token(in: ns, cursorLocation: sel.location) {
            matches = LatexPackageCompletion.matches(for: token, localPackages: workspace?.localPackageNames() ?? [])
            range = token.range
            query = token.query
        } else if let token = LatexCommandCompletion.tokenPrefix(in: ns, cursorLocation: sel.location) {
            matches = LatexCommandCompletion.matches(for: token.query)
            range = token.range
            query = token.query
        } else {
            dismissAutocomplete()
            return
        }
        if matches.isEmpty || (matches.count == 1 && matches[0].insertText == query && range.length == query.utf16.count) {
            dismissAutocomplete()
            return
        }
        activeCompletionRange = range
        activeCompletionCursorLocation = sel.location
        var actual = NSRange()
        let rect = textView.firstRect(forCharacterRange: NSRange(location: sel.location, length: 0), actualRange: &actual)
        autocomplete.show(matches: matches, at: rect, parentWindow: window)
    }

    private func applyCompletion(_ item: LatexCommandCompletion) {
        let range = activeCompletionRange
        dismissAutocomplete()
        guard let range, NSMaxRange(range) <= (textView.string as NSString).length,
              textView.shouldChangeText(in: range, replacementString: item.insertText) else { return }
        textView.textStorage?.replaceCharacters(in: range, with: item.insertText)
        let newCursor = min(range.location + item.cursorOffset, (textView.string as NSString).length)
        textView.setSelectedRange(NSRange(location: newCursor, length: 0))
        textView.didChangeText()
    }

    private func dismissAutocomplete() {
        autocomplete.dismiss()
        activeCompletionRange = nil
        activeCompletionCursorLocation = nil
    }

    private func currentLine() -> Int {
        lineIndex.line(at: textView.selectedRange().location)
    }

    private func scroll(toLine line: Int) {
        selectionJump?.cancel()
        let ns = textView.string as NSString
        let location = lineIndex.start(of: line) ?? ns.length
        let range = NSRange(location: min(location, ns.length), length: 0)
        isApplyingExternalUpdate = true
        textView.setSelectedRange(range)
        isApplyingExternalUpdate = false
        textView.scrollRangeToVisible(range)
        if range.location < ns.length {
            let lineRange = ns.lineRange(for: range)
            textView.showFindIndicator(for: lineRange)
        }
    }

}

private final class PassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private final class LineNumberGutterView: NSView {
    private weak var textView: NSTextView?
    private weak var scrollView: NSScrollView?
    private let lineIndex: SourceLineIndex

    override var isFlipped: Bool { true }

    init(textView: NSTextView, scrollView: NSScrollView, lineIndex: SourceLineIndex) {
        self.textView = textView
        self.scrollView = scrollView
        self.lineIndex = lineIndex
        super.init(frame: .zero)
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(boundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func boundsDidChange(_ notification: Notification) {
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let textView,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return }

        NSColor.controlBackgroundColor.setFill()
        bounds.fill()

        NSColor.separatorColor.setStroke()
        let border = NSBezierPath()
        border.move(to: NSPoint(x: bounds.width - 0.5, y: 0))
        border.line(to: NSPoint(x: bounds.width - 0.5, y: bounds.height))
        border.lineWidth = 1
        border.stroke()

        let visibleRect = scrollView?.contentView.bounds ?? textView.visibleRect
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: container)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        let nsString = textView.string as NSString
        var lineNumber = lineIndex.line(at: charRange.location)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor
        ]

        var glyphIndex = glyphRange.location
        while glyphIndex < NSMaxRange(glyphRange) {
            var lineRange = NSRange()
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &lineRange, withoutAdditionalLayout: true)
            let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
            let isLineStart = charIndex == 0 || (charIndex <= nsString.length && nsString.character(at: charIndex - 1) == 10)
            if isLineStart {
                let label = "\(lineNumber)" as NSString
                let size = label.size(withAttributes: attrs)
                let rectInGutter = convert(lineRect, from: textView)
                let y = rectInGutter.minY + (rectInGutter.height - size.height) / 2
                label.draw(at: NSPoint(x: bounds.width - size.width - 7, y: y), withAttributes: attrs)
                lineNumber += 1
            }
            glyphIndex = NSMaxRange(lineRange)
        }
    }
}
