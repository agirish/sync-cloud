import Foundation
import Testing
@testable import Sync

/// Setup's preview reads every file a first run compares; *Start Syncing* takes those hashes back
/// instead of reading each file again, but only for a file that hasn't changed since.
extension OneWaySyncRunTests {

    func look(_ sync: Sync, known: OneWaySyncReadContents) -> OneWaySyncLook {
        OneWaySyncRun.look(record: sync.record, state: sync.state, exclusions: OneWaySyncExclusions(), places: sync.world.places,
                           download: false, now: sync.now, outside: sync.store.loadOutside(), known: known, isShared: { _ in false })
    }

    func hash(_ look: OneWaySyncLook, _ side: OneWaySyncSide, _ path: String) -> String? {
        (side == .iCloud ? look.pass.iCloud.items : look.pass.dropbox.items).first { $0.path == path }?.contentHash
    }

    @Test func aLookTakesBackTheContentsAnEarlierLookRead() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try write(world, .iCloud, "Finance/same.pdf", "the same on both", modified: Self.earlier)
        try write(world, .dropbox, "Finance/same.pdf", "the same on both", modified: Self.earlier)
        let sync = try Sync(world: world, folders: ["Finance"])

        let first = sync.look()
        let real = try #require(hash(first, .iCloud, "Finance/same.pdf"))
        var known = OneWaySyncReadContents(first)
        #expect(known.count == 2)
        // A hash no reading could give: seen in the next look only if it was taken, not read.
        for key in known.entries.keys { known.entries[key]?.hash = "kept" }

        let second = look(sync, known: known)
        #expect(hash(second, .iCloud, "Finance/same.pdf") == "kept")
        #expect(hash(second, .dropbox, "Finance/same.pdf") == "kept")
        #expect(second.summary.same == 1)
        #expect(real != "kept")
    }

    @Test func aFileWrittenSinceItWasReadIsReadAgain() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try write(world, .iCloud, "Finance/same.pdf", "the same on both", modified: Self.earlier)
        let dropboxURL = try write(world, .dropbox, "Finance/same.pdf", "the same on both", modified: Self.earlier)
        let sync = try Sync(world: world, folders: ["Finance"])
        let known = OneWaySyncReadContents(sync.look())

        // Rewritten in place to the same size and date: only the change time tells.
        try await Task.sleep(for: .milliseconds(20))
        let handle = try FileHandle(forWritingTo: dropboxURL)
        try handle.write(contentsOf: Data("THE same on both".utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: Self.earlier], ofItemAtPath: dropboxURL.path)

        let second = look(sync, known: known)
        let iCloud = try #require(hash(second, .iCloud, "Finance/same.pdf"))
        let dropbox = try #require(hash(second, .dropbox, "Finance/same.pdf"))
        #expect(iCloud != dropbox)
        #expect(second.summary.same == 0)
    }

    @Test func nothingKeptReadsAsBefore() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        try write(world, .iCloud, "Finance/same.pdf", "the same on both", modified: Self.earlier)
        try write(world, .dropbox, "Finance/same.pdf", "the same on both", modified: Self.earlier)
        let sync = try Sync(world: world, folders: ["Finance"])
        let plain = sync.look()
        let empty = look(sync, known: OneWaySyncReadContents())
        #expect(plain.plan.steps.count == empty.plan.steps.count)
        #expect(hash(plain, .dropbox, "Finance/same.pdf") == hash(empty, .dropbox, "Finance/same.pdf"))
    }

    /// A look stopped part way (a folder unticked, Back) hands over each file it read as it read
    /// it, so the next look reads only the rest.
    @Test func aStoppedLookStillHandsOverWhatItRead() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for name in ["a", "b", "c", "d"] {
            try write(world, .iCloud, "Finance/\(name).pdf", "same \(name)", modified: Self.earlier)
            try write(world, .dropbox, "Finance/\(name).pdf", "same \(name)", modified: Self.earlier)
        }
        let sync = try Sync(world: world, folders: ["Finance"])
        let kept = OneWaySyncLockedReads()
        let stopAfter = 3
        _ = OneWaySyncRun.look(record: sync.record, state: sync.state, exclusions: OneWaySyncExclusions(), places: sync.world.places,
                               download: false, now: sync.now, outside: sync.store.loadOutside(),
                               read: { item, side in kept.note(item, side) }, isShared: { _ in false },
                               isCancelled: { kept.count >= stopAfter })
        #expect(kept.count == stopAfter)

        // What the stopped look read is taken, not read again: marked so a reading would show.
        var known = kept.contents
        for key in known.entries.keys { known.entries[key]?.hash = "kept" }
        let next = look(sync, known: known)
        let hashes = (next.pass.iCloud.items + next.pass.dropbox.items).compactMap(\.contentHash)
        #expect(hashes.filter { $0 == "kept" }.count == stopAfter)
        #expect(hashes.count == 8)
    }
}

/// A test's thread-safe tally of what a look read.
final class OneWaySyncLockedReads: @unchecked Sendable {
    private let lock = NSLock()
    private var kept = OneWaySyncReadContents()
    func note(_ item: OneWaySyncItem, _ side: OneWaySyncSide) { lock.withLock { kept.note(item, side: side) } }
    var count: Int { lock.withLock { kept.count } }
    var contents: OneWaySyncReadContents { lock.withLock { kept } }
}
