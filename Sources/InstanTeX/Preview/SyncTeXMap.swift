import Foundation
import SyncTeX

/// A parsed snapshot of the SyncTeX data for a single successful build.
/// After loading on the compiler queue, the workspace owns and queries it on the main thread.
final class SyncTeXMap {
    struct SourceLocation: Equatable {
        let url: URL
        let line: Int
    }

    struct PDFLocation {
        let page: Int
        let boundsFromTopLeft: CGRect
    }

    private let scanner: synctex_scanner_p
    private let directory: URL

    init?(pdfURL: URL) {
        guard let scanner = pdfURL.path.withCString({ synctex_scanner_new_with_output_file($0, nil, 1) }) else {
            return nil
        }
        self.scanner = scanner
        directory = pdfURL.deletingLastPathComponent()
    }

    deinit {
        synctex_scanner_free(scanner)
    }

    func sourceLocations(page: Int, pointFromTopLeft point: CGPoint) -> [SourceLocation] {
        guard let page = Int32(exactly: page), page > 0, point.x.isFinite, point.y.isFinite,
              synctex_edit_query(scanner, page, Float(point.x), Float(point.y)) > 0 else { return [] }
        var locations: [SourceLocation] = []
        while let node = synctex_scanner_next_result(scanner) {
            let line = Int(synctex_node_line(node))
            guard line > 0, let name = synctex_scanner_get_name(scanner, synctex_node_tag(node)) else { continue }
            let url = URL(fileURLWithPath: String(cString: name), relativeTo: directory).standardizedFileURL
            locations.append(SourceLocation(url: url, line: line))
        }
        return locations
    }

    func pdfLocation(url: URL, line: Int, nearPage page: Int) -> PDFLocation? {
        guard let line = Int32(exactly: line), line > 0 else { return nil }
        let count = url.path.withCString {
            synctex_display_query(scanner, $0, line, 0, Int32(clamping: page))
        }
        guard count > 0, let node = synctex_scanner_next_result(scanner) else { return nil }
        let baseline = CGFloat(synctex_node_box_visible_v(node))
        let height = CGFloat(synctex_node_box_visible_height(node))
        let rect = CGRect(
            x: CGFloat(synctex_node_box_visible_h(node)),
            y: baseline - height,
            width: CGFloat(synctex_node_box_visible_width(node)),
            height: height + CGFloat(synctex_node_box_visible_depth(node))
        ).standardized
        guard rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else { return nil }
        return PDFLocation(page: Int(synctex_node_page(node)), boundsFromTopLeft: rect)
    }
}
