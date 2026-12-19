import Foundation
import Testing
@testable import InstanTeX

@MainActor
struct DocumentLifecycleTests {
    private func workspace(with documents: [TexDocument]) -> WorkspaceController {
        let workspace = WorkspaceController()
        workspace.autoCompileEnabled = false
        workspace.openDocuments = documents
        workspace.activeDocumentID = documents.first?.id
        return workspace
    }

    @Test func cancelKeepsEditedScratchpadOpen() {
        let doc = TexDocument(url: nil, content: "Unsaved equation", isDirty: true)
        let workspace = workspace(with: [doc])
        workspace.confirmUnsavedChanges = { prompted in
            #expect(prompted.id == doc.id)
            return .cancel
        }

        workspace.closeDocument(doc.id)

        #expect(workspace.openDocuments == [doc])
        #expect(workspace.activeDocumentID == doc.id)
    }

    @Test func uneditedStarterClosesWithoutPrompt() {
        let doc = TexDocument(url: nil, content: SampleDocument.quickScratch)
        let workspace = workspace(with: [doc])
        workspace.confirmUnsavedChanges = { _ in
            Issue.record("An unedited starter should not prompt to save")
            return .cancel
        }

        workspace.closeDocument(doc.id)

        #expect(workspace.openDocuments.count == 1)
        #expect(workspace.activeDocumentID != doc.id)
        #expect(workspace.activeDocument?.isDirty == false)
    }

    @Test func discardClosesOnlyRequestedTab() {
        let first = TexDocument(url: nil, content: "First", isDirty: true)
        let second = TexDocument(url: nil, content: "Second", isDirty: true)
        let workspace = workspace(with: [first, second])
        workspace.confirmUnsavedChanges = { _ in .discard }

        workspace.closeDocument(second.id)

        #expect(workspace.openDocuments == [first])
        #expect(workspace.activeDocumentID == first.id)
    }

    @Test func cancellingSavePanelCancelsClose() {
        let doc = TexDocument(url: nil, content: "Keep me", isDirty: true)
        let workspace = workspace(with: [doc])
        workspace.confirmUnsavedChanges = { _ in .save }
        workspace.chooseSaveURL = { _ in nil }

        workspace.closeDocument(doc.id)

        #expect(workspace.openDocuments == [doc])
    }

    @Test func cancellingWindowClosePreservesEarlierDiscardChoices() {
        let first = TexDocument(url: nil, content: "First", isDirty: true)
        let second = TexDocument(url: nil, content: "Second", isDirty: true)
        let workspace = workspace(with: [first, second])
        var promptedIDs: [UUID] = []
        workspace.confirmUnsavedChanges = { doc in
            promptedIDs.append(doc.id)
            return doc.id == first.id ? .discard : .cancel
        }

        #expect(!workspace.confirmClosingAllDocuments())
        #expect(promptedIDs == [first.id, second.id])
        #expect(workspace.openDocuments == [first, second])
    }

    @Test func savingInactiveTabWritesItsOwnContent() throws {
        try withTestDirectory { directory in
            let first = TexDocument(url: nil, content: "Active text", isDirty: true)
            let second = TexDocument(url: nil, content: "Inactive text", isDirty: true)
            let workspace = workspace(with: [first, second])
            let destination = directory.appendingPathComponent("saved.tex")
            workspace.confirmUnsavedChanges = { _ in .save }
            workspace.chooseSaveURL = { doc in
                #expect(doc.id == second.id)
                return destination
            }

            workspace.closeDocument(second.id)

            let savedContent = try String(contentsOf: destination, encoding: .utf8)
            #expect(savedContent == second.content)
            #expect(workspace.openDocuments == [first])
            #expect(workspace.activeDocumentID == first.id)
        }
    }

    @Test func failedSaveKeepsDocumentDirtyAndOpen() throws {
        try withTestDirectory { directory in
            let doc = TexDocument(url: nil, content: "Keep me", isDirty: true)
            let workspace = workspace(with: [doc])
            workspace.confirmUnsavedChanges = { _ in .save }
            workspace.chooseSaveURL = { _ in directory.appendingPathComponent("missing/file.tex") }

            workspace.closeDocument(doc.id)

            #expect(workspace.openDocuments == [doc])
            #expect(workspace.liveMode == .error)
            #expect(workspace.statusText.hasPrefix("Save failed:"))
        }
    }

    @Test func saveAllWritesEachDocumentBeforeAllowingQuit() throws {
        try withTestDirectory { directory in
            let firstURL = directory.appendingPathComponent("first.tex")
            let secondURL = directory.appendingPathComponent("second.tex")
            let first = TexDocument(url: firstURL, content: "First", isDirty: true)
            let second = TexDocument(url: secondURL, content: "Second", isDirty: true)
            let workspace = workspace(with: [first, second])
            workspace.confirmUnsavedChanges = { _ in .save }

            #expect(workspace.confirmClosingAllDocuments())
            #expect(workspace.openDocuments.allSatisfy { !$0.isDirty })
            let savedFirst = try String(contentsOf: firstURL, encoding: .utf8)
            let savedSecond = try String(contentsOf: secondURL, encoding: .utf8)
            #expect(savedFirst == first.content)
            #expect(savedSecond == second.content)
        }
    }

    @Test func compilePreparationFailurePreservesUnsavedChanges() throws {
        try withTestDirectory { directory in
            let doc = TexDocument(
                url: directory.appendingPathComponent("missing/main.tex"),
                content: "\\documentclass{article}\nUnsaved changes",
                isDirty: true
            )
            let workspace = workspace(with: [doc])
            workspace.texLiveAvailable = true
            var completed = false

            workspace.runFallbackCompile(isAuto: true) { result in
                completed = true
                #expect(result == nil)
            }

            #expect(completed)
            #expect(workspace.openDocuments == [doc])
            #expect(workspace.liveMode == .error)
            #expect(workspace.statusText.hasPrefix("Couldn’t prepare document:"))
        }
    }

    @Test func localPackageNamesAreRelativeToTheMainDocument() throws {
        try withTestDirectory { directory in
            let styles = directory.appendingPathComponent("styles", isDirectory: true)
            try FileManager.default.createDirectory(at: styles, withIntermediateDirectories: true)
            let style = styles.appendingPathComponent("my-style.sty")
            let main = directory.appendingPathComponent("main.tex")
            try #"\ProvidesPackage{my-style}"#.write(to: style, atomically: true, encoding: .utf8)
            try #"\documentclass{article}"#.write(to: main, atomically: true, encoding: .utf8)
            let workspace = workspace(with: [TexDocument(url: style, content: "")])
            workspace.projectRoot = directory
            workspace.projectFiles = ProjectScanner.scan(root: directory)

            #expect(workspace.localPackageNames() == ["styles/my-style"])
        }
    }

    @Test func problemNavigationOpensTheReportedFileBeforeJumping() throws {
        try withTestDirectory { directory in
            let main = directory.appendingPathComponent("main.tex")
            let included = directory.appendingPathComponent("chapter.tex")
            try "Included text\n".write(to: included, atomically: true, encoding: .utf8)
            let workspace = workspace(with: [TexDocument(url: main, content: "")])
            workspace.projectRoot = directory
            workspace.revealProblem(CompileProblem(severity: .error, file: "./chapter.tex", line: 7, message: "An error"))

            #expect(workspace.activeDocument?.url?.standardizedFileURL == included.standardizedFileURL)
            #expect(workspace.jumpToLine == 7)
        }
    }

    // Keep all test fixtures inside the repository.
    private func withTestDirectory(_ body: (URL) throws -> Void) throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appendingPathComponent(".build/lifecycle-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}
