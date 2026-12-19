import AppKit

/// A line-oriented LaTeX tokenizer. Each line starts in the state the previous
/// line ended in, so math and verbatim regions can span lines.
enum LatexSyntax {
    enum Kind: Equatable {
        case command, structure, section, sectionTitle, environment, math, argument, comment, brace, verbatim
    }

    struct Token: Equatable {
        let range: NSRange
        let kind: Kind
    }

    enum Closer: Equatable {
        case dollar, doubleDollar, paren, bracket
        case environment(String)
    }

    enum State: Equatable {
        case text
        case math(Closer)
        case verbatim(String)
    }

    static let mathEnvironments: Set<String> = [
        "equation", "equation*", "align", "align*", "gather", "gather*", "multline", "multline*",
        "flalign", "flalign*", "alignat", "alignat*", "eqnarray", "eqnarray*", "displaymath", "math"
    ]
    static let verbatimEnvironments: Set<String> = [
        "verbatim", "verbatim*", "Verbatim", "lstlisting", "minted", "comment", "filecontents", "filecontents*"
    ]
    static let sectionCommands: Set<String> = [
        "part", "chapter", "section", "subsection", "subsubsection", "paragraph", "subparagraph"
    ]
    static let structureCommands: Set<String> = [
        "documentclass", "usepackage", "RequirePackage", "begin", "end", "newcommand", "renewcommand",
        "providecommand", "newenvironment", "renewenvironment", "DeclareMathOperator", "def", "let",
        "input", "include", "includeonly", "item", "maketitle", "tableofcontents", "appendix",
        "title", "author", "date", "bibliography", "bibliographystyle", "printbibliography", "addbibresource"
    ]
    /// Commands whose first mandatory argument is a key, label or file name.
    static let argumentCommands: Set<String> = [
        "label", "ref", "eqref", "pageref", "autoref", "cref", "Cref", "nameref", "cite", "citep", "citet",
        "citealp", "citeauthor", "citeyear", "parencite", "textcite", "autocite", "footcite", "nocite",
        "input", "include", "includeonly", "includegraphics", "usepackage", "RequirePackage", "documentclass",
        "bibliography", "bibliographystyle", "addbibresource", "url", "href"
    ]

    private static let backslash = unichar(92), percent = unichar(37), dollar = unichar(36)
    private static let openBrace = unichar(123), closeBrace = unichar(125)
    private static let openBracket = unichar(91), closeBracket = unichar(93)
    private static let openParen = unichar(40), closeParen = unichar(41), star = unichar(42)

