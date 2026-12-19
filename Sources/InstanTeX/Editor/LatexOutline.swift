import Foundation

enum LatexOutline {
    struct Heading: Equatable {
        let title: String
        let command: String
        let line: Int
    }

    private static let heading = try! NSRegularExpression(
        pattern: #"^[ \t]*\\(part|chapter|section|subsection|subsubsection|paragraph)\*?[ \t]*(?:\[[^\]]*\][ \t]*)?\{((?:\\.|[^{}%\\]|\{[^{}%]*\})+)\}"#
    )
    private static let literalEnvironment = try! NSRegularExpression(
        pattern: #"^[ \t]*\\(begin|end)\{(verbatim\*?|lstlisting|minted)\}"#
    )

    static func headings(in source: String) -> [Heading] {
        var literal: String?
        return source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated().compactMap { index, line in
            let text = String(line)
            let ns = text as NSString
            let range = NSRange(location: 0, length: ns.length)
            if let match = literalEnvironment.firstMatch(in: text, range: range) {
                let environment = ns.substring(with: match.range(at: 2))
                if literal == nil && ns.substring(with: match.range(at: 1)) == "begin" {
                    literal = environment
                } else if literal == environment && ns.substring(with: match.range(at: 1)) == "end" {
                    literal = nil
                }
                return nil
            }
            guard literal == nil, let match = heading.firstMatch(in: text, range: range) else { return nil }
            return Heading(title: ns.substring(with: match.range(at: 2)),
                           command: ns.substring(with: match.range(at: 1)), line: index + 1)
        }
    }
}
