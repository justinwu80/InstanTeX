import AppKit

final class NavigationPicker: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    struct Entry {
        let title: String
        let detail: String
        let choose: () -> Void
    }

    let panel: NSPanel
    private let search = NSSearchField()
    private let table = NSTableView()
    private let entries: [Entry]
    private var matches: [Entry]

    init(title: String, entries: [Entry]) {
        self.entries = entries
        matches = entries
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 510, height: 300),
                        styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = title
        super.init()

        search.placeholderString = title
        search.delegate = self
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelSelection))
        cancel.keyEquivalent = "\u{1b}"
        let controls = NSStackView(views: [search, cancel])
        controls.alignment = .centerY

        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry")))
        table.headerView = nil
        table.rowHeight = 26
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(chooseSelection)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder

        let content = NSStackView(views: [controls, scroll])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        panel.contentView = content
        panel.initialFirstResponder = search
        NSLayoutConstraint.activate([
            controls.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.widthAnchor.constraint(equalTo: controls.widthAnchor)
        ])
        selectRow(0)
    }

    func controlTextDidChange(_ notification: Notification) {
        let words = search.stringValue.split(whereSeparator: \.isWhitespace)
        matches = entries.filter { entry in
            let searchable = entry.title + " " + entry.detail
            return words.allSatisfy { searchable.localizedStandardContains(String($0)) }
        }
        table.reloadData()
        selectRow(0)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)):
            selectRow(table.selectedRow - 1)
        case #selector(NSResponder.moveDown(_:)):
            selectRow(table.selectedRow + 1)
        case #selector(NSResponder.insertNewline(_:)):
            chooseSelection()
        case #selector(NSResponder.cancelOperation(_:)):
            cancelSelection()
        default:
            return false
        }
        return true
    }

    private func selectRow(_ row: Int) {
        guard !matches.isEmpty else { return }
        let index = max(0, min(matches.count - 1, row))
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
    }

    @objc private func chooseSelection() {
        guard matches.indices.contains(table.selectedRow) else { return }
        let action = matches[table.selectedRow].choose
        cancelSelection()
        action()
    }

    @objc private func cancelSelection() {
        panel.sheetParent?.endSheet(panel)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = matches[row]
        let name = NSTextField(labelWithString: entry.title)
        name.lineBreakMode = .byTruncatingTail
        let detail = NSTextField(labelWithString: entry.detail)
        detail.textColor = .secondaryLabelColor
        detail.font = .systemFont(ofSize: 11)
        detail.lineBreakMode = .byTruncatingMiddle
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [name, NSView(), detail])
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        return stack
    }
}
