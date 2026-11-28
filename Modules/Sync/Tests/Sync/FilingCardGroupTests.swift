import Testing
import Foundation
import CoreText
@testable import Sync

/// One card per account folder: statements matched to the same account and going to the same
/// folder group; everything else stays a card of its own. Filing a group is one ⌘Z, and a group
/// leaves behind what the account already holds and the inbox's duplicate copies.
@Suite struct FilingCardGroupTests {

    private func card(_ name: String, to folder: String, account: String?, confidence: FilingConfidence = .high,
                      proposed: String? = nil) -> FilingSuggestion {
        let acct = account.map { FilingAccount(root: $0, ending: "9312", institution: "halden brookes", archived: false, kind: .statement) }
        let dest = FilingDestination(path: folder, confidence: confidence, reasons: ["r"], newSegments: [],
                                     fromContent: true, proposedName: proposed, account: acct,
                                     nameOrigin: proposed == nil ? .planner : .template)
        return FilingSuggestion(filePath: "/In/" + name, fileName: name, size: 10, modificationDate: nil, candidates: [dest])
    }

    @Test func statementsForOneAccountFolderShareACard() {
        let a = "/D/IRA 9312"
        let s = [card("01. Jan 2026.pdf", to: a, account: a, proposed: "Brokerage Statement_2026-01-31_863.PDF"),
                 card("receipt.pdf", to: "/D/Receipts", account: nil),
                 card("02. Feb 2026.pdf", to: a, account: a, proposed: "Brokerage Statement_2026-02-28_863.PDF"),
                 card("03. Mar 2026.pdf", to: a + "/2026", account: a)]
        let items = FilingCardGrouping.items(s)
        #expect(items.count == 3, "one group, the receipt, and the file going elsewhere in the account: \(items.map(\.id))")
        guard case .group(let g) = items[0] else { Issue.record("the group stands where its first member was"); return }
        #expect(g.members.map(\.fileName) == ["01. Jan 2026.pdf", "02. Feb 2026.pdf"])
        #expect(g.dateRange.map { "\($0.first.month)-\($0.last.month)" } == "1-2")
    }

    @Test func aPulledOutFileAndALoneMemberAreCardsOfTheirOwn() {
        let a = "/D/IRA 9312"
        let s = [card("01.pdf", to: a, account: a), card("02.pdf", to: a, account: a)]
        let items = FilingCardGrouping.items(s, pulledOut: ["/In/02.pdf"])
        #expect(items.map(\.id) == ["/In/01.pdf", "/In/02.pdf"], "two singles once one is pulled out")
    }

    @Test func lowConfidenceAndMixedConfidenceDontGroup() {
        let a = "/D/IRA 9312"
        let low = [card("01.pdf", to: a, account: a, confidence: .low), card("02.pdf", to: a, account: a, confidence: .low)]
        #expect(FilingCardGrouping.items(low).count == 2)
        let mixed = [card("01.pdf", to: a, account: a, confidence: .high), card("02.pdf", to: a, account: a, confidence: .medium)]
        #expect(FilingCardGrouping.items(mixed).count == 2, "a sure card and a check-me card aren't one click")
    }

    private func claude(_ name: String, to folder: String, reason: String = "Fairmont statement",
                        confidence: FilingConfidence = .medium, fromAI: Bool = true) -> FilingSuggestion {
        let dest = FilingDestination(path: folder, confidence: confidence, reasons: [reason], newSegments: [], fromAI: fromAI)
        return FilingSuggestion(filePath: "/In/" + name, fileName: name, size: 10, modificationDate: nil, candidates: [dest])
    }

    /// Refining with Claude drops the account, and the files it sends to one folder for one reason
    /// are one decision: a second pass groups them where the first of them stood.
    @Test func claudesSuggestionsForOneFolderAndReasonShareACard() {
        let f = "/D/Fairmont/Statements/2026"
        let s = [claude("02. Feb 2026.pdf", to: f), card("receipt.pdf", to: "/D/Receipts", account: nil),
                 claude("07. Jul 2026.pdf", to: f), claude("08. Aug 2026.pdf", to: f, reason: "  fairmont STATEMENT ")]
        let items = FilingCardGrouping.items(s)
        #expect(items.count == 2, "one group and the receipt: \(items.map(\.id))")
        guard case .group(let g) = items[0] else { Issue.record("the group stands where its first member was"); return }
        #expect(g.account == nil && g.reason == "Fairmont statement")
        #expect(g.members.map(\.fileName) == ["02. Feb 2026.pdf", "07. Jul 2026.pdf", "08. Aug 2026.pdf"])
        #expect(g.id.hasPrefix("ai\u{0}"), "never the id of an account group")
    }

