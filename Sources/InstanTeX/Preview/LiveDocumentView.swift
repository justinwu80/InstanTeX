import AppKit

/// A flipped paper canvas inside a native scroll view. Page geometry stays in
/// document coordinates. Selection uses the renderer's glyph coordinates.
final class LiveDocumentView: NSView {
    private struct Position: Comparable {
        let page: Int
        let line: Int
        let glyph: Int

        static func < (lhs: Position, rhs: Position) -> Bool {
            (lhs.page, lhs.line, lhs.glyph) < (rhs.page, rhs.line, rhs.glyph)
        }
    }

    private var document: LivePreviewDocument?
    private var pageRects: [CGRect] = []
    private var anchor: Position?
    private var selection: ClosedRange<Position>?
    private var selectionLines: [Int: [LiveTextLine]] = [:]
    private var marker: (page: Int, point: CGPoint)?
    private var layingOut = false
    private var layoutWidth: CGFloat = 0
    private var layoutHeight: CGFloat = 0
    private var layoutRevision = -1
    private var sizing = PDFSizing.fitWidth
    private var requestedRenderScale: CGFloat = 0
    private(set) var currentPage = 1
    var onPageChanged: ((Int) -> Void)?
    var onRevealSource: ((Int, CGPoint) -> Void)?
    /// Pixels per PDF point that would fill the displayed page at the
    /// screen's density. The renderer should produce frames at this scale.
    var onRenderScaleChanged: ((CGFloat) -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func reset() {
        document = nil
        pageRects = []
        layoutRevision = -1
        requestedRenderScale = 0
        currentPage = 1
        clearSelection()
        setFrameSize(.zero)
    }

    func display(_ document: LivePreviewDocument, sizing: PDFSizing) {
        if self.document !== document {
            reset()
            self.document = document
        }
        // An edit may have moved the selected glyphs since the previous frame.
        if selection != nil, document.pages.contains(where: { number, page in
            guard let original = selectionLines[number] else { return false }
            return original != page.lines
        }) || (selection?.upperBound.page ?? 0) > document.count {
            clearSelection()
        }
        resizePages(sizing: sizing)
        needsDisplay = true
    }

    func resizePages(sizing: PDFSizing) {
        guard !layingOut, let document, document.count > 0,
              let clip = enclosingScrollView?.contentView, clip.bounds.width > 0, clip.bounds.height > 0,
              let first = document.sizes[1] ?? document.sizes.values.first else { return }
        let width = clip.bounds.width
        let height = clip.bounds.height
        guard layoutWidth != width || layoutHeight != height || self.sizing != sizing ||
                layoutRevision != document.layoutRevision else { return }
        layingOut = true
        defer { layingOut = false }
        let oldTop = clip.bounds.minY
        let index = min(pageIndex(at: oldTop), document.count - 1)
        let oldRect = pageRects.indices.contains(index) ? pageRects[index] : nil
        let fraction = oldRect.map { (oldTop - $0.minY) / $0.height } ?? 0
        layoutWidth = width
        layoutHeight = height
        layoutRevision = document.layoutRevision
        self.sizing = sizing
        let gap: CGFloat = 12
        var top = gap
        var paperWidth: CGFloat = width
        pageRects.removeAll(keepingCapacity: true)
        for number in 1...document.count {
            let size = document.sizes[number] ?? first
            let fit = max(1, width - 2 * gap) / size.width
            let scale: CGFloat
            switch sizing {
            case .fitWidth: scale = fit
            case .fitPage: scale = min(fit, max(1, height - 2 * gap) / size.height)
            case .actualSize: scale = 1
            }
            let rect = CGRect(x: 0, y: top, width: size.width * scale, height: size.height * scale)
            paperWidth = max(paperWidth, rect.width + 2 * gap)
            pageRects.append(rect)
            top = rect.maxY + gap
        }
        for i in pageRects.indices {
            pageRects[i].origin.x = (paperWidth - pageRects[i].width) / 2
        }
        // The worker renders one page ahead. Even in a tall window, scrolling
        // must be able to bring the final loaded page to the viewport center.
        let canLoadMore = !document.complete && pageRects.count > 1
        let scrollLimit = canLoadMore ? pageRects[document.count - 1].minY + height / 2 : top
        let newSize = CGSize(width: paperWidth, height: max(height, top, scrollLimit))
        if frame.size != newSize { setFrameSize(newSize) }
        let rect = pageRects[index]
        let y = oldRect == nil ? 0 : rect.minY + fraction * rect.height
        if abs(oldTop - y) > 0.5 || oldTop + height > newSize.height {
            scroll(CGPoint(x: clip.bounds.minX, y: max(0, min(y, newSize.height - height))))
        }
        currentPage = min(currentPage, document.count)
        if canLoadMore, top <= height, currentPage == 1, document.count == 2 {
            currentPage = 2
            onPageChanged?(currentPage)
        }
        updateRenderScale()
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateRenderScale()
        needsDisplay = true
    }

    private func updateRenderScale() {
        guard let document, !pageRects.isEmpty else { return }
        let index = min(max(currentPage - 1, 0), pageRects.count - 1)
        guard let size = document.sizes[index + 1] ?? document.sizes[1] ?? document.sizes.values.first,
              size.width > 0 else { return }
        let backing = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let target = (pageRects[index].width / size.width * backing * 100).rounded() / 100
        guard target > 0, abs(target - requestedRenderScale) >= 0.01 else { return }
        requestedRenderScale = target
        onRenderScaleChanged?(target)
    }

    private func pageIndex(at y: CGFloat) -> Int {
        var low = 0
        var high = max(0, pageRects.count - 1)
        while low < high {
            let mid = (low + high) / 2
            if pageRects[mid].maxY < y { low = mid + 1 }
            else { high = mid }
        }
        return low
    }

    func viewportChanged() {
        guard !layingOut, !pageRects.isEmpty, !visibleRect.isEmpty else { return }
        let page = pageIndex(at: visibleRect.midY) + 1
        guard currentPage != page else { return }
        currentPage = page
        onPageChanged?(page)
        updateRenderScale()
    }

    func reveal(page: Int, at point: CGPoint? = nil) {
        guard pageRects.indices.contains(page - 1) else { return }
        layingOut = true
        defer { layingOut = false }
        currentPage = page
        clearSelection()
        let rect = pageRects[page - 1]
        if let point {
            marker = (page, point)
            let position = CGPoint(x: rect.minX + rect.width * point.x, y: rect.minY + rect.height * point.y)
            scrollToVisible(CGRect(origin: position, size: .zero).insetBy(dx: -32, dy: -60))
        } else {
            scroll(CGPoint(x: visibleRect.minX, y: min(rect.minY - 12, bounds.height - visibleRect.height)))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let document, !pageRects.isEmpty else { return }
        // Pages arrive at the screen's pixel density. Align them to device
        // pixels so glyph edges are not resampled across pixel boundaries.
        NSGraphicsContext.current?.imageInterpolation = .high
        for index in pageIndex(at: dirtyRect.minY)...pageIndex(at: dirtyRect.maxY) {
            let rect = backingAlignedRect(pageRects[index], options: .alignAllEdgesNearest)
            NSColor.white.setFill()
            rect.fill()
            guard let page = document.pages[index + 1] else { continue }
            let image = NSImage(cgImage: page.image, size: .zero)
            image.draw(in: rect, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            let scale = rect.width / CGFloat(page.image.width)
            NSColor.selectedTextBackgroundColor.withAlphaComponent(0.65).setFill()
            for range in selectedLines(on: page.number) {
                let box = range.reduce(CGRect.null) { $0.union($1.bounds) }
                CGRect(x: rect.minX + box.minX * scale, y: rect.minY + box.minY * scale,
                       width: box.width * scale, height: box.height * scale).fill()
            }
            if let marker, marker.page == page.number {
                let x = rect.minX + rect.width * marker.point.x
                let y = rect.minY + rect.height * marker.point.y
                let line = page.nearestLine(to: CGPoint(x: (x - rect.minX) / scale, y: (y - rect.minY) / scale))
                let box = line.map { page.lines[$0].bounds }
                if let box, abs(rect.minY + box.midY * scale - y) < 18 {
                    CGRect(x: rect.minX + box.minX * scale, y: rect.minY + box.minY * scale,
                           width: box.width * scale, height: box.height * scale).fill()
                } else {
                    NSBezierPath(ovalIn: CGRect(x: x - 6, y: y - 6, width: 12, height: 12)).fill()
                }
            }
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        let visible = visibleRect
        guard !pageRects.isEmpty, !visible.isEmpty else { return }
        for index in pageIndex(at: visible.minY)...pageIndex(at: visible.maxY) {
            // The page below a gap can lie outside the visible rect. AppKit
            // throws for the resulting null rect, so skip it.
            let rect = pageRects[index].intersection(visible)
            guard !rect.isNull, !rect.isEmpty, rect.origin.x.isFinite, rect.origin.y.isFinite else { continue }
            addCursorRect(rect, cursor: .iBeam)
        }
    }

    private func clearSelection() {
        anchor = nil
        selection = nil
        selectionLines.removeAll()
        marker = nil
        needsDisplay = true
    }

    private func hit(_ point: CGPoint, dragging: Bool = false) -> (LivePreviewPage, CGPoint)? {
        guard !pageRects.isEmpty else { return nil }
        let index = pageIndex(at: point.y)
        let rect = pageRects[index]
        guard dragging || rect.contains(point), let page = document?.pages[index + 1] else { return nil }
        return (page, CGPoint(x: (point.x - rect.minX) / rect.width, y: (point.y - rect.minY) / rect.height))
    }

    private func position(on page: LivePreviewPage, point: CGPoint, dragging: Bool = false) -> Position? {
        let pixel = CGPoint(x: point.x * CGFloat(page.image.width), y: point.y * CGFloat(page.image.height))
        guard let index = page.nearestLine(to: pixel) else { return nil }
        let line = page.lines[index]
        guard dragging || line.bounds.insetBy(dx: -6, dy: -3).contains(pixel) else { return nil }
        return Position(page: page.number, line: index, glyph: line.nearestGlyph(to: pixel))
    }

    override func mouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command), let (page, point) = hit(location) {
            clearSelection()
            onRevealSource?(page.number, point)
            return
        }
        window?.makeFirstResponder(self)
        beginSelection(at: location, clickCount: event.clickCount)
    }

    func beginSelection(at location: CGPoint, clickCount: Int) {
        clearSelection()
        guard let (page, point) = hit(location) else { return }
        guard let start = position(on: page, point: point) else { return }
        anchor = start
        selectionLines[page.number] = page.lines
        if clickCount >= 2 {
            let line = page.lines[start.line]
            let span = clickCount == 2 ? line.word(at: start.glyph) : 0...(line.glyphs.count - 1)
            let first = Position(page: start.page, line: start.line, glyph: span.lowerBound)
            let last = Position(page: start.page, line: start.line, glyph: span.upperBound)
            selection = first...last
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard anchor != nil else { return }
        autoscroll(with: event)
        extendSelection(to: convert(event.locationInWindow, from: nil))
    }

    func extendSelection(to location: CGPoint) {
        guard let anchor, let (page, point) = hit(location, dragging: true),
              let end = position(on: page, point: point, dragging: true) else { return }
        selection = min(anchor, end)...max(anchor, end)
        let pages = min(anchor.page, end.page)...max(anchor.page, end.page)
        selectionLines = selectionLines.filter { pages.contains($0.key) }
        for (number, frame) in document?.pages ?? [:] where pages.contains(number) {
            selectionLines[number] = frame.lines
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        finishSelection()
    }

    func finishSelection() {
        anchor = nil
        guard let selection else { return }
        let page = selection.lowerBound.page
        // Glyph boxes are in image pixels.
        guard let image = document?.pages[page]?.image, let line = selectedLines(on: page).first else { return }
        let box = line.reduce(CGRect.null) { $0.union($1.bounds) }
        onRevealSource?(page, CGPoint(x: box.midX / CGFloat(image.width), y: box.midY / CGFloat(image.height)))
    }

    private func selectedLines(on page: Int) -> [ArraySlice<LiveTextLine.Glyph>] {
        guard let selection, let lines = selectionLines[page] else { return [] }
        let start = selection.lowerBound
        let end = selection.upperBound
        let first = start.page == page ? start.line : 0
        let last = end.page == page ? end.line : lines.count - 1
        guard first <= last, lines.indices.contains(last) else { return [] }
        return (first...last).compactMap { index in
            let glyphs = lines[index].glyphs
            let lower = start.page == page && index == first ? start.glyph : 0
            let upper = end.page == page && index == last ? end.glyph : glyphs.count - 1
            guard lower <= upper, glyphs.indices.contains(upper) else { return nil }
            return glyphs[lower...upper]
        }
    }

    var selectedText: String {
        guard let selection else { return "" }
        var lines = [String]()
        for number in selection.lowerBound.page...selection.upperBound.page {
            for range in selectedLines(on: number) {
                lines.append(String(String.UnicodeScalarView(range.map(\.character))))
            }
        }
        return lines.joined(separator: "\n")
    }

    @objc func copy(_ sender: Any?) {
        let text = selectedText
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
