import Testing
import Foundation
@testable import Sync

/// A statement printing two accounts' own numbers (decision 11) files into the first and is copied
/// into the other, one ⌘Z for both; a "file once" preference, at the narrowest scope that applies,
/// stops the copy.
@MainActor
@Suite struct FilingSeveralAccountsTests {

    private nonisolated static let page = """
        Fairmont Investments INVESTMENT REPORT
        Statement Period: March 1, 2026 through March 31, 2026
        Brokerage Account Number: Z26-221746
        Roth IRA Account Number: 228-235442
        """

    private func fixture(_ prefix: String) throws -> (root: URL, docs: URL, inbox: URL, file: URL, m: FileSyncManager,
                                                       trash: ScratchTrash) {
        let root = try makeCanonicalTempRoot(prefix: prefix)
        let docs = root.appendingPathComponent("Docs")
        for (i, month) in ["Jan", "Feb", "Mar", "Apr", "May", "Jun"].enumerated() {
            for acct in ["Brokerage 1746", "Roth IRA 5442"] {
                try writeBytes(docs.appendingPathComponent(String(format: "Investments/Fairmont/\(acct)/2025/%02d. %@ 2025.pdf", i + 1, month)),
                               Data(repeating: UInt8(i), count: 64 + acct.count))
            }
        }
        let inbox = root.appendingPathComponent("Inbox")
        let file = inbox.appendingPathComponent("Fairmont/03. Mar 2026.pdf")
        try writeBytes(file, Data(repeating: 0x5A, count: 80))
        let trash = ScratchTrash(in: root)
        let m = FileSyncManager(fileManager: trash, defaults: ScratchDefaults("FilingSeveralAccountsTests.1"))
        m.filingContentExtractor = { _ in [] }
        m.filingTokensFromText = { _ in [] }
        m.filingSnippetExtractor = { $0 == file.path ? Self.page : nil }
        m.setFilingScansSubfolders(true, for: inbox.path)
        return (root, docs, inbox, file, m, trash)
    }

    @Test func aStatementNamingTwoAccountsIsFiledInTheFirstAndCopiedToTheOther() async throws {
        let f = try fixture("Copy")
        defer { try? FileManager.default.removeItem(at: f.root) }
        let undo = UndoManager()
        // Only the explicit group makes one step of it.
        undo.groupsByEvent = false
        f.m.undoManager = undo
        await f.m.findFilingSuggestions(folder: f.inbox, providerRoot: f.docs)
        let card = try #require(f.m.filingSuggestions.first { $0.filePath == f.file.path })
        let best = try #require(card.best)
        #expect(best.path == f.docs.path + "/Investments/Fairmont/Brokerage 1746/2026", "\(best.path)")
        #expect(best.confidence == .high)
        #expect(best.alsoCopiesTo.map(\.path) == [f.docs.path + "/Investments/Fairmont/Roth IRA 5442/2026"])
        #expect(await f.m.applyFilingSuggestion(card, to: best) == .moved)
        let main = f.docs.path + "/Investments/Fairmont/Brokerage 1746/2026/03. Mar 2026.pdf"
        let copy = f.docs.path + "/Investments/Fairmont/Roth IRA 5442/2026/03. Mar 2026.pdf"
        #expect(FileManager.default.fileExists(atPath: main) && FileManager.default.fileExists(atPath: copy))
        #expect(f.m.ignoredDuplicateKeys.contains([main, copy].sorted().joined(separator: "\n")), "copies on purpose")
        undo.undo()
        await waitUntil("the file is back and the copy gone", timeout: 10) {
            FileManager.default.fileExists(atPath: f.file.path) && !FileManager.default.fileExists(atPath: copy)
        }
        #expect(FileManager.default.fileExists(atPath: f.file.path), "one ⌘Z moves it back")
        #expect(!FileManager.default.fileExists(atPath: copy), "and takes the copy away")
        #expect(f.trash.names == ["03. Mar 2026.pdf"], "to the test's Trash, not his")
    }

