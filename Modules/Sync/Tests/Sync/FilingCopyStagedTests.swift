import Testing
import Foundation
@testable import Sync

/// The copies a filing makes into the other accounts go through `safeCopyItem`, as every copy
/// does: staged and renamed into place, so one cut short leaves no truncated statement under the
/// account's own name, and noted for the cloud app status to watch its upload.
@MainActor
@Suite struct FilingCopyStagedTests {

    @Test func aFilingsCopyIsStagedAndNoted() async throws {
        let root = try makeCanonicalTempRoot(prefix: "FilingCopyStaged")
        defer { try? FileManager.default.removeItem(at: root) }
        let docs = root.appendingPathComponent("Docs")
        let file = root.appendingPathComponent("In/03. Mar 2026.pdf")
        try writeBytes(file, Data(repeating: 3, count: 40))
        for a in ["Brokerage 1746", "HSA 0012"] {
            try FileManager.default.createDirectory(at: docs.appendingPathComponent("Fairmont/" + a), withIntermediateDirectories: true)
        }
        let hsa = docs.path + "/Fairmont/HSA 0012"
        var dest = FilingDestination(path: docs.path + "/Fairmont/Brokerage 1746", confidence: .high, reasons: ["r"],
                                     newSegments: [], fromContent: true)
        dest.alsoCopiesTo = [FilingCopy(path: hsa, proposedName: nil,
                                        account: FilingAccount(root: hsa, ending: "0012", institution: "fairmont",
                                                               archived: false, kind: .statement))]
        let card = FilingSuggestion(filePath: file.path, fileName: file.lastPathComponent, size: 40, modificationDate: nil,
                                    candidates: [dest], providerRoot: docs.path)
        let m = FileSyncManager(defaults: ScratchDefaults("FilingCopyStagedTests"))

        #expect(await m.applyFilingSuggestion(card, to: dest) == .moved)

        let copy = hsa + "/03. Mar 2026.pdf"
        #expect(FileManager.default.contents(atPath: copy) == Data(repeating: 3, count: 40))
        #expect(ChangedFileLedger.shared.drain().contains { $0.path == copy },
                "the copy skipped safeCopyItem: not staged, and not watched for its upload")
        #expect(try FileManager.default.contentsOfDirectory(atPath: hsa).allSatisfy { !$0.hasPrefix(".tmp_") })
    }
}
