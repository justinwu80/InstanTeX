import AppKit
import Foundation
import UniformTypeIdentifiers

final class WorkspaceController {
    var projectRoot: URL?
    var projectFiles: [ProjectFile] = []
    var openDocuments: [TexDocument] = []
    var activeDocumentID: UUID?
    var compileLog: String = ""
    var problems: [CompileProblem] = []
    var showProblems = false
    var showSidebar = false
    // Pausing is scoped to the current window. Every launch starts with automatic preview.
    var autoCompileEnabled = true
    var statusText = "Ready"
    var liveMode: LiveMode = .idle
    var fallbackPDFURL: URL?
    var pdfRevision: Int = 0
    var showTeXMissingAlert = false
    var texLiveAvailable = false
    var tectonicAvailable = false
    var kpsewhichAvailable = false
    var texpressoAvailable = false
    var jumpToLine: Int?
    var detectedEngineLabel: String?
    var explicitRootURL: URL?
    private(set) var embeddedLivePreview = false
    private(set) var liveDocument = LivePreviewDocument()
    private(set) var showingCompiledPDF = false

    var onChange: (() -> Void)?
    var onPreviewChange: ((Int?) -> Void)?
    var onRevealLiveLocation: ((Int, CGPoint) -> Void)?

    enum UnsavedChangesChoice {
        case save, discard, cancel
    }

