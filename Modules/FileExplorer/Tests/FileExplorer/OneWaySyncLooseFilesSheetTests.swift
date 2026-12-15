import Foundation
import Testing
import Sync
@testable import FileExplorer

/// The files directly in the parents in the setup sheet, the overview and the controller: when
/// their tick starts on, how step 3 and the overview say them, and the Dropbox parent guarded
/// while they are all that syncs.
@MainActor
@Suite struct OneWaySyncLooseFilesSheetTests {
    typealias Scratch = OneWaySyncControllerTests.Scratch

    /// A first run with no record to go by ticks them: a new setup, or one after a reset, a
    /// mismatch or a takeover. Choose Folders keeps them as they sync, or ticks them when opened
    /// from their row's *Add to Sync…*; Review First Run over a record keeps them as they sync.
    @Test func theirTickStartsOnForEveryNewFirstRunAndFromTheirRow() {
        typealias Sheet = OneWaySyncSetupSheet
        #expect(Sheet.looseTicks(choosingFolders: false, recorded: false, syncing: false, fromTheirRow: false))
        #expect(!Sheet.looseTicks(choosingFolders: true, recorded: true, syncing: false, fromTheirRow: false))
        #expect(Sheet.looseTicks(choosingFolders: true, recorded: true, syncing: false, fromTheirRow: true))
        #expect(Sheet.looseTicks(choosingFolders: true, recorded: true, syncing: true, fromTheirRow: false))
        #expect(Sheet.looseTicks(choosingFolders: false, recorded: true, syncing: true, fromTheirRow: false))
        #expect(!Sheet.looseTicks(choosingFolders: false, recorded: true, syncing: false, fromTheirRow: false))
    }

    /// Step 3's confirmation names Dropbox's parent once its own files sync into it.
    @Test func stepThreeNamesTheParentWhenItsFilesSync() {
        typealias Sheet = OneWaySyncSetupSheet
        let parent = "Dropbox ▸ Documents"
        #expect(Sheet.notSharedAtStart(folders: 3, loose: false, dropboxParent: parent) == "These folders aren’t shared with anyone on Dropbox")
        #expect(Sheet.notSharedAtStart(folders: 3, loose: true, dropboxParent: parent)
            == "Dropbox ▸ Documents and these folders aren’t shared with anyone on Dropbox")
        #expect(Sheet.notSharedAtStart(folders: 0, loose: true, dropboxParent: parent) == "Dropbox ▸ Documents isn’t shared with anyone on Dropbox")
        #expect(Sheet.looseCount(0) == "none yet")
        #expect(Sheet.looseCount(1) == "1 file")
        #expect(Sheet.looseCount(1204) == "1,204 files")
    }

    @Test func theOverviewNamesThemAfterTheFolders() {
        typealias Overview = OneWaySyncOverviewSheet
        #expect(Overview.foldersLine(["Legal"], looseIn: "Documents") == "Legal and the files directly in Documents")
        #expect(Overview.foldersLine(["Legal", "Work"], looseIn: "Documents") == "Legal, Work, and the files directly in Documents")
        #expect(Overview.foldersLine(["A", "B", "C", "D"], looseIn: "Documents") == "4 folders and the files directly in Documents")
        #expect(Overview.foldersLine([], looseIn: "Documents") == "The files directly in Documents")
        #expect(Overview.foldersLine([], looseIn: nil) == "No folders")
    }

    /// With only the loose files syncing, the Dropbox parent still holds synced files: moving or
    /// deleting it from the Dropbox pane is refused, and the summary says what syncs.
    @Test func theDropboxParentIsGuardedWhileOnlyTheySync() throws {
        let scratch = try Scratch()
        let (controller, _) = scratch.controller()
        #expect(!controller.syncsLooseFiles)
        #expect(controller.summary.hasPrefix("1 folder"))

        var record = OneWaySyncSetup.removing("Legal", from: scratch.record)
        record = OneWaySyncSetup.addingLooseFiles(to: record)
        controller.adopt(record, state: OneWaySyncSavedState())
        #expect(controller.syncsLooseFiles)
        #expect(controller.summary.hasPrefix("Files directly in iCloud"))
        #expect(controller.refusal(forChanging: [scratch.dropbox.path])?.contains("holds files synced from iCloud") == true)
        // A Dropbox-only file beside them is Dropbox's own.
        #expect(controller.refusal(forChanging: [scratch.dropbox.appendingPathComponent("Mine.pdf").path]) == nil)
    }
}
