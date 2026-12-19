import Foundation

struct TexDocument: Identifiable, Equatable {
    let id: UUID
    var url: URL?
    var scratchURL: URL?
    var customTitle: String?
    var content: String
    var isDirty: Bool

    init(
        id: UUID = UUID(),
        url: URL?,
        scratchURL: URL? = nil,
        customTitle: String? = nil,
        content: String,
        isDirty: Bool = false
    ) {
        self.id = id
        self.url = url
        self.scratchURL = scratchURL
        self.customTitle = customTitle
        self.content = content
        self.isDirty = isDirty
    }

    var isTemporary: Bool {
        url == nil
    }

    var displayName: String {
        url?.lastPathComponent ?? customTitle ?? "Scratchpad.tex"
    }

    var vfsPath: String {
        (url ?? scratchURL)?.path ?? displayName
    }
}

enum ScratchpadHelper {
    struct PreparedSource {
        let source: String
        let lineMapping: LineMapping?
        var isWrapped: Bool { lineMapping != nil }
    }

    struct LineMapping {
        let firstPackageLine: Int
        let firstBodyLine: Int
        let editorLineCount: Int
        let preambleLinesAdded: Int
        let bodyLinesAdded: Int

        func compiledLine(forEditorLine line: Int) -> Int {
            if line < firstPackageLine { return line }
            return line + (line < firstBodyLine ? preambleLinesAdded : bodyLinesAdded)
        }

        func editorLine(forCompiledLine line: Int) -> Int? {
            if line < firstPackageLine { return line }
            let packageLine = line - preambleLinesAdded
            if packageLine >= firstPackageLine && packageLine < firstBodyLine { return packageLine }
            let bodyLine = line - bodyLinesAdded
            return bodyLine >= firstBodyLine && bodyLine <= editorLineCount ? bodyLine : nil
        }
    }

    private static let preambleLine = try! NSRegularExpression(
        pattern: #"[ \t]*(?:%[^\r\n]*|\\usepackage\s*(?:\[[^\]]*\]\s*)?\{([\w./,\s-]+)\}[ \t]*(?:%[^\r\n]*)?)?(?:\r?\n|$)"#
    )

    /// Returns LaTeX source ready to compile. If a temporary scratchpad omits `\documentclass`,
    /// wraps the snippet in a minimal `article` preamble so users can type quick LaTeX directly.
    static func compilableSource(for content: String, allowSnippetWrap: Bool) -> PreparedSource {
        guard allowSnippetWrap, !content.contains("\\documentclass") else {
            return PreparedSource(source: content, lineMapping: nil)
        }
        let text = content as NSString
        var offset = 0
        var header = ""
        var packageLines = ""
        var imported = Set<String>()
        while offset < text.length {
            let remaining = NSRange(location: offset, length: text.length - offset)
            guard let match = preambleLine.firstMatch(in: content, options: .anchored, range: remaining),
                  match.range.length > 0 else { break }
            let packages = match.range(at: 1)
            if packages.location != NSNotFound {
                imported.formUnion(text.substring(with: packages).split(separator: ",").map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                })
            }
            let line = text.substring(with: match.range)
            if imported.isEmpty {
                header += line
            } else {
                packageLines += line
            }
            offset = NSMaxRange(match.range)
        }

        var preamble = header
        if !preamble.isEmpty && preamble.utf8.last != 10 { preamble += "\n" }
        let headerLineCount = lineBreakCount(preamble)
        preamble += "\\documentclass[11pt]{article}\n"
        for package in ["amsmath", "amssymb"] where !imported.contains(package) {
            preamble += "\\usepackage{\(package)}\n"
        }
        if !imported.contains("geometry") {
            preamble += "\\usepackage[margin=1in]{geometry}\n"
        }
        let preambleLinesAdded = lineBreakCount(preamble) - headerLineCount
        preamble += packageLines
        if preamble.utf8.last != 10 { preamble += "\n" }
        preamble += "\\begin{document}\n"
        let consumed = text.substring(to: offset)
        let consumedLastLine = !consumed.isEmpty && consumed.utf8.last != 10
        let firstBodyLine = lineBreakCount(consumed) + (consumedLastLine ? 2 : 1)
        let mapping = LineMapping(
            firstPackageLine: headerLineCount + 1,
            firstBodyLine: firstBodyLine,
            editorLineCount: lineBreakCount(content) + 1,
            preambleLinesAdded: preambleLinesAdded,
            bodyLinesAdded: lineBreakCount(preamble) + 1 - firstBodyLine
        )
        return PreparedSource(
            source: preamble + text.substring(from: offset) + "\n\\end{document}",
            lineMapping: mapping
        )
    }

    private static func lineBreakCount(_ text: String) -> Int {
        text.utf8.lazy.filter { $0 == 10 }.count
    }
}

struct ProjectFile: Identifiable, Hashable {
    let id: UUID
    let url: URL
    let relativePath: String

    init(url: URL, relativePath: String) {
        self.id = UUID()
        self.url = url
        self.relativePath = relativePath
    }

    var name: String { url.lastPathComponent }
}

enum ProjectScanner {
    static func scan(root: URL) -> [ProjectFile] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var files: [ProjectFile] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name.hasSuffix(".tex") || name.hasSuffix(".bib") || name.hasSuffix(".sty") || name.hasSuffix(".cls") {
                let rel = url.path.replacingOccurrences(of: root.path + "/", with: "")
                files.append(ProjectFile(url: url, relativePath: rel))
            }
        }
        return files.sorted { $0.relativePath.localizedCaseInsensitiveCompare($1.relativePath) == .orderedAscending }
    }
}

enum SampleDocument {
    /// Clean minimal starter for temporary scratchpad tabs.
    static var quickScratch: String {
        """
        \\documentclass[11pt]{article}
        \\usepackage{amsmath,amssymb}
        \\usepackage[margin=1in]{geometry}

        \\begin{document}

        \\section*{Scratchpad}
        Start typing \\LaTeX{} right here---no file needed.
        \\[
          \\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}
        \\]

        \\end{document}
        """
    }

    /// Embedded sample — never touches Bundle.module (asserts when SPM bundle is missing from .app).
    static var blank: String {
        """
        \\documentclass[11pt]{article}
        \\usepackage{amsmath,amssymb}
        \\usepackage{geometry}
        \\geometry{margin=1in}

        \\title{InstanTeX Live Preview}
        \\author{Incremental \\LaTeX}
        \\date{\\today}

        \\begin{document}
        \\maketitle

        \\section{Welcome}
        InstanTeX drives \\textbf{TeXpresso} so only the invalidated region of your document is re-rendered as you type---much faster than a full Overleaf compile cycle.

        \\section{Try editing}
        Change this sentence and watch the preview update. Then tweak the equation:
        \\[
          \\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}
        \\]

        \\subsection{A short list}
        \\begin{itemize}
          \\item Live incremental rendering via TeXpresso
          \\item Full \\texttt{latexmk} fallback for PDF export
          \\item SyncTeX between editor and preview
        \\end{itemize}

        \\section{Next steps}
        Start writing to see the preview update automatically.

        \\end{document}
        """
    }

    static var contents: String? {
        // Prefer files we control; never use Bundle.module (fatal if resource bundle absent).
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("Samples/sample.tex"))
            candidates.append(res.appendingPathComponent("sample.tex"))
        }
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(exe.appendingPathComponent("../Resources/Samples/sample.tex"))
        }
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Samples/sample.tex")
        )
        for url in candidates {
            if let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
                return text
            }
        }
        return blank
    }
}
