import Foundation
import os
import Testing
@testable import Sync

/// What a deletion in iCloud leaves behind and what is said of it: emptied Dropbox folders, the
/// deletions still inside their 30 minutes, the removal limit's count, and lookups that must stay
/// fast with thousands waiting.
@Suite struct OneWaySyncDeletionGapTests {
    typealias Sync = OneWaySyncRunTests.Sync
    let run = OneWaySyncRunTests()

    private func isFolder(_ world: OneWayDiskWorld, _ path: String) -> Bool {
        OneWaySyncDisk.kind(at: world.dropbox.appendingPathComponent(path).path) == .folder
    }

    private func deleteInICloud(_ world: OneWayDiskWorld, _ path: String) throws {
        try FileManager.default.removeItem(at: world.iCloud.appendingPathComponent(path))
    }

    /// Runs once to see the deletion and again once its 30 minutes are over.
    private func syncDeletions(_ sync: Sync) async throws {
        try await sync.run()
        sync.now = sync.now.addingTimeInterval(31 * 60)
        try await sync.run()
    }

    // MARK: Emptied folders

    @Test func aFolderDeletedInICloudLeavesNoEmptyFolderInDropbox() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for path in ["Jobs/Acme/2024/a.pdf", "Jobs/Acme/2025/b.pdf", "Jobs/Kept/c.pdf", "Jobs/Mine/d.pdf"] {
            try run.write(world, .iCloud, path, path)
        }
        let sync = try Sync(world: world, folders: ["Jobs"])
        try await sync.run()
        try run.write(world, .dropbox, "Jobs/Mine/own.txt", "only in Dropbox")
        try run.write(world, .dropbox, "Jobs/Acme/2024/.DS_Store", "finder")
        try deleteInICloud(world, "Jobs/Acme")
        try deleteInICloud(world, "Jobs/Mine")
        try deleteInICloud(world, "Jobs/Kept/c.pdf")
        try await syncDeletions(sync)

