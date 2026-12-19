import Foundation

enum TeXpressoLocator {
    static var cachedBinaryURL: URL?

    static func supportsEmbeddedPreview(_ binary: URL) -> Bool {
        previewProtocolVersion(for: binary) > 0
    }

    static func previewProtocolVersion(for binary: URL) -> Int {
        let marker = binary.deletingLastPathComponent().appendingPathComponent("texpresso.preview")
        let value = try? String(contentsOf: marker, encoding: .utf8)
        return value.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
    }

    static func findBinary() -> URL? {
        if let cached = cachedBinaryURL, FileManager.default.isExecutableFile(atPath: cached.path) {
            return cached
        }

        var candidates: [URL] = []

        // Bundled next to the app / executable
        if let exec = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(exec.appendingPathComponent("texpresso"))
            candidates.append(exec.appendingPathComponent("texpresso/texpresso"))
        }
        if let resource = Bundle.main.resourceURL {
            candidates.append(resource.appendingPathComponent("texpresso"))
            candidates.append(resource.appendingPathComponent("Vendor/texpresso/texpresso"))
        }

        // Dev locations relative to cwd / repo
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        candidates += [
            cwd.appendingPathComponent("Vendor/texpresso/build/texpresso"),
            cwd.appendingPathComponent("build/texpresso"),
            cwd.appendingPathComponent(".build/texpresso/texpresso")
        ]

        // Repo-relative from source file during development
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        candidates.append(sourceRoot.appendingPathComponent("Vendor/texpresso/build/texpresso"))

        // Homebrew / user install
        candidates += [
            URL(fileURLWithPath: "/opt/homebrew/bin/texpresso"),
            URL(fileURLWithPath: "/usr/local/bin/texpresso"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/bin/texpresso")
        ]

        // PATH lookup
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for dir in path.split(separator: ":") {
                candidates.append(URL(fileURLWithPath: String(dir)).appendingPathComponent("texpresso"))
            }
        }

        for url in candidates {
            if FileManager.default.isExecutableFile(atPath: url.path) {
                cachedBinaryURL = url
                return url
            }
        }
        return nil
    }
}

struct TeXEnvironment {
    let texLiveAvailable: Bool
    let tectonicAvailable: Bool
    let latexmkAvailable: Bool
    let texpressoURL: URL?
    let kpsewhichPath: String?

    var summary: String {
        var parts: [String] = []
        if texLiveAvailable { parts.append("TeX Live") }
        if tectonicAvailable { parts.append("Tectonic") }
        if texpressoURL != nil { parts.append("TeXpresso") }
        if latexmkAvailable { parts.append("latexmk") }
        return parts.isEmpty ? "No TeX tools found" : parts.joined(separator: " · ")
    }
}

struct TeXEnvironmentDetector {
    static let texBinCandidates = [
        "/Library/TeX/texbin",
        "/opt/homebrew/bin",
        "/usr/local/bin",
        NSHomeDirectory() + "/Library/TinyTeX/bin/universal-darwin",
        "/usr/local/texlive/2026/bin/universal-darwin",
        "/usr/local/texlive/2025/bin/universal-darwin",
        "/usr/local/texlive/2024/bin/universal-darwin",
        "/usr/local/texlive/2023/bin/universal-darwin"
    ]

    /// Ensure TeX binaries (and any bundled engine like tectonic) are findable even when launched outside a login shell.
    static func augmentedPATH() -> String {
        var parts = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        for bin in texBinCandidates where FileManager.default.fileExists(atPath: bin) {
            if !parts.contains(bin) {
                parts.insert(bin, at: 0)
            }
        }
        if let appBin = Bundle.main.executableURL?.deletingLastPathComponent().path,
           !parts.contains(appBin) {
            parts.insert(appBin, at: 0)
        }
        return parts.joined(separator: ":")
    }

    func detect() -> TeXEnvironment {
        let path = Self.augmentedPATH()
        let kpse = which("kpsewhich", path: path)
        let latexmk = which("latexmk", path: path) != nil
        let tectonic = which("tectonic", path: path) != nil
        let texpresso = TeXpressoLocator.findBinary()
        return TeXEnvironment(
            texLiveAvailable: kpse != nil || tectonic,
            tectonicAvailable: tectonic,
            latexmkAvailable: latexmk,
            texpressoURL: texpresso,
            kpsewhichPath: kpse
        )
    }

    private func which(_ name: String, path: String) -> String? {
        if let appBin = Bundle.main.executableURL?.deletingLastPathComponent() {
            let bundled = appBin.appendingPathComponent(name).path
            if FileManager.default.isExecutableFile(atPath: bundled) {
                return bundled
            }
        }
        // Direct check in known bins first
        for bin in Self.texBinCandidates {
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
