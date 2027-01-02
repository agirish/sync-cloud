import Foundation
import Testing
@testable import Sync

/// Folders shared in iCloud sync like any other. One someone else shared with you can also go
/// because they stopped sharing it, so its removals wait for an answer.
@Suite struct OneWaySyncSharedFolderTests {
    typealias Sync = OneWaySyncRunTests.Sync
    let run = OneWaySyncRunTests()
    static let share = "Family/Songs"

    /// A synced `Family` with `Family/Songs` shared with you.
    private func shared(_ world: OneWayDiskWorld, files: [String] = ["Family/Songs/a.mp3", "Family/Songs/Old/b.mp3"],
                        others: [String] = ["Family/c.pdf"]) async throws -> Sync {
        for path in files + others { try run.write(world, .iCloud, path, path) }
        let sync = try Sync(world: world, folders: ["Family"])
        sync.sharedWithYou = [Self.share]
        try await sync.run()
        return sync
    }

    private func delete(_ world: OneWayDiskWorld, _ path: String) throws {
        try FileManager.default.removeItem(at: world.iCloud.appendingPathComponent(path))
    }

    private func later(_ sync: Sync) { sync.now = sync.now.addingTimeInterval(31 * 60) }

    private func rows(_ look: OneWaySyncLook, _ sync: Sync) -> [OneWaySyncNotice] {
        OneWaySyncRows.rows(for: look, knownUnsynced: [], at: sync.now)
    }

    // MARK: Like any other folder