        #expect(!isFolder(world, "Jobs/Acme"))
        #expect(isFolder(world, "Jobs/Kept"), "iCloud still has the folder, empty")
        #expect(world.read(.dropbox, "Jobs/Mine/own.txt") == "only in Dropbox", "a folder holding anything stays")
        #expect(isFolder(world, "Jobs"))
    }

    /// Files first, the folder later: the later pass has no file to remove, only the folder.
    @Test func aFolderDeletedAfterItsFilesGoesToo() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Jobs/Acme/Old/a.pdf", "a")
        try run.write(world, .iCloud, "Jobs/b.pdf", "b")
        let sync = try Sync(world: world, folders: ["Jobs"])
        try await sync.run()
        try deleteInICloud(world, "Jobs/Acme/Old/a.pdf")
        try await syncDeletions(sync)
        #expect(isFolder(world, "Jobs/Acme/Old"), "iCloud still has it")
        try deleteInICloud(world, "Jobs/Acme")
        let result = try await sync.run()
        #expect(!isFolder(world, "Jobs/Acme"))
        #expect(result.emptiedFolders == ["Jobs/Acme/Old", "Jobs/Acme"])
    }

    /// A synced folder that is gone from iCloud waits as a whole, its empty folders included.
    @Test func aSyncedFolderGoneFromICloudKeepsItsEmptyFolders() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Jobs/Acme/a.pdf", "a")
        let sync = try Sync(world: world, folders: ["Jobs"])
        try await sync.run()
        try deleteInICloud(world, "Jobs/Acme/a.pdf")
        try await syncDeletions(sync)
        try deleteInICloud(world, "Jobs")
        let result = try await sync.run()
        #expect(result.emptiedFolders.isEmpty)
        #expect(isFolder(world, "Jobs/Acme"))
    }

    /// Nor while anything couldn't be listed: a folder not read looks like one that is gone.
    @Test func anUnreadFolderKeepsEveryEmptyFolder() async throws {
        let world = try OneWayDiskWorld()
        let locked = world.iCloud.appendingPathComponent("Jobs/Locked").path
        defer { chmod(locked, 0o755); world.remove() }
        try run.write(world, .iCloud, "Jobs/Acme/a.pdf", "a")
        try run.write(world, .iCloud, "Jobs/Locked/b.pdf", "b")
        let sync = try Sync(world: world, folders: ["Jobs"])
        try await sync.run()
        try deleteInICloud(world, "Jobs/Acme/a.pdf")
        try await syncDeletions(sync)
        try deleteInICloud(world, "Jobs/Acme")
        chmod(locked, 0)
        let unread = try await sync.run()
        #expect(unread.look.plan.notFullyListed == ["Jobs"], "the premise")
        #expect(unread.emptiedFolders.isEmpty)
        #expect(isFolder(world, "Jobs/Acme"))
        chmod(locked, 0o755)
        #expect(try await sync.run().emptiedFolders == ["Jobs/Acme"])
    }

    /// The unread folder holds back its own only: the record forgets the others', so they go now.
    @Test func anUnreadFolderHoldsBackItsOwnEmptyFoldersOnly() async throws {
        let world = try OneWayDiskWorld()
        let locked = world.iCloud.appendingPathComponent("Legal/Locked").path
        defer { chmod(locked, 0o755); world.remove() }
        try run.write(world, .iCloud, "Jobs/Acme/a.pdf", "a")
        try run.write(world, .iCloud, "Legal/Locked/b.pdf", "b")
        let sync = try Sync(world: world, folders: ["Jobs", "Legal"])
        try await sync.run()
        try deleteInICloud(world, "Jobs/Acme/a.pdf")
        try await syncDeletions(sync)
        try deleteInICloud(world, "Jobs/Acme")
        chmod(locked, 0)
        let result = try await sync.run()
        #expect(result.look.plan.notFullyListed == ["Legal"], "the premise")
        #expect(result.emptiedFolders == ["Jobs/Acme"])
    }

    /// A folder holding only empty folders goes with them; one holding a package, even an empty
    /// one, or a hidden file stays.
    @Test func emptyFoldersInsideADeletedOneGoWithIt() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for name in ["Empty", "Package", "Hidden"] { try run.write(world, .iCloud, "Jobs/\(name)/a.pdf", name) }
        let sync = try Sync(world: world, folders: ["Jobs"])
        try await sync.run()
        for path in ["Empty/One/Two", "Package/Letter.pages"] {
            try FileManager.default.createDirectory(at: world.dropbox.appendingPathComponent("Jobs/" + path), withIntermediateDirectories: true)
        }
        try world.write(.dropbox, "Jobs/Hidden/Sub/.keep", "")
        for name in ["Empty", "Package", "Hidden"] { try deleteInICloud(world, "Jobs/" + name) }
        try await sync.run()
        sync.now = sync.now.addingTimeInterval(31 * 60)
        let result = try await sync.run()
        #expect(result.emptiedFolders == ["Jobs/Empty/One/Two", "Jobs/Empty/One", "Jobs/Empty"])
        #expect(isFolder(world, "Jobs/Package/Letter.pages") && isFolder(world, "Jobs/Hidden/Sub"))
    }

    /// Cut short after a save of its progress, a pass leaves the next one the folders it emptied.
    @Test func aCrashAfterTheRemovalsStillLeavesNoEmptyFolder() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for path in ["Jobs/Acme/a.pdf", "Jobs/Zeta/z.pdf"] { try run.write(world, .iCloud, path, path) }
        let sync = try Sync(world: world, folders: ["Jobs"])
        try await sync.run()
        for name in ["Acme", "Zeta"] { try deleteInICloud(world, "Jobs/" + name) }
        try await sync.run()
        sync.now = sync.now.addingTimeInterval(31 * 60)
        // The "crash" comes before the second removal: Acme's file is gone and forgotten, its folder not.
        let atCrash = OSAllocatedUnfairLock<Data?>(initialState: nil)
        let store = sync.store, acme = world.dropbox.appendingPathComponent("Jobs/Acme")
        try await sync.apply(saveProgressEvery: 0, progress: { done, _ in
            if done == 1 { atCrash.withLock { $0 = try? Data(contentsOf: store.recordURL) } }
        })
        try #require(atCrash.withLock { $0 }).write(to: store.recordURL)
        try FileManager.default.createDirectory(at: acme, withIntermediateDirectories: false)
        guard case .ready(let saved, _, _) = store.loadRecord(on: OneWayWorld.binding) else { Issue.record("no record"); return }
        #expect(!saved.files.contains { $0.dropboxPath.hasPrefix("Jobs/Acme/") }, "the premise")
        sync.record = saved
        try await sync.run()
        #expect(!isFolder(world, "Jobs/Acme"))
    }

    /// A synced folder renamed in iCloud, with a new one made under its old name, waits as a whole.
    @Test func aRenamedSyncedFolderWhoseNameIsTakenKeepsItsEmptyFolders() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Jobs/Acme/a.pdf", "a")
        try run.write(world, .iCloud, "Jobs/b.pdf", "b")
        let sync = try Sync(world: world, folders: ["Jobs"])
        try await sync.run()
        try deleteInICloud(world, "Jobs/Acme/a.pdf")
        try await syncDeletions(sync)
        #expect(isFolder(world, "Jobs/Acme"), "the premise: empty on both sides")
        try run.move(world, .iCloud, "Jobs", "Jobs 2025")
        try FileManager.default.createDirectory(at: world.iCloud.appendingPathComponent("Jobs"), withIntermediateDirectories: true)
        let result = try await sync.run()
        #expect(result.look.plan.waits.contains { $0.subject == .folder("Jobs") }, "the premise: it waits")
        #expect(result.emptiedFolders.isEmpty)
        #expect(isFolder(world, "Jobs/Acme"))
    }

    // MARK: Deletions not due

    /// Each has its own 30 minutes: what is due isn't held up by what was deleted since.
    @Test func deletionsComeDueOneByOne() throws {
        let at = OneWayWorld.t0
        let waiting = try #require(OneWaySyncDeletionsWaiting(dues: [at.addingTimeInterval(60), at, at]))
        #expect(waiting.count == 3 && waiting.allDueAt == at.addingTimeInterval(60))
        #expect(waiting.due(at: at.addingTimeInterval(-1)) == 0 && waiting.due(at: at) == 2)
        #expect(waiting.nextDue(after: at) == at.addingTimeInterval(60))
        #expect(waiting.lastDue(at: at.addingTimeInterval(59)) == at)
        #expect(waiting.nextDue(after: at.addingTimeInterval(60)) == nil)
        #expect(OneWaySyncDeletionsWaiting(dues: []) == nil)
    }

    @Test func aDeletionIsCountedFromTheSyncThatSawItUntilItGoes() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for name in ["a", "b", "c"] { try run.write(world, .iCloud, "Jobs/\(name).pdf", name) }
        let sync = try Sync(world: world, folders: ["Jobs"])
        try await sync.run()
        #expect(OneWaySyncDeletionsWaiting(sync.record) == nil)
        try deleteInICloud(world, "Jobs/a.pdf")
        try deleteInICloud(world, "Jobs/b.pdf")
        try await sync.run()
        let due = sync.now.addingTimeInterval(30 * 60)
        #expect(OneWaySyncDeletionsWaiting(sync.record) == OneWaySyncDeletionsWaiting(dues: [due, due]))
        #expect(sync.look().deletionsNotDue == 2)
        #expect(OneWaySyncAnswers.recordedRemovals(in: sync.record, folder: nil, now: due.addingTimeInterval(-1)).isEmpty)
        #expect(OneWaySyncAnswers.recordedRemovals(in: sync.record, folder: "jobs", now: due).map(\.iCloudPath) == ["Jobs/a.pdf", "Jobs/b.pdf"])
        #expect(OneWaySyncAnswers.recordedRemovals(in: sync.record, folder: "Legal", now: due).isEmpty)
        sync.now = due
        #expect(sync.look().deletionsNotDue == 0)
        try await sync.run()
        #expect(OneWaySyncDeletionsWaiting(sync.record) == nil)
    }

    /// What is back in iCloud, or gone from Dropbox too, leaves a sync nothing to remove.
    @Test func whatIsBackNoLongerWaits() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for name in ["a", "b", "c"] { try run.write(world, .iCloud, "Jobs/\(name).pdf", name) }
        let sync = try Sync(world: world, folders: ["Jobs"])
        try await sync.run()
        for name in ["a", "b", "c"] { try deleteInICloud(world, "Jobs/\(name).pdf") }
        try await sync.run()
        #expect(OneWaySyncDeletionsWaiting(sync.record, places: world.places)?.count == 3)
        try run.write(world, .iCloud, "Jobs/a.pdf", "a")
        try FileManager.default.removeItem(at: world.dropbox.appendingPathComponent("Jobs/b.pdf"))
        #expect(OneWaySyncDeletionsWaiting(sync.record, places: world.places)?.count == 1)
        #expect(OneWaySyncDeletionsWaiting(sync.record)?.count == 3)
    }

    /// Resume's "removed later" leaves out what waits for him: gone from iCloud, edited in Dropbox.
    @Test func aDeletionThatWaitsForYouIsNotRemovedLater() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for name in ["a", "b"] { try run.write(world, .iCloud, "Jobs/\(name).pdf", name) }
        let sync = try Sync(world: world, folders: ["Jobs"])
        try await sync.run()
        for name in ["a", "b"] { try deleteInICloud(world, "Jobs/\(name).pdf") }
        try world.write(.dropbox, "Jobs/b.pdf", "edited in Dropbox")
        let look = sync.look()
        #expect(look.plan.goneSince.count == 2 && look.plan.waits.count == 1, "the premise")
        #expect(look.deletionsNotDue == 1)
    }

    /// An answer to remove a file put back since is over, or its next deletion would skip the limit.
    @Test func anAnswerForAFilePutBackIsForgotten() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for name in ["a", "b"] { try run.write(world, .iCloud, "Jobs/\(name).pdf", name) }
        let sync = try Sync(world: world, folders: ["Jobs"])
        try await sync.run()
        try deleteInICloud(world, "Jobs/b.pdf")
        try await sync.run()
        sync.state.confirmed = sync.record.files.map(\.key)
        let gone = try #require(sync.record.files.first { $0.iCloudPath == "Jobs/b.pdf" }).key
        try await sync.run()
        #expect(sync.store.loadState().value?.confirmed == [gone], "still gone, still answered")
    }

    // MARK: The limit's count

    /// What waits, as Review lists it: a change already made today counts toward the limit only.
    @Test func theStopCountsWhatWaitsNotWhatAlreadyWent() {
        let folders = ["Finance", "Health", "Legal"]
        var world = OneWayWorld(folders: folders, files: folders.flatMap { folder in (1...100).map { "\(folder)/f\($0).pdf" } })
        for folder in folders { for index in 1...17 { world.edit(.iCloud, "\(folder)/f\(index).pdf") } }
        let now = OneWayWorld.t0.addingTimeInterval(3600)
        let went = world.record.files.first { $0.iCloudPath == "Legal/f100.pdf" }!.key
        let window = OneWaySyncRemovalWindow(changes: [.init(file: went, folder: world.record.syncedFolders[2].key, kind: .replaced,
                                                             seenAt: Int64(now.timeIntervalSince1970) - 60)])
        let plan = world.plan(now: now, window: window)
        #expect(plan.waits.count == 51, "the premise")
        #expect(plan.stop == .overRemovalLimitAcrossFolders(count: 51))
    }

    @Test func theStopSaysWhatWaits() {
        func title(_ count: Int, _ replacements: Int) -> String {
            OneWaySyncRows.stop(.overRemovalLimitAcrossFolders(count: count, replacements: replacements), at: Date()).title
        }
        #expect(title(2_060, 0) == "\(2_060.formatted()) removals wait for you, across folders")
        #expect(title(60, 60) == "60 replacements wait for you, across folders")
        #expect(title(60, 5) == "60 removals and replacements wait for you, across folders")
        #expect(title(1, 0) == "1 removal waits for you, across folders")
    }

    // MARK: Speed

    /// 2,000 of 16,000 waiting: Review's list took 44 seconds when each wait scanned the record.
    @Test func thousandsWaitingAreListedAndKeptQuickly() {
        let files = (0..<16_000).map { "Finance/Folder \($0 % 400)/Document \($0).pdf" }
        var world = OneWayWorld(files: files)
        let gone = Array(files.prefix(2_000))
        let goneSet = Set(gone)
        world.iCloud.removeAll { goneSet.contains($0.path) }
        for index in world.record.files.indices where goneSet.contains(world.record.files[index].iCloudPath) {
            world.record.files[index].iCloudGoneSince = Int64(OneWayWorld.t0.timeIntervalSince1970)
        }
        let pass = world.pass(now: OneWayWorld.t0.addingTimeInterval(3600))
        let side = OneWaySyncSideListing(listing: pass.iCloud)
        let look = OneWaySyncLook(pass: pass, plan: OneWaySyncPlanner.plan(pass), iCloud: side,
                                  dropbox: OneWaySyncSideListing(listing: pass.dropbox), contentsLeftUnread: [])
        let clock = ContinuousClock()
        var pending: [OneWaySyncPendingRemoval] = []
        let listing = clock.measure { pending = OneWaySyncAnswers.pendingRemovals(in: look, folder: nil) }
        #expect(pending.map(\.iCloudPath) == gone.sorted())
        #expect(pending.allSatisfy { $0.kind == .deleted })
        var kept: (OneWaySyncRecord, OneWaySyncExclusions)?
        let keeping = clock.measure {
            kept = OneWaySyncAnswers.keepInDropbox(pending, look: look, record: look.pass.record, exclusions: OneWaySyncExclusions(), now: pass.now)
        }
        #expect(kept?.0.files.count == 14_000)
        let asking = clock.measure { for path in gone { #expect(look.iCloudItem(path) == nil) } }
        let waits = look.plan.waits
        let comparing = clock.measure { #expect(OneWaySyncHistoryStore.sameWaits(waits, waits.reversed())) }
        // Scanning took minutes; a loaded Mac is allowed far more than the fractions these take.
        for (what, took) in [("listing", listing), ("keeping", keeping), ("asking", asking), ("comparing", comparing)] {
            #expect(took < .seconds(10), "\(what) took \(took)")
        }
    }

    @Test func theSameWaitsInAnotherOrderAreTheSame() {
        func wait(_ path: String, _ reason: OneWaySyncWaitReason) -> OneWaySyncWait {
            OneWaySyncWait(subject: .file(iCloudPath: path, dropboxPath: path), reason: reason)
        }
        let a = [wait("a", .overRemovalLimit), wait("b", .editedInDropbox), wait("b", .nameTaken("c"))]
        #expect(OneWaySyncHistoryStore.sameWaits(a, a.reversed()))
        #expect(!OneWaySyncHistoryStore.sameWaits(a, [a[0], a[1], wait("b", .nameTaken("d"))]))
        #expect(!OneWaySyncHistoryStore.sameWaits(a, [a[0], a[1], a[1]]))
        #expect(!OneWaySyncHistoryStore.sameWaits(a, Array(a.prefix(2))))
    }

    /// The items are folded once, and again when the look's pass is replaced.
    @Test func aLooksItemsFollowItsPass() {
        let world = OneWayWorld(files: ["Finance/a.pdf"])
        let pass = world.pass()
        var look = OneWaySyncLook(pass: pass, plan: OneWaySyncPlanner.plan(pass), iCloud: OneWaySyncSideListing(listing: pass.iCloud),
                                  dropbox: OneWaySyncSideListing(listing: pass.dropbox), contentsLeftUnread: [])
        #expect(look.iCloudItem("finance/A.pdf") != nil || look.iCloudItem("Finance/a.pdf") != nil)
        look.pass.iCloud.items.removeAll { $0.path == "Finance/a.pdf" }
        #expect(look.iCloudItem("Finance/a.pdf") == nil)
    }
}
