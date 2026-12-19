import AppKit
import Testing
@testable import InstanTeX

@MainActor
struct LivePreviewTests {
    @Test func commandSuggestionsScrollOnlyVertically() {
        let clip = CompletionClipView(frame: CGRect(x: 0, y: 0, width: 300, height: 150))
        clip.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let proposed = clip.bounds.offsetBy(dx: 16, dy: 60)
        let result = clip.constrainBoundsRect(proposed)
        #expect(result.minX == 0)
        #expect(result.minY == 60)
    }

    private func page(_ number: Int, firstLine: String = "Hello world", scale: CGFloat = 1) throws -> LivePreviewPage {
        let context = try #require(CGContext(data: nil, width: Int(200 * scale), height: Int(300 * scale), bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        func line(_ text: String, y: Int) throws -> LiveTextLine {
            var values = [Int]()
            for (index, scalar) in text.unicodeScalars.enumerated() {
                values += [Int(scalar.value), 100 + index * 100, y * 10, 100, 100]
            }
            return try #require(LiveTextLine(values))
        }
        return LivePreviewPage(number: number, image: image,
                               lines: try [line(firstLine, y: 10), line("Second line", y: 30)], scale: scale)
    }

    @Test func continuousScrollAndTextSelection() throws {
        let document = LivePreviewDocument()
        document.update(try page(1))
        document.update(try page(2))
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 224, height: 200))
        let view = LiveDocumentView()
        scroll.documentView = view
        view.display(document, sizing: .fitWidth)
        #expect(view.frame.height == 636)
        var sourcePage: Int?
        view.onRevealSource = { page, _ in sourcePage = page }
        view.beginSelection(at: CGPoint(x: 37, y: 27), clickCount: 2)
        view.finishSelection()
        #expect(view.selectedText == "Hello")
        #expect(sourcePage == 1)
        view.beginSelection(at: CGPoint(x: 47, y: 47), clickCount: 1)
        view.extendSelection(to: CGPoint(x: 87, y: 27))
        view.finishSelection()
        #expect(view.selectedText == "world\nSec")
        view.beginSelection(at: CGPoint(x: 27, y: 47), clickCount: 1)
        view.extendSelection(to: CGPoint(x: 67, y: 339))
        view.finishSelection()
        #expect(view.selectedText == "Second line\nHello")
        document.update(try page(2, firstLine: "Edited text"))
        view.display(document, sizing: .fitWidth)
        #expect(view.selectedText.isEmpty)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 350))
        view.viewportChanged()
        #expect(view.currentPage == 2)
        document.update(try page(3))
        view.display(document, sizing: .fitWidth)
        #expect(scroll.contentView.bounds.minY == 350)
        view.reveal(page: 1)
        #expect(scroll.contentView.bounds.minY == 0)
    }

    @Test func shortPagesKeepLoadingInTallWindows() throws {
        let document = LivePreviewDocument()
        document.update(try page(1))
        document.update(try page(2))
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 224, height: 700))
        let view = LiveDocumentView()
        scroll.documentView = view
        var requested = [Int]()
        view.onPageChanged = { requested.append($0) }
        view.display(document, sizing: .fitWidth)
        #expect(requested == [2])
        document.update(try page(3))
        view.display(document, sizing: .fitWidth)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: view.frame.height - 700))
        view.viewportChanged()
        #expect(requested == [2, 3])
        document.updateCount(3, complete: true)
        view.display(document, sizing: .fitWidth)
        #expect(view.frame.height == 948)
    }

    @Test func keepsBoundedPageCacheAndShrinksOnCompletion() throws {
        let document = LivePreviewDocument()
        for number in 1...12 { document.update(try page(number)) }
        #expect(document.pages.count == 3)
        #expect(document.sizes.count == 12)
        document.updateCount(4, complete: false)
        #expect(document.count == 12)
        document.updateCount(4, complete: true)
        #expect(document.count == 4)
        #expect(document.sizes.count == 4)
        #expect(document.pages.isEmpty)
    }

    @Test func cursorRectsSkipPagesBelowTheVisibleGap() throws {
        let document = LivePreviewDocument()
        for number in 1...3 { document.update(try page(number)) }
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 224, height: 200))
        let view = LiveDocumentView()
        scroll.documentView = view
        view.display(document, sizing: .fitWidth)
        // Page 1 spans y 12...312 and page 2 starts at 324. With the bottom
        // of the viewport inside that gap, page 2 lies outside the visible
        // rect. AppKit used to throw for its null cursor rect.
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 118))
        #expect(view.visibleRect.maxY > 312 && view.visibleRect.maxY < 324)
        view.resetCursorRects()
    }

    @Test func pagesLayOutInPointsAtAnyRenderScale() throws {
        let document = LivePreviewDocument()
        document.update(try page(1, scale: 2.5))
        #expect(document.sizes[1] == CGSize(width: 200, height: 300))
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        let view = LiveDocumentView()
        scroll.documentView = view
        var requested = [CGFloat]()
        view.onRenderScaleChanged = { requested.append($0) }
        view.display(document, sizing: .actualSize)
        // Actual size shows one PDF point per screen point.
        #expect(view.frame.height == 324)
        #expect(requested.count == 1)
        let backing = NSScreen.main?.backingScaleFactor ?? 2
        #expect(abs((requested.first ?? 0) - backing) < 0.01)
        // A sharper frame of the same page leaves the layout alone.
        document.update(try page(1, scale: 2))
        view.display(document, sizing: .actualSize)
        #expect(view.frame.height == 324)
        #expect(requested.count == 1)
        view.display(document, sizing: .fitWidth)
        #expect(requested.count == 2)
        #expect(abs((requested.last ?? 0) - 376.0 / 200 * backing) < 0.01)
    }
}
