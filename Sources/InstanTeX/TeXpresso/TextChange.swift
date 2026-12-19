import Foundation

/// Represents a minimal UTF-16 range text replacement for TeXpresso `change-range` / `open`.
struct TextChange: Equatable {
    let startLine: Int
    let startColumn: Int
    let endLine: Int
    let endColumn: Int
    let replacement: String
    let isFullReplace: Bool

    /// Compute a minimal LSP/TeXpresso UTF-16 `change-range` between `old` and `new`.
    static func diff(old: String, new: String) -> TextChange {
        if old == new {
            return TextChange(startLine: 0, startColumn: 0, endLine: 0, endColumn: 0, replacement: "", isFullReplace: false)
        }

        let oldU = Array(old.utf16)
        let newU = Array(new.utf16)

        var prefix = 0
        let minLen = min(oldU.count, newU.count)
        while prefix < minLen && oldU[prefix] == newU[prefix] {
            prefix += 1
        }
        // Avoid splitting a UTF-16 surrogate pair at the prefix boundary
        if prefix > 0 && prefix < minLen && isTrailSurrogate(oldU[prefix]) {
            prefix -= 1
        }

        var oldEnd = oldU.count
        var newEnd = newU.count
        while oldEnd > prefix && newEnd > prefix && oldU[oldEnd - 1] == newU[newEnd - 1] {
            oldEnd -= 1
            newEnd -= 1
        }
        // Avoid splitting a UTF-16 surrogate pair at the suffix boundary
        if oldEnd < oldU.count && newEnd < newU.count && isTrailSurrogate(oldU[oldEnd]) {
            oldEnd += 1
            newEnd += 1
        }

        let startPos = lineAndColumn(in: oldU, utf16Offset: prefix)
        let endPos = lineAndColumn(in: oldU, utf16Offset: oldEnd)
        let replacement = String(decoding: newU[prefix..<newEnd], as: UTF16.self)

        return TextChange(
            startLine: startPos.line,
            startColumn: startPos.column,
            endLine: endPos.line,
            endColumn: endPos.column,
            replacement: replacement,
            isFullReplace: false
        )
    }

    /// Apply this change to `text` (used for verification/testing).
    func applying(to text: String) -> String {
        if isFullReplace { return replacement }
        let units = Array(text.utf16)
        let startOffset = utf16Offset(in: units, line: startLine, column: startColumn)
        let endOffset = utf16Offset(in: units, line: endLine, column: endColumn)
        let repUnits = Array(replacement.utf16)
        let combined = Array(units[..<startOffset]) + repUnits + Array(units[endOffset...])
        return String(utf16CodeUnits: combined, count: combined.count)
    }

    private static func isTrailSurrogate(_ unit: UTF16.CodeUnit) -> Bool {
        unit >= 0xDC00 && unit <= 0xDFFF
    }

    private static func lineAndColumn(in units: [UTF16.CodeUnit], utf16Offset: Int) -> (line: Int, column: Int) {
        var line = 0
        var col = 0
        let limit = min(utf16Offset, units.count)
        for i in 0..<limit {
            if units[i] == 0x000A { // '\n'
                line += 1
                col = 0
            } else {
                col += 1
            }
        }
        return (line, col)
    }

    private func utf16Offset(in units: [UTF16.CodeUnit], line targetLine: Int, column targetColumn: Int) -> Int {
        var line = 0
        var i = 0
        while i < units.count && line < targetLine {
            if units[i] == 0x000A {
                line += 1
            }
            i += 1
        }
        return min(i + targetColumn, units.count)
    }
}
