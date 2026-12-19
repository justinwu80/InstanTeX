import Foundation
import ImageIO
import Testing
@testable import InstanTeX

struct InstanTeXTests {
    @Test func incrementalPreviewReplacesOnlyTheRequestedRowsFromTheTop() throws {
        func png(_ rows: [UInt8]) throws -> Data {
            let provider = try #require(CGDataProvider(data: Data(rows) as CFData))
            let image = try #require(CGImage(
                width: 1, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 1,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent
            ))
            let data = NSMutableData()
            let output = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(output, image, nil)
            try #require(CGImageDestinationFinalize(output))
            return data as Data
        }

        var preview = PreviewBitmap()
        let white = try png([255, 255, 255, 255])
        let black = try png([0])
        let original = preview.render(page: 1, png: white)
        #expect(preview.render(page: 2, png: black, topRow: 1) == nil)
        #expect(preview.render(page: 1, png: black, topRow: 4) == nil)
        let updated = preview.render(page: 1, png: black, topRow: 1)
        let fullPage = try png([255, 0, 255, 255])
        let expected = preview.render(page: 1, png: fullPage)
        func pixels(_ frame: CGImage?) throws -> [UInt8] {
            let image = try #require(frame)
            let data = try #require(image.dataProvider?.data as Data?)
            return (0..<image.height).map { data[$0 * image.bytesPerRow] }
        }
        #expect(try pixels(updated) == pixels(expected))
        #expect(try pixels(original) != pixels(updated))
    }

    @Test func singleLineInsertAndDelete() {
        let old = "Hello world\nSecond line"
        let new = "Hello InstanTeX world\nSecond line"
        let change = TextChange.diff(old: old, new: new)
        #expect(!change.isFullReplace)
        #expect(change.applying(to: old) == new)
        #expect(change.startLine == 0)
        #expect(change.endLine == 0)
    }

    @Test func insertNewLineInMiddle() {
        let old = "line0\nline1\nline2"
        let new = "line0\nline1\nline1b\nline2"
        let change = TextChange.diff(old: old, new: new)
        #expect(!change.isFullReplace)
        #expect(change.applying(to: old) == new)
    }

    @Test func deleteLineInMiddle() {
        let old = "a\nb\nc"
        let new = "a\nc"
        let change = TextChange.diff(old: old, new: new)
        #expect(!change.isFullReplace)
        #expect(change.applying(to: old) == new)
    }

    @Test func unicodeSurrogatePairs() {
        let old = "Title: 🚀 test\n\\section{Intro}"
        let new = "Title: 🚀 fast test\n\\section{Intro}"
        let change = TextChange.diff(old: old, new: new)
        #expect(change.applying(to: old) == new)
    }

    @Test func largeInsertionKeepsTheUnchangedPreambleOutOfTheUpdate() {
        let preamble = "\\documentclass{article}\n\\usepackage{amsmath}\n\\begin{document}\n"
        let body = String(repeating: "Inserted text.\n", count: 700)
        let old = preamble + "Original\n\\end{document}"
        let new = preamble + body + "Original\n\\end{document}"
        let change = TextChange.diff(old: old, new: new)

        #expect(!change.isFullReplace)
        #expect(change.startLine == 3)
        #expect(change.replacement == body)
        #expect(change.applying(to: old) == new)
    }

    @Test func lineIndexHandlesInsertionsAndDeletionsAcrossLines() {
        let index = SourceLineIndex()
        let old = "Zero\n😀 one\nTwo\nThree" as NSString
        index.rebuild(old as String)
        #expect(index.start(of: 2) == 5)
        #expect(index.line(at: 12) == 3)

        let edit = old.range(of: "😀 one\nTwo")
        let replacement = "New\n\nFinal\n"
        let replacementLength = replacement.utf16.count
        let new = old.replacingCharacters(in: edit, with: replacement) as NSString
        index.update(in: new, editedRange: NSRange(location: edit.location, length: replacementLength),
                     changeInLength: replacementLength - edit.length)

        let baseline = SourceLineIndex()
        baseline.rebuild(new as String)
        for offset in 0...new.length {
            #expect(index.line(at: offset) == baseline.line(at: offset))
        }
        for line in 1...7 {
            #expect(index.start(of: line) == baseline.start(of: line))
        }
    }

    @Test func logParserExtractsErrorsAndWarnings() {
        let log = """
        ./main.tex:14: Undefined control sequence.
        ! Missing $ inserted.
        LaTeX Warning: Reference `sec:intro' on page 1 undefined on input line 20.
        """
        let problems = LatexLogParser.parse(log)
        #expect(problems.count == 3)
        #expect(problems[0].file == "./main.tex")
        #expect(problems[0].line == 14)
        #expect(problems[0].severity == .error)
        #expect(problems[1].severity == .error)
        #expect(problems[2].severity == .warning)
    }

    @Test func scratchpadWrapsSnippetOnlyWhenMissingDocumentClass() {
        let snippet = "Hello $E=mc^2$"
        let wrapped = ScratchpadHelper.compilableSource(for: snippet, allowSnippetWrap: true)
        #expect(wrapped.isWrapped)
        #expect(wrapped.source.contains("\\documentclass"))
        #expect(wrapped.source.contains(snippet))

        let fullDoc = "\\documentclass{article}\n\\begin{document}\nHi\n\\end{document}"
        let untouched = ScratchpadHelper.compilableSource(for: fullDoc, allowSnippetWrap: true)
        #expect(!untouched.isWrapped)
        #expect(untouched.source == fullDoc)
    }

    @Test func slashCommandAutocompleteMatchesAndExtractsPrefix() {
        let text = "Hello \\sec" as NSString
        let prefix = LatexCommandCompletion.tokenPrefix(in: text, cursorLocation: text.length)
        #expect(prefix?.query == "\\sec")
        #expect(prefix?.range == NSRange(location: 6, length: 4))

        let matches = LatexCommandCompletion.matches(for: "\\sec")
        #expect(matches.contains { $0.trigger == "\\section" })

        let beginMatches = LatexCommandCompletion.matches(for: "\\begin{eq")
        #expect(beginMatches.first?.trigger == "\\begin{equation}")
    }

    @Test func packageCompletionPreservesOptionsAndOtherPackageNames() throws {
        let source = #"\usepackage[colorlinks]{amsmath, hypref, xcolor}"# as NSString
        let cursor = source.range(of: "hyp").upperBound
        let token = try #require(LatexPackageCompletion.token(in: source, cursorLocation: cursor))
        let suggestion = try #require(LatexPackageCompletion.matches(for: token, localPackages: []).first)

        #expect(source.replacingCharacters(in: token.range, with: suggestion.insertText)
            == #"\usepackage[colorlinks]{amsmath, hyperref, xcolor}"#)
    }

    @Test func packageCompletionOffersLocalStylesAndClosesAnUnfinishedArgument() throws {
        let source = #"\RequirePackage{styles/my-"# as NSString
        let token = try #require(LatexPackageCompletion.token(in: source, cursorLocation: source.length))
        let suggestion = try #require(LatexPackageCompletion.matches(for: token, localPackages: ["styles/my-style"]).first)

        #expect(suggestion.insertText == "styles/my-style}")
        let comment = #"% \usepackage{hyp"# as NSString
        #expect(LatexPackageCompletion.token(in: comment, cursorLocation: comment.length) == nil)
    }

    @Test func scratchpadImportsPackagesInPreambleAndPreservesEngineDirective() throws {
        let snippet = #"""
        % !TeX program = XeLaTeX
        \usepackage[margin=2cm]{geometry}
        \usepackage{fontspec}

        Hello
        """#
        let wrapped = ScratchpadHelper.compilableSource(for: snippet, allowSnippetWrap: true)

        #expect(LatexBuildEngine.requested(in: wrapped.source) == .xelatex)
        #expect(wrapped.source.contains(#"""
        \usepackage[margin=2cm]{geometry}
        \usepackage{fontspec}

        \begin{document}
        Hello
        """#))
        #expect(!wrapped.source.contains(#"\usepackage[margin=1in]{geometry}"#))
        #expect(LatexBuildEngine.requested(in: "% Note\n\n% !TEX TS-program = lualatex\n") == .lualatex)
        #expect(LatexBuildEngine.requested(in: "Hello\n% !TeX program = xelatex") == nil)
    }

    @Test func logParserIdentifiesMissingStylesAndNamedPackageWarnings() throws {
        let log = """
        ./main.tex:7: LaTeX Error: File `styles/my-style.sty' not found.
        Package hyperref Warning: Token not allowed in a PDF string.
        """
        let problems = LatexLogParser.parse(log)
        try #require(problems.count == 2)
        #expect(problems[0].line == 7)
        #expect(problems[0].missingPackageFile == "styles/my-style.sty")
        #expect(problems[1].severity == .warning)
    }

    @Test func outlineTracksSectionsAndSkipsCommentsAndCodeListings() {
        let source = [
            #"\section{Introduction}"#,
            #"% \section{Commented out}"#,
            #"\begin{lstlisting}"#,
            #"\section{Sample code}"#,
            #"\end{lstlisting}"#,
            #"\subsection*[Short]{Setup with \texttt{code}}"#
        ].joined(separator: "\r\n")
        let headings = LatexOutline.headings(in: source)
        #expect(headings.map(\.line) == [1, 6])
        #expect(headings.last?.title == #"Setup with \texttt{code}"#)
    }

    @Test func wrappedScratchpadTranslatesEditorAndCompilerLines() throws {
        let snippet = #"""
        % Notes
        \usepackage{fontspec}

        First paragraph
        Second paragraph
        """#
        let prepared = ScratchpadHelper.compilableSource(for: snippet, allowSnippetWrap: true)
        let mapping = try #require(prepared.lineMapping)
        let outputLines = prepared.source.components(separatedBy: "\n")

        for (index, line) in snippet.components(separatedBy: "\n").enumerated() {
            let editorLine = index + 1
            let compiledLine = mapping.compiledLine(forEditorLine: editorLine)
            #expect(outputLines[compiledLine - 1] == line)
            #expect(mapping.editorLine(forCompiledLine: compiledLine) == editorLine)
        }
        #expect(mapping.editorLine(forCompiledLine: 2) == nil)
        #expect(mapping.editorLine(forCompiledLine: outputLines.count) == nil)
    }
}
