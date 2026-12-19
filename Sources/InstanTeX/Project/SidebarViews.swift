import AppKit

final class ProjectSidebarController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    weak var workspace: WorkspaceController?

    private let table = NSTableView()
    private let statusStack = NSStackView()
    private let texLabel = NSTextField(labelWithString: "")
    private let texpressoLabel = NSTextField(labelWithString: "")
    private var lastFilePaths: [String] = []
    private var lastActivePath: String?

    override func loadView() {
        let title = NSTextField(labelWithString: "Workspace")
        title.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .secondaryLabelColor
        let scratchButton = ModernButton(symbol: "square.and.pencil", style: .ghost, target: self, action: #selector(newScratch))
        scratchButton.toolTip = "New Scratchpad (⌘N)"
        scratchButton.horizontalPadding = 5
        scratchButton.verticalPadding = 2
        let openButton = ModernButton(symbol: "folder.badge.plus", style: .ghost, target: self, action: #selector(openFolder))
        openButton.toolTip = "Open Folder…"
        openButton.horizontalPadding = 5
        openButton.verticalPadding = 2
        let header = NSStackView(views: [title, NSView(), scratchButton, openButton])
        header.spacing = 4
        header.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 6, right: 10)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file"))
        column.title = "Files"
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 24
        table.allowsEmptySelection = true
        table.style = .sourceList

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        texLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        texpressoLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let refresh = ModernButton(title: "Refresh Tools", symbol: "arrow.clockwise", style: .secondary, target: self, action: #selector(refreshTools))
        refresh.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        refresh.horizontalPadding = 8
        refresh.verticalPadding = 3

        statusStack.orientation = .vertical
        statusStack.alignment = .leading
        statusStack.spacing = 5
        statusStack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 12, right: 12)
        statusStack.addArrangedSubview(texLabel)
        statusStack.addArrangedSubview(texpressoLabel)
        statusStack.addArrangedSubview(refresh)

        let sep = NSBox()
        sep.boxType = .separator

        let stack = NSStackView(views: [header, scroll, sep, statusStack])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false

        let effect = NSVisualEffectView()
        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .followsWindowActiveState
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
        ])
        view = effect
    }

    func reload() {
        guard let workspace else { return }
        let paths = workspace.projectFiles.isEmpty
            ? workspace.openDocuments.map(\.displayName)
            : workspace.projectFiles.map(\.url.path)
        if paths != lastFilePaths {
            lastFilePaths = paths
            table.reloadData()
        }
        texLabel.stringValue = workspace.texLiveAvailable ? "✓ TeX OK" : "✗ TeX missing"
        texLabel.textColor = workspace.texLiveAvailable ? .systemGreen : .systemRed
        texpressoLabel.stringValue = workspace.texpressoAvailable ? "✓ TeXpresso ready" : "⚠ TeXpresso missing"
        texpressoLabel.textColor = workspace.texpressoAvailable ? .systemGreen : .systemOrange

        let activeKey = workspace.activeDocument?.url?.path ?? workspace.activeDocument?.id.uuidString
        if activeKey != lastActivePath {
            lastActivePath = activeKey
            if !workspace.projectFiles.isEmpty,
               let path = workspace.activeDocument?.url?.path,
               let idx = workspace.projectFiles.firstIndex(where: { $0.url.path == path }) {
                table.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            } else if workspace.projectFiles.isEmpty,
                      let activeID = workspace.activeDocumentID,
                      let idx = workspace.openDocuments.firstIndex(where: { $0.id == activeID }) {
                table.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            } else {
                table.deselectAll(nil)
            }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        guard let workspace else { return 0 }
        if !workspace.projectFiles.isEmpty {
            return workspace.projectFiles.count
        }
        return max(workspace.openDocuments.count, 1)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let field = NSTextField(labelWithString: "")
        field.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        guard let workspace else { return field }
        if !workspace.projectFiles.isEmpty {
            field.stringValue = workspace.projectFiles[row].relativePath
            return field
        }
        if row < workspace.openDocuments.count {
            let doc = workspace.openDocuments[row]
            field.stringValue = doc.displayName + (doc.isTemporary ? " (temp)" : "")
            field.textColor = .labelColor
            return field
        }
        field.stringValue = "Blank Scratchpad"
        field.textColor = .secondaryLabelColor
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let workspace, table.selectedRow >= 0 else { return }
        if !workspace.projectFiles.isEmpty, table.selectedRow < workspace.projectFiles.count {
            workspace.selectProjectFile(workspace.projectFiles[table.selectedRow])
        } else if workspace.projectFiles.isEmpty, table.selectedRow < workspace.openDocuments.count {
            workspace.setActiveDocument(workspace.openDocuments[table.selectedRow].id)
        }
    }

    @objc private func newScratch() { workspace?.newUntitledDocument() }
    @objc private func openFolder() { workspace?.openFolder() }
    @objc private func refreshTools() { workspace?.refreshEnvironment() }
}

final class ProblemsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    weak var workspace: WorkspaceController?

    private let table = NSTableView()
    private let countLabel = NSTextField(labelWithString: "0")
    private let logView = NSTextView()
    private var displayedLog = ""
    private var displayedProblems: [UUID] = []

    override func loadView() {
        let title = NSTextField(labelWithString: "Problems")
        title.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        countLabel.font = NSFont.systemFont(ofSize: 10)
        countLabel.textColor = .secondaryLabelColor
        let header = NSStackView(views: [title, NSView(), countLabel])
        header.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("problem"))
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 36

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true

        logView.isEditable = false
        logView.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        let logScroll = NSScrollView()
        logScroll.documentView = logView
        logScroll.hasVerticalScroller = true

        let root = NSStackView(views: [header, scroll, logScroll])
        root.orientation = .vertical
        root.spacing = 0
        root.distribution = .fill
        logScroll.heightAnchor.constraint(equalToConstant: 60).isActive = true
        view = root
    }

    func reload() {
        let problemIDs = workspace?.problems.map(\.id) ?? []
        if displayedProblems != problemIDs {
            displayedProblems = problemIDs
            table.reloadData()
            countLabel.stringValue = "\(problemIDs.count)"
        }
        let log = workspace?.compileLog ?? ""
        if displayedLog != log {
            displayedLog = log
            logView.string = log
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        workspace?.problems.count ?? 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let problem = workspace?.problems[row] else { return nil }
        let icon: String
        switch problem.severity {
        case .error: icon = "xmark.octagon.fill"
        case .warning: icon = "exclamationmark.triangle.fill"
        case .info: icon = "info.circle"
        }
        let symbol = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 14, height: 14))
        let image = NSImageView(image: symbol)
        let message = NSTextField(labelWithString: problem.displayMessage)
        message.toolTip = problem.displayMessage
        message.font = NSFont.systemFont(ofSize: 11)
        message.maximumNumberOfLines = 2
        var metaParts: [String] = []
        if let file = problem.file { metaParts.append(file) }
        if let line = problem.line { metaParts.append("line \(line)") }
        let meta = NSTextField(labelWithString: metaParts.joined(separator: " · "))
        meta.font = NSFont.systemFont(ofSize: 10)
        meta.textColor = .secondaryLabelColor
        let textStack = NSStackView(views: [message, meta])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        let rowStack = NSStackView(views: [image, textStack])
        rowStack.spacing = 8
        rowStack.alignment = .top
        return rowStack
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let workspace,
              table.selectedRow >= 0,
              table.selectedRow < workspace.problems.count else { return }
        workspace.revealProblem(workspace.problems[table.selectedRow])
    }
}
