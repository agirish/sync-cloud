import Testing
import Foundation
@testable import Sync

/// The Lens picker's New Folder for a group: the filing makes the folder (`makesFolder`), so one ⌘Z
/// takes back the files and the folder, and a refused filing leaves nothing behind. The picker used
/// to make it first, outside the filing: past ⌘Z, and left empty when the filing was refused.
@MainActor
@Suite struct FilingGroupNewFolderTests {

    struct Fixture {
        let root: URL
        let docs: URL
        let cards: [FilingSuggestion]
        let group: FilingCardGroup
    }

    static func fixture(_ tag: String) throws -> Fixture {
        let root = try makeCanonicalTempRoot(prefix: "FilingGroupNewFolder\(tag)")
        let docs = root.appendingPathComponent("Docs")
        let account = docs.appendingPathComponent("IRA 9312")
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: true)
        var cards: [FilingSuggestion] = []
        for n in ["01", "02"] {
            let f = root.appendingPathComponent("In/\(n).pdf")
            try writeBytes(f, Data(repeating: 2, count: 40))
            let dest = FilingDestination(path: account.path, confidence: .high, reasons: ["r"], newSegments: [], fromContent: true,
                                         account: FilingAccount(root: account.path, ending: "9312", institution: "x", archived: false, kind: .statement))
            cards.append(FilingSuggestion(filePath: f.path, fileName: "\(n).pdf", size: 40, modificationDate: nil,
                                          candidates: [dest], providerRoot: docs.path))
        }
        guard case .group(let group) = FilingCardGrouping.items(cards)[0] else { throw CocoaError(.featureUnsupported) }
        return Fixture(root: root, docs: docs, cards: cards, group: group)
    }

    @Test func aNewFolderIsMadeByTheFilingAndLeavesWithItsUndo() async throws {
        let f = try Self.fixture("Made")
        defer { try? FileManager.default.removeItem(at: f.root) }
        let m = FileSyncManager(defaults: ScratchDefaults("FilingGroupNewFolderTests.made"))
        m.filingLastProviderRoot = f.docs.path
        let undo = UndoManager()
        undo.groupsByEvent = false
        m.undoManager = undo
        let folder = f.docs.path + "/Old IRA"

        #expect(await m.applyFilingGroup(f.group, into: folder, makesFolder: true) == 2)
        #expect(FileManager.default.fileExists(atPath: folder + "/01.pdf"))
        #expect(FileManager.default.fileExists(atPath: folder + "/02.pdf"))

        undo.undo()
        await waitUntil("the undo settles", timeout: 10) {
            FileManager.default.fileExists(atPath: f.cards[1].filePath) && !FileManager.default.fileExists(atPath: folder)
        }
        #expect(FileManager.default.fileExists(atPath: f.cards[0].filePath))
        #expect(FileManager.default.fileExists(atPath: f.cards[1].filePath))
        #expect(!FileManager.default.fileExists(atPath: folder), "the new folder outlived the ⌘Z that filed into it")
    }

    /// The other direction: a chosen folder that is not there, and not one to make, is refused as
    /// before (a folder gone since the pick is never recreated).
    @Test func aMissingFolderNotOfferedToMakeIsRefused() async throws {
        let f = try Self.fixture("Missing")
        defer { try? FileManager.default.removeItem(at: f.root) }
        let m = FileSyncManager(defaults: ScratchDefaults("FilingGroupNewFolderTests.missing"))
        m.filingLastProviderRoot = f.docs.path
        let folder = f.docs.path + "/Gone"

        #expect(await m.applyFilingGroup(f.group, into: folder) == 0)
        #expect(!FileManager.default.fileExists(atPath: folder), "a vanished folder was recreated")
        #expect(FileManager.default.fileExists(atPath: f.cards[0].filePath))
    }

    /// Refused before it starts (an inbox is never a home): no folder is made.
    @Test func aRefusedFilingMakesNoFolder() async throws {
        let f = try Self.fixture("Refused")
        defer { try? FileManager.default.removeItem(at: f.root) }
        try FileManager.default.createDirectory(at: f.docs.appendingPathComponent("TODO"), withIntermediateDirectories: true)
        let m = FileSyncManager(defaults: ScratchDefaults("FilingGroupNewFolderTests.refused"))
        m.filingLastProviderRoot = f.docs.path
        let folder = f.docs.path + "/TODO/Later"

        #expect(await m.applyFilingGroup(f.group, into: folder, makesFolder: true) == 0)
        #expect(!FileManager.default.fileExists(atPath: folder), "a refused filing left its new folder behind")
    }
}
