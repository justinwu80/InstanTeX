import AppKit
import CoreImage
import PDFKit

enum PDFSizing: String, CaseIterable {
    case fitWidth = "Fit Width"
    case fitPage = "Fit Page"
    case actualSize = "Actual Size"
}

final class PreviewViewController: NSViewController {
    weak var workspace: WorkspaceController?

    private let headerLabel = NSTextField(labelWithString: "PDF Preview")
    private let modeLabel = NSTextField(labelWithString: "")
    private let liveBar = NSView()
    private var prevPageBtn: ModernButton!
    private var nextPageBtn: ModernButton!
    private var convergeBtn: ModernButton!
    private var pageButton: ModernButton!
    private let placeholder = NSTextField(wrappingLabelWithString: "")
    private let pdfView = PDFView()
    private let liveScroll = NSScrollView()
    private let livePages = LiveDocumentView()
    private var scrollRequest: DispatchWorkItem?
    private let headerBar = NSView()
    private let contentHost = ThemedBackgroundView()
    private let headerSeparator = NSBox()
    private var liveBarHeightConstraint: NSLayoutConstraint!
    private var pdfMouseMonitor: Any?
    private var isSelectingPDFText = false
    private var selectionJump: DispatchWorkItem?
    private let findField = NSSearchField()
    private let findCount = NSTextField(labelWithString: "")
    private let findHost = NSView()
    private var findBarHeight: NSLayoutConstraint!
    private var findMatches: [PDFSelection] = []
    private var findIndex = -1
    private var lastFindQuery = ""
    private var paperAppearance = PaperAppearance(
        rawValue: UserDefaults.standard.string(forKey: "InstanTeX.paperAppearance") ?? ""
    ) ?? .system
    private var pdfSizing = PDFSizing(
        rawValue: UserDefaults.standard.string(forKey: "InstanTeX.pdfSizing") ?? ""
    ) ?? .fitWidth
    private var paperIsDark: Bool?

    private enum PaperAppearance: String, CaseIterable {
        case system, light, dark

        var title: String {
            self == .system ? "Follow System" : rawValue.capitalized
        }
    }

    deinit {
        if let pdfMouseMonitor { NSEvent.removeMonitor(pdfMouseMonitor) }
        selectionJump?.cancel()
        scrollRequest?.cancel()
    }