    @Test func claudesSuggestionsStayApartWhenAnythingDiffers() {
        let f = "/D/Taxes/2025"
        let reasons = [claude("a.pdf", to: f, reason: "1099-DIV"), claude("b.pdf", to: f, reason: "W-2")]
        #expect(FilingCardGrouping.items(reasons).count == 2, "a 1099 and a W-2 Claude sent to one folder are two cards")
        let folders = [claude("a.pdf", to: f), claude("b.pdf", to: "/D/Taxes/2026")]
        #expect(FilingCardGrouping.items(folders).count == 2)
        let mixed = [claude("a.pdf", to: f, confidence: .high), claude("b.pdf", to: f, confidence: .medium)]
        #expect(FilingCardGrouping.items(mixed).count == 2, "a sure card and a check-me card aren't one click")
        let low = [claude("a.pdf", to: f, confidence: .low), claude("b.pdf", to: f, confidence: .low)]
        #expect(FilingCardGrouping.items(low).count == 2)
        let engine = [claude("a.pdf", to: f, fromAI: false), claude("b.pdf", to: f, fromAI: false)]
        #expect(FilingCardGrouping.items(engine).count == 2, "only Claude's homes: the engine's reasons are too general to title a card")
        let blank = [claude("a.pdf", to: f, reason: " "), claude("b.pdf", to: f, reason: "")]
        #expect(FilingCardGrouping.items(blank).count == 2, "no reason, nothing to say they share")
        let pulled = [claude("a.pdf", to: f), claude("b.pdf", to: f)]
        #expect(FilingCardGrouping.items(pulled, pulledOut: ["/In/b.pdf"]).count == 2)
        // An account-matched file and Claude's going to the same folder: different evidence, two cards.
        let acct = [card("a.pdf", to: f, account: f, confidence: .medium), claude("b.pdf", to: f)]
        #expect(FilingCardGrouping.items(acct).count == 2)
    }

    @Test func alreadyFiledAndCopiesAreLeftBehind() {
        let a = "/D/IRA 9312"
        var dup = card("01 copy.pdf", to: a, account: a)
        dup.duplicateOf = "/In/01.pdf"
        let s = [card("01.pdf", to: a, account: a), card("02.pdf", to: a, account: a).alreadyFiled(at: ["IRA 9312"]), dup]
        guard case .group(let g) = FilingCardGrouping.items(s)[0] else { Issue.record("expected a group"); return }
        #expect(g.toFile.map(\.fileName) == ["01.pdf"])
        #expect(g.alreadyFiled.count == 1 && g.copies.count == 1)
    }
}

@Suite struct FilingLandingNameTests {
    @Test func twoStatementsWithOneDateDontShareAName() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FilingNames-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appendingPathComponent("Statement01302026.pdf"))
        func card(_ n: String, _ proposed: String) -> FilingSuggestion {
            FilingSuggestion(filePath: "/In/" + n, fileName: n, size: 1, modificationDate: nil, candidates: [
                FilingDestination(path: folder.path, confidence: .high, reasons: ["r"], newSegments: [], fromContent: true,
                                  proposedName: proposed, nameOrigin: .template)])
        }
        let out = FileSyncManager.reservingLandingNames([card("a.pdf", "Statement12302025.pdf"),
                                                         card("b.pdf", "Statement12302025.pdf"),
                                                         card("c.pdf", "Statement01302026.pdf")])
        #expect(out.map { $0.best?.proposedName } == ["Statement12302025.pdf", "Statement12302025 2.pdf", "Statement01302026 2.pdf"])
        #expect(out[1].best?.reasons.last?.hasPrefix("Kept as") == true, "the card says so")
    }
}

/// The two operations on disk: a group files as one ⌘Z, and a statement whose text the account
/// already holds is marked, though saved there under the bank's own name.
@MainActor
@Suite struct FilingGroupApplyTests {

