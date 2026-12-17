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

    /// Finance syncs; Will.pdf was synced at 3 bytes and second 1,000; Stopped.pdf the user stopped
    /// syncing; Refused.pdf Dropbox refused. Other isn't synced.
    static func record() -> OneWaySyncRecord {
        var record = OneWaySyncRecord(
            binding: OneWaySyncBinding(hardwareID: "HW", iCloudAccount: "A", dropboxAccountFolder: "/Scratch", dataVolumeUUID: "V"),
            iCloudParent: OneWaySyncParentRecord(path: iCloud), dropboxParent: OneWaySyncParentRecord(path: dropbox))
        record.syncedFolders = [OneWaySyncFolderRecord(key: 1, iCloudPath: "Finance", dropboxPath: "Finance", firstRunCompleted: true)]
        record.subfolders = [OneWaySyncFolderRecord(key: 2, iCloudPath: "Finance/2026", dropboxPath: "Finance/2026", firstRunCompleted: true)]
        record.files = [OneWaySyncFileRecord(key: 3, iCloudPath: "Finance/Will.pdf", dropboxPath: "Finance/Will.pdf",
                                             iCloudID: 10, dropboxID: 20, size: 3, modified: 1_000),
                        OneWaySyncFileRecord(key: 4, iCloudPath: "Finance/2026/W-2.pdf", dropboxPath: "Finance/2026/W-2.pdf",
                                             iCloudID: 11, dropboxID: 21, size: 5, modified: 2_000)]
        record.refused = [OneWaySyncRefusedFile(iCloudPath: "Finance/Refused.pdf", iCloudID: 12, size: 1, modified: 1, changed: nil,
                                                dropboxPath: "Finance/Refused.pdf", record: nil, why: "too big", refusedAt: 1)]
        record.nextKey = 5
        return record
    }

    static func sorter(settings: OneWaySyncSettings = OneWaySyncSettings(), left: String = OneWaySyncCompareTests.iCloud,
                       right: String = OneWaySyncCompareTests.dropbox,
                       looseFiles: Bool = false) -> OneWaySyncDifferenceSorter? {
        var record = record()
        if looseFiles { record.looseFiles = OneWaySyncLooseFiles(key: 9, firstRunCompleted: true) }
        let exclusions = OneWaySyncExclusions(files: [OneWaySyncExclusion(iCloudPath: "Finance/Stopped.pdf",
                                                                           dropboxPath: "Finance/Stopped.pdf", stoppedAt: 1)])
        let index = OneWaySyncCompareIndex(record: record, exclusions: exclusions, settings: settings)
        return OneWaySyncDifferenceSorter(index: index, iCloudParent: iCloud, dropboxParent: dropbox, leftRoot: left, rightRoot: right)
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
    }

    /// Edited in Dropbox since the record, whatever iCloud did, waits for the user while the
    /// settings say to ask, as the planner does; with *Use iCloud's* it is overwritten.
    @Test func aSyncedFileChangedInDropboxWaitsWhileTheSettingsAsk() throws {
        let sorter = try #require(Self.sorter())
        let editedInDropbox = Self.row("Finance/Will.pdf", .differentDates, iCloud: (3, 1_000), dropbox: (4, 5_000))
        #expect(sorter.group(of: editedInDropbox) == .changedInDropbox)
        let editedOnBoth = Self.row("Finance/Will.pdf", .differentDates, iCloud: (9, 6_000), dropbox: (4, 5_000))
        #expect(sorter.group(of: editedOnBoth) == .changedInDropbox)
        let editedInICloud = Self.row("Finance/Will.pdf", .differentDates, iCloud: (9, 6_000), dropbox: (3, 1_001))
        #expect(sorter.group(of: editedInICloud) == .toSync, "Dropbox's copy is the one recorded, a second off")
        let useICloud = try #require(Self.sorter(settings: OneWaySyncSettings(whenEdited: .useICloud)))
        #expect(useICloud.group(of: editedInDropbox) == .toSync)
        // A file both sides have that the record doesn't: the sync settles it as it copies.
        #expect(sorter.group(of: Self.row("Finance/Both.pdf", .differentDates, iCloud: (1, 1), dropbox: (2, 2))) == .toSync)
    }

    @Test func aSyncedFileDeletedInDropboxIsPutBackUnlessTheSettingsAsk() throws {
        let deleted = Self.row("Finance/Will.pdf", .missingOnRight, iCloud: (3, 1_000))
        #expect(try #require(Self.sorter()).group(of: deleted) == .toSync)
        let ask = try #require(Self.sorter(settings: OneWaySyncSettings(whenDeletedRenamedOrMoved: .askMe)))
        #expect(ask.group(of: deleted) == .changedInDropbox)
        #expect(ask.group(of: Self.row("Finance/New.pdf", .missingOnRight, iCloud: (4, 5))) == .toSync,
                "never synced: nothing was deleted")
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

    @Test func onlyTheSyncsTwoSidesAreSorted() {
        #expect(Self.sorter(left: Self.iCloud, right: "/Scratch/OneDrive") == nil)
        #expect(Self.sorter(left: Self.iCloud, right: Self.iCloud + "/Finance") == nil, "iCloud twice")
        #expect(Self.sorter(left: Self.iCloud + "x", right: Self.dropbox) == nil, "a name that merely starts like the parent")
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

    /// Compare scans again after the sync writes, so a scan older than the last sync is a
    /// moment's gap: its rows to sync aren't claimed, and the sync's own words stand.
    @Test func aScanOlderThanTheLastSyncClaimsNothingToSync() {
        let older = Self.synced.addingTimeInterval(-60)
        let verdict = Self.verdict(.upToDate(asOf: Self.synced, skipped: 0), counts: [.toSync: 3], comparedAt: older)
        #expect(verdict.head == "Dropbox is up to date")
        #expect(verdict.chips([.toSync: 3]) == [.toSync])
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
        #expect(sections.map(\.title) == ["To sync", "Only in Dropbox", "Not synced"])
        #expect(sections[0].rows.map(\.id) == [rows[1].id, rows[3].id])
        #expect(DifferenceGrouping.sections(rows).allSatisfy { $0.syncGroup == nil }, "a folder's section")
        let one = DifferenceGrouping.syncSections([rows[0]], groups: groups)
        #expect(one.count == 1, "a lone group still says why its rows are there")
    }
}
