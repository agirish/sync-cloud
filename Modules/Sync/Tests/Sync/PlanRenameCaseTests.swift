import Testing
import Foundation
@testable import Sync

/// An Ask Claude plan's case-only rename ("a.pdf" to "A.pdf") is exempt from "is taken" only on a
/// disk that folds case, where the target is the file itself. On a case-sensitive disk the target
/// is another file, and the rename used to replace it (sent to the Trash) under a "Renamed" row.
@Suite struct PlanRenameCaseTests {

    @Test func aCaseOnlyRenameIsTakenOnlyWhereCaseIsKept() {
        let always: (String) -> Bool = { _ in true }
        #expect(!FileSyncManager.planRenameIsTaken(from: "/d/a.pdf", to: "/d/A.pdf", caseSensitiveVolume: false, exists: always),
                "on a disk that folds case the target is the file itself")
        #expect(FileSyncManager.planRenameIsTaken(from: "/d/a.pdf", to: "/d/A.pdf", caseSensitiveVolume: true, exists: always),
                "on a case-sensitive disk A.pdf is another file")
    }

    @Test func anyOtherRenameIsTakenWhenTheTargetIsThere() {
        for sensitive in [false, true] {
            #expect(FileSyncManager.planRenameIsTaken(from: "/d/a.pdf", to: "/d/b.pdf", caseSensitiveVolume: sensitive, exists: { _ in true }))
            #expect(!FileSyncManager.planRenameIsTaken(from: "/d/a.pdf", to: "/d/b.pdf", caseSensitiveVolume: sensitive, exists: { _ in false }))
            #expect(!FileSyncManager.planRenameIsTaken(from: "/d/a.pdf", to: "/d/A.pdf", caseSensitiveVolume: sensitive, exists: { _ in false }))
        }
    }

    /// Both places ask the one question: the check when Claude proposes the card and the apply.
    @Test func theCheckAndTheApplyBothAskIt() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Sync/FileSyncManager+PlanApply.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.components(separatedBy: "Self.planRenameIsTaken(").count - 1 == 2)
        #expect(!text.contains("caseOnly ||"), "the apply exempts every case-only rename again")
    }
}