    private static func isLetter(_ c: unichar) -> Bool {
        (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 64
    }

    private static func isSpace(_ c: unichar) -> Bool { c == 32 || c == 9 || c == 13 }

    /// Tokenizes one line without its line terminator.
    static func scanLine(_ c: [unichar], state start: State) -> (tokens: [Token], end: State) {
        var tokens = [Token]()
        var state = start
        let n = c.count
        var i = 0
        var mathStart: Int? = { if case .math = start { return 0 } else { return nil } }()

        func add(_ lower: Int, _ upper: Int, _ kind: Kind) {
            if upper > lower { tokens.append(Token(range: NSRange(location: lower, length: upper - lower), kind: kind)) }
        }
        func closeMath(at end: Int) {
            if let s = mathStart { add(s, end, .math) }
            mathStart = nil
        }
        func string(_ lower: Int, _ upper: Int) -> String { String(utf16CodeUnits: Array(c[lower..<upper]), count: upper - lower) }
        /// Colors `{...}` starting at `index`. Returns the index after `}` and the content range.
        func group(at index: Int, kind: Kind?) -> (end: Int, content: Range<Int>)? {
            guard index < n, c[index] == openBrace else { return nil }
            var depth = 0
            var j = index
            while j < n {
                if c[j] == backslash { j += 2; continue }
                if c[j] == openBrace { depth += 1 }
                if c[j] == closeBrace {
                    depth -= 1
                    if depth == 0 {
                        add(index, index + 1, .brace)
                        if let kind { add(index + 1, j, kind) }
                        add(j, j + 1, .brace)
                        return (j + 1, (index + 1)..<j)
                    }
                }
                j += 1
            }
            return nil
        }
        func skipOptionalArguments(from index: Int) -> Int {
            var j = index
            while j < n {
                while j < n, isSpace(c[j]) { j += 1 }
                guard j < n, c[j] == openBracket else { break }
                guard let close = c[j...].firstIndex(of: closeBracket) else { break }
                j = close + 1
            }
            return j
        }

        while i < n {
            if case .verbatim(let environment) = state {
                let marker = Array("\\end{\(environment)}".utf16)
                var found: Int?
                if n - i >= marker.count {
                    for j in i...(n - marker.count) where c[j] == backslash && Array(c[j..<(j + marker.count)]) == marker {
                        found = j
                        break
                    }
                }
                guard let found else {
                    add(i, n, .verbatim)
                    i = n
                    break
                }
                add(i, found, .verbatim)
                add(found, found + 4, .structure)
                _ = group(at: found + 4, kind: .environment)
                i = found + marker.count
                state = .text
                continue
            }

            let ch = c[i]
            if ch == percent {
                closeMath(at: i)
                add(i, n, .comment)
                i = n
                break
            }
            if ch == dollar {
                switch state {
                case .text:
                    mathStart = i
                    if i + 1 < n, c[i + 1] == dollar {
                        state = .math(.doubleDollar)
                        i += 2
                    } else {
                        state = .math(.dollar)
                        i += 1
                    }
                case .math(.dollar):
                    i += 1
                    closeMath(at: i)
                    state = .text
                case .math(.doubleDollar):
                    if i + 1 < n, c[i + 1] == dollar {
                        i += 2
                        closeMath(at: i)
                        state = .text
                    } else {
                        i += 1
                    }
                default:
                    i += 1
                }
                continue
            }
            if ch == openBrace || ch == closeBrace {
                if mathStart == nil { add(i, i + 1, .brace) }
                i += 1
                continue
            }
            guard ch == backslash, i + 1 < n else {
                i += 1
                continue
            }

            let next = c[i + 1]
            guard isLetter(next) else {
                // A control symbol such as \%, \$, \\, or a math delimiter.
                if state == .text, next == openParen || next == openBracket {
                    mathStart = i
                    state = .math(next == openParen ? .paren : .bracket)
                } else if (next == closeParen && state == .math(.paren)) || (next == closeBracket && state == .math(.bracket)) {
                    closeMath(at: i + 2)
                    state = .text
                } else {
                    add(i, i + 2, .command)
                }
                i += 2
                continue
            }

            var j = i + 1
            while j < n, isLetter(c[j]) { j += 1 }
            let name = string(i + 1, j)
            let starred = j < n && c[j] == star
            if starred { j += 1 }

            if name == "begin" || name == "end" {
                add(i, j, .structure)
                var k = j
                while k < n, isSpace(c[k]) { k += 1 }
                if let (end, content) = group(at: k, kind: .environment) {
                    let environment = string(content.lowerBound, content.upperBound)
                    if name == "begin", state == .text {
                        if mathEnvironments.contains(environment) {
                            state = .math(.environment(environment))
                            mathStart = end
                        } else if verbatimEnvironments.contains(environment) {
                            state = .verbatim(environment)
                        }
                    } else if name == "end", state == .math(.environment(environment)) {
                        closeMath(at: i)
                        state = .text
                    }
                    i = end
                } else {
                    i = j
                }
                continue
            }

            if name == "verb", j < n {
                // \verb|text| uses any delimiter character.
                let delimiter = c[j]
                if let close = c[(j + 1)...].firstIndex(of: delimiter) {
                    add(i, j, .command)
                    add(j, close + 1, .verbatim)
                    i = close + 1
                    continue
                }
            }

            let kind: Kind = sectionCommands.contains(name) ? .section
                : structureCommands.contains(name) ? .structure : .command
            add(i, j, kind)
            i = j
            if kind == .section {
                let k = skipOptionalArguments(from: j)
                if let (end, _) = group(at: k, kind: .sectionTitle) { i = end }
            } else if argumentCommands.contains(name), mathStart == nil {
                let k = skipOptionalArguments(from: j)
                if let (end, _) = group(at: k, kind: .argument) { i = end }
            }
        }
        closeMath(at: n)

        // A blank line ends a paragraph, which TeX does not allow inside
        // inline math. Reset so a stray `$` doesn't color the rest of the file.
        if state == .math(.dollar) || state == .math(.paren), c.allSatisfy(isSpace) {
            state = .text
        }
        return (tokens, state)
    }
}

/// Applies LaTeX colors to a text storage. Caches the state at the start of
/// each line so an edit only rescans lines until the state matches again.
final class LatexHighlighter {
    private(set) var lineStates: [LatexSyntax.State] = [.text]

    static let font = NSFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
    private static let boldFont = NSFont.monospacedSystemFont(ofSize: 13.5, weight: .semibold)
    private static let italicFont = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)

    private static func color(light: UInt32, dark: UInt32) -> NSColor {
        func make(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? make(dark) : make(light)
        }
    }