    @Test func fileOnceAtTheNarrowestScopeStopsTheCopy() async throws {
        let f = try fixture("Once")
        defer { try? FileManager.default.removeItem(at: f.root) }
        f.m.setFilingPreference(FilingPreference(scope: .institution("fairmont"), copies: false, label: "Fairmont"))
        await f.m.findFilingSuggestions(folder: f.inbox, providerRoot: f.docs)
        var best = try #require(f.m.filingSuggestions.first { $0.filePath == f.file.path }?.best)
        #expect(best.alsoCopiesTo.count == 1, "the card knows every account the page names")
        #expect(f.m.copiesToMake(best).isEmpty, "a bank-level file once makes none")
        // An account-level "copy" beats the bank-level "file once".
        f.m.setFilingPreference(FilingPreference(scope: .account(institution: "fairmont", ending: "5442"), copies: true,
                                                 label: "Fairmont ••5442"))
        await f.m.findFilingSuggestions(folder: f.inbox, providerRoot: f.docs)
        best = try #require(f.m.filingSuggestions.first { $0.filePath == f.file.path }?.best)
        #expect(f.m.copiesToMake(best).count == 1)
        // Removing it applies to the card already open, no rescan.
        f.m.removeFilingPreference(id: try #require(f.m.filingPreferences.first { $0.copies }).id)
        #expect(f.m.copiesToMake(best).isEmpty, "the bank-level file once applies again")
        // File Once Here, just this time.
        let card = try #require(f.m.filingSuggestions.first { $0.filePath == f.file.path })
        #expect(await f.m.applyFilingSuggestion(card, to: best, fileOnce: true) == .moved)
        #expect(FileManager.default.fileExists(atPath: f.docs.path + "/Investments/Fairmont/Brokerage 1746/2026/03. Mar 2026.pdf"))
        #expect(!FileManager.default.fileExists(atPath: f.docs.path + "/Investments/Fairmont/Roth IRA 5442/2026"))
    }

    @Test func oneNumberAtTwoAccountsIsStillAmbiguous() {
        func file(_ p: String) -> FileNode { FileNode(id: "/D/" + p, name: (p as NSString).lastPathComponent, isDirectory: false, fileSize: 9000) }
        func dir(_ p: String, _ c: [FileNode]) -> FileNode { FileNode(id: "/D/" + p, name: (p as NSString).lastPathComponent, isDirectory: true, children: c) }
        func acct(_ p: String) -> FileNode { dir(p, [dir(p + "/2025", (1...6).map { file(p + String(format: "/2025/eStmt_2025-%02d-28.pdf", $0)) })]) }
        let tree = [dir("Fairmont", [acct("Fairmont/Brokerage 1746"), acct("Fairmont/Joint 1746")])]
        let index = AccountIndex.build(tree: tree)
        let facts = DocumentFacts(page: "Fairmont Investments\nStatement Period: March 1, 2026 through March 31, 2026\nAccount Number: Z26-221746")
        if case .ambiguous = index.match(facts) {} else { Issue.record("\(index.match(facts))") }
        let preferences = [FilingPreference(scope: .statements, copies: false, label: "statements"),
                           FilingPreference(scope: .all, copies: true, label: "everything")]
        #expect(!FilingPreference.copies(into: FilingAccount(root: "/y", ending: "1", institution: "x", archived: false, kind: .other),
                                         kind: .other, preferences: [FilingPreference(scope: .all, copies: false, label: "everything")]))
        let a = FilingAccount(root: "/x", ending: "1746", institution: "fairmont", archived: false, kind: .statement)
        #expect(!FilingPreference.copies(into: a, kind: .statement, preferences: preferences), "statements is narrower than everything")
        #expect(FilingPreference.copies(into: a, kind: .other, preferences: preferences))
    }
}
