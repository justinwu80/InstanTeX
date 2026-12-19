import Foundation

enum LatexPackageCompletion {
    private static let common = [
        ("amsmath", "Math environments"),
        ("amssymb", "Math symbols"),
        ("amsthm", "Theorems and proofs"),
        ("babel", "Language and hyphenation"),
        ("biblatex", "Bibliographies"),
        ("booktabs", "Table rules"),
        ("cleveref", "Cross-reference formatting"),
        ("enumitem", "List formatting"),
        ("fancyhdr", "Headers and footers"),
        ("fontspec", "Fonts · XeLaTeX or LuaLaTeX"),
        ("geometry", "Page layout"),
        ("graphicx", "Images"),
        ("hyperref", "PDF links and bookmarks"),
        ("listings", "Source code listings"),
        ("longtable", "Multipage tables"),
        ("mathtools", "Math extensions"),
        ("microtype", "Typography"),
        ("pgfplots", "Plots and charts"),
        ("siunitx", "Numbers and units"),
        ("subcaption", "Subfigure and subtable captions"),
        ("tabularx", "Tables with flexible columns"),
        ("tikz", "Diagrams and graphics"),
        ("unicode-math", "Math fonts · XeLaTeX or LuaLaTeX"),
        ("xcolor", "Colors")
    ]

    private static let argument = try! NSRegularExpression(
        pattern: #"^(?:\\.|[^\\%\r\n])*?\\(?:usepackage|RequirePackage)\s*(?:\[[^\]%\r\n]*\]\s*)?\{(?:[\w./-]+\s*,\s*)*\s*([\w./-]*)$"#
    )
    private static let nameCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_./-"))

    struct Token {
        let range: NSRange
        let query: String
        let needsClosingBrace: Bool
    }

    static func token(in text: NSString, cursorLocation: Int) -> Token? {
        guard cursorLocation > 0, cursorLocation <= text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: cursorLocation, length: 0))
        let prefix = NSRange(location: line.location, length: cursorLocation - line.location)
        let source = text.substring(with: prefix)
        let sourceRange = NSRange(location: 0, length: prefix.length)
        guard let match = argument.firstMatch(in: source, range: sourceRange) else { return nil }
        let name = match.range(at: 1)
        let query = (source as NSString).substring(with: name)
        let suffix = text.substring(with: NSRange(location: cursorLocation, length: NSMaxRange(line) - cursorLocation))
        let remainingName = suffix.unicodeScalars.prefix { nameCharacters.contains($0) }
        let remainingArgument = suffix.unicodeScalars.dropFirst(remainingName.count).drop(while: {
            CharacterSet.whitespaces.contains($0)
        })
        let next = remainingArgument.first
        return Token(
            range: NSRange(location: line.location + name.location, length: name.length + String(remainingName).utf16.count),
            query: query,
            needsClosingBrace: next != "}" && next != ","
        )
    }

    static func matches(for token: Token, localPackages: [String]) -> [LatexCommandCompletion] {
        let query = token.query.lowercased()
        let local = localPackages.sorted().map { ($0, "Project package") }
        let common = common.filter { !localPackages.contains($0.0) }
        return (local + common).lazy.filter { $0.0.lowercased().hasPrefix(query) }.prefix(10).map { name, detail in
            LatexCommandCompletion(
                trigger: name,
                insertText: token.needsClosingBrace ? name + "}" : name,
                cursorOffset: name.utf16.count,
                detail: detail
            )
        }
    }
}