    @Test func addingEditingAndDeletingInASharedFolderSyncs() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await shared(world)
        #expect(world.read(.dropbox, "Family/Songs/a.mp3") == "Family/Songs/a.mp3")
        #expect(sync.look().skipped.isEmpty)
        try run.write(world, .iCloud, "Family/Songs/new.mp3", "new")
        try run.write(world, .iCloud, "Family/Songs/Old/b.mp3", "edited")
        try delete(world, "Family/Songs/a.mp3")
        try await sync.run()
        later(sync)
        try await sync.run()
        #expect(world.read(.dropbox, "Family/Songs/new.mp3") == "new")
        #expect(world.read(.dropbox, "Family/Songs/Old/b.mp3") == "edited")
        #expect(world.read(.dropbox, "Family/Songs/a.mp3") == nil, "the folder is still there, so this is a deletion like any other")
    }

    /// A synced folder itself shared is synced too, and neither stops nor names a share below it.
    @Test func aSyncedFolderSharedWithYouSyncs() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Family/Songs/a.mp3", "a")
        let sync = try Sync(world: world, folders: ["Family"])
        sync.sharedWithYou = ["Family", "Family/Songs"]
        let look = sync.look()
        #expect(look.iCloud.listing.foldersSharedWithYou.isEmpty)
        #expect(look.plan.waits.isEmpty)
        try await sync.run()
        #expect(world.read(.dropbox, "Family/Songs/a.mp3") == "a")
    }

    /// The upgrade: copies Dropbox already had of a folder skipped until now are matched up, with
    /// nothing copied or removed.
    @Test func copiesDropboxAlreadyHasAreMatched() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Family/c.pdf", "c")
        let sync = try Sync(world: world, folders: ["Family"])
        try await sync.run()
        for side in [OneWaySyncSide.iCloud, .dropbox] { try run.write(world, side, "Family/Songs/a.mp3", "a") }
        let look = sync.look()
        #expect(look.plan.steps.map(\.action) == [.adopt(iCloudPath: "Family/Songs/a.mp3", dropboxPath: "Family/Songs/a.mp3")])
        #expect(look.plan.dropboxOnly.isEmpty)
    }

    /// Everything inside a share answers as shared: only the outermost is the share. Dropbox's
    /// folders are never asked.
    @Test func onlyTheOutermostShareIsNamed() throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for side in [OneWaySyncSide.iCloud, .dropbox] {
            for path in ["Family/Songs/Old/a.mp3", "Family/Plain/b.pdf", "Other/Songs/c.mp3"] { try run.write(world, side, path, "x") }
        }
        var iCloud = OneWaySyncLister(side: .iCloud, parent: world.iCloud)
        iCloud.isSharedWithYou = { $0.path.contains("/Songs") }
        #expect(iCloud.list(syncedFolders: ["Family"], alsoInside: ["Other"]).listing.foldersSharedWithYou == ["Family/Songs"])
        var dropbox = OneWaySyncLister(side: .dropbox, parent: world.dropbox)
        dropbox.isSharedWithYou = { _ in true }
        #expect(dropbox.list(syncedFolders: ["Family"]).listing.foldersSharedWithYou.isEmpty)
    }

    /// Dropbox's sharing is unchanged: a folder macOS reports as shared there isn't synced.
    @Test func aFolderSharedInDropboxIsStillExcluded() throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for side in [OneWaySyncSide.iCloud, .dropbox] { try run.write(world, side, "Family/Songs/a.mp3", "a") }
        for (side, parent) in [(OneWaySyncSide.iCloud, world.iCloud), (.dropbox, world.dropbox)] {
            var lister = OneWaySyncLister(side: side, parent: parent)
            lister.isShared = { $0.lastPathComponent == "Songs" }
            let item = lister.list(syncedFolders: ["Family"]).listing.items.first { $0.path == "Family/Songs/a.mp3" }
            #expect(item?.isExcluded == (side == .dropbox))
        }
    }

    @Test func onlySomeoneElsesShareCounts() {
        #expect(!OneWaySyncLister.isSomeoneElses(isShared: true, role: .owner))
        #expect(OneWaySyncLister.isSomeoneElses(isShared: true, role: .participant))
        #expect(OneWaySyncLister.isSomeoneElses(isShared: true, role: nil), "shared, and not said whose: asked about")
        #expect(!OneWaySyncLister.isSomeoneElses(isShared: false, role: nil))
        #expect(!OneWaySyncLister.isSomeoneElses(isShared: nil, role: nil))
    }

    // MARK: Gone whole

    /// Gone whole, its files wait past their 30 minutes, whatever their number, and the rest of the
    /// synced folder's deletions go ahead.
    @Test func aFolderSharedWithYouThatGoesWaitsForYou() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await shared(world)
        try delete(world, Self.share)
        try delete(world, "Family/c.pdf")
        try await sync.run()
        #expect(rows(sync.look(), sync).isEmpty, "inside its 30 minutes nothing is asked")
        later(sync)
        let result = try await sync.run()
        #expect(world.read(.dropbox, "Family/Songs/a.mp3") != nil)
        #expect(world.read(.dropbox, "Family/Songs/Old/b.mp3") != nil)
        #expect(world.read(.dropbox, "Family/c.pdf") == nil)
        #expect(result.look.plan.waits.map(\.reason) == Array(repeating: .folderSharedWithYouGone(Self.share), count: 2))

        let look = sync.look()
        let row = try #require(rows(look, sync).first)
        #expect(rows(look, sync).count == 1)
        #expect(row.id == "ows:folder:Family/Songs:share-gone")
        #expect(row.title == "Songs is gone from iCloud")
        #expect(row.detail == "A folder shared with you: it was deleted, or sharing stopped. Dropbox keeps its 2 files until you review them.")
        #expect(row.buttons == [.review])
        #expect(OneWaySyncAnswers.pendingRemovals(in: look, folder: Self.share).map(\.iCloudPath)
            == ["Family/Songs/Old/b.mp3", "Family/Songs/a.mp3"])
        #expect(OneWaySyncAnswers.pendingRemovals(in: look, folder: "Family").isEmpty, "the limit's list is its own")
        #expect(OneWaySyncAnswers.recordedRemovals(in: sync.record, folder: Self.share, now: sync.now).count == 2)
        #expect(OneWaySyncAnswers.recordedRemovals(in: sync.record, folder: "Family/Other", now: sync.now).isEmpty)
        #expect(OneWaySyncAnswers.recordedRemovals(in: sync.record, folder: "Family", now: sync.now).isEmpty)
        #expect(OneWaySyncAnswers.recordedRemovals(in: sync.record, folder: nil, now: sync.now).count == 2)
        // Waits as long as it takes.
        try await sync.run()
        #expect(world.read(.dropbox, "Family/Songs/a.mp3") != nil)
    }

    @Test func confirmedItsFilesAndFoldersGo() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await shared(world)
        try delete(world, Self.share)
        try await sync.run()
        later(sync)
        try await sync.run()
        sync.state.confirmed = OneWaySyncAnswers.pendingRemovals(in: sync.look(), folder: Self.share).map(\.record)
        #expect(sync.state.confirmed.count == 2)
        try await sync.run()
        #expect(OneWaySyncDisk.kind(at: world.dropbox.appendingPathComponent(Self.share).path) == nil)
        #expect(rows(sync.look(), sync).isEmpty)
    }

    @Test func keptInDropboxItIsNoLongerAskedAbout() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await shared(world)
        try delete(world, Self.share)
        try await sync.run()
        later(sync)
        try await sync.run()
        let look = sync.look()
        (sync.record, _) = OneWaySyncAnswers.keepInDropbox(OneWaySyncAnswers.pendingRemovals(in: look, folder: Self.share), look: look,
                                                          record: sync.record, exclusions: OneWaySyncExclusions(), now: sync.now)
        try await sync.run()
        #expect(world.read(.dropbox, "Family/Songs/a.mp3") != nil)
        #expect(sync.look().plan.waits.isEmpty)
        #expect(sync.look().plan.dropboxOnly.count == 2)
    }

    /// Shared with you again, it is as it was.
    @Test func backAgainNothingWaits() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await shared(world)
        let aside = world.root.appendingPathComponent("aside")
        try FileManager.default.moveItem(at: world.iCloud.appendingPathComponent(Self.share), to: aside)
        try await sync.run()
        later(sync)
        try await sync.run()
        #expect(!sync.look().plan.waits.isEmpty)
        try FileManager.default.moveItem(at: aside, to: world.iCloud.appendingPathComponent(Self.share))
        try await sync.run()
        #expect(sync.look().plan.waits.isEmpty)
        #expect(sync.look().plan.steps.isEmpty)
        #expect(sync.record.files.allSatisfy { $0.iCloudGoneSince == nil })
    }

    /// A folder you own and share is like any other: gone, it goes.
    @Test func aFolderYouShareGoesWithoutAsking() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await shared(world)
        sync.sharedWithYou = []
        try await sync.run()
        #expect(sync.record.files.allSatisfy { $0.sharedWithYouIn == nil }, "no longer someone else's: forgotten")
        try delete(world, Self.share)
        try await sync.run()
        later(sync)
        try await sync.run()
        #expect(world.read(.dropbox, "Family/Songs/a.mp3") == nil)
    }

    /// A folder of your own at its name isn't it, made before the first sync without it or after.
    @Test(arguments: [true, false]) func anotherFolderAtItsNameDoesNotAnswer(beforeTheNextSync: Bool) async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await shared(world)
        try delete(world, Self.share)
        sync.sharedWithYou = []
        if beforeTheNextSync { try run.write(world, .iCloud, "Family/Songs/mine.mp3", "mine") }
        try await sync.run()
        later(sync)
        if !beforeTheNextSync { try run.write(world, .iCloud, "Family/Songs/mine.mp3", "mine") }
        try await sync.run()
        try await sync.run()
        #expect(world.read(.dropbox, "Family/Songs/a.mp3") != nil)
        #expect(world.read(.dropbox, "Family/Songs/mine.mp3") == "mine")
        #expect(OneWaySyncAnswers.pendingRemovals(in: sync.look(), folder: Self.share).count == 2)
    }

    /// An answer saved for an edit, before the files went, isn't one for their removal.
    @Test func anAnswerFromBeforeItWentIsNotForItsRemoval() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await shared(world)
        sync.state.confirmed = sync.record.files.map(\.key)
        try delete(world, Self.share)
        try await sync.run()
        later(sync)
        try await sync.run()
        #expect(world.read(.dropbox, "Family/Songs/a.mp3") != nil)
        #expect(rows(sync.look(), sync).map(\.title) == ["Songs is gone from iCloud"])
    }

    /// The synced folder renamed and back, held while it was: the share is where it was, so a file
    /// deleted from it goes.
    @Test func aSyncedFolderRenamedAndBackRaisesNoQuestion() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await shared(world)
        try delete(world, "Family/Songs/a.mp3")
        try run.move(world, .iCloud, "Family", "Home")
        sync.sharedWithYou = ["Home/Songs"]
        try await sync.run()
        try run.move(world, .iCloud, "Home", "Family")
        sync.sharedWithYou = [Self.share]
        try await sync.run()
        later(sync)
        #expect(sync.look().plan.waits.isEmpty)
        try await sync.run()
        #expect(world.read(.dropbox, "Family/Songs/a.mp3") == nil)
    }

    /// *Rename Dropbox's Too* renames the share's recorded place with the files'.
    @Test func renamingDropboxsFolderTooCarriesTheShare() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await shared(world)
        try run.move(world, .iCloud, "Family", "Home")
        sync.sharedWithYou = ["Home/Songs"]
        try await sync.run()
        sync.record = try OneWaySyncAnswers.renameDropboxFolderToo("Family", look: sync.look(), writer: world.writer(at: sync.now))
        #expect(Set(sync.record.files.compactMap(\.sharedWithYouIn)) == ["Home/Songs"])
    }

    /// Renamed, by itself or with a folder above it, it isn't gone: one file deleted from it goes.
    @Test(arguments: [("Family/Songs", "Family/Tunes", "Family/Tunes"), ("Family/Kids", "Family/Children", "Family/Children/Songs")])
    func renamedItIsNotGone(from: String, to: String, share: String) async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let old = from == "Family/Songs" ? from : from + "/Songs"
        try run.write(world, .iCloud, old + "/a.mp3", "a")
        try run.write(world, .iCloud, old + "/b.mp3", "bb")
        let sync = try Sync(world: world, folders: ["Family"])
        sync.sharedWithYou = [old]
        try await sync.run()
        try delete(world, old + "/a.mp3")
        try run.move(world, .iCloud, from, to)
        sync.sharedWithYou = [share]
        try await sync.run()
        later(sync)
        #expect(sync.look().plan.waits.isEmpty)
        try await sync.run()
        #expect(world.read(.dropbox, share + "/a.mp3") == nil)
        #expect(world.read(.dropbox, share + "/b.mp3") == "bb")
    }

    /// With the whole sync stopped for its limit too, its one row counts and lists both.
    @Test func withTheWholeSyncStoppedOneReviewListsBoth() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let many = (0..<51).map { "Family/Many/\($0).pdf" }
        let sync = try await shared(world, others: many)
        try delete(world, Self.share)
        try delete(world, "Family/Many")
        try await sync.run()
        later(sync)
        let look = sync.look()
        #expect(look.plan.stop == .overRemovalLimitAcrossFolders(count: 53))
        #expect(OneWaySyncAnswers.pendingRemovals(in: look, folder: nil).count == 53)
        #expect(rows(look, sync).filter { $0.kind == .needsYou }.count == 1)
    }

    /// Over one folder's limit, the limit's row and the share's each count their own.
    @Test func overOneFoldersLimitEachRowCountsItsOwn() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let many = (0..<30).map { "Family/Many/\($0).pdf" }
        let sync = try await shared(world, others: many)
        try delete(world, Self.share)
        try delete(world, "Family/Many")
        try await sync.run()
        later(sync)
        let look = sync.look()
        #expect(rows(look, sync).map(\.title) == ["Family: 30 removals wait for you", "Songs is gone from iCloud"])
        #expect(OneWaySyncAnswers.pendingRemovals(in: look, folder: "Family").count == 30)
    }

    /// A record saved before, without the field, reads; and one with it keeps it.
    @Test func theShareIsSavedWithTheRecord() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await shared(world)
        let data = try JSONEncoder().encode(sync.record)
        let back = try JSONDecoder().decode(OneWaySyncRecord.self, from: data)
        #expect(Set(back.files.filter { $0.sharedWithYouIn == Self.share }.map(\.iCloudPath)) == ["Family/Songs/a.mp3", "Family/Songs/Old/b.mp3"])
        let old = String(decoding: data, as: UTF8.self).replacingOccurrences(of: #""sharedWithYouIn":"Family\/Songs","#, with: "")
            .replacingOccurrences(of: #","sharedWithYouIn":"Family\/Songs""#, with: "")
        #expect(!old.contains("sharedWithYouIn"))
        #expect(try JSONDecoder().decode(OneWaySyncRecord.self, from: Data(old.utf8)).files.count == 3)
    }
}