    override func loadView() {
        let root = NSView()
        view = root

        headerBar.wantsLayer = true
        headerBar.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        headerBar.translatesAutoresizingMaskIntoConstraints = false

        headerLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor
        headerLabel.isBordered = false
        headerLabel.isEditable = false
        headerLabel.drawsBackground = false
        headerLabel.translatesAutoresizingMaskIntoConstraints = false

        modeLabel.font = NSFont.systemFont(ofSize: 10)
        modeLabel.textColor = .tertiaryLabelColor
        modeLabel.alignment = .right
        modeLabel.isBordered = false
        modeLabel.isEditable = false
        modeLabel.drawsBackground = false
        modeLabel.translatesAutoresizingMaskIntoConstraints = false

        liveBar.wantsLayer = true
        liveBar.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        liveBar.isHidden = true
        liveBar.translatesAutoresizingMaskIntoConstraints = false

        prevPageBtn = ModernButton(symbol: "chevron.left", style: .ghost, target: self, action: #selector(prevPage))
        prevPageBtn.toolTip = "Previous Page (⌘[)"
        prevPageBtn.horizontalPadding = 6
        prevPageBtn.verticalPadding = 2

        nextPageBtn = ModernButton(symbol: "chevron.right", style: .ghost, target: self, action: #selector(nextPage))
        nextPageBtn.toolTip = "Next Page (⌘])"
        nextPageBtn.horizontalPadding = 6
        nextPageBtn.verticalPadding = 2

        convergeBtn = ModernButton(title: "Update References", symbol: "arrow.triangle.2.circlepath", style: .ghost, target: self, action: #selector(convergeRefs))
        convergeBtn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        convergeBtn.horizontalPadding = 8
        convergeBtn.verticalPadding = 2

        pageButton = ModernButton(title: "Page", style: .ghost, target: self, action: #selector(goToPage))
        pageButton.toolTip = "Go to Page (⌘⇧P)"
        pageButton.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        let pageControls = NSStackView(views: [prevPageBtn, pageButton, nextPageBtn, convergeBtn])
        pageControls.alignment = .centerY
        pageControls.spacing = 3
        pageControls.translatesAutoresizingMaskIntoConstraints = false
        liveBar.addSubview(pageControls)

        contentHost.translatesAutoresizingMaskIntoConstraints = false

        pdfView.autoScales = true
        pdfView.minScaleFactor = 0.15
        pdfView.maxScaleFactor = 8
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = NSColor.textBackgroundColor
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        pdfView.wantsLayer = true
        liveScroll.translatesAutoresizingMaskIntoConstraints = false
        liveScroll.isHidden = true
        liveScroll.wantsLayer = true
        liveScroll.drawsBackground = false
        liveScroll.hasVerticalScroller = true
        liveScroll.autohidesScrollers = true
        liveScroll.documentView = livePages
        liveScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(liveViewportChanged),
            name: NSView.boundsDidChangeNotification, object: liveScroll.contentView)
        livePages.setAccessibilityLabel("Document preview")
        livePages.toolTip = "Select text or ⌘-click to jump to the LaTeX source"
        livePages.onRevealSource = { [weak self] page, point in
            self?.workspace?.revealLiveSource(page: page, at: point)
        }
        livePages.onPageChanged = { [weak self] page in
            self?.requestVisiblePage(page)
        }
        livePages.onRenderScaleChanged = { [weak self] scale in
            self?.workspace?.texpresso.setPreviewScale(scale)
        }

        let findButton = ModernButton(symbol: "magnifyingglass", style: .ghost, target: self, action: #selector(showFind))
        findButton.toolTip = "Find in PDF (⌘⇧F)"
        findButton.translatesAutoresizingMaskIntoConstraints = false
        let appearanceButton = ModernButton(symbol: "circle.lefthalf.filled", style: .ghost, target: self, action: #selector(showAppearanceMenu(_:)))
        appearanceButton.toolTip = "Preview appearance and PDF zoom"
        appearanceButton.translatesAutoresizingMaskIntoConstraints = false
        configureFindBar()

        placeholder.alignment = .center
        placeholder.textColor = .secondaryLabelColor
        placeholder.isEditable = false
        placeholder.isBordered = false
        placeholder.drawsBackground = false
        placeholder.maximumNumberOfLines = 0
        placeholder.translatesAutoresizingMaskIntoConstraints = false

        headerSeparator.boxType = .separator
        headerSeparator.translatesAutoresizingMaskIntoConstraints = false

        headerBar.addSubview(headerLabel)
        headerBar.addSubview(modeLabel)
        headerBar.addSubview(findButton)
        headerBar.addSubview(appearanceButton)
        headerBar.addSubview(headerSeparator)
        root.addSubview(headerBar)
        root.addSubview(liveBar)
        root.addSubview(findHost)
        root.addSubview(contentHost)
        contentHost.addSubview(placeholder)
        contentHost.addSubview(pdfView)
        contentHost.addSubview(liveScroll)

        liveBarHeightConstraint = liveBar.heightAnchor.constraint(equalToConstant: 0)
        findBarHeight = findHost.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            headerBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerBar.topAnchor.constraint(equalTo: root.topAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 28),

            headerLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 12),
            headerLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            modeLabel.trailingAnchor.constraint(equalTo: findButton.leadingAnchor, constant: -6),
            modeLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            findButton.trailingAnchor.constraint(equalTo: appearanceButton.leadingAnchor, constant: -2),
            findButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            appearanceButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -8),
            appearanceButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            headerSeparator.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor),
            headerSeparator.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerSeparator.heightAnchor.constraint(equalToConstant: 1),

            liveBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            liveBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            liveBar.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            liveBarHeightConstraint,


            pageControls.trailingAnchor.constraint(equalTo: liveBar.trailingAnchor, constant: -8),
            pageControls.centerYAnchor.constraint(equalTo: liveBar.centerYAnchor),

            contentHost.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            contentHost.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            findHost.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            findHost.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            findHost.topAnchor.constraint(equalTo: liveBar.bottomAnchor),
            findBarHeight,
            contentHost.topAnchor.constraint(equalTo: findHost.bottomAnchor),
            contentHost.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            placeholder.centerXAnchor.constraint(equalTo: contentHost.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: contentHost.centerYAnchor),
            placeholder.widthAnchor.constraint(lessThanOrEqualTo: contentHost.widthAnchor, constant: -40),

            pdfView.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            pdfView.topAnchor.constraint(equalTo: contentHost.topAnchor),
            pdfView.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
            liveScroll.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            liveScroll.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            liveScroll.topAnchor.constraint(equalTo: contentHost.topAnchor),
            liveScroll.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor)
        ])

