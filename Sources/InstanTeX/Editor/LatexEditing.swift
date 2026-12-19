import Foundation

/// Text transformations behind the editor's LaTeX commands. Each returns the
/// range to replace, its replacement, and the selection to restore.
enum LatexEditing {
    struct Edit: Equatable {
        let range: NSRange
        let replacement: String
        let selection: NSRange
    }

    static let indentUnit = "  "

    private static let trailingBegin = try! NSRegularExpression(
        pattern: #"\\begin\{([^{}]+)\}(?:\[[^\]]*\]|\{[^{}]*\})*[ \t]*$"#
    )
    private static let commentStart = try! NSRegularExpression(pattern: #"(?<!\\)(?:\\\\)*%"#)

    /// Removes comments, keeping escaped percent signs.
    static func stripComments(_ line: String) -> String {
        let ns = line as NSString
        guard let match = commentStart.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else {
            return line
        }
        return ns.substring(to: NSMaxRange(match.range) - 1)
    }

    /// Return keeps the current indentation. After `\begin{env}` it also
    /// closes the environment when the document has no matching `\end`.
    static func newline(in text: NSString, selection: NSRange) -> Edit {
        let cursor = selection.location
        let line = text.lineRange(for: NSRange(location: cursor, length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: cursor - line.location))
        let indent = String(before.prefix { $0 == " " || $0 == "\t" })
        var lineEnd = NSMaxRange(line)
        while lineEnd > max(NSMaxRange(selection), line.location),
              let scalar = Unicode.Scalar(text.character(at: lineEnd - 1)),
              CharacterSet.newlines.contains(scalar) { lineEnd -= 1 }
        let afterStart = max(NSMaxRange(selection), cursor)
        let after = afterStart < lineEnd ? text.substring(with: NSRange(location: afterStart, length: lineEnd - afterStart)) : ""

        let code = stripComments(before)
        if after.trimmingCharacters(in: .whitespaces).isEmpty,
           let match = trailingBegin.firstMatch(in: code, range: NSRange(location: 0, length: (code as NSString).length)),
           let envRange = Range(match.range(at: 1), in: code) {
            let environment = String(code[envRange])
            // Count with the selection removed, since Return replaces it.
            let remaining = text.replacingCharacters(in: selection, with: "")
            if unclosedCount(of: environment, in: remaining) > 0 {
                let inner = environment == "document" ? indent : indent + indentUnit
                let insertion = "\n" + inner + "\n" + indent + "\\end{\(environment)}"
                let caret = cursor + 1 + (inner as NSString).length
                return Edit(range: selection, replacement: insertion, selection: NSRange(location: caret, length: 0))
            }
        }
        let insertion = "\n" + indent
        return Edit(range: selection, replacement: insertion,
                    selection: NSRange(location: cursor + (insertion as NSString).length, length: 0))
    }

    static func unclosedCount(of environment: String, in text: String) -> Int {
        let begin = "\\begin{\(environment)}"
        let end = "\\end{\(environment)}"
        var count = 0
        text.enumerateLines { line, _ in
            let code = stripComments(line)
            guard code.contains("{\(environment)}") else { return }
            count += code.components(separatedBy: begin).count - 1
            count -= code.components(separatedBy: end).count - 1
        }
        return count
    }

    /// The full lines touched by `selection`. A selection that ends at the
    /// start of a line does not include that line.
    static func lineRange(in text: NSString, selection: NSRange) -> NSRange {
        var target = selection
        if target.length > 0, NSMaxRange(target) <= text.length, NSMaxRange(target) > 0,
           text.character(at: NSMaxRange(target) - 1) == 10 {
            target.length -= 1
        }
        return text.lineRange(for: target)
    }

    private static func lines(of text: NSString, in range: NSRange) -> [String] {
        let block = text.substring(with: range)
        var result = [String]()
        var current = ""
        for character in block {
            current.append(character)
            if character == "\n" || character == "\r\n" {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func leadingWhitespace(_ line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.count
    }

    private static func isBlank(_ line: String) -> Bool {
        line.allSatisfy { $0.isWhitespace }
    }

    private static func edit(_ text: NSString, range: NSRange, lines: [String], selection: NSRange) -> Edit {
        let replacement = lines.joined()
        let length = (replacement as NSString).length
        let selected = selection.length == 0 && lines.count == 1
            ? NSRange(location: min(max(range.location, selection.location + length - range.length), range.location + length), length: 0)
            : NSRange(location: range.location, length: length)
        return Edit(range: range, replacement: replacement, selection: selected)
    }

    /// Comments out the selected lines, or uncomments them if every
    /// non-blank line is already a comment.
    static func toggleComment(in text: NSString, selection: NSRange) -> Edit {
        let range = lineRange(in: text, selection: selection)
        var lines = lines(of: text, in: range)
        let content = lines.filter { !isBlank($0) }
        let commented = !content.isEmpty && content.allSatisfy { $0.drop { $0 == " " || $0 == "\t" }.hasPrefix("%") }
        if lines.isEmpty { lines = [""] }
        if commented {
            lines = lines.map { line in
                guard !isBlank(line) else { return line }
                var result = line
                let index = result.index(result.startIndex, offsetBy: leadingWhitespace(line))
                result.remove(at: index)
                if index < result.endIndex, result[index] == " " { result.remove(at: index) }
                return result
            }
        } else {
            let column = content.map(leadingWhitespace).min() ?? 0
            lines = lines.map { line in
                guard !isBlank(line) || content.isEmpty else { return line }
                var result = line
                result.insert(contentsOf: "% ", at: result.index(result.startIndex, offsetBy: min(column, result.count)))
                return result
            }
        }
        return edit(text, range: range, lines: lines, selection: selection)
    }

    static func indent(in text: NSString, selection: NSRange) -> Edit {
        let range = lineRange(in: text, selection: selection)
        let lines = lines(of: text, in: range).map { isBlank($0) ? $0 : indentUnit + $0 }
        return edit(text, range: range, lines: lines, selection: selection)
    }

    static func outdent(in text: NSString, selection: NSRange) -> Edit {
        let range = lineRange(in: text, selection: selection)
        let lines = lines(of: text, in: range).map { line -> String in
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            let spaces = min(line.prefix { $0 == " " }.count, indentUnit.count)
            return String(line.dropFirst(spaces))
        }
        return edit(text, range: range, lines: lines, selection: selection)
    }

    /// Wraps the selection in `\command{…}`. With no selection, the caret
    /// goes between the braces.
    static func wrap(_ command: String, in text: NSString, selection: NSRange) -> Edit {
        let selected = text.substring(with: selection)
        let prefix = "\\\(command){"
        let replacement = prefix + selected + "}"
        let start = selection.location + (prefix as NSString).length
        return Edit(range: selection, replacement: replacement,
                    selection: NSRange(location: start, length: (selected as NSString).length))
    }

    private static let droppedArguments: Set<String> = LatexSyntax.argumentCommands.union([
        "begin", "end", "newcommand", "renewcommand", "providecommand", "newenvironment", "renewenvironment",
        "documentclass", "usepackage", "setlength", "addtolength", "vspace", "hspace", "geometry", "color",
        "textcolor", "bibliographystyle", "pagestyle", "thispagestyle", "hypersetup"
    ])

    /// An estimate of the words a reader sees: body text without commands,
    /// comments, math, or the preamble.
    static func wordCount(_ source: String) -> Int {
        var body = source.components(separatedBy: .newlines).map(stripComments).joined(separator: "\n")
        if let begin = body.range(of: "\\begin{document}") { body = String(body[begin.upperBound...]) }
        if let end = body.range(of: "\\end{document}") { body = String(body[..<end.lowerBound]) }
        let patterns = [
            #"\\begin\{(verbatim\*?|lstlisting|minted|comment|equation\*?|align\*?|gather\*?|multline\*?|displaymath|eqnarray\*?|flalign\*?|alignat\*?)\}[\s\S]*?\\end\{\1\}"#,
            #"\$\$[\s\S]*?\$\$"#, #"\\\[[\s\S]*?\\\]"#, #"\\\([\s\S]*?\\\)"#, #"(?<!\\)\$[^$]*?(?<!\\)\$"#,
            #"\\(?:"# + droppedArguments.sorted().joined(separator: "|") + #")\*?(?:\[[^\]]*\])*(?:\{[^{}]*\})?"#,
            #"\\[a-zA-Z@]+\*?"#, #"\\."#
        ]
        for pattern in patterns {
            body = body.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        let word = try! NSRegularExpression(pattern: #"[\p{L}\p{N}]+(?:['’\-][\p{L}\p{N}]+)*"#)
        return word.numberOfMatches(in: body, range: NSRange(location: 0, length: (body as NSString).length))
    }
}
