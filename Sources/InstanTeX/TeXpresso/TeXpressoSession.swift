import Darwin
import Foundation
import CoreGraphics

/// The worker sends full pages on navigation and replaces horizontal bands
/// during edits. Assemble them on the I/O queue before publishing a snapshot.
struct PreviewBitmap {
    private var canvas: CGContext?
    private var pageNumber: Int?

    mutating func render(page: Int, png: Data, topRow: Int? = nil) -> CGImage? {
        guard let provider = CGDataProvider(data: png as CFData),
              let image = CGImage(pngDataProviderSource: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        if topRow == nil {
            canvas = CGContext(data: nil, width: image.width, height: image.height,
                               bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            pageNumber = page
        }
        let offset = topRow ?? 0
        guard let canvas, page == pageNumber, image.width == canvas.width,
              offset >= 0, offset <= canvas.height - image.height else { return nil }
        canvas.draw(image, in: CGRect(x: 0, y: canvas.height - offset - image.height,
                                     width: image.width, height: image.height))
        return canvas.makeImage()
    }
}

/// Speaks the TeXpresso editor protocol over stdin/stdout using JSON mode.
final class TeXpressoSession: @unchecked Sendable {
    enum Status: Equatable {
        case running
        case stopped
        case failed(String)
    }

    enum EngineMode {
        case auto
        case texlive
        case tectonic
    }

    private(set) var isRunning = false

    var onLogUpdate: ((String, [CompileProblem]) -> Void)?
    var onStatus: ((Status) -> Void)?
    var onSyncTeXBackward: ((String, Int) -> Void)?
    var onResetSync: (() -> Void)?
    var onPreviewPage: ((LivePreviewPage) -> Void)?
    var onPreviewRange: ((Int, Bool, Int?) -> Void)?
    var onPreviewSync: ((Int, CGPoint) -> Void)?

    private var process: Process?
    private var stdinHandle: FileHandle?
    // Read and reset the decoder on the I/O queue. Published callbacks verify
    // the process on the main thread before touching the workspace.
    private var decodingProcess: Process?
    private var previewBitmaps = Array(repeating: PreviewBitmap(), count: 3)
    private var stdoutBuffer = Data()
    private var stderrTail: [String] = []
    private var logLines: [String] = []
    private var outLines: [String] = []
    private var lastPublishedLog: String?
    private let queue = DispatchQueue(label: "com.instantex.texpresso", qos: .userInitiated)
    private(set) var previewProtocolVersion = 0
    /// Pixels per PDF point for preview frames. Survives worker restarts.
    private var previewScale: Double?
    private var sentPreviewScale: Double?
    private var previewScaleDebounce: DispatchWorkItem?

    /// Workers before protocol 6 always render at 1.5 pixels per point.
    static let legacyPreviewScale: CGFloat = 1.5
    static let previewScaleRange = 0.75...6.0

    func start(binaryURL: URL, rootFile: URL, files: [(path: String, content: String)],
               engine: EngineMode = .auto, embeddedPreview: Bool = false) throws {
        stop()

        let companion = binaryURL.deletingLastPathComponent().appendingPathComponent("texpresso-xetex")
        if !FileManager.default.isExecutableFile(atPath: companion.path) {
            throw NSError(
                domain: "InstanTeX",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "texpresso-xetex not found next to \(binaryURL.lastPathComponent). Run Scripts/build-texpresso.sh."]
            )
        }

        let process = Process()
        process.executableURL = binaryURL
        var args = ["-json", "-lines", "-stream"]
        let version = embeddedPreview ? TeXpressoLocator.previewProtocolVersion(for: binaryURL) : 0
        if embeddedPreview { args.append("-instantex-preview") }
        if version >= 5 { args.append("-instantex-continuous") }
        else if version >= 4 { args.append("-instantex-rows") }
        switch engine {
        case .texlive: args.append("-texlive")
        case .tectonic: args.append("-tectonic")
        case .auto: break
        }
        args.append(rootFile.path)
        process.arguments = args
        process.currentDirectoryURL = rootFile.deletingLastPathComponent()
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = TeXEnvironmentDetector.augmentedPATH()
        process.environment = env

        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        let writer = stdin.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)

        queue.async { [weak self] in
            self?.resetDecoder(for: process)
        }

        stdout.fileHandleForReading.readabilityHandler = { [weak self, weak process] handle in
            let data = handle.availableData
            guard !data.isEmpty, let process else { return }
            self?.queue.async {
                guard let self, self.decodingProcess === process else { return }
                self.consumeStdout(data, from: process)
            }
        }

        stderr.fileHandleForReading.readabilityHandler = { [weak self, weak process] handle in
            let data = handle.availableData
            guard !data.isEmpty, let process, let text = String(data: data, encoding: .utf8) else { return }
            self?.queue.async {
                guard let self, self.decodingProcess === process else { return }
                let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
                self.stderrTail.append(contentsOf: lines)
                if self.stderrTail.count > 40 {
                    self.stderrTail.removeFirst(self.stderrTail.count - 40)
                }
            }
        }

        process.terminationHandler = { [weak self] proc in
            guard let self else { return }
            self.queue.async {
                let tail = self.stderrTail.joined(separator: "\n")
                if self.decodingProcess === proc { self.resetDecoder(for: nil) }
                DispatchQueue.main.async {
                    guard self.process === proc else { return }
                    self.isRunning = false
                    self.process = nil
                    if proc.terminationStatus != 0 {
                        let detail = tail.isEmpty ? "TeXpresso exited (\(proc.terminationStatus))" : "TeXpresso exited (\(proc.terminationStatus)): \(tail)"
                        self.onStatus?(.failed(detail))
                    } else {
                        self.onStatus?(.stopped)
                    }
                }
            }
        }

        try process.run()
        previewProtocolVersion = version
        self.process = process
        self.stdinHandle = writer
        self.isRunning = true
        onStatus?(.running)

        // Stream mode starts paused. Prime the VFS before the engine reads any inputs.
        let commands: [[Any]] = files.map { ["open", $0.path, $0.content] }
        var displayCommands: [[Any]] = embeddedPreview ? [] : [["stay-on-top", true]]
        sentPreviewScale = nil
        if version >= 6, let previewScale {
            displayCommands.append(["preview-scale", previewScale])
            sentPreviewScale = previewScale
        }
        sendBatch(commands + displayCommands + [["resume"]])
    }

