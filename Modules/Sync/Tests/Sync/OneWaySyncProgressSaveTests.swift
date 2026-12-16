import Foundation
import Testing
@testable import Sync

/// The steps' progress is saved as they go: a crash or a forced quit during a long write phase
/// keeps what they did, and nothing in it counts as synced until Dropbox reports the upload.
extension OneWaySyncRunTests {

    /// The record as stored, when the pass says it has done `done` steps.
    private func stored(_ store: OneWaySyncStore) -> OneWaySyncRecord? {
        guard case .ready(let record, _, _) = store.loadRecord(on: OneWayWorld.binding) else { return nil }
        return record
    }

    /// New files in iCloud only, and the setup's record saved, as *Start Syncing* leaves it.
    private func newFiles(_ world: OneWayDiskWorld, _ names: [String]) throws -> Sync {
        for name in names { try write(world, .iCloud, "Finance/\(name).pdf", "only in iCloud: \(name)", modified: Self.earlier) }
        let sync = try Sync(world: world, folders: ["Finance"])
        try sync.store.saveRecord(sync.record, firstRun: sync.firstRun)
        sync.state = OneWaySyncSavedState()
        return sync
    }

    @Test func aPassSavesWhatItHasDoneEveryFewSeconds() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try newFiles(world, ["a", "b", "c", "d"])
        let look = sync.look()
        let copied = look.plan.actions.compactMap { action -> String? in
            if case .copy(let from, _, _) = action { return from } else { return nil }
        }
        #expect(copied.count == 4)
        // Each step takes 6 seconds: the first save is due after the second, and the next after the fourth.
        let clock = LockedBox(OneWayDiskWorld.day0)
        let seen = LockedBox([Int: OneWaySyncRecord]())
        let store = sync.store
        let result = try await sync.apply(look, now: { clock.withLock { $0 } }, saveProgressEvery: 10, progress: { done, _ in
            if let record = self.stored(store) { seen.withLock { $0[done] = record } }
            clock.withLock { $0 += 6 }
        })
        let files = (1...3).map { done in seen.withLock { $0[done]?.files.map(\.iCloudPath).sorted() } }
        #expect(files == [[], Array(copied.prefix(2)).sorted(), Array(copied.prefix(2)).sorted()])
        // Saved as before the wait for uploads: each copy a pending upload, none counted as synced.
        let saved = try #require(seen.withLock { $0[2] })
        #expect(Set(saved.pendingUploads.map(\.record)) == Set(saved.files.map(\.key)))
        #expect(saved.pendingUploads.allSatisfy { $0.wasNew })
        #expect(saved.files.allSatisfy { $0.dropboxID == nil })
        #expect(result.record.files.count == 4)
    }

    /// A crash during the steps, after a progress save: the next pass picks up at the step it
    /// stopped at, without reading again the files copied before it.
    @Test func aCrashDuringTheStepsLeavesWhatTheyDidNothingToRead() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try newFiles(world, ["a", "b", "c"])
        let look = sync.look()
        #expect(look.plan.steps.count == 3)
        let atCrash = LockedBox<Data?>(nil), crashed = LockedBox(false)
        let store = sync.store
        // The "crash" comes before the third step: it stops there, and the record goes back to
        // what was stored at that moment.
        _ = try await sync.apply(look, isCancelled: { crashed.withLock { $0 } }, saveProgressEvery: 0, progress: { done, _ in
            guard done == 2 else { return }
            atCrash.withLock { $0 = try? Data(contentsOf: store.recordURL) }
            crashed.withLock { $0 = true }
        })
        try #require(atCrash.withLock { $0 }).write(to: store.recordURL)
        let saved = try #require(stored(store))
        #expect(saved.files.count == 2)

        let reads = OneWaySyncLockedReads()
        let next = OneWaySyncRun.look(record: saved, state: sync.state, exclusions: OneWaySyncExclusions(), places: world.places,
                                      download: false, now: sync.now, outside: store.loadOutside(),
                                      read: { item, side in reads.note(item, side) }, isShared: { _ in false })
        #expect(reads.count == 0)
        #expect(next.plan.actions == [look.plan.actions[2]])
    }

    /// Mid-swap, a file is under a temporary name: a record saved then would name it there.
    @Test func noProgressIsSavedInTheMiddleOfASwapOfNames() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try await swappedNames(world)
        let before = try #require(stored(sync.store))
        let look = sync.look()
        #expect(look.plan.steps.count == 3)
        let seen = LockedBox([OneWaySyncRecord?]())
        let store = sync.store
        _ = try await sync.apply(look, saveProgressEvery: 0, progress: { done, of in
            guard done > 0, done < of else { return }
            let record = self.stored(store)
            seen.withLock { $0.append(record) }
        })
        #expect(seen.withLock { $0 } == [before, before])
        #expect(world.read(.dropbox, "Finance/a.pdf") == "second")
        #expect(world.read(.dropbox, "Finance/b.pdf") == "first")
    }

    /// A save that fails is one warning a pass, and the steps go on: the record is saved again
    /// when they are done.
    @Test func aProgressSaveThatFailsIsNotTriedAgainThatPass() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        let sync = try newFiles(world, ["a", "b", "c"])
        let look = sync.look()
        var tries = 0
        let applied = OneWaySyncRun.writeSteps(
            look, writer: try world.writer(), history: sync.store.history, entry: nil, holdingBack: [],
            now: { OneWayDiskWorld.day0 }, saveProgressEvery: 0,
            saveProgress: { _, _ in
                tries += 1
                throw CocoaError(.fileWriteNoPermission)
            },
            progress: { _, _ in })
        #expect(tries == 1)
        #expect(applied.outcomes.count == 3)
        #expect(applied.outcomes.allSatisfy { $0.happened })
    }
}
