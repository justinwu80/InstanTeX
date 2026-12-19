import AppKit

/// Overleaf-style workspace: top header + file tree | editor | PDF + collapsible logs.
final class MainWindowController: NSWindowController, NSWindowDelegate {
    let workspace: WorkspaceController
    private(set) var didCloseWindow = false

    private let columnsSplitController = NSSplitViewController()
    private let verticalSplitController = NSSplitViewController()
    private var sidebarItem: NSSplitViewItem!
    private var editorItem: NSSplitViewItem!
    private var previewItem: NSSplitViewItem!
    private var problemsItem: NSSplitViewItem!

    private let sidebar = ProjectSidebarController()
    let editor = EditorViewController()
    private let preview = PreviewViewController()
    private let problems = ProblemsViewController()

    private let headerView = NSView()
    private var sidebarButton: ModernButton!
    private let projectTitle = NSTextField(labelWithString: "InstanTeX")
    private let statusPill = StatusPillView()
    private var autoPreviewItem: NSMenuItem!
    private var logsButton: ModernButton!
    private let rootView = NSView()
    private var lastShowProblems: Bool?
    private var lastShowSidebar: Bool?
    private var navigationPicker: NavigationPicker?

    init(workspace: WorkspaceController) {
        self.workspace = workspace
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "InstanTeX"
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 980, height: 600)
        window.center()
        super.init(window: window)
        window.delegate = self
        setupUI()
        setupMenus()
        bindWorkspace()
        NotificationCenter.default.addObserver(self, selector: #selector(powerModeChanged),
                                               name: .NSProcessInfoPowerStateDidChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func powerModeChanged() {
        DispatchQueue.main.async { [weak self] in self?.workspace.updatePowerMode() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        workspace.confirmClosingAllDocuments()
    }

    func windowWillClose(_ notification: Notification) {
        didCloseWindow = true
        workspace.stopLivePreview()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        workspace.refreshLiveInputs()
    }

    private func setupUI() {
        guard let window else { return }

        sidebar.workspace = workspace
        editor.workspace = workspace
        editor.onTextSelected = { [weak self] line in
            self?.revealEditorLineInPreview(line)
        }
        preview.workspace = workspace
        workspace.onPreviewChange = { [weak self] reveal in
            self?.preview.updateLivePage(reveal: reveal)
        }
        workspace.onRevealLiveLocation = { [weak self] page, point in
            self?.preview.revealLiveLocation(page: page, point: point)
        }
        problems.workspace = workspace

        window.contentView = rootView

        configureHeader()
        headerView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(headerView)

        columnsSplitController.splitView.isVertical = true
        columnsSplitController.splitView.dividerStyle = .thin

        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.canCollapse = true
        sidebarItem.minimumThickness = 140
        sidebarItem.maximumThickness = 240
        sidebarItem.isCollapsed = !workspace.showSidebar

        editorItem = NSSplitViewItem(viewController: editor)
        editorItem.minimumThickness = 320

        previewItem = NSSplitViewItem(viewController: preview)
        previewItem.minimumThickness = 320

        columnsSplitController.addSplitViewItem(sidebarItem)
        columnsSplitController.addSplitViewItem(editorItem)
        columnsSplitController.addSplitViewItem(previewItem)

        verticalSplitController.splitView.isVertical = false
        verticalSplitController.splitView.dividerStyle = .thin

        let columnsItem = NSSplitViewItem(viewController: columnsSplitController)
        columnsItem.minimumThickness = 240

        problemsItem = NSSplitViewItem(viewController: problems)
        problemsItem.canCollapse = true
        problemsItem.minimumThickness = 110
        problemsItem.maximumThickness = 360
        problemsItem.isCollapsed = !workspace.showProblems

        verticalSplitController.addSplitViewItem(columnsItem)
        verticalSplitController.addSplitViewItem(problemsItem)

        let splitView = verticalSplitController.view
        splitView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(splitView)

        NSLayoutConstraint.activate([
            headerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            headerView.topAnchor.constraint(equalTo: rootView.topAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 52),

            splitView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            splitView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            splitView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
        ])

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.applySidebarVisibility()
            self.applyProblemsVisibility()
            self.window?.makeFirstResponder(self.editor.focusableTextView)
        }
    }

    private func configureHeader() {
        headerView.wantsLayer = true
        headerView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        sidebarButton = ModernButton(symbol: "sidebar.left", style: .ghost, target: self, action: #selector(toggleSidebar))
        sidebarButton.toolTip = "Toggle Sidebar (⌘\\)"
        sidebarButton.horizontalPadding = 6
        sidebarButton.translatesAutoresizingMaskIntoConstraints = false

        projectTitle.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        projectTitle.isEditable = false
        projectTitle.isBordered = false
        projectTitle.drawsBackground = false
        projectTitle.translatesAutoresizingMaskIntoConstraints = false

        statusPill.translatesAutoresizingMaskIntoConstraints = false

        let scratchBtn = ModernButton(title: "Scratch", symbol: "square.and.pencil", style: .secondary, target: self, action: #selector(newDocument))
        scratchBtn.toolTip = "New temporary LaTeX scratchpad (⌘N)"
        let openBtn = ModernButton(title: "Open", symbol: "doc", style: .ghost, target: self, action: #selector(openDocument))
        let folderBtn = ModernButton(title: "Folder", symbol: "folder", style: .ghost, target: self, action: #selector(openFolderAction))

        let compileBtn = ModernButton(title: "Compile PDF", symbol: "arrow.clockwise", style: .primary, target: self, action: #selector(compile))
        compileBtn.toolTip = "Build a full PDF with selectable text (⌘B)"
        let exportBtn = ModernButton(title: "Export", symbol: "square.and.arrow.up", style: .secondary, target: self, action: #selector(exportPDF))
        logsButton = ModernButton(title: "Logs", symbol: "list.bullet.rectangle", style: .ghost, target: self, action: #selector(toggleProblems))

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        let buttons: [NSView] = [scratchBtn, openBtn, folderBtn, divider, compileBtn, exportBtn, logsButton]
        for b in buttons { b.translatesAutoresizingMaskIntoConstraints = false }

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        headerView.addSubview(sidebarButton)
        headerView.addSubview(projectTitle)
        headerView.addSubview(statusPill)
        buttons.forEach { headerView.addSubview($0) }
        headerView.addSubview(separator)

        var buttonConstraints: [NSLayoutConstraint] = [
            sidebarButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 12),
            sidebarButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            projectTitle.leadingAnchor.constraint(equalTo: sidebarButton.trailingAnchor, constant: 8),
            projectTitle.centerYAnchor.constraint(equalTo: headerView.centerYAnchor, constant: -1),
            projectTitle.widthAnchor.constraint(lessThanOrEqualToConstant: 200),

            statusPill.leadingAnchor.constraint(equalTo: projectTitle.trailingAnchor, constant: 12),
            statusPill.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            statusPill.trailingAnchor.constraint(lessThanOrEqualTo: scratchBtn.leadingAnchor, constant: -12),

            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 18),

            separator.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: headerView.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            logsButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -14),
            logsButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor)
        ]

        var previous: NSView = logsButton
        for btn in buttons.reversed().dropFirst() {
            buttonConstraints.append(btn.trailingAnchor.constraint(equalTo: previous.leadingAnchor, constant: -8))
            buttonConstraints.append(btn.centerYAnchor.constraint(equalTo: headerView.centerYAnchor))
            previous = btn
        }

        NSLayoutConstraint.activate(buttonConstraints)
    }

    private func applySidebarVisibility() {
        let show = workspace.showSidebar
        sidebarItem.isCollapsed = !show
        let split = columnsSplitController.splitView
        split.layoutSubtreeIfNeeded()
        let total = split.bounds.width
        guard total > 100 else { return }
        if show {
            let sidebarWidth: CGFloat = 165
            split.setPosition(sidebarWidth, ofDividerAt: 0)
            split.setPosition(sidebarWidth + (total - sidebarWidth) / 2, ofDividerAt: 1)
        } else {
            split.setPosition(total / 2, ofDividerAt: 1)
        }
    }

    private func applyProblemsVisibility() {
        let show = workspace.showProblems
        problemsItem.isCollapsed = !show
        let split = verticalSplitController.splitView
        split.layoutSubtreeIfNeeded()
        let total = split.bounds.height
        if show && total > 160 {
            split.setPosition(max(total - 180, total * 0.74), ofDividerAt: 0)
        }
    }

    private func setupMenus() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About InstanTeX", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit InstanTeX", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "New Scratchpad", action: #selector(newDocument), keyEquivalent: "n")
        fileMenu.addItem(withTitle: "Open Sample Document", action: #selector(openSample), keyEquivalent: "")
        fileMenu.addItem(withTitle: "Open…", action: #selector(openDocument), keyEquivalent: "o")
        let openFolder = fileMenu.addItem(withTitle: "Open Folder…", action: #selector(openFolderAction), keyEquivalent: "o")
        openFolder.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(withTitle: "Quick Open…", action: #selector(quickOpen), keyEquivalent: "p").target = self
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(withTitle: "Save", action: #selector(saveDocument), keyEquivalent: "s")
        fileMenu.addItem(withTitle: "Close Tab", action: #selector(closeActiveTab), keyEquivalent: "w")
        let export = fileMenu.addItem(withTitle: "Export PDF…", action: #selector(exportPDF), keyEquivalent: "e")
        export.keyEquivalentModifierMask = [.command, .shift]
        fileItem.submenu = fileMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(NSMenuItem.separator())
        let findItem = editMenu.addItem(withTitle: "Find…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "f")
        findItem.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        let replaceItem = editMenu.addItem(withTitle: "Find and Replace…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "f")
        replaceItem.keyEquivalentModifierMask = [.command, .option]
        replaceItem.tag = NSTextFinder.Action.showReplaceInterface.rawValue
        editMenu.addItem(withTitle: "Go to Line…", action: #selector(goToLine), keyEquivalent: "l").target = self
        let sections = editMenu.addItem(withTitle: "Go to Section…", action: #selector(goToSection), keyEquivalent: "t")
        sections.target = self
        sections.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(NSMenuItem.separator())
        // Editor commands travel the responder chain, so they are enabled
        // only while the source editor has focus.
        editMenu.addItem(withTitle: "Toggle Comment", action: #selector(EditorViewController.toggleComment(_:)), keyEquivalent: "/")
        let bold = editMenu.addItem(withTitle: "Bold", action: #selector(EditorViewController.makeBold(_:)), keyEquivalent: "b")
        bold.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(withTitle: "Italic", action: #selector(EditorViewController.makeItalic(_:)), keyEquivalent: "i")
        editMenu.addItem(withTitle: "Word Count", action: #selector(EditorViewController.showWordCount(_:)), keyEquivalent: "")
        editItem.submenu = editMenu

        let previewItem = NSMenuItem()
        mainMenu.addItem(previewItem)
        let previewMenu = NSMenu(title: "Preview")
        autoPreviewItem = previewMenu.addItem(withTitle: "Auto-Update Preview", action: #selector(toggleAutoCompile), keyEquivalent: "a")
        autoPreviewItem.target = self
        autoPreviewItem.keyEquivalentModifierMask = [.command, .shift]
        // Keep the previous Live shortcut as an alternate for the same command.
        let alternate = previewMenu.addItem(withTitle: "Auto-Update Preview", action: #selector(toggleAutoCompile), keyEquivalent: "l")
        alternate.target = self
        alternate.keyEquivalentModifierMask = [.command, .shift]
        alternate.isHidden = true
        alternate.allowsKeyEquivalentWhenHidden = true
        previewMenu.addItem(NSMenuItem.separator())
        previewMenu.addItem(withTitle: "Previous Page", action: #selector(previousPage), keyEquivalent: "[")
        previewMenu.addItem(withTitle: "Next Page", action: #selector(nextPage), keyEquivalent: "]")
        previewMenu.addItem(withTitle: "Update References", action: #selector(convergeRefs), keyEquivalent: "")
        previewMenu.addItem(NSMenuItem.separator())
        previewMenu.addItem(withTitle: "Compile PDF", action: #selector(compile), keyEquivalent: "b")
        let reveal = previewMenu.addItem(withTitle: "Reveal Editor Line in Preview", action: #selector(revealEditorLineAction), keyEquivalent: "y")
        reveal.target = self
        reveal.keyEquivalentModifierMask = [.command, .shift]
        let pdfFind = previewMenu.addItem(withTitle: "Find in PDF…", action: #selector(findInPDF), keyEquivalent: "f")
        pdfFind.target = self
        pdfFind.keyEquivalentModifierMask = [.command, .shift]
        let goPage = previewMenu.addItem(withTitle: "Go to Page…", action: #selector(goToPage), keyEquivalent: "p")
        goPage.target = self
        goPage.keyEquivalentModifierMask = [.command, .shift]
        previewMenu.addItem(withTitle: "Toggle Sidebar", action: #selector(toggleSidebar), keyEquivalent: "\\")
        previewMenu.addItem(withTitle: "Toggle Logs", action: #selector(toggleProblems), keyEquivalent: "j")
        previewItem.submenu = previewMenu

        NSApp.mainMenu = mainMenu
    }

    private func bindWorkspace() {
        workspace.onChange = { [weak self] in
            self?.refreshFromWorkspace()
        }
        refreshFromWorkspace()
    }

    private func refreshFromWorkspace() {
        window?.title = workspace.windowTitle
        window?.isDocumentEdited = workspace.openDocuments.contains(where: \.isDirty)
        if let root = workspace.projectRoot {
            projectTitle.stringValue = root.lastPathComponent
        } else if let doc = workspace.activeDocument {
            projectTitle.stringValue = doc.displayName
        } else {
            projectTitle.stringValue = "InstanTeX"
        }
        statusPill.update(text: workspace.statusText, color: workspace.statusNSColor)
        autoPreviewItem.state = workspace.autoCompileEnabled ? .on : .off

        let count = workspace.problems.count
        let baseLogs = count > 0 ? "Logs (\(count))" : "Logs"
        logsButton.title = workspace.showProblems ? "\(baseLogs) ▾" : baseLogs
        logsButton.style = workspace.showProblems ? .secondary : .ghost
        sidebarButton.style = workspace.showSidebar ? .secondary : .ghost
        if lastShowSidebar != workspace.showSidebar {
            lastShowSidebar = workspace.showSidebar
            applySidebarVisibility()
        }
        if lastShowProblems != workspace.showProblems {
            lastShowProblems = workspace.showProblems
            applyProblemsVisibility()
        }
        sidebar.reload()
        editor.reload()
        preview.reload()
        problems.reload()

        if workspace.showTeXMissingAlert {
            workspace.showTeXMissingAlert = false
            let alert = NSAlert()
            alert.messageText = "TeX Distribution Required"
            alert.informativeText = "InstanTeX needs MacTeX, BasicTeX, or Tectonic to compile LaTeX documents."
            alert.addButton(withTitle: "Open MacTeX Site")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn {
                if let url = URL(string: "https://tug.org/mactex/") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    @objc private func newDocument() { workspace.newUntitledDocument() }
    @objc private func openSample() { workspace.openSampleDocument() }
    @objc private func toggleSidebar() {
        workspace.showSidebar.toggle()
        refreshFromWorkspace()
    }
    @objc private func openDocument() { workspace.openDocument() }
    @objc private func openFolderAction() { workspace.openFolder() }
    @objc private func saveDocument() { workspace.saveActiveDocument() }
    @objc private func closeActiveTab() {
        if let id = workspace.activeDocumentID {
            workspace.closeDocument(id)
        }
    }
    @objc private func toggleAutoCompile() { workspace.toggleAutoCompile() }
    @objc private func previousPage() { preview.goToPreviousPage() }
    @objc private func nextPage() { preview.goToNextPage() }
    @objc private func findInPDF() { preview.showFind() }
    @objc private func goToPage() { preview.goToPage() }
    @objc private func revealEditorLineAction() {
        if !revealEditorLineInPreview(editor.selectedLine) { NSSound.beep() }
    }

    @discardableResult
    private func revealEditorLineInPreview(_ line: Int) -> Bool {
        if preview.revealPDFLocation(editorLine: line) { return true }
        if let doc = workspace.activeDocument, workspace.texpresso.isRunning,
           !workspace.showingCompiledPDF {
            workspace.syncLiveFromEditor(doc, line: line, advance: true)
            return true
        }
        return false
    }

    @objc private func quickOpen() {
        let files = workspace.projectFiles
        let fileURLs = Set(files.map { $0.url.standardizedFileURL })
        var entries = workspace.openDocuments.filter { doc in
            doc.url.map { !fileURLs.contains($0.standardizedFileURL) } ?? true
        }.map { doc in
            NavigationPicker.Entry(title: doc.displayName, detail: "Open tab") { [weak self] in
                guard let self else { return }
                self.workspace.setActiveDocument(doc.id)
                self.window?.makeFirstResponder(self.editor.focusableTextView)
            }
        }
        entries += files.map { file in
            NavigationPicker.Entry(title: file.name, detail: file.relativePath) { [weak self] in
                guard let self else { return }
                self.workspace.selectProjectFile(file)
                self.window?.makeFirstResponder(self.editor.focusableTextView)
            }
        }
        showNavigationPicker(title: "Quick Open", entries: entries)
    }

    @objc private func goToSection() {
        guard let doc = workspace.activeDocument else { return }
        let entries = LatexOutline.headings(in: doc.content).map { heading in
            NavigationPicker.Entry(title: heading.title, detail: "\(heading.command.capitalized) · Line \(heading.line)") { [weak self] in
                self?.jumpInEditor(to: heading.line)
            }
        }
        guard !entries.isEmpty else { NSSound.beep(); return }
        showNavigationPicker(title: "Go to Section", entries: entries)
    }

    @objc private func goToLine() {
        guard let window, workspace.activeDocument != nil else { return }
        let alert = NSAlert()
        alert.messageText = "Go to Line"
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        let field = NSTextField(string: String(editor.selectedLine))
        field.frame.size = NSSize(width: 180, height: 24)
        field.placeholderString = "Line number"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] result in
            guard result == .alertFirstButtonReturn else { return }
            guard let line = Int(field.stringValue), line > 0 else { NSSound.beep(); return }
            self?.jumpInEditor(to: line)
        }
    }

    private func showNavigationPicker(title: String, entries: [NavigationPicker.Entry]) {
        guard let window, window.attachedSheet == nil else { return }
        let picker = NavigationPicker(title: title, entries: entries)
        navigationPicker = picker
        window.beginSheet(picker.panel) { [weak self] _ in self?.navigationPicker = nil }
    }

    private func jumpInEditor(to line: Int) {
        workspace.revealEditorLine(line)
        window?.makeFirstResponder(editor.focusableTextView)
    }
    @objc private func convergeRefs() { workspace.rerunOnce() }
    @objc private func compile() { workspace.runFallbackCompile() }
    @objc private func exportPDF() { workspace.exportPDF() }
    @objc private func toggleProblems() {
        workspace.showProblems.toggle()
        refreshFromWorkspace()
    }
    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "InstanTeX"
        alert.informativeText = "Live incremental LaTeX preview powered by TeXpresso."
        alert.runModal()
    }
}
