import AppKit
import Testing
@testable import InstanTeX

struct SyntaxHighlightingTests {
    private func scan(_ line: String, _ state: LatexSyntax.State = .text) -> (tokens: [(String, LatexSyntax.Kind)], end: LatexSyntax.State) {
        let chars = Array(line.utf16)
        let (tokens, end) = LatexSyntax.scanLine(chars, state: state)
        let ns = line as NSString
        return (tokens.map { (ns.substring(with: $0.range), $0.kind) }, end)
    }

    private func kinds(_ line: String, _ state: LatexSyntax.State = .text) -> [String: LatexSyntax.Kind] {
        Dictionary(scan(line, state).tokens.map { ($0.0, $0.1) }, uniquingKeysWith: { _, last in last })
    }

    @Test func colorsCommandsMathAndComments() {
        let k = kinds(#"Use \textbf{bold} and $x^2 + \alpha$ here % note with $ sign"#)
        #expect(k[#"\textbf"#] == .command)
        #expect(k[#"$x^2 + \alpha$"#] == .math)
        #expect(k[#"\alpha"#] == .command)
        #expect(k["% note with $ sign"] == .comment)
        #expect(scan(#"50\% off \$5"#).tokens.allSatisfy { $0.1 == .command })
    }

    @Test func mathEnvironmentsSpanLines() {
        let first = scan(#"\begin{align}"#)
        #expect(first.end == .math(.environment("align")))
        let innerLine = #"  a &= \frac{1}{2} \\"#
        let inner = scan(innerLine, first.end)
        #expect(inner.tokens.contains { $0.0 == innerLine && $0.1 == .math })
        #expect(inner.tokens.contains { $0.0 == #"\frac"# && $0.1 == .command })
        // A nested environment does not end the math.
        let nested = scan(#"\begin{cases} x \end{cases}"#, first.end)
        #expect(nested.end == .math(.environment("align")))
        let last = scan(#"\end{align} after"#, first.end)
        #expect(last.end == .text)
        #expect(kinds(#"\end{align} after"#, first.end)["align"] == .environment)
    }

    @Test func displayDelimitersAndBlankLineReset() {
        #expect(scan(#"\[ x"#).end == .math(.bracket))
        #expect(scan(#"y \] text"#, .math(.bracket)).end == .text)
        #expect(scan("$$ a").end == .math(.doubleDollar))
        #expect(scan("unclosed $ math").end == .math(.dollar))
        #expect(scan("   ", .math(.dollar)).end == .text)
    }

    @Test func verbatimAndArguments() {
        let start = scan(#"\begin{verbatim}"#)
        #expect(start.end == .verbatim("verbatim"))
        let body = scan(#"$not math$ \notacommand % nor comment"#, start.end)
        #expect(body.tokens.map(\.1) == [.verbatim])
        #expect(scan(#"\end{verbatim}"#, start.end).end == .text)
        let k = kinds(#"\section*{Results} see \ref{fig:one} and \cite[p.~2]{knuth}"#)
        #expect(k[#"\section*"#] == .section)
        #expect(k["Results"] == .sectionTitle)
        #expect(k["fig:one"] == .argument)
        #expect(k["knuth"] == .argument)
    }

    @MainActor @Test func incrementalEditsRecolorFollowingLines() {
        let storage = NSTextStorage()
        let index = SourceLineIndex()
        let highlighter = LatexHighlighter()
        func replace(_ range: NSRange, with text: String) {
            storage.replaceCharacters(in: range, with: text)
            index.update(in: storage.string as NSString, editedRange: NSRange(location: range.location, length: (text as NSString).length),
                         changeInLength: (text as NSString).length - range.length)
            highlighter.process(storage, lineIndex: index,
                                editedRange: NSRange(location: range.location, length: (text as NSString).length),
                                changeInLength: (text as NSString).length - range.length)
        }
        func color(at offset: Int) -> NSColor? { storage.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor }
        let math = LatexHighlighter.palette[.math]
        replace(NSRange(location: 0, length: 0), with: "a\nb\nc\n")
        #expect(color(at: 4) == .labelColor)
        replace(NSRange(location: 0, length: 0), with: #"\["#)
        #expect(highlighter.lineStates == [.text, .math(.bracket), .math(.bracket), .math(.bracket)])
        #expect(color(at: 6) == math)
        replace(NSRange(location: 0, length: 2), with: "")
        #expect(highlighter.lineStates == [.text, .text, .text, .text])
        #expect(color(at: 4) == .labelColor)
    }
}

struct EditingCommandTests {
    private func apply(_ edit: LatexEditing.Edit, to text: String) -> String {
        (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    @Test func returnClosesEnvironmentsOnce() {
        let text = "  \\begin{itemize}"
        let edit = LatexEditing.newline(in: text as NSString, selection: NSRange(location: 17, length: 0))
        #expect(apply(edit, to: text) == "  \\begin{itemize}\n    \n  \\end{itemize}")
        #expect(edit.selection == NSRange(location: 22, length: 0))

        let closed = "\\begin{itemize}\n\\end{itemize}"
        let plain = LatexEditing.newline(in: closed as NSString, selection: NSRange(location: 15, length: 0))
        #expect(plain.replacement == "\n")

        let document = "\\begin{document}"
        let docEdit = LatexEditing.newline(in: document as NSString, selection: NSRange(location: 16, length: 0))
        #expect(apply(docEdit, to: document) == "\\begin{document}\n\n\\end{document}")

        let commented = "% \\begin{itemize}"
        #expect(LatexEditing.newline(in: commented as NSString, selection: NSRange(location: 17, length: 0)).replacement == "\n")
    }

    @Test func returnKeepsIndentation() {
        let text = "\t  \\item One"
        let edit = LatexEditing.newline(in: text as NSString, selection: NSRange(location: 12, length: 0))
        #expect(edit.replacement == "\n\t  ")
    }

    @Test func toggleCommentRoundTrips() {
        let text = "  a\n\n    b\nc"
        // The selection ends at the start of the last line, which stays out.
        let firstThree = NSRange(location: 0, length: 11)
        let commented = apply(LatexEditing.toggleComment(in: text as NSString, selection: firstThree), to: text)
        #expect(commented == "  % a\n\n  %   b\nc")
        let back = apply(LatexEditing.toggleComment(in: commented as NSString, selection: NSRange(location: 0, length: 15)), to: commented)
        #expect(back == "  a\n\n    b\nc")
        let caret = LatexEditing.toggleComment(in: "x = 1" as NSString, selection: NSRange(location: 3, length: 0))
        #expect(caret.replacement == "% x = 1")
        #expect(caret.selection == NSRange(location: 5, length: 0))
    }

    @Test func indentAndOutdentSelectedLines() {
        let text = "a\n  b\n"
        let selection = NSRange(location: 0, length: 6)
        let indented = apply(LatexEditing.indent(in: text as NSString, selection: selection), to: text)
        #expect(indented == "  a\n    b\n")
        let outdented = apply(LatexEditing.outdent(in: indented as NSString, selection: NSRange(location: 0, length: 10)), to: indented)
        #expect(outdented == text)
    }

    @Test func wrapSelectionInCommand() {
        let edit = LatexEditing.wrap("textbf", in: "make bold" as NSString, selection: NSRange(location: 5, length: 4))
        #expect(apply(edit, to: "make bold") == "make \\textbf{bold}")
        #expect(edit.selection == NSRange(location: 13, length: 4))
    }

    @Test func wordCountSkipsMarkup() {
        let source = #"""
        \documentclass{article}
        \usepackage{amsmath}
        \title{Ignored preamble}
        \begin{document}
        \section{Intro} Hello \textbf{brave} new world, see \ref{sec:x}. % not counted
        It's $x^2$ simple.
        \begin{equation} a = b \end{equation}
        \end{document}
        """#
        // Intro, Hello, brave, new, world, see, It's, simple
        #expect(LatexEditing.wordCount(source) == 8)
    }
}

struct ShadowBuildTests {
    @Test func mirrorsProjectWithUnsavedBuffers() throws {
        let fm = FileManager.default
        let project = fm.temporaryDirectory.appendingPathComponent("shadow-test-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: project)
            try? fm.removeItem(at: ShadowBuild.directory(for: project))
        }
        try fm.createDirectory(at: project.appendingPathComponent("chapters"), withIntermediateDirectories: true)
        let main = project.appendingPathComponent("main.tex")
        try "saved main".write(to: main, atomically: true, encoding: .utf8)
        try "saved intro".write(to: project.appendingPathComponent("chapters/intro.tex"), atomically: true, encoding: .utf8)
        try "old output".write(to: project.appendingPathComponent("main.pdf"), atomically: true, encoding: .utf8)
        try "aux".write(to: project.appendingPathComponent("main.aux"), atomically: true, encoding: .utf8)
        try "gone soon".write(to: project.appendingPathComponent("extra.sty"), atomically: true, encoding: .utf8)

        let shadowMain = try ShadowBuild.prepare(root: main, overlays: ["chapters/intro.tex": "unsaved intro"], mirror: true)
        let shadow = shadowMain.deletingLastPathComponent()
        #expect(try String(contentsOf: shadowMain, encoding: .utf8) == "saved main")
        #expect(try String(contentsOf: shadow.appendingPathComponent("chapters/intro.tex"), encoding: .utf8) == "unsaved intro")
        #expect(!fm.fileExists(atPath: shadow.appendingPathComponent("main.pdf").path))
        #expect(!fm.fileExists(atPath: shadow.appendingPathComponent("main.aux").path))
        // The real project keeps its saved text.
        #expect(try String(contentsOf: project.appendingPathComponent("chapters/intro.tex"), encoding: .utf8) == "saved intro")

        // Discarding the buffer and deleting a file both reach the mirror.
        try fm.removeItem(at: project.appendingPathComponent("extra.sty"))
        _ = try ShadowBuild.prepare(root: main, overlays: [:], mirror: true)
        #expect(try String(contentsOf: shadow.appendingPathComponent("chapters/intro.tex"), encoding: .utf8) == "saved intro")
        #expect(!fm.fileExists(atPath: shadow.appendingPathComponent("extra.sty").path))
    }
}