    // Keep the modal UI separate so close/save behavior can be checked without dialogs.
    var confirmUnsavedChanges: (TexDocument) -> UnsavedChangesChoice = { doc in
        let alert = NSAlert()
        alert.messageText = "Save changes to \u{201c}\(doc.displayName)\u{201d}?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Don’t Save").keyEquivalent = "d"
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertThirdButtonReturn: return .discard
        default: return .cancel
        }
    }

    var chooseSaveURL: (TexDocument) -> URL? = { doc in
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "tex") ?? .plainText]
        panel.nameFieldStringValue = doc.displayName
        return panel.runModal() == .OK ? panel.url : nil
    }

    let texpresso = TeXpressoSession()
    let fallback = LatexmkCompiler()
    /// Builds the full PDF after a pause in editing, so Export has a current,
    /// fully resolved PDF and full-build errors show up early.
    let idleCompiler = LatexmkCompiler()
    var idleBuildDelay: TimeInterval = 5
    /// Low Power Mode waits longer so short pauses don't start builds.
    var lowPowerIdleBuildDelay: TimeInterval = 10
    let detector = TeXEnvironmentDetector()

    private var changeDebounce: DispatchWorkItem?
    private var autoCompileDebounce: DispatchWorkItem?
    private var nextLiveUpdate = DispatchTime.now()
    private var followDebounce: DispatchWorkItem?
    private var pendingLiveDocuments = Set<UUID>()
    private var pendingLiveSelection: (id: UUID, line: Int)?
    private var fallbackRunID: UUID?
    private var fallbackRunIsAutomatic = false
    private var pendingAutoDocumentID: UUID?
    private var automaticLiveFailures = Set<UUID>()
    private var editRevision = 0
    private var pdfEditRevision: Int?
    private var pdfRootURL: URL?
    private var didBootstrap = false
    private var lastSyncedContent: [UUID: String] = [:]
    private var previewSync: (map: SyncTeXMap, source: BuildSource)?
    private var logSource: BuildSource?
    private var liveSource: BuildSource?
    private var idleBuildWork: DispatchWorkItem?
    private var idleBuildID: UUID?
    private(set) var idleBuildPDF: (url: URL, revision: Int, root: URL)?
    private let mirrorQueue = DispatchQueue(label: "com.instantex.mirror", qos: .utility)
    private static let idleReadyStatus = "Auto Preview · PDF ready"
    private static let idleFailedStatus = "Full build failed — check Logs"

    private struct BuildSource {
        let rootURL: URL
        let scratchID: UUID?
        let lineMapping: ScratchpadHelper.LineMapping?
    }

    var canSyncPDF: Bool { previewSync != nil }

    var activeDocument: TexDocument? {
        openDocuments.first { $0.id == activeDocumentID }
    }

    var windowTitle: String {
        if let doc = activeDocument {
            let name = doc.displayName
            if doc.isTemporary {
                return "\(name) — Temporary"
            }
            return doc.isDirty ? "\(name) — Edited" : name
        }
        return "InstanTeX"
    }

    var statusNSColor: NSColor {
        switch liveMode {
        case .idle: return .systemGray
        case .starting, .compiling: return .systemOrange
        case .live: return .systemGreen
        case .fallback: return .systemBlue
        case .error: return .systemRed
        }
    }

    enum LiveMode: String {
        case idle, starting, live, compiling, fallback, error
    }

    init() {
        texpresso.onLogUpdate = { [weak self] log, problems in
            // Keep a failed full build's log visible until the next edit.
            guard let self, !self.showingCompiledPDF, self.statusText != Self.idleFailedStatus else { return }
            self.logSource = self.liveSource
            self.compileLog = log
            self.problems = problems
            self.notify()
        }
        texpresso.onStatus = { [weak self] status in
            self?.applyTeXpressoStatus(status)
        }
        texpresso.onSyncTeXBackward = { [weak self] path, line in
            self?.handleSyncTeXBackward(path: path, line: line)
        }
        texpresso.onResetSync = { [weak self] in
            self?.resyncAllOpenDocuments()
        }
        texpresso.onPreviewPage = { [weak self] page in
            guard let self, self.embeddedLivePreview else { return }
            self.liveDocument.update(page)
            if !self.showingCompiledPDF {
                self.onPreviewChange?(self.texpresso.previewProtocolVersion < 5 ? page.number : nil)
            }
        }
        texpresso.onPreviewRange = { [weak self] count, complete, reveal in
            guard let self, self.embeddedLivePreview else { return }
            self.liveDocument.updateCount(count, complete: complete)
            if !self.showingCompiledPDF { self.onPreviewChange?(reveal) }
        }
        texpresso.onPreviewSync = { [weak self] page, point in
            guard let self, !self.showingCompiledPDF, self.liveDocument.pages[page] != nil else { return }
            self.onRevealLiveLocation?(page, point)
        }
    }

    private func notify() {
        onChange?()
    }

    func bootstrapIfNeeded() {
        guard !didBootstrap else { return }
        didBootstrap = true
        refreshEnvironment()
        if openDocuments.isEmpty {
            newUntitledDocument(loadSample: false)
        } else {
            scheduleAutomaticPreview()
        }
    }

    func refreshEnvironment() {
        let env = detector.detect()
        texLiveAvailable = env.texLiveAvailable
        tectonicAvailable = env.tectonicAvailable
        kpsewhichAvailable = env.kpsewhichPath != nil
        texpressoAvailable = env.texpressoURL != nil
        detectedEngineLabel = env.summary
        TeXpressoLocator.cachedBinaryURL = env.texpressoURL
        notify()
    }

    func newUntitledDocument(loadSample: Bool = false) {
        let content: String
        if loadSample, let sample = SampleDocument.contents {
            content = sample
        } else {
            content = SampleDocument.quickScratch
        }
        let tempCount = openDocuments.filter(\.isTemporary).count
        let title = tempCount == 0 ? "Scratchpad.tex" : "Scratchpad \(tempCount + 1).tex"
        let doc = TexDocument(url: nil, customTitle: title, content: content)
        openDocuments.append(doc)
        activeDocumentID = doc.id
        notify()
        scheduleAutomaticPreview()
    }

    func openSampleDocument() {
        newUntitledDocument(loadSample: true)
    }

    func openDocument() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["tex", "sty", "cls", "bib"].map {
            UTType(filenameExtension: $0) ?? .plainText
        }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openFile(url)
    }

    func openFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        projectRoot = url
        projectFiles = ProjectScanner.scan(root: url)
        showSidebar = true
        notify()
    }

    func openFile(_ url: URL) {
        if let existing = openDocuments.first(where: { $0.url == url }) {
            setActiveDocument(existing.id)
            return
        }
        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            let doc = TexDocument(url: url, content: content)
            openDocuments.append(doc)
            activeDocumentID = doc.id
            if projectRoot == nil {
                projectRoot = url.deletingLastPathComponent()
                projectFiles = ProjectScanner.scan(root: projectRoot!)
            }
            showSidebar = true
            if let path = livePath(for: doc) {
                texpresso.openFile(path: path, contents: doc.content)
                lastSyncedContent[doc.id] = doc.content
            }
            notify()
            scheduleAutomaticPreview()
        } catch {
            statusText = "Failed to open \(url.lastPathComponent): \(error.localizedDescription)"
            liveMode = .error
            notify()
        }
    }

    func selectProjectFile(_ file: ProjectFile) {
        openFile(file.url)
    }

    func closeDocument(_ id: UUID) {
        guard confirmClosingDocuments([id]) else { return }
        if let doc = openDocuments.first(where: { $0.id == id }), let path = livePath(for: doc) {
            if path == liveSource?.rootURL.resolvingSymlinksInPath().path {
                stopLivePreview()
            } else {
                texpresso.closeFile(path: path)
            }
        }
        openDocuments.removeAll { $0.id == id }
        pendingLiveDocuments.remove(id)
        lastSyncedContent.removeValue(forKey: id)
        if activeDocumentID == id {
            activeDocumentID = openDocuments.first?.id
        }
        if openDocuments.isEmpty {
            newUntitledDocument(loadSample: false)
            return
        }
        notify()
        scheduleAutomaticPreview()
    }

    func confirmClosingAllDocuments() -> Bool {
        confirmClosingDocuments(openDocuments.map(\.id))
    }

    private func confirmClosingDocuments(_ ids: [UUID]) -> Bool {
        for id in ids {
            guard let doc = openDocuments.first(where: { $0.id == id }), doc.isDirty else { continue }
            switch confirmUnsavedChanges(doc) {
            case .save:
                guard saveDocument(id) else { return false }
            case .discard:
                // Do not discard anything yet: a later document can cancel a window close.
                continue
            case .cancel:
                return false
            }
        }
        return true
    }

    func setActiveDocument(_ id: UUID) {
        guard activeDocumentID != id else { return }
        activeDocumentID = id
        notify()
        scheduleAutomaticPreview()
        scheduleIdleBuild()
    }

    func updateActiveContent(_ text: String, selectionLine: Int?) {
        guard let idx = openDocuments.firstIndex(where: { $0.id == activeDocumentID }) else { return }
        let old = openDocuments[idx].content
        guard old != text else {
            if let line = selectionLine {
                syncLiveFromEditor(openDocuments[idx], line: line)
            }
            return
        }

        let resumingPreview = embeddedLivePreview && (showingCompiledPDF || liveMode == .error)
        let needsRefresh = !openDocuments[idx].isDirty || resumingPreview
        openDocuments[idx].content = text
        openDocuments[idx].isDirty = true
        editRevision += 1
        scheduleIdleBuild()
        if resumingPreview {
            if fallbackRunID == nil {
                liveMode = .live
                statusText = "Auto Preview"
            }
            showingCompiledPDF = false
        }
        if needsRefresh { notify() }

        let docID = openDocuments[idx].id
        if livePath(for: openDocuments[idx]) != nil {
            followDebounce?.cancel()
            pendingLiveDocuments.insert(docID)
            if let line = selectionLine { pendingLiveSelection = (docID, line) }
            if changeDebounce == nil {
                let work = DispatchWorkItem { [weak self] in self?.flushLiveChanges() }
                changeDebounce = work
                // Send isolated edits immediately and coalesce bursts without
                // postponing the last edit until typing stops.
                DispatchQueue.main.asyncAfter(deadline: nextLiveUpdate, execute: work)
            }
        } else if autoCompileEnabled {
            scheduleAutomaticPreview()
        }
    }

    @discardableResult
    func saveActiveDocument() -> Bool {
        guard let id = activeDocumentID else { return false }
        return saveDocument(id)
    }

    @discardableResult
    func saveDocument(_ id: UUID) -> Bool {
        guard let idx = openDocuments.firstIndex(where: { $0.id == id }) else { return false }
        var doc = openDocuments[idx]
        if doc.url == nil {
            guard let url = chooseSaveURL(doc) else { return false }
            doc.url = url
            doc.scratchURL = nil
            doc.customTitle = nil
        }
        guard let url = doc.url else { return false }
        do {
            try doc.content.write(to: url, atomically: true, encoding: .utf8)
            doc.isDirty = false
            openDocuments[idx] = doc
            statusText = "Saved \(url.lastPathComponent)"
            if projectRoot == nil {
                projectRoot = url.deletingLastPathComponent()
                projectFiles = ProjectScanner.scan(root: projectRoot!)
            }
            showSidebar = true
            notify()
            return true
        } catch {
            statusText = "Save failed: \(error.localizedDescription)"
            liveMode = .error
            notify()
            return false
        }
    }

    private func scheduleAutomaticPreview() {
        autoCompileDebounce?.cancel()
        pendingAutoDocumentID = nil
        guard autoCompileEnabled, texLiveAvailable, let doc = activeDocument,
              !doc.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if texpresso.isRunning {
            guard let liveSource else { return }
            let newRoot = doc.isTemporary ? doc.scratchURL : rootFileURL(for: doc)
            guard newRoot?.resolvingSymlinksInPath() != liveSource.rootURL else { return }
            stopLivePreview()
        }
        let binary = TeXpressoLocator.cachedBinaryURL
        let root = doc.isTemporary ? nil : rootFileURL(for: doc)
        let source = root.flatMap { url in openDocuments.first { $0.url == url }?.content } ?? doc.content
        let engine = LatexBuildEngine.requested(in: source)
        let preferLive = (engine == nil || engine == .xelatex) && !automaticLiveFailures.contains(doc.id)
            && (binary.map { TeXpressoLocator.supportsEmbeddedPreview($0) } ?? false)
        if preferLive {
            startLivePreview()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.autoCompileEnabled, self.activeDocumentID == doc.id,
                  !self.texpresso.isRunning else { return }
            self.runFallbackCompile(isAuto: true)
        }
        autoCompileDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func startLivePreview() {
        guard let doc = activeDocument, let binary = TeXpressoLocator.cachedBinaryURL else { return }
        let rootURL: URL
        do {
            rootURL = try prepareRootFile(for: doc).resolvingSymlinksInPath()
        } catch {
            statusText = "Couldn’t prepare document: \(error.localizedDescription)"
            liveMode = .error
            notify()
            return
        }
        autoCompileDebounce?.cancel()
        pendingAutoDocumentID = nil
        if fallbackRunIsAutomatic {
            fallback.cancel()
            fallbackRunID = nil
            fallbackRunIsAutomatic = false
        }
        liveMode = .starting
        statusText = "Starting preview…"
        notify()

        let engine: TeXpressoSession.EngineMode = kpsewhichAvailable ? .texlive : (tectonicAvailable ? .tectonic : .auto)

        do {
            embeddedLivePreview = true
            liveDocument = LivePreviewDocument()
            showingCompiledPDF = false
            liveSource = buildSource(for: doc, rootURL: rootURL)
            lastSyncedContent.removeAll()
            var files: [(path: String, content: String)] = []
            for openDoc in openDocuments {
                guard let path = livePath(for: openDoc, starting: true) else { continue }
                let prepared = ScratchpadHelper.compilableSource(for: openDoc.content, allowSnippetWrap: openDoc.isTemporary)
                files.append((path, prepared.source))
                lastSyncedContent[openDoc.id] = prepared.source
            }
            if !files.contains(where: { $0.path == rootURL.path }) {
                files.insert((rootURL.path, try String(contentsOf: rootURL, encoding: .utf8)), at: 0)
            }

            try texpresso.start(
                binaryURL: binary,
                rootFile: rootURL,
                files: files,
                engine: engine,
                embeddedPreview: embeddedLivePreview
            )
            updatePowerMode()
            scheduleIdleBuild()
        } catch {
            liveSource = nil
            embeddedLivePreview = false
            automaticLiveFailures.insert(doc.id)
            statusText = "TeXpresso failed: \(error.localizedDescription) — falling back"
            liveMode = .fallback
            notify()
            scheduleAutomaticPreview()
        }
    }

    func stopLivePreview(keepManualBuild: Bool = false) {
        changeDebounce?.cancel()
        changeDebounce = nil
        nextLiveUpdate = .now()
        followDebounce?.cancel()
        pendingLiveDocuments.removeAll()
        pendingLiveSelection = nil
        autoCompileDebounce?.cancel()
        pendingAutoDocumentID = nil
        if fallbackRunIsAutomatic || !keepManualBuild {
            fallback.cancel()
            fallbackRunID = nil
            fallbackRunIsAutomatic = false
        }
        texpresso.stop()
        cancelIdleBuild()
        liveSource = nil
        lastSyncedContent.removeAll()
        embeddedLivePreview = false
        liveDocument = LivePreviewDocument()
        if fallbackRunID == nil {
            liveMode = .idle
            statusText = autoCompileEnabled ? "Ready" : "Preview paused"
        }
        notify()
    }

    func updatePowerMode() {
        if texpresso.isRunning {
            // Reference passes run only after a pause and only when labels or
            // citations changed. Without them, \cite and \ref show ? in Low
            // Power Mode, which some Macs use all the time.
            texpresso.setAutomaticConvergence(true)
        }
    }

    func toggleAutoCompile() {
        autoCompileEnabled.toggle()
        if autoCompileEnabled {
            automaticLiveFailures.removeAll()
            scheduleAutomaticPreview()
            notify()
        } else {
            stopLivePreview(keepManualBuild: true)
        }
    }

    func previousPage() { texpresso.previousPage() }
    func nextPage() { texpresso.nextPage() }
    var canGoToLivePage: Bool { texpresso.isRunning && texpresso.previewProtocolVersion >= 2 }
    var canSyncLivePreview: Bool { texpresso.isRunning && texpresso.previewProtocolVersion >= 3 }

    func revealLiveSource(page: Int, at point: CGPoint) {
        guard canSyncLivePreview, !showingCompiledPDF, liveDocument.pages[page] != nil else { return }
        followDebounce?.cancel()
        texpresso.synctexBackward(page: page, point: point)
    }

    func goToLivePage(_ page: Int, reveal: Bool = true) {
        guard canGoToLivePage else { return }
        followDebounce?.cancel()
        texpresso.goToPage(page, reveal: reveal)
    }
    func rerunOnce() {
        flushLiveChanges()
        texpresso.rerunOnce()
    }

    func refreshLiveInputs() {
        guard texpresso.isRunning else { return }
        // An open buffer takes precedence over disk in the VFS. Refresh only
        // clean tabs so changes made in another editor can invalidate the worker.
        var refreshed = false
        for index in openDocuments.indices {
            let doc = openDocuments[index]
            guard !doc.isDirty, let url = doc.url, livePath(for: doc) != nil,
                  let saved = try? String(contentsOf: url, encoding: .utf8), saved != doc.content else { continue }
            openDocuments[index].content = saved
            pendingLiveDocuments.insert(doc.id)
            refreshed = true
        }
        if refreshed {
            editRevision += 1
            flushLiveChanges()
            notify()
        }
        texpresso.rescanFiles()
    }

    func syncLiveFromEditor(_ doc: TexDocument, line: Int, advance: Bool = false) {
        guard let path = livePath(for: doc) else { return }
        if advance {
            flushLiveChanges()
            followDebounce?.cancel()
            let compiled = liveSource?.scratchID == doc.id
                ? liveSource?.lineMapping?.compiledLine(forEditorLine: line) : nil
            texpresso.synctexForward(path: path, line: compiled ?? line)
            return
        }
        if pendingLiveDocuments.contains(doc.id) {
            pendingLiveSelection = (doc.id, line)
            return
        }
        followDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.activeDocumentID == doc.id, self.livePath(for: doc) == path else { return }
            let compiled = self.liveSource?.scratchID == doc.id
                ? self.liveSource?.lineMapping?.compiledLine(forEditorLine: line) : nil
            self.texpresso.synctexForward(path: path, line: compiled ?? line, advance: false)
        }
        followDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }

    func runFallbackCompile(isAuto: Bool = false, completion: ((URL?) -> Void)? = nil) {
        if !isAuto {
            flushLiveChanges()
            cancelIdleBuild()
            autoCompileDebounce?.cancel()
            pendingAutoDocumentID = nil
            refreshEnvironment()
        }
        guard texLiveAvailable else {
            if !isAuto {
                showTeXMissingAlert = true
                notify()
            }
            completion?(nil)
            return
        }
        guard let doc = activeDocument else {
            completion?(nil)
            return
        }
        if isAuto && doc.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            completion?(nil)
            return
        }
        if isAuto {
            guard !texpresso.isRunning else { return }
            if fallbackRunID != nil, completion == nil {
                pendingAutoDocumentID = doc.id
                return
            }
        }
        let rootURL: URL
        do {
            rootURL = try prepareRootFile(for: doc, forFullCompile: true)
        } catch {
            statusText = "Couldn’t prepare document: \(error.localizedDescription)"
            liveMode = .error
            notify()
            completion?(nil)
            return
        }
        liveMode = .compiling
        statusText = isAuto ? "Auto-compiling…" : "Compiling PDF…"
        notify()

        let source = buildSource(for: doc, rootURL: rootURL)
        let compiledRevision = editRevision
        let runID = UUID()
        fallbackRunID = runID
        fallbackRunIsAutomatic = isAuto
        fallback.compile(rootFile: rootURL) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.fallbackRunID == runID else { return }
                self.fallbackRunID = nil
                self.fallbackRunIsAutomatic = false
                let nextDocumentID = self.pendingAutoDocumentID
                self.pendingAutoDocumentID = nil
                self.logSource = source
                switch result {
                case .success(let output):
                    self.previewSync = output.syncMap.map { ($0, source) }
                    self.fallbackPDFURL = output.pdfURL
                    self.pdfRootURL = rootURL
                    self.pdfEditRevision = compiledRevision
                    self.showingCompiledPDF = !self.embeddedLivePreview || self.editRevision == compiledRevision
                    self.pdfRevision += 1
                    self.liveMode = self.texpresso.isRunning ? .live : .fallback
                    self.compileLog = output.log
                    self.problems = LatexLogParser.parse(output.log)
                    self.statusText = isAuto ? "Auto-compiled" : "Compiled \(output.pdfURL.lastPathComponent)"
                    self.notify()
                    completion?(output.pdfURL)
                case .failure(let error):
                    self.liveMode = .error
                    if let compileErr = error as? LatexmkCompiler.CompileError {
                        self.compileLog = compileErr.log.isEmpty ? compileErr.summary : compileErr.log
                        self.problems = LatexLogParser.parse(self.compileLog)
                    } else {
                        self.compileLog = error.localizedDescription
                        self.problems = LatexLogParser.parse(error.localizedDescription)
                    }
                    if let missingFile = self.problems.compactMap(\.missingPackageFile).first {
                        self.statusText = "Missing package file \(missingFile)"
                        if !isAuto { self.showProblems = true }
                    } else {
                        self.statusText = isAuto ? "Syntax issue — check Logs" : error.localizedDescription
                    }
                    self.notify()
                    completion?(nil)
                }
                if self.autoCompileEnabled, nextDocumentID != nil, nextDocumentID == self.activeDocumentID,
                   self.fallbackRunID == nil, !self.texpresso.isRunning {
                    self.runFallbackCompile(isAuto: true)
                }
            }
        }
    }

    func revealEditorLine(_ line: Int) {
        guard line > 0, activeDocument != nil else { return }
        jumpToLine = line
        notify()
    }

    private func buildSource(for doc: TexDocument, rootURL: URL) -> BuildSource {
        let mapping = doc.isTemporary
            ? ScratchpadHelper.compilableSource(for: doc.content, allowSnippetWrap: true).lineMapping
            : nil
        return BuildSource(rootURL: rootURL, scratchID: doc.isTemporary ? doc.id : nil, lineMapping: mapping)
    }

    func revealPDFSource(page: Int, pointFromTopLeft: CGPoint) {
        guard let (map, source) = previewSync else { return }
        let buildDirectory = source.rootURL.deletingLastPathComponent().resolvingSymlinksInPath()
        let sharedProject = projectRoot?.resolvingSymlinksInPath()
        for location in map.sourceLocations(page: page, pointFromTopLeft: pointFromTopLeft) {
            let url = location.url.resolvingSymlinksInPath()
            let knownFile = openDocuments.contains { $0.url?.resolvingSymlinksInPath() == url }
            let insideProject = sharedProject.map {
                (buildDirectory == $0 || buildDirectory.path.hasPrefix($0.path + "/"))
                    && url.path.hasPrefix($0.path + "/")
            } ?? false
            guard knownFile || insideProject || url.path.hasPrefix(buildDirectory.path + "/") else { continue }
            if revealSource(location.url, line: location.line, build: source) { return }
        }
    }

    func pdfLocation(editorLine: Int, nearPage page: Int) -> SyncTeXMap.PDFLocation? {
        guard let (map, source) = previewSync, let doc = activeDocument else { return nil }
        if doc.id == source.scratchID {
            let line = source.lineMapping?.compiledLine(forEditorLine: editorLine) ?? editorLine
            return map.pdfLocation(url: source.rootURL, line: line, nearPage: page)
        }
        guard let url = doc.url else { return nil }
        return map.pdfLocation(url: url, line: editorLine, nearPage: page)
    }

    func revealProblem(_ problem: CompileProblem) {
        guard let line = problem.line else { return }
        if let path = problem.file {
            let directory = logSource?.rootURL.deletingLastPathComponent() ?? projectRoot
                ?? activeDocument?.url?.deletingLastPathComponent()
            let baseURL = directory.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
            let file = URL(fileURLWithPath: path, relativeTo: baseURL).standardizedFileURL
            _ = revealSource(file, line: line, build: logSource)
        } else {
            revealEditorLine(line)
        }
    }

    private func revealSource(_ url: URL, line: Int, build: BuildSource? = nil) -> Bool {
        let file = url.resolvingSymlinksInPath().standardizedFileURL
        if let build, let scratchID = build.scratchID, file == build.rootURL.resolvingSymlinksInPath() {
            guard openDocuments.contains(where: { $0.id == scratchID }) else { return false }
            let editorLine = build.lineMapping.map { $0.editorLine(forCompiledLine: line) } ?? line
            guard let editorLine else { return false }
            activeDocumentID = scratchID
            revealEditorLine(editorLine)
            return true
        }
        if let existing = openDocuments.first(where: {
            ($0.url ?? $0.scratchURL)?.resolvingSymlinksInPath().standardizedFileURL == file
        }) {
            activeDocumentID = existing.id
        } else {
            guard ["tex", "sty", "cls", "bib"].contains(file.pathExtension.lowercased()),
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
            openFile(file)
            guard activeDocument?.url == file else { return false }
        }
        revealEditorLine(line)
        return true
    }

    func exportPDF() {
        let activeRoot = activeDocument.flatMap { $0.isTemporary ? $0.scratchURL : rootFileURL(for: $0) }
        if let idle = idleBuildPDF, idle.revision == editRevision,
           idle.root == activeRoot?.standardizedFileURL,
           FileManager.default.fileExists(atPath: idle.url.path) {
            presentExport(for: idle.url)
            return
        }
        if let pdf = fallbackPDFURL, pdfEditRevision == editRevision,
           activeRoot?.standardizedFileURL == pdfRootURL?.standardizedFileURL,
           FileManager.default.fileExists(atPath: pdf.path) {
            presentExport(for: pdf)
            return
        }
        runFallbackCompile { [weak self] pdf in
            guard let self, let pdf else { return }
            self.presentExport(for: pdf)
        }
    }

    private func presentExport(for pdf: URL) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = pdf.lastPathComponent
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: pdf, to: dest)
            statusText = "Exported \(dest.lastPathComponent)"
            notify()
        } catch {
            statusText = "Export failed: \(error.localizedDescription)"
            notify()
        }
    }

    private func ensureRootFile(for doc: TexDocument) throws -> URL {
        if let url = doc.url {
            if doc.isDirty {
                try doc.content.write(to: url, atomically: true, encoding: .utf8)
                if let idx = openDocuments.firstIndex(where: { $0.id == doc.id }) {
                    openDocuments[idx].isDirty = false
                }
            }
            return url
        }
        let url = try scratchFileURL(for: doc)
        let prepared = ScratchpadHelper.compilableSource(for: doc.content, allowSnippetWrap: true)
        try prepared.source.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func scratchFileURL(for doc: TexDocument) throws -> URL {
        if let url = doc.scratchURL { return url }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("InstanTeX", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let shortID = String(doc.id.uuidString.prefix(8)).lowercased()
        let url = dir.appendingPathComponent("scratch-\(shortID).tex")
        if let idx = openDocuments.firstIndex(where: { $0.id == doc.id }) {
            openDocuments[idx].scratchURL = url
        }
        return url
    }

    private func rootFileURL(for doc: TexDocument) -> URL? {
        guard let url = doc.url else { return nil }
        if let explicit = explicitRootURL, FileManager.default.fileExists(atPath: explicit.path) {
            return explicit
        }
        let isTeXDocument = url.pathExtension.lowercased() == "tex"
        if isTeXDocument && doc.content.contains("\\documentclass") {
            return url
        }
        let directory = url.deletingLastPathComponent()
        let siblingMain = directory.appendingPathComponent("main.tex")
        if FileManager.default.fileExists(atPath: siblingMain.path) {
            return siblingMain
        }
        if let projectRoot, url.standardizedFileURL.path.hasPrefix(projectRoot.standardizedFileURL.path + "/") {
            let texFiles = projectFiles.filter { $0.url.pathExtension.lowercased() == "tex" }
            if let main = texFiles.first(where: { $0.relativePath.caseInsensitiveCompare("main.tex") == .orderedSame }) {
                return main.url
            }
            for file in texFiles {
                let source = openDocuments.first { $0.url?.standardizedFileURL == file.url.standardizedFileURL }?.content
                    ?? (try? String(contentsOf: file.url, encoding: .utf8))
                if source?.contains("\\documentclass") == true { return file.url }
            }
        }
        return isTeXDocument ? url : nil
    }

    func localPackageNames() -> [String] {
        guard let doc = activeDocument, let root = rootFileURL(for: doc) else { return [] }
        let directory = root.deletingLastPathComponent().standardizedFileURL
        let siblings = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        )
        let files = projectFiles.map(\.url) + (siblings ?? [])
        let prefix = directory.path + "/"
        return Array(Set(files.compactMap { file in
            guard file.pathExtension == "sty",
                  file.standardizedFileURL.path.hasPrefix(prefix),
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
            return String(file.standardizedFileURL.deletingPathExtension().path.dropFirst(prefix.count))
        }))
    }

    private func prepareRootFile(for doc: TexDocument, forFullCompile: Bool = false) throws -> URL {
        if doc.isTemporary {
            return forFullCompile ? try ensureRootFile(for: doc) : try scratchFileURL(for: doc)
        }
        guard let root = rootFileURL(for: doc) else {
            throw NSError(domain: "InstanTeX", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Open the main .tex document or its project folder to compile this file."
            ])
        }
        if !forFullCompile { return root }
        if doc.url?.standardizedFileURL == root.standardizedFileURL {
            return try ensureRootFile(for: doc)
        }
        if let rootDoc = openDocuments.first(where: { $0.url?.standardizedFileURL == root.standardizedFileURL }) {
            _ = try ensureRootFile(for: rootDoc)
        }
        _ = try ensureRootFile(for: doc)
        return root
    }

    private func livePath(for doc: TexDocument, starting: Bool = false) -> String? {
        guard let source = liveSource, starting || texpresso.isRunning else { return nil }
        if doc.id == source.scratchID { return source.rootURL.path }
        guard let path = doc.url?.resolvingSymlinksInPath().path else { return nil }
        let directory = source.rootURL.deletingLastPathComponent().path
        return path.hasPrefix(directory + "/") ? path : nil
    }

    private func resyncAllOpenDocuments() {
        guard texpresso.isRunning else { return }
        lastSyncedContent.removeAll()
        var changes: [(path: String, previous: String?, content: String)] = []
        for doc in openDocuments {
            guard let path = livePath(for: doc) else { continue }
            let prepared = ScratchpadHelper.compilableSource(for: doc.content, allowSnippetWrap: doc.id == liveSource?.scratchID)
            changes.append((path, nil, prepared.source))
            lastSyncedContent[doc.id] = prepared.source
        }
        texpresso.applyChanges(changes)
    }

    private func flushLiveChanges() {
        changeDebounce?.cancel()
        changeDebounce = nil
        let ids = pendingLiveDocuments
        let selection = pendingLiveSelection
        pendingLiveDocuments.removeAll()
        pendingLiveSelection = nil
        guard texpresso.isRunning else { return }

        var changes: [(path: String, previous: String?, content: String)] = []
        for doc in openDocuments where ids.contains(doc.id) {
            guard let path = livePath(for: doc) else { continue }
            if path == liveSource?.rootURL.path,
               let engine = LatexBuildEngine.requested(in: doc.content), engine != .xelatex {
                stopLivePreview()
                scheduleAutomaticPreview()
                return
            }
            let scratch = liveSource?.scratchID == doc.id
            let prepared = ScratchpadHelper.compilableSource(for: doc.content, allowSnippetWrap: scratch)
            let previous = lastSyncedContent[doc.id]
            guard previous != prepared.source else { continue }
            changes.append((path, previous, prepared.source))
            lastSyncedContent[doc.id] = prepared.source
            if scratch, let rootURL = liveSource?.rootURL {
                liveSource = BuildSource(rootURL: rootURL, scratchID: doc.id, lineMapping: prepared.lineMapping)
            }
        }
        if !changes.isEmpty {
            let interval = ProcessInfo.processInfo.isLowPowerModeEnabled ? 0.15 : 0.065
            nextLiveUpdate = .now() + interval
            texpresso.applyChanges(changes)
        }
        if let selection, let doc = activeDocument, doc.id == selection.id {
            syncLiveFromEditor(doc, line: selection.line)
        }
    }

    // MARK: - Idle full build

    private func cancelIdleBuild() {
        idleBuildWork?.cancel()
        idleBuildWork = nil
        if idleBuildID != nil {
            idleCompiler.cancel()
            idleBuildID = nil
        }
    }

    /// Restarts the idle timer. An edit also stops a build that is already
    /// running, so it never competes with the live preview while typing.
    private func scheduleIdleBuild() {
        cancelIdleBuild()
        if liveMode == .live, statusText == Self.idleReadyStatus || statusText == Self.idleFailedStatus {
            statusText = "Auto Preview"
            notify()
        }
        guard autoCompileEnabled else { return }
        let work = DispatchWorkItem { [weak self] in self?.runIdleBuild() }
        idleBuildWork = work
        let delay = ProcessInfo.processInfo.isLowPowerModeEnabled ? lowPowerIdleBuildDelay : idleBuildDelay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func runIdleBuild() {
        idleBuildWork = nil
        // Without the live worker, automatic preview already runs full builds.
        guard autoCompileEnabled, texLiveAvailable, embeddedLivePreview, texpresso.isRunning,
              fallbackRunID == nil, idleBuildID == nil,
              let doc = activeDocument,
              !doc.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let root: URL
        let overlays: [String: String]
        let mirror: Bool
        if doc.isTemporary {
            guard let scratch = try? scratchFileURL(for: doc) else { return }
            root = scratch
            overlays = [scratch.lastPathComponent:
                            ScratchpadHelper.compilableSource(for: doc.content, allowSnippetWrap: true).source]
            mirror = false
        } else {
            guard let main = rootFileURL(for: doc) else { return }
            root = main
            let directory = main.deletingLastPathComponent().standardizedFileURL.path + "/"
            let unsaved = openDocuments.compactMap { open -> (String, String)? in
                guard open.isDirty, let path = open.url?.standardizedFileURL.path,
                      path.hasPrefix(directory) else { return nil }
                return (String(path.dropFirst(directory.count)), open.content)
            }
            overlays = Dictionary(unsaved, uniquingKeysWith: { first, _ in first })
            mirror = true
        }
        let revision = editRevision
        if let idle = idleBuildPDF, idle.revision == revision, idle.root == root.standardizedFileURL { return }

        let id = UUID()
        idleBuildID = id
        let source = buildSource(for: doc, rootURL: root)
        mirrorQueue.async { [weak self] in
            let mirrored = Result { try ShadowBuild.prepare(root: root, overlays: overlays, mirror: mirror) }
            DispatchQueue.main.async {
                guard let self, self.idleBuildID == id else { return }
                guard case .success(let shadowRoot) = mirrored, self.editRevision == revision else {
                    self.idleBuildID = nil
                    return
                }
                self.idleCompiler.compile(rootFile: shadowRoot, qos: .utility) { [weak self] result in
                    DispatchQueue.main.async {
                        self?.finishIdleBuild(id: id, revision: revision, root: root, source: source, result: result)
                    }
                }
            }
        }
    }

    private func finishIdleBuild(id: UUID, revision: Int, root: URL, source: BuildSource,
                                 result: Result<LatexmkCompiler.CompileResult, Error>) {
        guard idleBuildID == id else { return }
        idleBuildID = nil
        guard editRevision == revision, embeddedLivePreview else { return }
        switch result {
        case .success(let output):
            idleBuildPDF = (output.pdfURL, revision, root.standardizedFileURL)
            if liveMode == .live {
                statusText = Self.idleReadyStatus
                notify()
            }
        case .failure(let error):
            var log = (error as? LatexmkCompiler.CompileError)?.log ?? error.localizedDescription
            if log.isEmpty { log = error.localizedDescription }
            // Point paths in the log at the real project, not the mirror.
            let realDirectory = root.deletingLastPathComponent().standardizedFileURL
            log = log.replacingOccurrences(of: ShadowBuild.directory(for: realDirectory).path, with: realDirectory.path)
            compileLog = log
            problems = LatexLogParser.parse(log)
            logSource = source
            if liveMode == .live { statusText = Self.idleFailedStatus }
            notify()
        }
    }

    private func applyTeXpressoStatus(_ status: TeXpressoSession.Status) {
        switch status {
        case .running:
            liveMode = .live
            statusText = "Auto Preview"
        case .stopped:
            if liveMode == .live || liveMode == .starting {
                liveMode = .idle
                statusText = "TeXpresso stopped"
            }
        case .failed(let message):
            liveMode = .error
            statusText = message
            if !texpresso.isRunning {
                if let id = activeDocumentID { automaticLiveFailures.insert(id) }
                embeddedLivePreview = false
                scheduleAutomaticPreview()
            }
        }
        notify()
    }

    private func handleSyncTeXBackward(path: String, line: Int) {
        let directory = liveSource?.rootURL.deletingLastPathComponent()
        let url = URL(fileURLWithPath: path, relativeTo: directory).standardizedFileURL
        _ = revealSource(url, line: line, build: liveSource)
    }
}
