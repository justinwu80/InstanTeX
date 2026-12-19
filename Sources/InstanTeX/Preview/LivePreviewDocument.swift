import CoreGraphics
import Foundation

struct LiveTextLine: Equatable {
    struct Glyph: Equatable {
        let character: Unicode.Scalar
        let bounds: CGRect
    }

    let glyphs: [Glyph]
    let bounds: CGRect

    init?(_ values: [Int]) {
        guard !values.isEmpty, values.count.isMultiple(of: 5) else { return nil }
        var glyphs = [Glyph]()
        var bounds = CGRect.null
        for index in stride(from: 0, to: values.count, by: 5) {
            let box = CGRect(x: CGFloat(values[index + 1]) / 10, y: CGFloat(values[index + 2]) / 10,
                             width: CGFloat(values[index + 3]) / 10, height: CGFloat(values[index + 4]) / 10)
            let scalar = Unicode.Scalar(values[index]) ?? "\u{fffd}"
            glyphs.append(Glyph(character: scalar, bounds: box))
            bounds = bounds.union(box)
        }
        self.glyphs = glyphs
        self.bounds = bounds
    }

    func nearestGlyph(to point: CGPoint) -> Int {
        glyphs.indices.min { abs(glyphs[$0].bounds.midX - point.x) < abs(glyphs[$1].bounds.midX - point.x) } ?? 0
    }

    func word(at index: Int) -> ClosedRange<Int> {
        let letters = CharacterSet.alphanumerics
        guard letters.contains(glyphs[index].character) else { return index...index }
        var start = index
        var end = index
        while start > 0, letters.contains(glyphs[start - 1].character) { start -= 1 }
        while end + 1 < glyphs.count, letters.contains(glyphs[end + 1].character) { end += 1 }
        return start...end
    }
}

struct LivePreviewPage {
    let number: Int
    let image: CGImage
    let lines: [LiveTextLine]
    /// Image pixels per PDF point. Layout uses points, so a new render
    /// resolution sharpens the page without moving it.
    let scale: CGFloat

    init(number: Int, image: CGImage, lines: [LiveTextLine], scale: CGFloat = 1) {
        self.number = number
        self.image = image
        self.lines = lines
        self.scale = scale > 0 ? scale : 1
    }

    /// Page size in PDF points.
    var size: CGSize {
        CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }

    func nearestLine(to point: CGPoint) -> Int? {
        func distance(_ box: CGRect) -> CGFloat {
            let dx = max(0, box.minX - point.x, point.x - box.maxX)
            let dy = max(0, box.minY - point.y, point.y - box.maxY)
            return dx * dx + dy * dy
        }
        return lines.indices.min { distance(lines[$0].bounds) < distance(lines[$1].bounds) }
    }
}

/// Keep the same three page slots as the renderer. Sizes, in points, survive
/// eviction so scrolling through a long document doesn't require retaining all
/// its images.
final class LivePreviewDocument {
    private(set) var pages: [Int: LivePreviewPage] = [:]
    private(set) var sizes: [Int: CGSize] = [:]
    private(set) var count = 0
    private(set) var complete = false
    private(set) var layoutRevision = 0

    func update(_ page: LivePreviewPage) {
        pages = pages.filter { $0.key % 3 != page.number % 3 }
        pages[page.number] = page
        // Rounding keeps a resolution change from nudging the layout by a
        // fraction of a point.
        let size = CGSize(width: (page.size.width * 4).rounded() / 4,
                          height: (page.size.height * 4).rounded() / 4)
        if sizes[page.number] != size {
            sizes[page.number] = size
            layoutRevision += 1
        }
        count = max(count, page.number)
    }

    func updateCount(_ available: Int, complete: Bool) {
        let newCount = complete ? available : max(count, available)
        if count != newCount || self.complete != complete { layoutRevision += 1 }
        self.complete = complete
        count = newCount
        if complete {
            sizes = sizes.filter { $0.key <= count }
            pages = pages.filter { $0.key <= count }
        }
    }
}