    func stop() {
        previewScaleDebounce?.cancel()
        previewScaleDebounce = nil
        if let process {
            process.terminationHandler = nil
            (process.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            (process.standardError as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            if process.isRunning { process.terminate() }
        }
        stdinHandle = nil
        self.process = nil
        isRunning = false
        previewProtocolVersion = 0
        queue.async { [weak self] in self?.resetDecoder(for: nil) }
    }

    func openFile(path: String, contents: String) {
        send(["open", path, contents])
    }

    func closeFile(path: String) { send(["close", path]) }
    func rescanFiles() { send(["rescan"]) }

    func applyChanges(_ changes: [(path: String, previous: String?, content: String)]) {
        guard !changes.isEmpty else { return }
        // Compute diffs off the editor thread, in the same order as the writes.
        enqueueBatch {
            changes.map { file -> [Any] in
                guard let previous = file.previous else { return ["open", file.path, file.content] }
                let change = TextChange.diff(old: previous, new: file.content)
                if change.isFullReplace { return ["open", file.path, file.content] }
                return [
                    "change-range", file.path,
                    change.startLine, change.startColumn,
                    change.endLine, change.endColumn,
                    change.replacement
                ]
            }
        }
    }

    func setAutomaticConvergence(_ enabled: Bool) {
        send(["rerun", enabled])
    }

    func synctexForward(path: String, line: Int, advance: Bool = true) {
        guard isRunning else { return }
        if previewProtocolVersion >= 2 {
            send(["synctex-forward", path, max(line, 1), advance])
        } else if advance || previewProtocolVersion == 0 {
            send(["synctex-forward", path, max(line, 1)])
        }
    }

    func synctexBackward(page: Int, point: CGPoint) {
        guard previewProtocolVersion >= 3 else { return }
        send(["synctex-backward", page, Double(point.x), Double(point.y)])
    }

    func goToPage(_ page: Int, reveal: Bool = true) {
        if previewProtocolVersion >= 5 { send(["go-to-page", page, reveal]) }
        else { send(["go-to-page", page]) }
    }
    func previousPage() { send(["previous-page"]) }
    func nextPage() { send(["next-page"]) }
    func rerunOnce() { send(["rerun-once"]) }

    /// Ask the worker for frames at `scale` pixels per point. Resizing the
    /// window produces many requests. Only the last one after a short pause
    /// reaches the worker, because each one re-renders the nearby pages.
    func setPreviewScale(_ scale: CGFloat) {
        let range = Self.previewScaleRange
        let value = (min(max(Double(scale), range.lowerBound), range.upperBound) * 100).rounded() / 100
        previewScale = value
        previewScaleDebounce?.cancel()
        guard isRunning, previewProtocolVersion >= 6, value != sentPreviewScale else { return }
        let first = sentPreviewScale == nil
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning, let scale = self.previewScale, scale != self.sentPreviewScale else { return }
            self.sentPreviewScale = scale
            self.send(["preview-scale", scale])
        }
        previewScaleDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (first ? 0 : 0.12), execute: work)
    }

