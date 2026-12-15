import Darwin
import Foundation
import Testing
@testable import Sync

/// The files directly in the parents — iCloud ▸ Documents' own files, in no folder — synced as one
/// more choice beside the folders: listed, matched, moved and removed like a folder's files, with a
/// first run of their own, and named in a row while they don't sync.
@Suite struct OneWaySyncLooseFilesTests {
    typealias Sync = OneWaySyncRunTests.Sync
    let run = OneWaySyncRunTests()

    /// A sync of `folders`, with the parents' own files too.
    func looseSync(_ world: OneWayDiskWorld, folders: [String] = ["Legal"]) throws -> Sync {
        let sync = try Sync(world: world, folders: folders)
        sync.record = OneWaySyncSetup.addingLooseFiles(to: sync.record)
        return sync
    }

    // MARK: Listing

    @Test func theListerListsTheParentsOwnFilesOnlyWhenTheySync() throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Trust.pdf", "trust")
        try run.write(world, .iCloud, "Legal/POA.pdf", "poa")
        try run.write(world, .iCloud, "Unsynced/Other.pdf", "other")
        // Never listed: the marker and Dropbox's conflicted copy of it, and Finder's files.
        try run.write(world, .iCloud, OneWaySyncMarkerFile.stem + " (Mac's conflicted copy).json", "{}")
        try run.write(world, .iCloud, ".DS_Store", "finder")

        let lister = OneWaySyncLister(side: .iCloud, parent: world.iCloud)
        let off = lister.list(syncedFolders: ["Legal"])
        // Every top-level folder is listed, for setup to offer; only synced ones are walked. The
        // parent's own files are listed as outside the sync, as an unsynced folder's are.
        #expect(Set(off.listing.items.map(\.path)) == ["Legal", "Legal/POA.pdf", "Unsynced", "Trust.pdf"])
        #expect(off.listing.items.first { $0.path == "Trust.pdf" }?.isExcluded == true)
        #expect(off.looseFilesNotSynced == ["Trust.pdf"])

