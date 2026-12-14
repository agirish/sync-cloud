import Foundation
import Testing
@testable import Sync

/// A look says how far it has got: listing, then each file it compares, counted against the batch.
extension OneWaySyncRunTests {

    final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [OneWaySyncLookProgress] = []
        func add(_ report: OneWaySyncLookProgress) { lock.lock(); list.append(report); lock.unlock() }
        var all: [OneWaySyncLookProgress] { lock.lock(); defer { lock.unlock() }; return list }
    }

    @Test func aLookReportsListingThenEachFileItCompares() async throws {
        let world = try OneWayDiskWorld()
        defer { world.remove() }
        for name in ["a", "b", "c"] {
            try write(world, .iCloud, "Finance/\(name).pdf", "the same \(name)", modified: Self.earlier)
            try write(world, .dropbox, "Finance/\(name).pdf", "the same \(name)", modified: Self.earlier)
        }
        try write(world, .iCloud, "Finance/new.pdf", "only in iCloud", modified: Self.earlier)
        let sync = try Sync(world: world, folders: ["Finance"])
        let reports = Reports()
        let look = OneWaySyncRun.look(record: sync.record, state: sync.state, exclusions: OneWaySyncExclusions(),
                                      places: world.places, download: false, now: sync.now, outside: sync.store.loadOutside(),
                                      progress: { reports.add($0) }, isShared: { _ in false })
        #expect(look.summary.same == 3)
        let all = reports.all
        #expect(all.first?.phase == .listing)
        let comparing = all.filter { $0.phase == .comparing }
        #expect(!comparing.isEmpty)
        // Both sides of three pairs: six files, every byte of them, each counted once.
        let last = try #require(comparing.last)
        #expect(last.files == 6 && last.filesDone == 6)
        #expect(last.bytes == Int64(("the same a".utf8.count + "the same b".utf8.count + "the same c".utf8.count) * 2))
        #expect(last.bytesDone == last.bytes)
        #expect(zip(comparing, comparing.dropFirst()).allSatisfy { $0.filesDone <= $1.filesDone })
        #expect(comparing.allSatisfy { $0.filesDone <= $0.files })
    }
}