        showPlaceholder()
        pdfMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            return self.handlePDFMouseEvent(event)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(pdfSelectionChanged), name: .PDFViewSelectionChanged, object: pdfView
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(pdfPageChanged), name: .PDFViewPageChanged, object: pdfView
        )
        contentHost.onAppearanceChange = { [weak self] in self?.applyPaperAppearance() }
        applyPaperAppearance()
    }

    private var lastLoadedRevision: Int = -1
    private var lastLoadedURL: URL?

    private var canSyncDisplayedPDF: Bool {
        guard let workspace else { return false }
        return !pdfView.isHidden && workspace.canSyncPDF && lastLoadedRevision == workspace.pdfRevision
            && lastLoadedURL == workspace.fallbackPDFURL
    }

    func reload() {
        guard let workspace else { return }
        let displayingLive = workspace.embeddedLivePreview && !workspace.showingCompiledPDF
        liveBar.isHidden = !displayingLive && workspace.fallbackPDFURL == nil
        liveBarHeightConstraint.constant = liveBar.isHidden ? 0 : 32
        convergeBtn.isHidden = !displayingLive
        headerLabel.stringValue = displayingLive ? "Preview" : "PDF Preview"
        if displayingLive {
            modeLabel.stringValue = workspace.liveMode == .compiling ? "Compiling PDF…" : ""
            if !findHost.isHidden { closeFind() }
            if !workspace.liveDocument.pages.isEmpty {
                updateLivePage()
            } else {
                hideLivePages()
                pageButton.title = "Page"
                pageButton.isEnabled = false
                prevPageBtn.isEnabled = false
                nextPageBtn.isEnabled = false
                showPlaceholder(text: "Rendering preview…")
            }
            return
        }
        hideLivePages()
        switch workspace.liveMode {
        case .live, .fallback, .compiling:
            modeLabel.stringValue = workspace.liveMode == .compiling ? "Compiling…" : "PDF"
            if let url = workspace.fallbackPDFURL {
                showPDF(url, revision: workspace.pdfRevision)
            } else {
                showPlaceholder(text: "Compiling…")
            }
        case .starting:
            modeLabel.stringValue = "Starting…"
            showPlaceholder(text: "Starting preview…")
        case .error:
            modeLabel.stringValue = "Issue"
            if let url = workspace.fallbackPDFURL {
                showPDF(url, revision: workspace.pdfRevision)
            } else {
                showPlaceholder(text: workspace.statusText)
            }
        case .idle:
            modeLabel.stringValue = workspace.autoCompileEnabled ? "" : "Paused"
            if let url = workspace.fallbackPDFURL {
                showPDF(url, revision: workspace.pdfRevision)
            } else {
                showPlaceholder(text: workspace.autoCompileEnabled ? "Type LaTeX to preview your document."
                                : "Auto-update is paused. Press ⌘⇧A to resume or ⌘B to compile once.")
            }
        }
    }

    func updateLivePage(reveal: Int? = nil) {
        guard let workspace, workspace.embeddedLivePreview, !workspace.showingCompiledPDF else { return }
        placeholder.isHidden = true
        pdfView.isHidden = true
        liveScroll.isHidden = false
        livePages.display(workspace.liveDocument, sizing: pdfSizing)
        if let reveal {
            scrollRequest?.cancel()
            livePages.reveal(page: reveal)
        }
        updateLiveControls()
    }

    private func updateLiveControls() {
        guard let workspace else { return }
        let page = livePages.currentPage
        let document = workspace.liveDocument
        let title = document.complete ? "\(page) / \(document.count)" : "Page \(page)"
        if pageButton.title != title { pageButton.title = title }
        pageButton.isEnabled = workspace.canGoToLivePage
        prevPageBtn.isEnabled = page > 1
        nextPageBtn.isEnabled = !document.complete || page < document.count
    }

    @objc private func liveViewportChanged() {
        if !liveScroll.isHidden { livePages.viewportChanged() }
    }

    private func requestVisiblePage(_ page: Int) {
        updateLiveControls()
        scrollRequest?.cancel()
        let request = DispatchWorkItem { [weak self] in
            guard let self, !self.liveScroll.isHidden, self.livePages.currentPage == page else { return }
            self.workspace?.goToLivePage(page, reveal: false)
        }
        scrollRequest = request
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035, execute: request)
    }

    private func navigateLive(to page: Int) {
        guard let workspace, page > 0, !workspace.liveDocument.complete || page <= workspace.liveDocument.count else { return }
        scrollRequest?.cancel()
        workspace.goToLivePage(page)
    }

    private func hideLivePages() {
        scrollRequest?.cancel()
        liveScroll.isHidden = true
        if workspace?.embeddedLivePreview != true || workspace?.liveDocument.pages.isEmpty == true {
            livePages.reset()
        }
    }

    private func showPlaceholder(text: String? = nil) {
        placeholder.stringValue = text ?? "Press ⌘B to compile a PDF."
        placeholder.isHidden = false
        pdfView.isHidden = true
        liveScroll.isHidden = true
    }

    private func showPDF(_ url: URL, revision: Int) {
        if lastLoadedURL != url || lastLoadedRevision != revision {
            let currentPageIndex = lastLoadedURL == url
                ? pdfView.currentPage.flatMap { pdfView.document?.index(for: $0) }
                : nil
            if let doc = PDFDocument(url: url) {
                cancelSelectionJump()
                pdfView.document = doc
                lastLoadedRevision = revision
                lastLoadedURL = url
                resetFindResults()
                applyPDFSizing()
                if let idx = currentPageIndex, idx < doc.pageCount, let page = doc.page(at: idx) {
                    pdfView.go(to: page)
                }
            }
        }
        placeholder.isHidden = true
        pdfView.isHidden = false
        if workspace?.texpresso.isRunning != true || workspace?.showingCompiledPDF == true {
            updatePDFPageControls()
        }
        pdfView.toolTip = canSyncDisplayedPDF ? "Select text or ⌘-click to jump to the LaTeX source" : nil
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if !pdfView.isHidden { applyPDFSizing() }
        if !liveScroll.isHidden { livePages.resizePages(sizing: pdfSizing) }
    }

    @objc private func pdfPageChanged(_ notification: Notification) {
        if liveScroll.isHidden, !pdfView.isHidden {
            updatePDFPageControls()
            view.needsLayout = true
        }
    }

    private func updatePDFPageControls() {
        let count = pdfView.document?.pageCount ?? 0
        let page = pdfView.currentPage.flatMap { pdfView.document?.index(for: $0) } ?? NSNotFound
        pageButton.title = page == NSNotFound ? "Page" : "\(page + 1) / \(count)"
        pageButton.isEnabled = count > 0
        prevPageBtn.isEnabled = pdfView.canGoToPreviousPage
        nextPageBtn.isEnabled = pdfView.canGoToNextPage
    }

    @objc func goToPage() {
        guard let window = view.window else { return }
        let isLive = workspace?.embeddedLivePreview == true && workspace?.showingCompiledPDF == false
        let liveLimit = workspace?.liveDocument.complete == true ? workspace?.liveDocument.count ?? 0 : 100_000
        let limit = isLive ? liveLimit : pdfView.document?.pageCount ?? 0
        guard limit > 0, !isLive || workspace?.canGoToLivePage == true else { return }
        let alert = NSAlert()
        alert.messageText = "Go to Page"
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        let field = NSTextField(string: "")
        field.placeholderString = isLive ? "Page number" : "Page number (1–\(limit))"
        field.frame.size = NSSize(width: 180, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .alertFirstButtonReturn else { return }
            guard let page = Int(field.stringValue.trimmingCharacters(in: .whitespaces)), (1...limit).contains(page) else {
                NSSound.beep()
                return
            }
            if isLive { self.navigateLive(to: page) }
            else if let destination = self.pdfView.document?.page(at: page - 1) { self.pdfView.go(to: destination) }
        }
    }

    @objc private func showAppearanceMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for appearance in PaperAppearance.allCases {
            let item = menu.addItem(withTitle: appearance.title, action: #selector(selectPaperAppearance(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = appearance.rawValue
            item.state = appearance == paperAppearance ? .on : .off
        }
        menu.addItem(.separator())
        for sizing in PDFSizing.allCases {
            let item = menu.addItem(withTitle: sizing.rawValue, action: #selector(selectPDFSizing(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = sizing.rawValue
            item.state = sizing == pdfSizing ? .on : .off
            item.isEnabled = !liveScroll.isHidden || (!pdfView.isHidden && pdfView.document != nil)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: sender.bounds.minX, y: sender.bounds.minY), in: sender)
    }

    @objc private func selectPaperAppearance(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let appearance = PaperAppearance(rawValue: raw) else { return }
        paperAppearance = appearance
        UserDefaults.standard.set(raw, forKey: "InstanTeX.paperAppearance")
        applyPaperAppearance()
    }

    @objc private func selectPDFSizing(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let sizing = PDFSizing(rawValue: raw) else { return }
        pdfSizing = sizing
        UserDefaults.standard.set(raw, forKey: "InstanTeX.pdfSizing")
        if liveScroll.isHidden { applyPDFSizing() }
        else { livePages.resizePages(sizing: pdfSizing) }
    }

    private func applyPaperAppearance() {
        let systemDark = contentHost.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let dark = paperAppearance == .dark || (paperAppearance == .system && systemDark)
        headerBar.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        liveBar.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        contentHost.layer?.backgroundColor = (dark ? NSColor(white: 0.13, alpha: 1) : .windowBackgroundColor).cgColor
        guard paperIsDark != dark else { return }
        paperIsDark = dark
        let filters = dark ? CIFilter(name: "CIColorInvert").map { [$0] } : nil
        pdfView.layer?.filters = filters
        liveScroll.layer?.filters = filters
        pdfView.backgroundColor = dark ? NSColor(white: 0.87, alpha: 1) : .windowBackgroundColor
    }

    private func applyPDFSizing() {
        guard let page = pdfView.currentPage, pdfView.bounds.width > 0, pdfView.bounds.height > 0 else { return }
        let bounds = page.bounds(for: pdfView.displayBox)
        guard bounds.width > 0, bounds.height > 0 else { return }
        let margins = pdfView.pageBreakMargins
        let width = max(1, pdfView.bounds.width - margins.left - margins.right - 18) / bounds.width
        let height = max(1, pdfView.bounds.height - margins.top - margins.bottom) / bounds.height
        let scale: CGFloat
        switch pdfSizing {
        case .fitWidth: scale = width
        case .fitPage: scale = min(width, height)
        case .actualSize: scale = 1
        }
        let clamped = min(pdfView.maxScaleFactor, max(pdfView.minScaleFactor, scale))
        if pdfView.autoScales { pdfView.autoScales = false }
        if abs(pdfView.scaleFactor - clamped) > 0.001 { pdfView.scaleFactor = clamped }
    }

    private func handlePDFMouseEvent(_ event: NSEvent) -> NSEvent? {
        guard event.window === pdfView.window, canSyncDisplayedPDF else { return event }
        cancelSelectionJump()
        let point = pdfView.convert(event.locationInWindow, from: nil)
        guard let hit = pdfView.hitTest(pdfView.convert(point, to: pdfView.superview)),
              !(hit is NSScroller), let page = pdfView.page(for: point, nearest: false) else { return event }
        if event.modifierFlags.contains(.command) {
            revealSource(on: page, at: pdfView.convert(point, to: page))
            return nil
        }
        isSelectingPDFText = true
        return event
    }

    @objc private func pdfSelectionChanged(_ notification: Notification) {
        scheduleSelectionJump()
    }

    private func scheduleSelectionJump() {
        guard isSelectingPDFText, let document = pdfView.document else { return }
        selectionJump?.cancel()
        let work = DispatchWorkItem { [weak self, weak document] in
            guard let self, let document, self.pdfView.document === document,
                  self.canSyncDisplayedPDF, self.isSelectingPDFText else { return }
            if NSEvent.pressedMouseButtons & 1 != 0 {
                self.scheduleSelectionJump()
                return
            }
            self.cancelSelectionJump()
            guard let selection = self.pdfView.currentSelection?.selectionsByLine().first,
                  let page = selection.pages.first,
                  let text = selection.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let bounds = selection.bounds(for: page)
            self.revealSource(on: page, at: CGPoint(x: bounds.midX, y: bounds.midY))
        }
        selectionJump = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    private func cancelSelectionJump() {
        selectionJump?.cancel()
        selectionJump = nil
        isSelectingPDFText = false
    }

    private func revealSource(on page: PDFPage, at point: CGPoint) {
        guard let index = pdfView.document?.index(for: page), index != NSNotFound else { return }
        let media = page.bounds(for: .mediaBox)
        workspace?.revealPDFSource(
            page: index + 1,
            pointFromTopLeft: CGPoint(x: point.x - media.minX, y: media.maxY - point.y)
        )
    }

    @discardableResult
    func revealPDFLocation(editorLine: Int) -> Bool {
        guard canSyncDisplayedPDF, let document = pdfView.document else { return false }
        let currentPage = pdfView.currentPage.flatMap { page -> Int? in
            let index = document.index(for: page)
            return index == NSNotFound ? nil : index + 1
        } ?? 1
        guard let location = workspace?.pdfLocation(editorLine: editorLine, nearPage: currentPage),
              location.page > 0, let page = document.page(at: location.page - 1) else { return false }
        let media = page.bounds(for: .mediaBox)
        let source = location.boundsFromTopLeft
        let bounds = CGRect(x: media.minX + source.minX, y: media.maxY - source.maxY,
                            width: max(source.width, 1), height: max(source.height, 1))
        cancelSelectionJump()
        pdfView.go(to: bounds, on: page)
        pdfView.setCurrentSelection(page.selection(for: bounds.insetBy(dx: -1, dy: -2)), animate: true)
        return true
    }

    func revealLiveLocation(page: Int, point: CGPoint) {
        guard !liveScroll.isHidden else { return }
        scrollRequest?.cancel()
        livePages.reveal(page: page, at: point)
        updateLiveControls()
    }

    private func configureFindBar() {
        findField.placeholderString = "Find in PDF"
        findField.sendsSearchStringImmediately = false
        findField.sendsWholeSearchString = true
        findField.target = self
        findField.action = #selector(searchPDF)
        findCount.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        findCount.textColor = .secondaryLabelColor
        let previous = ModernButton(symbol: "chevron.up", style: .ghost, target: self, action: #selector(previousMatch))
        let next = ModernButton(symbol: "chevron.down", style: .ghost, target: self, action: #selector(nextMatch))
        let close = ModernButton(symbol: "xmark", style: .ghost, target: self, action: #selector(closeFind))
        previous.toolTip = "Previous PDF match"
        next.toolTip = "Next PDF match"
        close.toolTip = "Close PDF search"
        let findBar = NSStackView(views: [findField, findCount, previous, next, close])
        findBar.alignment = .centerY
        findBar.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
        findBar.translatesAutoresizingMaskIntoConstraints = false
        findHost.translatesAutoresizingMaskIntoConstraints = false
        findHost.isHidden = true
        findHost.addSubview(findBar)
        NSLayoutConstraint.activate([
            findBar.leadingAnchor.constraint(equalTo: findHost.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: findHost.trailingAnchor),
            findBar.topAnchor.constraint(equalTo: findHost.topAnchor),
            findBar.heightAnchor.constraint(equalToConstant: 32)
        ])
    }

    @objc func showFind() {
        guard !pdfView.isHidden, pdfView.document != nil else {
            workspace?.runFallbackCompile { [weak self] url in
                guard url != nil, self?.pdfView.isHidden == false, self?.pdfView.document != nil else { return }
                self?.showFind()
            }
            return
        }
        findBarHeight.constant = 32
        findHost.isHidden = false
        view.window?.makeFirstResponder(findField)
        findField.selectText(nil)
    }

    @objc private func closeFind() {
        findHost.isHidden = true
        findBarHeight.constant = 0
        view.window?.makeFirstResponder(pdfView)
    }

    private func resetFindResults() {
        lastFindQuery = ""
        findIndex = -1
        findMatches = []
        findCount.stringValue = ""
    }

    @objc private func searchPDF() { stepPDFSearch(by: 1) }
    @objc private func nextMatch() { stepPDFSearch(by: 1) }
    @objc private func previousMatch() { stepPDFSearch(by: -1) }

    private func stepPDFSearch(by step: Int) {
        let query = findField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !pdfView.isHidden, let document = pdfView.document else {
            resetFindResults()
            return
        }
        if query != lastFindQuery {
            lastFindQuery = query
            findMatches = document.findString(query, withOptions: .caseInsensitive)
            findIndex = step > 0 ? -1 : 0
        }
        guard !findMatches.isEmpty else {
            findCount.stringValue = "No matches"
            return
        }
        findIndex = (findIndex + step + findMatches.count) % findMatches.count
        let selection = findMatches[findIndex]
        cancelSelectionJump()
        pdfView.go(to: selection)
        pdfView.setCurrentSelection(selection, animate: true)
        findCount.stringValue = "\(findIndex + 1) of \(findMatches.count)"
    }

    func goToPreviousPage() {
        if !liveScroll.isHidden { navigateLive(to: livePages.currentPage - 1) }
        else { pdfView.goToPreviousPage(nil) }
    }

    func goToNextPage() {
        if !liveScroll.isHidden { navigateLive(to: livePages.currentPage + 1) }
        else { pdfView.goToNextPage(nil) }
    }

    @objc private func prevPage() { goToPreviousPage() }
    @objc private func nextPage() { goToNextPage() }
    @objc private func convergeRefs() { workspace?.rerunOnce() }
}

private final class ThemedBackgroundView: NSView {
    var onAppearanceChange: (() -> Void)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        updateBg()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let onAppearanceChange { onAppearanceChange() }
        else { updateBg() }
    }

    private func updateBg() {
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
    }
}
