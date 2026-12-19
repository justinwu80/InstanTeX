import Foundation

/// UTF-16 line starts shared by editor navigation and the gutter.
final class SourceLineIndex {
    private var starts = [0]

    func rebuild(_ text: String) {
        starts = [0]
        for (offset, unit) in text.utf16.enumerated() where unit == 10 {
            starts.append(offset + 1)
        }
    }

    func update(in text: NSString, editedRange: NSRange, changeInLength: Int) {
        let upperBound = NSMaxRange(editedRange)
        let oldUpperBound = upperBound - changeInLength
        guard oldUpperBound >= editedRange.location, upperBound <= text.length else {
            rebuild(text as String)
            return
        }

        let first = index(after: editedRange.location)
        let last = index(after: oldUpperBound)
        let newStarts = (editedRange.location..<upperBound).compactMap { offset in
            text.character(at: offset) == 10 ? offset + 1 : nil
        }
        starts.replaceSubrange(first..<last, with: newStarts)
        if changeInLength != 0 {
            for index in (first + newStarts.count)..<starts.count {
                starts[index] += changeInLength
            }
        }
    }

    var lineCount: Int { starts.count }

    func line(at offset: Int) -> Int { index(after: max(0, offset)) }

    func start(of line: Int) -> Int? {
        line > 0 && line <= starts.count ? starts[line - 1] : nil
    }

    private func index(after offset: Int) -> Int {
        var lower = 0
        var upper = starts.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if starts[middle] <= offset { lower = middle + 1 }
            else { upper = middle }
        }
        return lower
    }
}