    private func writePDF(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
        ctx.beginPDFPage(nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: CTFontCreateWithName("Helvetica" as CFString, 12, nil)]))
        ctx.textPosition = CGPoint(x: 40, y: 700)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
        ctx.closePDF()
    }

    @Test func aGroupFilesAsOneUndo() async throws {
        let root = try makeCanonicalTempRoot(prefix: "FilingGroupApply")
        defer { try? FileManager.default.removeItem(at: root) }
        let account = root.appendingPathComponent("Docs/IRA 9312")
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: true)
        var cards: [FilingSuggestion] = []
        for m in ["01", "02"] {
            let f = root.appendingPathComponent("In/\(m).pdf")
            try writeBytes(f, Data(repeating: 0x41, count: 64))
            let dest = FilingDestination(path: account.path, confidence: .high, reasons: ["r"], newSegments: [],
                                         fromContent: true, proposedName: "Statement_\(m).pdf",
                                         account: FilingAccount(root: account.path, ending: "9312", institution: "x",
                                                                archived: false, kind: .statement),
                                         nameOrigin: .template)
            cards.append(FilingSuggestion(filePath: f.path, fileName: "\(m).pdf", size: 64, modificationDate: nil, candidates: [dest]))
        }
        let m = FileSyncManager(defaults: ScratchDefaults("FilingCardGroupTests.1"))
        let undo = UndoManager()
        m.undoManager = undo
        guard case .group(let group) = FilingCardGrouping.items(cards)[0] else { Issue.record("expected a group"); return }
        let filed = await m.applyFilingGroup(group)
        #expect(filed == 2)
        #expect(FileManager.default.fileExists(atPath: account.path + "/Statement_01.pdf"), "the template name lands as shown")
        #expect(FileManager.default.fileExists(atPath: account.path + "/Statement_02.pdf"))
        #expect(undo.canUndo)
        undo.undo()
        await waitUntil("both files are back", timeout: 10) {
            FileManager.default.fileExists(atPath: root.path + "/In/01.pdf") && FileManager.default.fileExists(atPath: root.path + "/In/02.pdf")
        }
        #expect(FileManager.default.fileExists(atPath: root.path + "/In/01.pdf")
                && FileManager.default.fileExists(atPath: root.path + "/In/02.pdf"), "one ⌘Z puts both back")
    }

    /// A path typed on a group card makes its missing levels once and files every member there.
    @Test func aTypedPathForAGroupMakesItsFoldersAndFilesThemAll() async throws {
        let root = try makeCanonicalTempRoot(prefix: "FilingGroupTyped")
        defer { try? FileManager.default.removeItem(at: root) }
        let docs = root.appendingPathComponent("Docs")
        try FileManager.default.createDirectory(at: docs.appendingPathComponent("Bank Accounts/Hollis"), withIntermediateDirectories: true)
        let proposed = docs.path + "/Bank Accounts/Hollis/Checking 0896/2026"
        var cards: [FilingSuggestion] = []
        for m in ["01", "02"] {
            let f = root.appendingPathComponent("In/\(m).pdf")
            try writeBytes(f, Data(repeating: 0x41, count: 64))
            let dest = FilingDestination(path: proposed, confidence: .medium, reasons: ["No folder holds Hollis ••0896"],
                                         newSegments: ["Checking 0896", "2026"], fromContent: true,
                                         account: FilingAccount(root: docs.path + "/Bank Accounts/Hollis/Checking 0896",
                                                                ending: "0896", institution: "hollis", archived: false, kind: .statement))
            cards.append(FilingSuggestion(filePath: f.path, fileName: "\(m).pdf", size: 64, modificationDate: nil,
                                          candidates: [dest], providerRoot: docs.path))
        }
        let m = FileSyncManager(defaults: ScratchDefaults("FilingCardGroupTests.2"))
        m.filingLastProviderRoot = docs.path
        guard case .group(let group) = FilingCardGrouping.items(cards)[0] else { Issue.record("expected a group"); return }
        #expect(group.destination.createsAccountFolder)
        let typed = try m.filingDestination(typed: "Bank Accounts/Hollis/Total Checking 0896/2026", for: cards[0]).get()
        #expect(typed.newSegments == ["Total Checking 0896", "2026"])
        let filed = await m.applyFilingGroup(group, typed: typed)
        #expect(filed == 2)
        for n in ["01", "02"] {
            #expect(FileManager.default.fileExists(atPath: docs.path + "/Bank Accounts/Hollis/Total Checking 0896/2026/\(n).pdf"))
        }
        #expect(!FileManager.default.fileExists(atPath: proposed), "the proposed folder is not made")
    }

    @Test func aStatementTheAccountHoldsUnderAnotherNameIsMarkedFiled() async throws {
        let root = try makeCanonicalTempRoot(prefix: "FilingGroupFiled")
        defer { try? FileManager.default.removeItem(at: root) }
        let account = root.appendingPathComponent("Docs/Fairmont/Statements")
        let text = "Fairmont INVESTMENT REPORT January 1, 2026 - January 31, 2026 Account Number: Z26-221746 balance 1,234.56"
        try writePDF(text, to: account.appendingPathComponent("2026/Statement01302026.pdf"))
        try writePDF(text, to: root.appendingPathComponent("In/01. Jan 2026.pdf"))
        try writePDF(text, to: root.appendingPathComponent("In/Brokerage/01. Jan 2026.pdf"))
        try writePDF(text.replacingOccurrences(of: "January", with: "February"), to: root.appendingPathComponent("In/02. Feb 2026.pdf"))
        func card(_ rel: String) -> FilingSuggestion {
            let dest = FilingDestination(path: account.path + "/2026", confidence: .high, reasons: ["r"], newSegments: [],
                                         fromContent: true,
                                         account: FilingAccount(root: account.path, ending: "1746", institution: "fairmont",
                                                                archived: false, kind: .statement))
            return FilingSuggestion(filePath: root.path + "/In/" + rel, fileName: (rel as NSString).lastPathComponent, size: 10,
                                    modificationDate: nil, candidates: [dest], providerRoot: root.path + "/Docs")
        }
        let m = FileSyncManager(defaults: ScratchDefaults("FilingCardGroupTests.3"))
        let marked = await m.markingFiledInAccounts([card("01. Jan 2026.pdf"), card("Brokerage/01. Jan 2026.pdf"), card("02. Feb 2026.pdf")])
        let byName = Dictionary(uniqueKeysWithValues: marked.map { ($0.filePath, $0) })
        #expect(byName[root.path + "/In/01. Jan 2026.pdf"]?.isAlreadyFiled == true, "the same statement under Fairmont's name")
        #expect(byName[root.path + "/In/Brokerage/01. Jan 2026.pdf"]?.isAlreadyFiled == true)
        #expect(byName[root.path + "/In/02. Feb 2026.pdf"]?.isAlreadyFiled == false, "a different month is not")
    }
    /// Only a copy with the same bytes is proven, and only a proven one may be removed: one that
    /// matches on its text alone may be the signed or filled-in copy. The same holds for two loose
    /// copies of one statement.
    @Test func onlyACopyWithTheSameBytesIsProven() async throws {
        let root = try makeCanonicalTempRoot(prefix: "FilingGroupProof")
        defer { try? FileManager.default.removeItem(at: root) }
        let account = root.appendingPathComponent("Docs/Fairmont/Statements")
        let text = "Fairmont INVESTMENT REPORT March 1, 2026 - March 31, 2026 Account Number: Z26-221746 balance 1,234.56"
        let filed = account.appendingPathComponent("2026/Statement03312026.pdf")
        try writePDF(text, to: filed)
        let inbox = root.appendingPathComponent("In")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: filed, to: inbox.appendingPathComponent("same.pdf"))
        // The same page, different bytes: what a signature or a filled field leaves.
        var signed = try Data(contentsOf: filed)
        signed.append(Data("\n% signed\n".utf8))
        try signed.write(to: inbox.appendingPathComponent("signed.pdf"))
        // Two loose copies of another month, one a byte copy of the other, one re-stamped.
        let april = text.replacingOccurrences(of: "March", with: "April")
        try writePDF(april, to: inbox.appendingPathComponent("a1.pdf"))
        try FileManager.default.copyItem(at: inbox.appendingPathComponent("a1.pdf"), to: inbox.appendingPathComponent("a2.pdf"))
        var stamped = try Data(contentsOf: inbox.appendingPathComponent("a1.pdf"))
        stamped.append(Data("\n% stamped\n".utf8))
        try stamped.write(to: inbox.appendingPathComponent("a3.pdf"))
        func card(_ name: String) -> FilingSuggestion {
            let dest = FilingDestination(path: account.path + "/2026", confidence: .high, reasons: ["r"], newSegments: [],
                                         fromContent: true,
                                         account: FilingAccount(root: account.path, ending: "1746", institution: "fairmont",
                                                                archived: false, kind: .statement))
            return FilingSuggestion(filePath: inbox.path + "/" + name, fileName: name, size: 10,
                                    modificationDate: nil, candidates: [dest], providerRoot: root.path + "/Docs")
        }
        let m = FileSyncManager(defaults: ScratchDefaults("FilingCardGroupTests.4"))
        let marked = await m.markingFiledInAccounts(["same.pdf", "signed.pdf", "a1.pdf", "a2.pdf", "a3.pdf"].map(card))
        let byName = Dictionary(uniqueKeysWithValues: marked.map { ($0.fileName, $0) })
        #expect(byName["same.pdf"]?.isAlreadyFiled == true && byName["same.pdf"]?.removalProven == true)
        #expect(byName["signed.pdf"]?.isAlreadyFiled == true, "the text still says it is filed")
        #expect(byName["signed.pdf"]?.removalProven == false, "but not that it is the same file")
        #expect(byName["a1.pdf"]?.duplicateOf == nil)
        #expect(byName["a2.pdf"]?.duplicateOf == inbox.path + "/a1.pdf" && byName["a2.pdf"]?.removalProven == true)
        #expect(byName["a3.pdf"]?.duplicateOf == inbox.path + "/a1.pdf" && byName["a3.pdf"]?.removalProven == false)
        // A rebuilt card keeps what was proven.
        #expect(byName["same.pdf"]?.replacingCandidates([]).removalProven == true)
    }
}
