import Foundation

enum LatexBuildEngine: String {
    case pdflatex, xelatex, lualatex

    private static let directive = try! NSRegularExpression(
        pattern: #"\A(?:[ \t]*(?:%[^\r\n]*)?\r?\n)*?[ \t]*%[ \t]*![ \t]*tex[ \t]+(?:ts-)?program[ \t]*=[ \t]*(pdflatex|xelatex|lualatex)[ \t]*(?:\r?\n|$)"#,
        options: .caseInsensitive
    )

    static func requested(in source: String) -> Self? {
        let range = NSRange(source.startIndex..., in: source)
        guard let match = directive.firstMatch(in: source, range: range),
              let engineRange = Range(match.range(at: 1), in: source) else { return nil }
        return Self(rawValue: source[engineRange].lowercased())
    }

    var latexmkFlag: String {
        switch self {
        case .pdflatex: return "-pdf"
        case .xelatex: return "-xelatex"
        case .lualatex: return "-lualatex"
        }
    }
}

final class LatexmkCompiler: @unchecked Sendable {
    struct CompileResult {
        let pdfURL: URL
        let log: String
        let syncMap: SyncTeXMap?
    }

    struct CompileError: LocalizedError {
        let summary: String
        let log: String
        var errorDescription: String? { summary }
    }

    private var process: Process?
    private var activeRunID = UUID()
    private let lock = NSLock()

    func cancel() {
        lock.lock()
        activeRunID = UUID()
        let proc = process
        process = nil
        lock.unlock()
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    func compile(rootFile: URL, qos: QualityOfService = .userInitiated,
                 completion: @escaping (Result<CompileResult, Error>) -> Void) {
        cancel()

        let runID = UUID()
        lock.lock()
        activeRunID = runID
        lock.unlock()

        let workDir = rootFile.deletingLastPathComponent()
        let pdfURL = workDir.appendingPathComponent(rootFile.deletingPathExtension().lastPathComponent + ".pdf")

        let source = (try? String(contentsOf: rootFile, encoding: .utf8)) ?? ""
        let engine = LatexBuildEngine.requested(in: source)
        let input = "./" + rootFile.lastPathComponent
        let texArguments = ["-interaction=nonstopmode", "-halt-on-error", "-file-line-error", "-synctex=1", input]

        let process = Process()
        process.qualityOfService = qos
        process.currentDirectoryURL = workDir
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = TeXEnvironmentDetector.augmentedPATH()
        process.environment = env

        if let latexmk = which("latexmk") {
            process.executableURL = URL(fileURLWithPath: latexmk)
            process.arguments = [(engine ?? .pdflatex).latexmkFlag] + texArguments
        } else if let engine {
            guard let executable = which(engine.rawValue) else {
                completion(.failure(CompileError(summary: "\(engine.rawValue) was requested but could not be found.", log: "")))
                return
            }
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = texArguments
        } else if let executable = which("xelatex") ?? which("pdflatex") {
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = texArguments
        } else if let tectonic = which("tectonic") {
            process.executableURL = URL(fileURLWithPath: tectonic)
            process.arguments = ["-X", "compile", "--synctex", input]
        } else {
            completion(.failure(CompileError(
                summary: "Neither latexmk, xelatex, pdflatex, nor tectonic found in PATH",
                log: ""
            )))
            return
        }

        let output = Pipe()
        process.standardOutput = output
        process.standardError = output

        lock.lock()
        guard activeRunID == runID else {
            lock.unlock()
            return
        }
        self.process = process
        lock.unlock()

        DispatchQueue.global(qos: qos == .userInitiated ? .userInitiated : .utility).async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.activeRunID == runID else {
                self.lock.unlock()
                return
            }
            do {
                try process.run()
            } catch {
                self.process = nil
                self.lock.unlock()
                completion(.failure(error))
                return
            }
            self.lock.unlock()

            // TeX can fill the pipe on large builds, so read while the process runs.
            let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            let succeeded = process.terminationStatus == 0 && FileManager.default.fileExists(atPath: pdfURL.path)
            let syncMap = succeeded ? SyncTeXMap(pdfURL: pdfURL) : nil
            self.lock.lock()
            let stillActive = self.activeRunID == runID
            if stillActive { self.process = nil }
            self.lock.unlock()
            guard stillActive else { return }

            if succeeded {
                completion(.success(CompileResult(pdfURL: pdfURL, log: log, syncMap: syncMap)))
            } else {
                let summary = log.isEmpty ? "Compile failed" : String(log.suffix(2000))
                completion(.failure(CompileError(summary: summary, log: log)))
            }
        }
    }

    private func which(_ name: String) -> String? {
        if let appBin = Bundle.main.executableURL?.deletingLastPathComponent() {
            let bundled = appBin.appendingPathComponent(name).path
            if FileManager.default.isExecutableFile(atPath: bundled) {
                return bundled
            }
        }
        let path = TeXEnvironmentDetector.augmentedPATH()
        for bin in TeXEnvironmentDetector.texBinCandidates {
            let candidate = URL(fileURLWithPath: bin).appendingPathComponent(name).path
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        process.arguments = [name]
        process.environment = ProcessInfo.processInfo.environment.merging(["PATH": path]) { _, new in new }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let found = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (found?.isEmpty == false) ? found : nil
        } catch {
            return nil
        }
    }
}