    func setTheme(background: (Double, Double, Double), foreground: (Double, Double, Double)) {
        send([
            "theme",
            [background.0, background.1, background.2],
            [foreground.0, foreground.1, foreground.2]
        ])
    }

    // MARK: - Protocol I/O

    private func send(_ command: [Any]) {
        sendBatch([command])
    }

    private func sendBatch(_ commands: [[Any]]) {
        enqueueBatch { commands }
    }

    private func enqueueBatch(_ commands: @escaping () -> [[Any]]) {
        guard let handle = stdinHandle, let process else { return }
        queue.async { [weak self] in
            do {
                var batch = Data()
                for command in commands() {
                    batch.append(try JSONSerialization.data(withJSONObject: command))
                    batch.append(0x0A)
                }
                try handle.write(contentsOf: batch)
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.process === process else { return }
                    self.onStatus?(.failed("Failed to send command: \(error.localizedDescription)"))
                }
            }
        }
    }

    private func resetDecoder(for process: Process?) {
        decodingProcess = process
        previewBitmaps = Array(repeating: PreviewBitmap(), count: 3)
        stdoutBuffer = Data()
        stderrTail = []
        logLines = []
        outLines = []
        lastPublishedLog = nil
    }

    private func publish(from process: Process, _ action: @escaping (TeXpressoSession) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.process === process else { return }
            action(self)
        }
    }

    private func consumeStdout(_ data: Data, from process: Process) {
        stdoutBuffer.append(data)
        while let range = stdoutBuffer.range(of: Data([0x0A])) {
            let lineData = stdoutBuffer.subdata(in: stdoutBuffer.startIndex..<range.lowerBound)
            stdoutBuffer.removeSubrange(stdoutBuffer.startIndex..<range.upperBound)
            guard !lineData.isEmpty,
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [Any],
                  let head = obj.first as? String else { continue }
            handleMessage(head: head, payload: obj, from: process)
        }
    }

    private func handleMessage(head: String, payload: [Any], from process: Process) {
        switch head {
        case "preview-range":
            guard payload.count == 4, let count = payload[1] as? Int, count > 0,
                  let end = payload[2] as? Int, let reveal = payload[3] as? Int else { return }
            publish(from: process) { $0.onPreviewRange?(count, end != 0, reveal > 0 ? reveal : nil) }
        case "preview-frame":
            guard payload.count == 5 || payload.count == 6, let page = payload[1] as? Int, page > 0,
                  let lines = payload[2] as? [[Int]], let top = payload[3] as? Int,
                  let encoded = payload[4] as? String, let png = Data(base64Encoded: encoded),
                  let image = previewBitmaps[page % 3].render(page: page, png: png, topRow: top < 0 ? nil : top)
            else { return }
            // Protocol 6 appends the render scale in thousandths.
            let milli = payload.count == 6 ? payload[5] as? Int : nil
            let scale = milli.map { CGFloat($0) / 1000 } ?? Self.legacyPreviewScale
            let frame = LivePreviewPage(number: page, image: image, lines: lines.compactMap(LiveTextLine.init),
                                        scale: scale)
            publish(from: process) { $0.onPreviewPage?(frame) }
        case "preview-page", "preview-rows":
            let isStrip = head == "preview-rows"
            guard payload.count == (isStrip ? 4 : 3), let page = payload[1] as? Int,
                  let encoded = payload.last as? String,
                  let data = Data(base64Encoded: encoded) else { return }
            let topRow = isStrip ? payload[2] as? Int : nil
            guard !isStrip || topRow != nil,
                  let image = previewBitmaps[0].render(page: page, png: data, topRow: topRow) else { return }
            publish(from: process) {
                $0.onPreviewPage?(LivePreviewPage(number: page, image: image, lines: [], scale: Self.legacyPreviewScale))
            }
        case "preview-sync":
            guard payload.count == 6, let page = payload[1] as? Int,
                  let x = payload[2] as? Int, let y = payload[3] as? Int,
                  let width = payload[4] as? Int, let height = payload[5] as? Int,
                  width > 0, height > 0 else { return }
            let point = CGPoint(x: CGFloat(x) / CGFloat(width), y: CGFloat(y) / CGFloat(height))
            publish(from: process) { $0.onPreviewSync?(page, point) }
        case "append-lines":
            guard payload.count >= 3, let channel = payload[1] as? String else { return }
            let lines = payload.dropFirst(2).compactMap { $0 as? String }
            if channel == "log" {
                logLines.append(contentsOf: lines)
            } else {
                outLines.append(contentsOf: lines)
            }
        case "truncate-lines":
            guard payload.count >= 3,
                  let channel = payload[1] as? String,
                  let count = payload[2] as? Int else { return }
            if channel == "log" {
                if count < logLines.count { logLines = Array(logLines.prefix(count)) }
            } else {
                if count < outLines.count { outLines = Array(outLines.prefix(count)) }
            }
        case "append":
            guard payload.count >= 3,
                  let channel = payload[1] as? String,
                  let text = payload[2] as? String else { return }
            if channel == "log" {
                logLines.append(contentsOf: text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
            } else {
                outLines.append(contentsOf: text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
            }
        case "truncate":
            guard payload.count >= 3,
                  let channel = payload[1] as? String,
                  let size = payload[2] as? Int else { return }
            // Approximate truncate by joining and cutting bytes then re-splitting
            if channel == "log" {
                var joined = logLines.joined(separator: "\n")
                let data = Data(joined.utf8)
                if size < data.count {
                    joined = String(decoding: data.prefix(size), as: UTF8.self)
                    logLines = joined.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                }
            }
        case "flush":
            let combined = (outLines + logLines).joined(separator: "\n")
            guard combined != lastPublishedLog else { return }
            lastPublishedLog = combined
            let problems = LatexLogParser.parse(combined)
            publish(from: process) { $0.onLogUpdate?(combined, problems) }
        case "synctex":
            guard payload.count >= 3,
                  let path = payload[1] as? String else { return }
            let line: Int
            if let i = payload[2] as? Int {
                line = i
            } else if let s = payload[2] as? String, let i = Int(s) {
                line = i
            } else {
                return
            }
            publish(from: process) { $0.onSyncTeXBackward?(path, line) }
        case "reset-sync":
            publish(from: process) { $0.onResetSync?() }
        case "input-file", "lookup-file":
            break
        default:
            break
        }
    }

    deinit {
        stop()
    }
}
