import Foundation
import Testing
@testable import Sync
@testable import FileExplorer

/// VW14b and VW15: Compare's rows sorted by what one-way sync does with them, and the verdict its
/// bar leads with. The sorter reads no disk, so each case is a row and a record.
@MainActor
@Suite struct OneWaySyncCompareTests {

    // MARK: Sorting a row

    static let iCloud = "/Scratch/iCloud"
    static let dropbox = "/Scratch/Dropbox"

    /// Finance syncs; Will.pdf was synced at 3 bytes and second 1,000; Matched.pdf was matched at
    /// setup, Dropbox's copy keeping its own date, second 5,000; Deck.key is a package, recorded as
    /// one file; Stopped.pdf the user stopped syncing; Refused.pdf Dropbox refused. Other isn't
    /// synced.
    static func record(firstRun: Bool = false) -> OneWaySyncRecord {
        var record = OneWaySyncRecord(
            binding: OneWaySyncBinding(hardwareID: "HW", iCloudAccount: "A", dropboxAccountFolder: "/Scratch", dataVolumeUUID: "V"),
            iCloudParent: OneWaySyncParentRecord(path: iCloud), dropboxParent: OneWaySyncParentRecord(path: dropbox))
        record.syncedFolders = [OneWaySyncFolderRecord(key: 1, iCloudPath: "Finance", dropboxPath: "Finance",
                                                       firstRunCompleted: !firstRun)]
        record.subfolders = [OneWaySyncFolderRecord(key: 2, iCloudPath: "Finance/2026", dropboxPath: "Finance/2026", firstRunCompleted: true)]
        record.files = [OneWaySyncFileRecord(key: 3, iCloudPath: "Finance/Will.pdf", dropboxPath: "Finance/Will.pdf",
                                             iCloudID: 10, dropboxID: 20, size: 3, modified: 1_000),
                        OneWaySyncFileRecord(key: 4, iCloudPath: "Finance/2026/W-2.pdf", dropboxPath: "Finance/2026/W-2.pdf",
                                             iCloudID: 11, dropboxID: 21, size: 5, modified: 2_000),
                        OneWaySyncFileRecord(key: 5, iCloudPath: "Finance/Matched.pdf", dropboxPath: "Finance/Matched.pdf",
                                             iCloudID: 13, dropboxID: 23, size: 3, modified: 1_000, dropboxModified: 5_000),
                        OneWaySyncFileRecord(key: 6, iCloudPath: "Finance/Deck.key", dropboxPath: "Finance/Deck.key",
                                             iCloudID: 14, dropboxID: 24, size: 100, modified: 3_000)]
        record.refused = [OneWaySyncRefusedFile(iCloudPath: "Finance/Refused.pdf", iCloudID: 12, size: 1, modified: 1, changed: nil,
                                                dropboxPath: "Finance/Refused.pdf", record: nil, why: "too big", refusedAt: 1)]
        record.nextKey = 7
        return record
    }

    static func sorter(settings: OneWaySyncSettings = OneWaySyncSettings(), left: String = OneWaySyncCompareTests.iCloud,
                       right: String = OneWaySyncCompareTests.dropbox,
                       looseFiles: Bool = false, firstRun: Bool = false) -> OneWaySyncDifferenceSorter? {
        var record = record(firstRun: firstRun)
        if looseFiles { record.looseFiles = OneWaySyncLooseFiles(key: 9, firstRunCompleted: true) }
        let exclusions = OneWaySyncExclusions(files: [OneWaySyncExclusion(iCloudPath: "Finance/Stopped.pdf",
                                                                           dropboxPath: "Finance/Stopped.pdf", stoppedAt: 1)])
        let index = OneWaySyncCompareIndex(record: record, exclusions: exclusions, settings: settings)
        return OneWaySyncDifferenceSorter(index: index, iCloudParent: iCloud, dropboxParent: dropbox, leftRoot: left, rightRoot: right,
                                          rowRoots: (left, right))
    }

    /// A row as Compare makes it, iCloud on the left unless `iCloudLeft` is false. Sizes and
    /// dates are each side's, nil where it has no item.
    static func row(_ path: String, _ type: FileDifference.DifferenceType, iCloudLeft: Bool = true,
                    iCloud iCloudSide: (Int, Int64)? = nil, dropbox dropboxSide: (Int, Int64)? = nil, folder: Bool = false,
                    leftRoot: String = OneWaySyncCompareTests.iCloud,
                    rightRoot: String = OneWaySyncCompareTests.dropbox) -> FileDifference {
        let (l, r) = iCloudLeft ? (iCloudSide, dropboxSide) : (dropboxSide, iCloudSide)
        let left = leftRoot, right = rightRoot
        return FileDifference(relativePath: path, leftItemPath: left + "/" + path, rightItemPath: right + "/" + path,
                              type: type, action: .copyToRight, description: "",
                              leftFileSize: l?.0, leftModified: l.map { Date(timeIntervalSince1970: TimeInterval($0.1)) },
                              rightFileSize: r?.0, rightModified: r.map { Date(timeIntervalSince1970: TimeInterval($0.1)) },
                              leftIsDirectory: folder && type != .missingOnLeft, rightIsDirectory: folder && type != .missingOnRight)
    }

