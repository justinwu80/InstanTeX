import Foundation

struct CompileProblem: Identifiable {
    enum Severity: String {
        case error, warning, info
    }

    let id = UUID()
    let severity: Severity
    let file: String?
    let line: Int?
    let message: String

    private static let missingStyle = try! NSRegularExpression(
        pattern: #"\bFile\s+[`'‘"]?([^`'‘’"\r\n]+\.sty)[`'’"]?\s+not found\b"#,
        options: .caseInsensitive
    )

    var missingPackageFile: String? {
        guard severity == .error else { return nil }
        let range = NSRange(message.startIndex..., in: message)
        guard let match = Self.missingStyle.firstMatch(in: message, range: range),
              let filename = Range(match.range(at: 1), in: message) else { return nil }
        return String(message[filename])
    }

    var displayMessage: String {
        guard let missingPackageFile else { return message }
        return "Missing \(missingPackageFile). Check the project path or install the package in your TeX distribution."
    }
}

enum LatexLogParser {
    static func parse(_ log: String) -> [CompileProblem] {
        var problems: [CompileProblem] = []
        let lines = log.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        // Patterns: ./file.tex:12: message  OR  ! message
        let fileLineRegex = try! NSRegularExpression(
            pattern: #"^(?:error:\s+)?(.+?):(\d+):\s*(.+)$"#
        )
        let errorRegex = try! NSRegularExpression(pattern: #"^(?:!|error:)\s+(.+)$"#)
        let warningRegex = try! NSRegularExpression(
            pattern: #"^(?:LaTeX|Package(?:\s+[^\s:]+)?)\s+Warning:\s*(.+)$"#,
            options: [.caseInsensitive]
        )

        for line in lines {
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)

            if let m = fileLineRegex.firstMatch(in: line, range: range),
               m.numberOfRanges >= 4 {
                let file = ns.substring(with: m.range(at: 1))
                let lineNo = Int(ns.substring(with: m.range(at: 2)))
                let msg = ns.substring(with: m.range(at: 3))
                let severity: CompileProblem.Severity =
                    msg.lowercased().contains("warning") ? .warning : .error
                problems.append(CompileProblem(severity: severity, file: file, line: lineNo, message: msg))
                continue
            }

            if let m = errorRegex.firstMatch(in: line, range: range), m.numberOfRanges >= 2 {
                let msg = ns.substring(with: m.range(at: 1))
                problems.append(CompileProblem(severity: .error, file: nil, line: nil, message: msg))
                continue
            }

            if let m = warningRegex.firstMatch(in: line, range: range), m.numberOfRanges >= 2 {
                let msg = ns.substring(with: m.range(at: 1))
                problems.append(CompileProblem(severity: .warning, file: nil, line: nil, message: msg))
            }
        }

        // Deduplicate consecutive identical messages
        var unique: [CompileProblem] = []
        for p in problems {
            if unique.last?.message == p.message && unique.last?.line == p.line { continue }
            unique.append(p)
        }
        return Array(unique.prefix(200))
    }
}