        let on = lister.list(syncedFolders: ["Legal"], looseFiles: true)
        #expect(Set(on.listing.items.map(\.path)) == ["Legal", "Legal/POA.pdf", "Unsynced", "Trust.pdf"])
        #expect(on.listing.items.first { $0.path == "Trust.pdf" }?.isExcluded == false)
        // Dropbox's side names none: nothing reads it.
        try run.write(world, .dropbox, "Mine.pdf", "mine")
        #expect(OneWaySyncLister(side: .dropbox, parent: world.dropbox).list(syncedFolders: []).looseFilesNotSynced.isEmpty)
        #expect(on.looseFilesNotSynced.isEmpty)
    }

    // MARK: Syncing

    @Test func theParentsOwnFilesCopyMoveAndRemoveLikeAFoldersFiles() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Trust.pdf", "trust", modified: OneWaySyncRunTests.earlier)
        try run.write(world, .iCloud, "Certificate.pdf", "certificate", modified: OneWaySyncRunTests.earlier)
        try run.write(world, .iCloud, "Legal/POA.pdf", "poa", modified: OneWaySyncRunTests.earlier)
        let sync = try looseSync(world)

        let first = try await sync.run()
        #expect(first.notDone.isEmpty)
        #expect(world.read(.dropbox, "Trust.pdf") == "trust")
        #expect(world.read(.dropbox, "Certificate.pdf") == "certificate")
        #expect(world.read(.dropbox, "Legal/POA.pdf") == "poa")
        #expect(sync.record.looseFiles?.firstRunCompleted == true)
        #expect(sync.look().plan.steps.isEmpty)

        // Filed into a synced folder: moved in Dropbox, the same item.
        let trustID = world.documentID(.dropbox, "Trust.pdf")
        try run.move(world, .iCloud, "Trust.pdf", "Legal/Trust.pdf")
        // And out of one, to the parent.
        try run.move(world, .iCloud, "Legal/POA.pdf", "POA.pdf")
        sync.now = sync.now.addingTimeInterval(60)
        try await sync.run()
        #expect(world.read(.dropbox, "Trust.pdf") == nil)
        #expect(world.read(.dropbox, "Legal/Trust.pdf") == "trust")
        #expect(world.documentID(.dropbox, "Legal/Trust.pdf") == trustID)
        #expect(world.read(.dropbox, "Legal/POA.pdf") == nil)
        #expect(world.read(.dropbox, "POA.pdf") == "poa")

        // Deleted in iCloud: it waits 30 minutes, then goes to SyncCloud Removed.
        try FileManager.default.removeItem(at: world.iCloud.appendingPathComponent("Certificate.pdf"))
        try await sync.run()
        #expect(world.read(.dropbox, "Certificate.pdf") == "certificate")
        sync.now = sync.now.addingTimeInterval(31 * 60)
        try await sync.run()
        #expect(world.read(.dropbox, "Certificate.pdf") == nil)
        #expect(sync.record.removed.map(\.file.iCloudPath) == ["Certificate.pdf"])
        #expect(sync.look().plan.steps.isEmpty)
    }

    @Test func withoutThemTheParentsOwnFilesNeitherCopyNorLeaveTheirFolder() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Trust.pdf", "trust", modified: OneWaySyncRunTests.earlier)
        try run.write(world, .iCloud, "Legal/POA.pdf", "poa", modified: OneWaySyncRunTests.earlier)
        let sync = try Sync(world: world, folders: ["Legal"])
        try await sync.run()
        #expect(world.read(.dropbox, "Trust.pdf") == nil)

        // A synced file moved out to the parent leaves the sync as moved out, not deleted.
        try run.move(world, .iCloud, "Legal/POA.pdf", "POA.pdf")
        sync.now = sync.now.addingTimeInterval(60)
        let look = sync.look()
        let poa = try #require(sync.file("Legal/POA.pdf"))
        guard case .movedOut(let item) = look.plan.matches.iCloud.files[poa.key] else {
            Issue.record("moved to the parent didn’t read as moved out"); return
        }
        #expect(item.path == "POA.pdf")
        try await sync.run()
        #expect(world.read(.dropbox, "POA.pdf") == nil)
    }

    /// The first run of the parents' own files follows first-run rules: Dropbox's newer copy of a
    /// file waits for you rather than being replaced, and a Dropbox-only file stays.
    @Test func addingThemToARunningSyncIsAFirstRunOfTheirOwn() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Legal/POA.pdf", "poa", modified: OneWaySyncRunTests.earlier)
        try run.write(world, .iCloud, "Trust.pdf", "iCloud's, older", modified: OneWaySyncRunTests.earliest)
        try run.write(world, .dropbox, "Trust.pdf", "Dropbox's, newer", modified: OneWaySyncRunTests.earlier)
        try run.write(world, .dropbox, "Mine.pdf", "only in Dropbox")
        let sync = try Sync(world: world, folders: ["Legal"])
        try await sync.run()

        sync.record = OneWaySyncSetup.addingLooseFiles(to: sync.record)
        #expect(sync.record.looseFiles?.firstRunCompleted == false)
        let look = sync.look()
        #expect(look.plan.waits.map(\.reason) == [.dropboxNewerOnFirstRun])
        try await sync.run()
        #expect(world.read(.dropbox, "Trust.pdf") == "Dropbox's, newer")
        #expect(world.read(.dropbox, "Mine.pdf") == "only in Dropbox")
        // A pair still waiting keeps the first run open.
        #expect(sync.record.looseFiles?.firstRunCompleted == false)
        // The synced folder's own first run was over already, and stays so.
        #expect(sync.record.syncedFolders.map(\.firstRunCompleted) == [true])
    }

    @Test func stoppingThemForgetsTheirFilesAndLeavesDropboxAlone() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Trust.pdf", "trust", modified: OneWaySyncRunTests.earlier)
        try run.write(world, .iCloud, "Legal/POA.pdf", "poa", modified: OneWaySyncRunTests.earlier)
        let sync = try looseSync(world)
        try await sync.run()

        sync.record = OneWaySyncSetup.removingLooseFiles(from: sync.record)
        #expect(sync.record.looseFiles == nil)
        #expect(sync.record.files.map(\.iCloudPath) == ["Legal/POA.pdf"])
        try FileManager.default.removeItem(at: world.iCloud.appendingPathComponent("Trust.pdf"))
        sync.now = sync.now.addingTimeInterval(31 * 60)
        try await sync.run()
        try await sync.run()
        #expect(world.read(.dropbox, "Trust.pdf") == "trust")
    }

    /// A file directly in iCloud's parent whose name an unsynced folder takes in Dropbox's waits:
    /// it is never written over or into the folder.
    @Test func aFileWhoseNameAFolderTakesInDropboxWaits() {
        var world = OneWayWorld(folders: ["Legal"])
        world.record = OneWaySyncSetup.addingLooseFiles(to: world.record)
        world.record.looseFiles?.firstRunCompleted = true
        world.add(.iCloud, OneWayWorld.file("Taxes", id: 77, hash: "t"))
        world.add(.dropbox, OneWayWorld.folder("Taxes", inode: 9_999))
        world.add(.dropbox, OneWayWorld.file("Taxes/2025.pdf", id: 10_077, hash: "x"))
        let plan = world.plan()
        #expect(plan.waitReasons == [.nameTaken("Taxes")])
        let touched: [String] = plan.steps.flatMap { step -> [String] in
            switch step.action {
            case .copy(_, let to, _): return [to]
            case .replace(let path, _, _, _), .moveToRemoved(let path, _): return [path]
            case .moveInDropbox(let from, let to): return [from, to]
            default: return []
            }
        }
        #expect(!touched.contains { $0 == "Taxes" || $0.hasPrefix("Taxes/") })
    }

    // MARK: Guards

    /// iCloud's parent reading as if emptied — every synced folder gone at once — holds the loose
    /// files as not fully listed: none reads as deleted.
    @Test func anEmptiedParentHoldsThemRatherThanRemovingThem() {
        var world = OneWayWorld(folders: ["Legal"], files: ["Trust.pdf", "Will.pdf", "Legal/POA.pdf"])
        world.record = OneWaySyncSetup.addingLooseFiles(to: world.record)
        world.record.looseFiles?.firstRunCompleted = true
        world.iCloud = []
        let plan = world.plan()
        #expect(plan.notFullyListed.contains(OneWaySyncLister.looseFilesName))
        #expect(!plan.steps.contains { if case .moveToRemoved = $0.action { return true } else { return false } })
        #expect(plan.goneSince.isEmpty)

        // With no synced folder, nothing at all in the parent is the same sign.
        var loose = OneWayWorld(folders: [], files: ["Trust.pdf"])
        loose.record = OneWaySyncSetup.addingLooseFiles(to: loose.record)
        loose.record.looseFiles?.firstRunCompleted = true
        loose.iCloud = []
        #expect(loose.plan().notFullyListed == [OneWaySyncLister.looseFilesName])

        // One file deleted among others is an ordinary deletion.
        var one = OneWayWorld(folders: ["Legal"], files: ["Trust.pdf", "Will.pdf"])
        one.record = OneWaySyncSetup.addingLooseFiles(to: one.record)
        one.record.looseFiles?.firstRunCompleted = true
        one.delete(.iCloud, "Will.pdf")
        #expect(one.plan().notFullyListed.isEmpty)
    }

    /// Dropbox's own online-only file beside the loose files is left alone; a recorded one, or one
    /// iCloud has a file of, stops the sync as anywhere else.
    @Test func dropboxsOwnOnlineOnlyFileBesideThemIsLeftAlone() {
        var world = OneWayWorld(folders: ["Legal"], files: ["Trust.pdf"])
        world.record = OneWaySyncSetup.addingLooseFiles(to: world.record)
        world.record.looseFiles?.firstRunCompleted = true
        world.add(.dropbox, OneWayWorld.file("Mine.pdf", id: 10_900, hash: nil, downloaded: false))
        func notHere() -> [String] {
            let pass = world.pass()
            let side = { (listing: OneWaySyncListing) in OneWaySyncSideListing(listing: listing) }
            return OneWaySyncLook(pass: pass, plan: OneWaySyncPlanner.plan(pass), iCloud: side(pass.iCloud), dropbox: side(pass.dropbox),
                                  contentsLeftUnread: []).dropboxNotHere
        }
        #expect(notHere().isEmpty)
        world.update(.dropbox, "Trust.pdf") { $0.isDownloaded = false }
        #expect(notHere() == ["Trust.pdf"])
    }

    /// Stop Syncing them forgets what else the record kept of their files.
    @Test func stoppingThemDropsTheirRefusedAndUnreportedFiles() {
        var world = OneWayWorld(folders: ["Legal"], files: ["Trust.pdf", "Legal/POA.pdf"])
        world.record = OneWaySyncSetup.addingLooseFiles(to: world.record)
        let trust = world.key("Trust.pdf"), poa = world.key("Legal/POA.pdf")
        world.record.pendingUploads = [
            OneWaySyncPendingUpload(record: trust, dropboxPath: "Trust.pdf", wasNew: true, size: 1, modified: 1, writtenAt: 1),
            OneWaySyncPendingUpload(record: poa, dropboxPath: "Legal/POA.pdf", wasNew: true, size: 1, modified: 1, writtenAt: 1)]
        world.record.refused = [
            OneWaySyncRefusedFile(iCloudPath: "Big.pdf", iCloudID: 5, size: 1, modified: 1, changed: nil, dropboxPath: "Big.pdf",
                                  record: nil, why: "too big", refusedAt: 1),
            OneWaySyncRefusedFile(iCloudPath: "Legal/Big.pdf", iCloudID: 6, size: 1, modified: 1, changed: nil,
                                  dropboxPath: "Legal/Big.pdf", record: nil, why: "too big", refusedAt: 1)]
        let stopped = OneWaySyncSetup.removingLooseFiles(from: world.record)
        #expect(stopped.files.map(\.iCloudPath) == ["Legal/POA.pdf"])
        #expect(stopped.pendingUploads.map(\.record) == [poa])
        #expect(stopped.refused.map(\.iCloudPath) == ["Legal/Big.pdf"])
    }

    /// The marker and Dropbox's conflicted copies of it are never listed; a file of the user's
    /// that only starts with its name is.
    @Test func onlyTheMarkerAndItsCopiesAreNeverListed() {
        #expect(OneWaySyncLister.isNeverListed(OneWaySyncMarkerFile.fileName))
        #expect(OneWaySyncLister.isNeverListed(".SyncCloud One-Way Sync (Mac’s conflicted copy 2026-12-14).json"))
        #expect(!OneWaySyncLister.isNeverListed(".SyncCloud One-Way Sync notes.txt"))
    }

    // MARK: Moved in

    /// With them off, a file moved from the parent into a synced folder is moved in: History
    /// says where from and Reverse can put it back. Ticking them later moves nothing in: their
    /// own files are copied where they are.
    @Test func movedInFromTheParentOnlyWhileTheyDontSync() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Trust.pdf", "trust", modified: OneWaySyncRunTests.earlier)
        try run.write(world, .iCloud, "Will.pdf", "will", modified: OneWaySyncRunTests.earlier)
        try run.write(world, .iCloud, "Legal/POA.pdf", "poa", modified: OneWaySyncRunTests.earlier)
        let sync = try Sync(world: world, folders: ["Legal"])
        try await sync.run()

        try run.move(world, .iCloud, "Trust.pdf", "Legal/Trust.pdf")
        sync.now = sync.now.addingTimeInterval(60)
        let moved = sync.look().plan.steps.first { if case .copy(_, "Legal/Trust.pdf", _) = $0.action { return true } else { return false } }
        #expect(moved?.movedInFrom == "Trust.pdf")
        try await sync.run()

        sync.record = OneWaySyncSetup.addingLooseFiles(to: sync.record)
        let copies = sync.look().plan.steps.filter { if case .copy = $0.action { return true } else { return false } }
        #expect(copies.count == 1)
        #expect(copies.allSatisfy { $0.movedInFrom == nil })
    }

    // MARK: First runs

    /// An offloaded package waits until it is downloaded, perhaps never, so it doesn't keep its
    /// scope's first run open.
    @Test func anOffloadedPackageDoesntKeepTheFirstRunOpen() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Trust.pdf", "trust", modified: OneWaySyncRunTests.earlier)
        let sync = try looseSync(world, folders: [])
        var look = sync.look()
        look.pass.iCloud.offloadedPackages = [OneWaySyncOffloadedPackage(path: "Deck.key", documentID: 999)]
        look.plan = OneWaySyncPlanner.plan(look.pass)
        #expect(look.plan.waits.map(\.reason) == [.contentsNotRead])
        let result = try await sync.apply(look)
        #expect(result.record.looseFiles?.firstRunCompleted == true)
    }

    // MARK: Listing edges

    /// The parent unreadable leaves them not fully listed; Dropbox's own online-only package
    /// beside them is a file not on this Mac, not a hold on them all.
    @Test func anUnreadableParentHoldsThemAndAnOnlineOnlyDropboxPackageDoesnt() throws {
        let world = try OneWayDiskWorld()
        defer {
            chmod(world.iCloud.path, 0o755)
            world.remove()
        }
        try run.write(world, .iCloud, "Trust.pdf", "trust")
        try FileManager.default.createDirectory(at: world.dropbox.appendingPathComponent("Deck.key"), withIntermediateDirectories: true)
        var dropbox = OneWaySyncLister(side: .dropbox, parent: world.dropbox)
        dropbox.isDataless = { url, _ in url.lastPathComponent == "Deck.key" }
        let listed = dropbox.list(syncedFolders: [], looseFiles: true)
        #expect(listed.listing.incompleteFolders.isEmpty)
        let deck = listed.listing.items.first { $0.path == "Deck.key" }
        #expect(deck?.kind == .file)
        #expect(deck?.isDownloaded == false)

        chmod(world.iCloud.path, 0o000)
        let iCloud = OneWaySyncLister(side: .iCloud, parent: world.iCloud).list(syncedFolders: [], looseFiles: true)
        #expect(iCloud.listing.incompleteFolders == [OneWaySyncLister.looseFilesName])
    }

    // MARK: Removal limit

    /// The parents' own files count against the limit as one group, apart from every folder's.
    @Test func removingManyOfThemIsOneRowForTheParent() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for index in 0..<30 { try run.write(world, .iCloud, "\(index).pdf", "file \(index)") }
        let sync = try looseSync(world)
        try await sync.run()
        for index in 0..<30 { try FileManager.default.removeItem(at: world.iCloud.appendingPathComponent("\(index).pdf")) }
        try await sync.run()
        sync.now = sync.now.addingTimeInterval(31 * 60)
        let rows = OneWaySyncRows.rows(for: sync.look(), knownUnsynced: [], at: sync.now)
        #expect(rows.map(\.id) == ["ows:folder::limit"])
        #expect(rows.first?.title == "Files directly in Documents: 30 removals wait for you")
        #expect(rows.first?.scope == .folder(OneWaySyncLister.looseFilesName))
    }

    // MARK: The row while they don't sync

    @Test func filesDirectlyInTheParentAreNamedInARowUntilKnown() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try run.write(world, .iCloud, "Trust.pdf", "trust")
        try run.write(world, .iCloud, "Certificate.pdf", "certificate")
        try run.write(world, .iCloud, "Legal/POA.pdf", "poa")
        let sync = try Sync(world: world, folders: ["Legal"])
        try await sync.run()
        let rows = OneWaySyncRows.rows(for: sync.look(), knownUnsynced: [], at: sync.now)
        let loose = rows.first { $0.id == OneWaySyncRows.looseFilesID }
        #expect(loose?.title == "2 files directly in Documents aren’t synced")
        #expect(loose?.buttons == [.showThem, .addLooseFiles])

        // Once seen, the same names raise nothing; a new one raises it again.
        let known: Set<String> = ["Trust.pdf", "Certificate.pdf"]
        #expect(!OneWaySyncRows.rows(for: sync.look(), knownUnsynced: [], knownLooseFiles: known, at: sync.now)
            .contains { $0.id == OneWaySyncRows.looseFilesID })
        try run.write(world, .iCloud, "Will.pdf", "will")
        #expect(OneWaySyncRows.rows(for: sync.look(), knownUnsynced: [], knownLooseFiles: known, at: sync.now)
            .first { $0.id == OneWaySyncRows.looseFilesID }?.title == "3 files directly in Documents aren’t synced")

        // Syncing them, there's no row.
        sync.record = OneWaySyncSetup.addingLooseFiles(to: sync.record)
        #expect(!OneWaySyncRows.rows(for: sync.look(), knownUnsynced: [], at: sync.now).contains { $0.id == OneWaySyncRows.looseFilesID })
    }

    // MARK: Dropbox still arriving

    /// While they sync, a change directly in Dropbox's parent counts as arriving, and so does one
    /// inside a package there (a package is one file); a folder beside them, or anything in it,
    /// doesn't. Without them, none of it does.
    @Test func theGateCountsArrivalsDirectlyInTheParentOnlyWhileTheySync() throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        // RTFD: a package type macOS itself declares; read off the disk, as the gate does.
        try world.write(.dropbox, "Notes.rtfd/TXT.rtf", "notes")
        let parent = world.dropbox.path
        func counts(_ path: String, _ change: FolderWatchEvent.Change, loose: Bool = true) -> Bool {
            var arrivals = OneWaySyncArrivals()
            let event = FolderWatchEvent(id: 1, root: parent, path: path, realPath: path, change: change)
            arrivals.note(FolderWatchBatch(events: [event]), syncedFolders: [parent + "/Legal"],
                          looseFilesIn: loose ? parent : nil, at: OneWayDiskWorld.day0)
            return arrivals.lastArrival != nil
        }
        #expect(counts(parent + "/Trust.pdf", [.modified, .isFile]))
        #expect(counts(parent + "/Notes.rtfd/TXT.rtf", [.modified, .isFile]))
        #expect(counts(parent + "/Legal/POA.pdf", [.modified, .isFile]))
        #expect(!counts(parent + "/Archive", [.created, .isDirectory]))
        #expect(!counts(parent + "/Archive/old.pdf", [.modified, .isFile]))
        #expect(!counts(parent + "/.DS_Store", [.modified, .isFile]))
        #expect(!counts(parent + "/Trust.pdf", [.modified, .isFile], loose: false))
    }

    // MARK: Saved rows

    /// *Add to Sync…* is left out of the saved board, which a build from before it couldn't read,
    /// and comes back on the loose files' row as it is read; a button no build knows is dropped.
    @Test func theRowsButtonIsNotSavedAndComesBackWhenRead() throws {
        let row = OneWaySyncRows.looseFilesRow(names: ["A.pdf", "B.pdf", "C.pdf"], parent: "Documents", at: OneWayDiskWorld.day0)
        let data = try JSONEncoder().encode(row)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["buttons"] as? [String] == ["Show Them"])
        #expect(try JSONDecoder().decode(OneWaySyncNotice.self, from: data) == row)

        var unknown = json
        unknown["buttons"] = ["Show Them", "A Button From Later…"]
        unknown["id"] = "ows:info:other"
        let read = try JSONDecoder().decode(OneWaySyncNotice.self, from: JSONSerialization.data(withJSONObject: unknown))
        #expect(read.buttons == [OneWaySyncNoticeButton.showThem])
    }

    /// The row names its files, so a file replaced by a new name, the count unchanged, brings a
    /// dismissed row back.
    @Test func aDismissedRowComesBackForANewNameAtTheSameCount() {
        let at = OneWayDiskWorld.day0
        let row = OneWaySyncRows.looseFilesRow(names: ["A.pdf", "B.pdf", "C.pdf"], parent: "Documents", at: at)
        #expect(row.detail == "A.pdf, B.pdf and 1 more are outside every synced folder.")
        #expect(OneWaySyncRows.looseFilesRow(names: ["A.pdf"], parent: "Documents", at: at).detail == "A.pdf is outside every synced folder.")
        var board = OneWaySyncNoticeBoard()
        board.raise(row)
        _ = board.dismiss(row.id)
        board.raise(row)
        #expect(board.rows.isEmpty)
        board.raise(OneWaySyncRows.looseFilesRow(names: ["A.pdf", "D.pdf", "C.pdf"], parent: "Documents", at: at))
        #expect(board.rows.map(\.id) == [OneWaySyncRows.looseFilesID])
    }

    // MARK: The record

    /// A record without them saves as version 3, so the build before them still reads it; with
    /// them, as version 4, which that build reads as needing a new first run rather than
    /// dropping them unseen.
    @Test func theRecordSavesVersion4OnlyWithThem() throws {
        let without = OneWaySyncRecordTests.record
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(without)) as! [String: Any]
        #expect(plain["version"] as? Int == 3)
        #expect(plain["looseFiles"] == nil)

        let with = OneWaySyncSetup.addingLooseFiles(to: without)
        let data = try JSONEncoder().encode(with)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["version"] as? Int == 4)
        guard case .ready(let read) = OneWaySyncRecord.load(data, on: OneWayWorld.binding) else {
            Issue.record("a version 4 record didn’t read"); return
        }
        #expect(read.looseFiles == with.looseFiles)
        #expect(read.looseFiles?.key == without.nextKey)
        #expect(read.nextKey == without.nextKey + 1)
    }

    @Test func coversTellsTheParentsOwnFilesFromAFoldersFiles() {
        var world = OneWayWorld(folders: ["Legal"])
        #expect(world.record.covers(file: "Legal/POA.pdf", on: .iCloud))
        #expect(!world.record.covers(file: "Trust.pdf", on: .iCloud))
        #expect(!world.record.covers(file: "Other/Trust.pdf", on: .iCloud))
        world.record = OneWaySyncSetup.addingLooseFiles(to: world.record)
        #expect(world.record.covers(file: "Trust.pdf", on: .iCloud))
        #expect(world.record.covers(file: "Trust.pdf", on: .dropbox))
    }

    // MARK: The change count

    /// While they sync, the count watches the parents: a file directly in one counts, a folder
    /// beside them doesn't, nor anything in it; a rescan there doesn't make the count unknown.
    @Test func theCountCountsThemAndNotAFolderBesideThem() throws {
        let world = try OneWaySyncChangeCountTests.World()
        world.record = OneWaySyncSetup.addingLooseFiles(to: world.record)
        #expect(world.scope.roots == [world.iCloud, world.dropbox])
        let count = world.count()
        try world.write(world.iCloud + "/Trust.pdf", "trust")
        try world.write(world.iCloud + "/Archive/old.pdf", "old")
        count.note(FolderWatchBatch(
            events: [world.event(world.iCloud + "/Trust.pdf", [.created, .isFile]),
                     world.event(world.iCloud + "/Archive", [.created, .isDirectory]),
                     world.event(world.iCloud + "/Archive/old.pdf", [.created, .isFile])],
            rescans: [FolderWatchRescan(root: world.iCloud, path: world.iCloud + "/Archive", reason: .mustScanSubDirs, id: 5_000)]))
        #expect(count.tally == .init(count: 1))

        // Off again: what counted at the top level stops counting.
        world.record = OneWaySyncSetup.removingLooseFiles(from: world.record)
        count.use(world.scope)
        #expect(count.tally == .init(count: 0))
    }
}