    @Test func anItemOnlyInICloudSyncsWhenTheSyncCarriesIt() throws {
        let sorter = try #require(Self.sorter())
        #expect(sorter.group(of: Self.row("Finance/New.pdf", .missingOnRight, iCloud: (4, 5))) == .toSync)
        #expect(sorter.group(of: Self.row("Finance/2027", .missingOnRight, folder: true)) == .toSync, "a new folder")
        #expect(sorter.group(of: Self.row("Other/Notes.txt", .missingOnRight, iCloud: (4, 5))) == .notSynced,
                "outside the synced folders")
        #expect(sorter.group(of: Self.row("Other", .missingOnRight, folder: true)) == .notSynced, "a folder the sync leaves")
        #expect(sorter.group(of: Self.row("Loose.pdf", .missingOnRight, iCloud: (4, 5))) == .notSynced,
                "a file in the parent, while those don't sync")
        #expect(sorter.group(of: Self.row("Finance/Stopped.pdf", .missingOnRight, iCloud: (4, 5))) == .notSynced, "stopped")
        #expect(sorter.group(of: Self.row("Finance/Refused.pdf", .missingOnRight, iCloud: (4, 5))) == .notSynced, "refused")
        #expect(sorter.group(of: Self.row("Finance/Icon\r", .missingOnRight, iCloud: (4, 5))) == .notSynced,
                "a name Dropbox won't take")
        #expect(sorter.group(of: Self.row("Finance/~$Draft.docx", .missingOnRight, iCloud: (4, 5))) == .notSynced,
                "a name the sync never lists")
        let loose = try #require(Self.sorter(looseFiles: true))
        #expect(loose.group(of: Self.row("Loose.pdf", .missingOnRight, iCloud: (4, 5))) == .toSync,
                "a file in the parent, once those sync")
        // A synced folder gone from Dropbox, renamed or moved there, waits as a whole.
        #expect(sorter.group(of: Self.row("Finance", .missingOnRight, folder: true)) == .changedInDropbox)
    }

    /// Dropbox's names ignore case, as the sync's record lookup does.
    @Test func anItemOnlyInDropboxIsTheSyncsToRemoveOnlyIfItWasSynced() throws {
        let sorter = try #require(Self.sorter())
        #expect(sorter.group(of: Self.row("Finance/Will.pdf", .missingOnLeft, dropbox: (3, 1_000))) == .toSync,
                "deleted in iCloud: the sync removes it")
        #expect(sorter.group(of: Self.row("finance/WILL.pdf", .missingOnLeft, dropbox: (3, 1_000))) == .toSync)
        #expect(sorter.group(of: Self.row("Finance/2026", .missingOnLeft, folder: true)) == .toSync, "a synced folder")
        #expect(sorter.group(of: Self.row("Finance/Mine.pdf", .missingOnLeft, dropbox: (3, 1_000))) == .onlyInDropbox)
        #expect(sorter.group(of: Self.row("Other/Mine.pdf", .missingOnLeft, dropbox: (3, 1_000))) == .onlyInDropbox)
        #expect(sorter.group(of: Self.row("Scans", .missingOnLeft, folder: true)) == .onlyInDropbox)
        // A synced folder gone from iCloud, renamed or moved there, waits as a whole.
        #expect(sorter.group(of: Self.row("Finance", .missingOnLeft, folder: true)) == .changedInDropbox)
        // A conflicted copy Dropbox made of a synced file waits as an edit; of a file of its own,
        // it is its own.
        #expect(sorter.group(of: Self.row("Finance/Will (Ann’s conflicted copy 2026-10-30).pdf", .missingOnLeft,
                                          dropbox: (3, 1_000))) == .changedInDropbox)
        #expect(sorter.group(of: Self.row("Finance/Mine (Ann’s conflicted copy 2026-10-30).pdf", .missingOnLeft,
                                          dropbox: (3, 1_000))) == .onlyInDropbox)
    }

    /// Deleted in iCloud and edited in Dropbox since: the *Edited* setting decides, as the planner
    /// does. Removed only once it has been gone 30 minutes, which the bar's tooltip says.
    @Test func aFileDeletedInICloudButEditedInDropboxWaitsWhileTheSettingsAsk() throws {
        let edited = Self.row("Finance/Will.pdf", .missingOnLeft, dropbox: (4, 5_000))
        #expect(try #require(Self.sorter()).group(of: edited) == .changedInDropbox)
        let useICloud = try #require(Self.sorter(settings: OneWaySyncSettings(whenEdited: .useICloud)))
        #expect(useICloud.group(of: edited) == .toSync)
        #expect(OneWaySyncDifferenceGroup.toSync.help.contains("30 minutes"))
    }

    /// Edited in Dropbox since the record, whatever iCloud did, waits for the user while the
    /// settings say to ask, as the planner does; with *Use iCloud's* it is overwritten.
    @Test func aSyncedFileChangedInDropboxWaitsWhileTheSettingsAsk() throws {
        let sorter = try #require(Self.sorter())
        let editedInDropbox = Self.row("Finance/Will.pdf", .differentDates, iCloud: (3, 1_000), dropbox: (4, 5_000))
        #expect(sorter.group(of: editedInDropbox) == .changedInDropbox)
        let editedOnBoth = Self.row("Finance/Will.pdf", .differentDates, iCloud: (9, 6_000), dropbox: (4, 5_000))
        #expect(sorter.group(of: editedOnBoth) == .changedInDropbox)
        let editedInICloud = Self.row("Finance/Will.pdf", .differentDates, iCloud: (9, 6_000), dropbox: (3, 1_000))
        #expect(sorter.group(of: editedInICloud) == .toSync, "Dropbox's copy is the one recorded")
        let aSecondOff = Self.row("Finance/Will.pdf", .differentDates, iCloud: (9, 6_000), dropbox: (3, 1_001))
        #expect(sorter.group(of: aSecondOff) == .changedInDropbox, "the planner reads any other second as an edit")
        let useICloud = try #require(Self.sorter(settings: OneWaySyncSettings(whenEdited: .useICloud)))
        #expect(useICloud.group(of: editedInDropbox) == .toSync)
    }

    /// Matched at setup, Dropbox's copy keeping its own date, and changed on neither side since:
    /// Compare lists the two dates, and the sync leaves the pair. Sync Now would never clear it.
    @Test func aSyncedFileChangedOnNeitherSideIsAlreadySynced() throws {
        let sorter = try #require(Self.sorter())
        #expect(sorter.group(of: Self.row("Finance/Matched.pdf", .differentDates, iCloud: (3, 1_000), dropbox: (3, 5_000)))
                == .alreadySynced)
        #expect(sorter.group(of: Self.row("Finance/Matched.pdf", .differentDates, iCloud: (4, 1_500), dropbox: (3, 5_000)))
                == .toSync, "edited in iCloud")
        #expect(sorter.group(of: Self.row("Finance/Matched.pdf", .differentDates, iCloud: (3, 1_000), dropbox: (4, 5_500)))
                == .changedInDropbox, "edited in Dropbox")
    }

    /// A file both sides have that the record doesn't. The same size, the sync reads both and
    /// matches them if they're one file. Otherwise Dropbox's is never overwritten and waits, but
    /// before the folder's first run finishes the newer goes, as the planner decides it.
    @Test func aFileOnBothSidesTheRecordLacksWaitsUnlessTheSyncCanSettleIt() throws {
        let sorter = try #require(Self.sorter())
        #expect(sorter.group(of: Self.row("Finance/Both.pdf", .differentDates, iCloud: (2, 1), dropbox: (2, 2))) == .toSync)
        #expect(sorter.group(of: Self.row("Finance/Both.pdf", .differentDates, iCloud: (1, 9), dropbox: (2, 2)))
                == .changedInDropbox)
        let first = try #require(Self.sorter(firstRun: true))
        #expect(first.group(of: Self.row("Finance/Both.pdf", .differentDates, iCloud: (1, 9), dropbox: (2, 2))) == .toSync,
                "iCloud's is newer on a first run")
        #expect(first.group(of: Self.row("Finance/Both.pdf", .differentDates, iCloud: (1, 2), dropbox: (2, 9)))
                == .changedInDropbox, "Dropbox's is newer on a first run")
    }

    /// The sync records a package as one file, and Compare lists what is inside it: a row there goes
    /// by the package. A side changed it when its file is newer than its recorded date, or when it
    /// lacks a file the other side kept as it was.
    @Test func aFileInsideASyncedPackageGoesByThePackage() throws {
        let sorter = try #require(Self.sorter())
        func inside(_ type: FileDifference.DifferenceType, iCloud: (Int, Int64)? = nil, dropbox: (Int, Int64)? = nil) -> OneWaySyncDifferenceGroup {
            sorter.group(of: Self.row("Finance/Deck.key/Index.zip", type, iCloud: iCloud, dropbox: dropbox))
        }
        #expect(inside(.differentDates, iCloud: (5, 3_500), dropbox: (5, 2_000)) == .toSync, "edited in iCloud")
        #expect(inside(.differentDates, iCloud: (5, 2_000), dropbox: (6, 3_600)) == .changedInDropbox, "edited in Dropbox")
        #expect(inside(.differentDates, iCloud: (5, 2_000), dropbox: (6, 2_500)) == .alreadySynced, "neither")
        #expect(inside(.missingOnLeft, dropbox: (1, 3_700)) == .changedInDropbox, "added in Dropbox's copy")
        #expect(inside(.missingOnRight, iCloud: (1, 3_800)) == .toSync, "added in iCloud's")
        #expect(inside(.missingOnLeft, dropbox: (1, 2_000)) == .toSync, "removed from iCloud's")
        #expect(sorter.group(of: Self.row("Finance/Deck.key", .missingOnRight, folder: true)) == .toSync,
                "the whole package deleted in Dropbox is put back")
    }

    @Test func aSyncedFileDeletedInDropboxIsPutBackUnlessTheSettingsAsk() throws {
        let deleted = Self.row("Finance/Will.pdf", .missingOnRight, iCloud: (3, 1_000))
        #expect(try #require(Self.sorter()).group(of: deleted) == .toSync)
        let ask = try #require(Self.sorter(settings: OneWaySyncSettings(whenDeletedRenamedOrMoved: .askMe)))
        #expect(ask.group(of: deleted) == .changedInDropbox)
        #expect(ask.group(of: Self.row("Finance/New.pdf", .missingOnRight, iCloud: (4, 5))) == .toSync,
                "never synced: nothing was deleted")
        // A folder holding synced files, deleted in Dropbox: each of them is.
        let folder = Self.row("Finance/2026", .missingOnRight, folder: true)
        #expect(try #require(Self.sorter()).group(of: folder) == .toSync)
        #expect(ask.group(of: folder) == .changedInDropbox)
    }

    /// Either pane may be iCloud's, and either may show a folder inside its parent.
    @Test func thePanesMayBeEitherWayRoundAndInsideTheParents() throws {
        let swapped = try #require(Self.sorter(left: Self.dropbox, right: Self.iCloud))
        #expect(swapped.group(of: Self.row("Finance/Mine.pdf", .missingOnRight, iCloudLeft: false, dropbox: (3, 1),
                                           leftRoot: Self.dropbox, rightRoot: Self.iCloud)) == .onlyInDropbox)
        #expect(swapped.group(of: Self.row("Finance/Will.pdf", .differentDates, iCloudLeft: false,
                                           iCloud: (3, 1_000), dropbox: (4, 5_000),
                                           leftRoot: Self.dropbox, rightRoot: Self.iCloud)) == .changedInDropbox)
        let inside = try #require(Self.sorter(left: Self.iCloud + "/Finance", right: Self.dropbox + "/Finance"))
        #expect(inside.group(of: Self.row("Will.pdf", .missingOnLeft, dropbox: (3, 1_000),
                                          leftRoot: Self.iCloud + "/Finance", rightRoot: Self.dropbox + "/Finance")) == .toSync)
        #expect(inside.group(of: Self.row("2026/W-2.pdf", .differentDates, iCloud: (5, 2_000), dropbox: (6, 3_000),
                                          leftRoot: Self.iCloud + "/Finance", rightRoot: Self.dropbox + "/Finance")) == .changedInDropbox)
    }

    /// Compare pairs names that differ only in letter case and lists the row in the left pane's
    /// spelling; iCloud's names keep their case, so each side's name is read off its own path.
    @Test func eachSidesNameIsReadInItsOwnSpelling() throws {
        let swapped = try #require(Self.sorter(left: Self.dropbox, right: Self.iCloud))
        let row = FileDifference(relativePath: "finance/will.pdf", leftItemPath: Self.dropbox + "/finance/will.pdf",
                                 rightItemPath: Self.iCloud + "/Finance/Will.pdf", type: .differentDates,
                                 action: .copyToRight, description: "",
                                 leftFileSize: 4, leftModified: Date(timeIntervalSince1970: 5_000),
                                 rightFileSize: 3, rightModified: Date(timeIntervalSince1970: 1_000))
        #expect(swapped.group(of: row) == .changedInDropbox)
    }

    @Test func onlyTheSyncsTwoSidesAreSorted() {
        #expect(Self.sorter(left: Self.iCloud, right: "/Scratch/OneDrive") == nil)
        #expect(Self.sorter(left: Self.iCloud, right: Self.iCloud + "/Finance") == nil, "iCloud twice")
        #expect(Self.sorter(left: Self.iCloud + "x", right: Self.dropbox) == nil, "a name that merely starts like the parent")
        // Only the same place on both sides: a row's path must name one item on both.
        #expect(Self.sorter(left: Self.iCloud + "/Finance", right: Self.dropbox + "/Finance/2026") == nil,
                "a synced folder against a folder inside its copy")
        #expect(Self.sorter(left: Self.iCloud + "/Finance", right: Self.dropbox) == nil, "a synced folder against the parent")
        #expect(Self.sorter(left: Self.iCloud + "/Other", right: Self.dropbox + "/Other") == nil, "a folder the sync leaves")
        #expect(Self.sorter(left: Self.iCloud + "/Finance/2026", right: Self.dropbox + "/finance/2026") != nil,
                "Dropbox's names ignore case")
    }

    @Test func theRootsAreReadOffTheRows() throws {
        #expect(OneWaySyncDifferenceSorter.roots(of: []) == nil)
        let roots = try #require(OneWaySyncDifferenceSorter.roots(of: [Self.row("Finance/A.pdf", .missingOnRight)]))
        #expect(roots.left == Self.iCloud && roots.right == Self.dropbox)
    }

    // MARK: The controller

    /// The controller sorts against its record, remembers what it sorted, and starts over when
    /// the record changes.
    @Test func theControllerSortsTheRowsAndForgetsThemWithTheRecord() throws {
        let scratch = try OneWaySyncControllerTests.Scratch()
        let (controller, _) = scratch.controller(state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000))
        func row(_ path: String, _ type: FileDifference.DifferenceType) -> FileDifference {
            Self.row(path, type, iCloud: type == .missingOnLeft ? nil : (3, 0), dropbox: type == .missingOnRight ? nil : (3, 0),
                     leftRoot: scratch.iCloud.path, rightRoot: scratch.dropbox.path)
        }
        let rows = [row("Legal/New.pdf", .missingOnRight), row("Legal/Mine.pdf", .missingOnLeft),
                    row("Legal/Will.pdf", .missingOnLeft), row("Other/Notes.txt", .missingOnRight)]
        let groups = try #require(controller.differenceGroups(rows))
        #expect(groups.counts == [.toSync: 2, .onlyInDropbox: 1, .notSynced: 1])
        #expect(groups.byID[rows[2].id] == .toSync)
        #expect(groups.total == rows.count)

        var record = scratch.record
        record.files = []
        controller.adopt(record, state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000))
        #expect(controller.differenceGroups(rows)?.byID[rows[2].id] == .onlyInDropbox,
                "a file the record dropped stayed the sync's to remove")
        #expect(controller.differenceGroups([Self.row("A.pdf", .missingOnRight)]) == nil, "rows of other folders")
    }

    /// A sync writes the record; Compare scans again only once it has. Meanwhile the rows read
    /// before it keep the groups they had: against the new record, an edit the sync just copied
    /// would read as one made in Dropbox. The next scan's rows are sorted afresh.
    @Test func rowsReadBeforeTheLastSyncKeepTheirGroups() throws {
        let scratch = try OneWaySyncControllerTests.Scratch()
        let synced: Int64 = 1_789_990_000
        let (controller, _) = scratch.controller(state: OneWaySyncSavedState(lastSyncAt: synced))
        func rows() -> [FileDifference] {
            [Self.row("Legal/Will.pdf", .missingOnLeft, dropbox: (3, 0),
                      leftRoot: scratch.iCloud.path, rightRoot: scratch.dropbox.path)]
        }
        let read = rows()
        let readAt = Date(timeIntervalSince1970: TimeInterval(synced + 10))
        #expect(controller.differenceGroups(read, scannedAt: readAt)?.byID[read[0].id] == .toSync)

        var record = scratch.record
        record.files = []
        controller.adopt(record, state: OneWaySyncSavedState(lastSyncAt: synced + 100))
        #expect(controller.differenceGroups(read, scannedAt: readAt)?.byID[read[0].id] == .toSync,
                "a row read before the sync was sorted against what it wrote")
        let again = rows()
        let later = Date(timeIntervalSince1970: TimeInterval(synced + 200))
        #expect(controller.differenceGroups(again, scannedAt: later)?.byID[again[0].id] == .onlyInDropbox,
                "the next scan's rows kept the old groups")
        #expect(controller.differenceGroups(read, scannedAt: later)?.byID[read[0].id] == .onlyInDropbox,
                "a newer scan left the carried groups in place")
    }

    /// The sorter is built once for a record, the files stopped, the settings and the folders
    /// compared, and again when any of them changes; its answers are remembered by row.
    @Test func theSorterIsBuiltAgainOnlyWhenWhatItReadsChanges() throws {
        let scratch = try OneWaySyncControllerTests.Scratch()
        let (controller, _) = scratch.controller(state: OneWaySyncSavedState(lastSyncAt: 1_789_990_000))
        let rows = [Self.row("Legal/Will.pdf", .differentDates, iCloud: (3, 0), dropbox: (4, 9),
                             leftRoot: scratch.iCloud.path, rightRoot: scratch.dropbox.path)]
        #expect(controller.differenceGroups(rows)?.byID[rows[0].id] == .changedInDropbox)
        #expect(controller.differenceGroups(rows) != nil)
        #expect(controller.compareSorterBuilds == 1, "a render built the sorter again")

        var settings = OneWaySyncSettings()
        settings.whenEdited = .useICloud
        controller.adopt(scratch.record, state: OneWaySyncSavedState(settings: settings, lastSyncAt: 1_789_990_000))
        #expect(controller.differenceGroups(rows)?.byID[rows[0].id] == .toSync, "new settings kept the old answers")
        #expect(controller.compareSorterBuilds == 2)

        try controller.save(OneWaySyncExclusions(files: [OneWaySyncExclusion(iCloudPath: "Legal/Will.pdf",
                                                                             dropboxPath: "Legal/Will.pdf", stoppedAt: 1)]))
        #expect(controller.differenceGroups(rows)?.byID[rows[0].id] == .notSynced, "a file stopped kept its old answer")
        #expect(controller.compareSorterBuilds == 3)
    }

    /// Two folders are the sync's pair only at the same place on both sides, either way round.
    @Test func thePairIsTheSamePlaceOnBothSides() throws {
        let scratch = try OneWaySyncControllerTests.Scratch()
        let (controller, _) = scratch.controller()
        let iCloud = scratch.iCloud.path, dropbox = scratch.dropbox.path
        #expect(controller.showsCounterparts(iCloud, dropbox))
        #expect(controller.showsCounterparts(dropbox + "/Legal", iCloud + "/Legal"))
        #expect(controller.showsCounterparts(iCloud + "/Legal/Wills", dropbox + "/legal/wills"))
        #expect(!controller.showsCounterparts(iCloud + "/Legal", dropbox), "a synced folder against the parent")
        #expect(!controller.showsCounterparts(iCloud + "/Legal", dropbox + "/Legal/Wills"))
        #expect(!controller.showsCounterparts(iCloud, iCloud), "iCloud twice")
    }

    /// The selection bar's "synced from iCloud" is for the sync's copies: not the Dropbox folder
    /// that holds them, nor a folder above it, nor a Dropbox-only file, though the sync refuses to
    /// move the first two as well.
    @Test func aSyncedCopyIsACopyNotWhatHoldsOne() throws {
        let scratch = try OneWaySyncControllerTests.Scratch()
        let (controller, _) = scratch.controller()
        let dropbox = scratch.dropbox
        #expect(controller.isSyncedCopy(dropbox.appendingPathComponent("Legal/Will.pdf").path))
        #expect(controller.isSyncedCopy(dropbox.appendingPathComponent("legal").path))
        #expect(!controller.isSyncedCopy(dropbox.path), "the Dropbox parent")
        #expect(controller.refusal(forChanging: [dropbox.path]) != nil, "the guard on the guard")
        #expect(!controller.isSyncedCopy(dropbox.deletingLastPathComponent().path), "a folder above it")
        #expect(!controller.isSyncedCopy(dropbox.appendingPathComponent("Legal/Mine.pdf").path), "Dropbox's own")
        #expect(!controller.isSyncedCopy(scratch.iCloud.appendingPathComponent("Legal/Will.pdf").path), "iCloud's side")
    }

    // MARK: What the bar says

    static let now = Date(timeIntervalSince1970: 1_790_000_000)
    static let synced = now.addingTimeInterval(-3_600)

    static func verdict(_ ladder: OneWaySyncLadder, counts: [OneWaySyncDifferenceGroup: Int] = [:],
                        comparedAt: Date? = now, firstNeedsYou: String? = nil,
                        progress: OneWaySyncPassProgress? = nil) -> OneWaySyncCompareVerdict {
        OneWaySyncCompareVerdict.make(ladder: ladder, firstNeedsYou: firstNeedsYou, progress: progress, counts: counts,
                                      total: counts.values.reduce(0, +), comparedAt: comparedAt, lastSyncAt: synced, now: now)
    }

    /// The verdict leads with its count, so the bar reads as one line, and the counts after it
    /// leave out the one it already gave.
    @Test func whatWaitsToSyncLeadsWithItsCount() {
        let clock = OneWaySyncWords.when(Self.synced, now: Self.now)
        let counts: [OneWaySyncDifferenceGroup: Int] = [.toSync: 3, .onlyInDropbox: 7, .notSynced: 2]
        let verdict = Self.verdict(.upToDate(asOf: Self.synced, skipped: 0), counts: counts)
        #expect(verdict.head == "3 changes to sync")
        #expect(verdict.detail == "last synced \(clock)")
        #expect(verdict.action == .syncNow)
        #expect(verdict.mark == .accent)
        #expect(verdict.pillTitle == "3 changes to sync · Sync Now")
        #expect(verdict.chips(counts) == [.onlyInDropbox, .notSynced])
        #expect(Self.verdict(.changes(1, since: Self.synced), counts: [.toSync: 1]).head == "1 change to sync")
    }

    /// A deletion inside its 30 minutes isn't something Sync Now carries: it leaves the count, and
    /// alone, the sync's own words say when it can go.
    @Test func deletionsNotDueAreNotOfferedToSync() {
        let counts: [OneWaySyncDifferenceGroup: Int] = [.toSync: 3, .onlyInDropbox: 2]
        func verdict(_ ladder: OneWaySyncLadder, notDue: Int) -> OneWaySyncCompareVerdict {
            OneWaySyncCompareVerdict.make(ladder: ladder, firstNeedsYou: nil, progress: nil, counts: counts, total: 5, notDue: notDue,
                                          comparedAt: Self.now, lastSyncAt: Self.synced, now: Self.now)
        }
        #expect(verdict(.upToDate(asOf: Self.synced, skipped: 0), notDue: 1).head == "2 changes to sync")
        let after = Self.now.addingTimeInterval(600)
        let waiting = verdict(.deletions(3, after: after), notDue: 3)
        #expect(waiting.head == "3 deletions can sync after \(OneWaySyncLadder.clock(after, now: Self.now))")
        #expect(waiting.action == nil)
        #expect(waiting.chips(counts) == [.onlyInDropbox])
        #expect(verdict(.deletions(3, after: Self.now), notDue: 3).action == .syncNow)
    }

    /// When a row in Dropbox alone can go: once a sync saw it gone, a folder by its last file.
    @Test func aRowGoneFromICloudKnowsWhenItCanGo() throws {
        var record = Self.record()
        record.files[0].iCloudGoneSince = 10_000
        record.files[1].iCloudGoneSince = 20_000
        let index = OneWaySyncCompareIndex(record: record, exclusions: OneWaySyncExclusions(), settings: OneWaySyncSettings(),
                                           shared: ["Finance/Songs"])
        let sorter = try #require(OneWaySyncDifferenceSorter(index: index, iCloudParent: Self.iCloud, dropboxParent: Self.dropbox,
                                                             leftRoot: Self.iCloud, rightRoot: Self.dropbox, rowRoots: (Self.iCloud, Self.dropbox)))
        #expect(sorter.removalDue(Self.row("Finance/Will.pdf", .missingOnLeft, dropbox: (3, 1_000))) == Date(timeIntervalSince1970: 11_800))
        #expect(sorter.removalDue(Self.row("Finance/2026", .missingOnLeft, dropbox: (0, 1), folder: true)) == Date(timeIntervalSince1970: 21_800))
        #expect(sorter.removalDue(Self.row("Finance/Matched.pdf", .missingOnLeft, dropbox: (3, 5_000))) == nil)
        // A folder shared in iCloud is never the sync's to carry.
        #expect(sorter.group(of: Self.row("Finance/Songs/a.mp3", .missingOnRight, iCloud: (3, 1))) == .notSynced)
        #expect(sorter.group(of: Self.row("Finance/Songs 2/a.mp3", .missingOnRight, iCloud: (3, 1))) == .toSync)
    }

    /// Compare scans again after the sync writes, so a scan older than the last sync is a
    /// moment's gap: its rows to sync aren't claimed, nor counted beside the sync's own words,
    /// where "3 to sync" would contradict "Dropbox is up to date".
    @Test func aScanOlderThanTheLastSyncClaimsNothingToSync() {
        let older = Self.synced.addingTimeInterval(-60)
        let counts: [OneWaySyncDifferenceGroup: Int] = [.toSync: 3, .onlyInDropbox: 2]
        let verdict = Self.verdict(.upToDate(asOf: Self.synced, skipped: 0), counts: counts, comparedAt: older)
        #expect(verdict.head == "Dropbox is up to date")
        #expect(verdict.chips(counts) == [.onlyInDropbox])
        let changes = Self.verdict(.changes(2, since: Self.synced), counts: counts, comparedAt: older)
        #expect(changes.action == .syncNow && changes.chips(counts) == [.onlyInDropbox])
    }

    @Test func nothingToSyncSaysDropboxIsUpToDateOrBothMatch() {
        let clock = OneWaySyncWords.when(Self.synced, now: Self.now)
        let yours = Self.verdict(.upToDate(asOf: Self.synced, skipped: 0), counts: [.onlyInDropbox: 7])
        #expect(yours.head == "Dropbox is up to date" && yours.detail == "synced \(clock)")
        #expect(yours.action == nil && yours.mark == .ok)
        #expect(yours.chips([.onlyInDropbox: 7]) == [.onlyInDropbox])
        let match = Self.verdict(.upToDate(asOf: Self.synced, skipped: 0))
        #expect(match.head == "iCloud and Dropbox match" && match.action == .scanAgain)
    }

    /// Changes the panes don't show (another synced folder, or since the scan) keep the sync's
    /// own words and its Sync Now.
    @Test func changesElsewhereKeepTheSyncsWords() {
        let clock = OneWaySyncWords.when(Self.synced, now: Self.now)
        let elsewhere = Self.verdict(.changes(4, since: Self.synced), counts: [.onlyInDropbox: 7])
        #expect(elsewhere.head == "4 changes since \(clock)" && elsewhere.action == .syncNow)
        let unknown = Self.verdict(.changesMayBeWaiting(since: Self.synced))
        #expect(unknown.head == "Changes may be waiting" && unknown.detail == "last synced \(clock)")
    }

    /// What stops or holds the sync comes first, whatever Compare counts.
    @Test func whatHoldsTheSyncComesFirst() {
        let counts: [OneWaySyncDifferenceGroup: Int] = [.toSync: 3]
        let stopped = Self.verdict(.stopped("Sync stopped: the Dropbox app isn’t running"), counts: counts)
        #expect(stopped.head == "Sync stopped" && stopped.detail == "the Dropbox app isn’t running")
        #expect(stopped.action == .showSync && stopped.mark == .hold)
        #expect(stopped.pillTitle == "Sync stopped: the Dropbox app isn’t running")
        #expect(stopped.chips(counts) == [.toSync])
        let one = Self.verdict(.needsYou(1), counts: counts, firstNeedsYou: "Will.pdf was edited in Dropbox")
        #expect(one.head == "Will.pdf was edited in Dropbox" && one.action == .review)
        #expect(Self.verdict(.needsYou(3), counts: counts).head == "3 need you")
        let paused = Self.verdict(.paused(since: Self.synced), counts: counts)
        #expect(paused.head == "Sync paused" && paused.action == .resume)
        let syncing = Self.verdict(.syncing("Syncing 2"), counts: counts, progress: .syncing(done: 3, of: 5))
        #expect(syncing.head == "Syncing to Dropbox" && syncing.detail == "2 left" && syncing.mark == .spinner)
        #expect(syncing.action == nil)
        #expect(Self.verdict(.notYetSynced, counts: counts).head == "Not synced yet")
    }

    /// The list's sections: one per thing the sync does, in a fixed order, rows in the sort's
    /// order, every group with rows given a header.
    @Test func theListGroupsByWhatTheSyncDoes() {
        let rows = [Self.row("Finance/Mine.pdf", .missingOnLeft), Self.row("Finance/New.pdf", .missingOnRight),
                    Self.row("Other/A.pdf", .missingOnRight), Self.row("Finance/Next.pdf", .missingOnRight)]
        let groups = OneWaySyncDifferenceGroups(byID: [rows[0].id: .onlyInDropbox, rows[1].id: .toSync,
                                                       rows[2].id: .notSynced, rows[3].id: .toSync],
                                                counts: [.onlyInDropbox: 1, .toSync: 2, .notSynced: 1])
        let sections = DifferenceGrouping.syncSections(rows, groups: groups)
        #expect(sections.map(\.syncGroup) == [.toSync, .onlyInDropbox, .notSynced])
        #expect(DifferencesView.sectionsFolded(showing: .onlyInDropbox)
                == Set([OneWaySyncDifferenceGroup.toSync, .changedInDropbox, .alreadySynced, .notSynced].map(\.sectionKey)),
                "a count's click folds every other group")
        #expect(sections.map(\.title) == ["To sync", "Only in Dropbox", "Not synced"])
        #expect(sections[0].rows.map(\.id) == [rows[1].id, rows[3].id])
        #expect(DifferenceGrouping.sections(rows).allSatisfy { $0.syncGroup == nil }, "a folder's section")
        let one = DifferenceGrouping.syncSections([rows[0]], groups: groups)
        #expect(one.count == 1, "a lone group still says why its rows are there")
    }
}