    static let palette: [LatexSyntax.Kind: NSColor] = [
        .command: color(light: 0x1F5BC4, dark: 0x6CB0FF),
        .structure: color(light: 0x9A2FA3, dark: 0xD58CF2),
        .section: color(light: 0x9A2FA3, dark: 0xD58CF2),
        .sectionTitle: .labelColor,
        .environment: color(light: 0xB35309, dark: 0xF2A65A),
        .math: color(light: 0x1A7F37, dark: 0x7EE08F),
        .argument: color(light: 0x0B7A84, dark: 0x5DD3DB),
        .comment: color(light: 0x6E7781, dark: 0x8B949E),
        .brace: .secondaryLabelColor,
        .verbatim: color(light: 0x8A4B08, dark: 0xE3B07A)
    ]

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: NSColor.labelColor]
    }

    /// Recolors after an edit. `lineIndex` must already reflect the edit.
    func process(_ storage: NSTextStorage, lineIndex: SourceLineIndex, editedRange: NSRange, changeInLength delta: Int) {
        let text = storage.string as NSString
        let lineCount = lineIndex.lineCount
        let oldStates = lineStates
        let lineDelta = lineCount - oldStates.count
        let first = lineIndex.line(at: editedRange.location) - 1
        let lastEdited = lineIndex.line(at: NSMaxRange(editedRange)) - 1
        guard first >= 0, first < lineCount, first < oldStates.count || first == 0 else {
            highlightAll(storage, lineIndex: lineIndex)
            return
        }

        var states = Array(oldStates.prefix(first + 1))
        if states.isEmpty { states = [.text] }
        var state = states[first]
        var line = first
        var resumeOld: Int?
        while line < lineCount {
            state = highlight(line: line, in: storage, text: text, lineIndex: lineIndex, state: state)
            line += 1
            guard line < lineCount else { break }
            if line > lastEdited {
                let old = line - lineDelta
                if old >= 0, old < oldStates.count, oldStates[old] == state {
                    resumeOld = old
                    break
                }
            }
            states.append(state)
        }
        if let resumeOld { states.append(contentsOf: oldStates[resumeOld...]) }
        lineStates = states.count == lineCount ? states : recomputeStates(text, lineIndex: lineIndex)
    }

    func highlightAll(_ storage: NSTextStorage, lineIndex: SourceLineIndex) {
        let text = storage.string as NSString
        var states = [LatexSyntax.State]()
        var state = LatexSyntax.State.text
        storage.beginEditing()
        for line in 0..<lineIndex.lineCount {
            states.append(state)
            state = highlight(line: line, in: storage, text: text, lineIndex: lineIndex, state: state)
        }
        storage.endEditing()
        lineStates = states.isEmpty ? [.text] : states
    }

    private func recomputeStates(_ text: NSString, lineIndex: SourceLineIndex) -> [LatexSyntax.State] {
        var states = [LatexSyntax.State]()
        var state = LatexSyntax.State.text
        for line in 0..<lineIndex.lineCount {
            states.append(state)
            state = LatexSyntax.scanLine(characters(of: line, text: text, lineIndex: lineIndex).chars, state: state).end
        }
        return states.isEmpty ? [.text] : states
    }

    private func characters(of line: Int, text: NSString, lineIndex: SourceLineIndex) -> (chars: [unichar], range: NSRange) {
        let start = min(lineIndex.start(of: line + 1) ?? text.length, text.length)
        let next = min(lineIndex.start(of: line + 2) ?? text.length, text.length)
        var end = next
        if end > start, text.character(at: end - 1) == 10 { end -= 1 }
        var chars = [unichar](repeating: 0, count: end - start)
        text.getCharacters(&chars, range: NSRange(location: start, length: end - start))
        return (chars, NSRange(location: start, length: next - start))
    }

    private func highlight(line: Int, in storage: NSTextStorage, text: NSString, lineIndex: SourceLineIndex,
                           state: LatexSyntax.State) -> LatexSyntax.State {
        let (chars, range) = characters(of: line, text: text, lineIndex: lineIndex)
        let (tokens, end) = LatexSyntax.scanLine(chars, state: state)
        guard range.length > 0 else { return end }
        storage.setAttributes(Self.baseAttributes, range: range)
        // Math runs first so commands inside math keep their own color.
        for token in tokens where token.kind == .math { apply(token, at: range.location, in: storage) }
        for token in tokens where token.kind != .math { apply(token, at: range.location, in: storage) }
        return end
    }

    private func apply(_ token: LatexSyntax.Token, at offset: Int, in storage: NSTextStorage) {
        let range = NSRange(location: offset + token.range.location, length: token.range.length)
        if let color = Self.palette[token.kind] { storage.addAttribute(.foregroundColor, value: color, range: range) }
        switch token.kind {
        case .comment: storage.addAttribute(.font, value: Self.italicFont, range: range)
        case .section, .sectionTitle: storage.addAttribute(.font, value: Self.boldFont, range: range)
        default: break
        }
    }
}
