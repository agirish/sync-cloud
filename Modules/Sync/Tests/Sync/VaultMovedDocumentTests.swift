import Foundation
import Testing
@testable import Sync

/// VD6 (VU6): a saved ID's document refiled where Discover More does not open it is followed
/// there by the size and date it was read at, and only then. Every number and path is made up.
@MainActor
@Suite struct VaultMovedDocumentTests {
    typealias Rig = VaultModelTests.Rig

    /// Pages by path, opened as the app's reader opens them (only what the plan picks). A file's
    /// size and date go with it when it moves, as a move or a rename keeps them; its bytes are
    /// its contents' name.
    final class Shelf: VaultDocumentReading, @unchecked Sendable {
        private let lock = NSLock()
        private var pages: [String: (page: [String], stamp: String, bytes: String)] = [:]
        private var next = 0
        private(set) var opens: [String] = []
        init(_ pages: [String: [String]]) { for (path, page) in pages { put(path, page) } }
        func put(_ path: String, _ page: [String], stamp: String? = nil, bytes: String? = nil) {
            lock.withLock {
                next += 1
                pages[path] = (page, stamp ?? "\(1000 + next):\(next)", bytes ?? "bytes-\(next)")
            }
        }
        func move(_ from: String, to: String) { lock.withLock { pages[to] = pages[from]; pages[from] = nil } }
        func copy(_ from: String, to: String) { lock.withLock { pages[to] = pages[from] } }
        func stampOf(_ path: String) -> String? { lock.withLock { pages[path]?.stamp } }
        func files() async -> [URL] { lock.withLock { pages.keys.filter { $0.hasPrefix("/Users/anna/Documents/") }.sorted().map { URL(fileURLWithPath: $0) } } }
        func pages(in file: URL) async -> [[String]] { lock.withLock { opens.append(file.path); return pages[file.path].map { [$0.page] } ?? [] } }
        func stamp(of file: URL) -> String? { lock.withLock { pages[file.path]?.stamp } }
        func contentKey(of file: URL) async -> String? { lock.withLock { pages[file.path]?.bytes } }
        func size(of file: URL) -> Int? { nil }
        func modified(of file: URL) -> Date? { nil }
        func exists(_ file: URL) -> Bool { lock.withLock { pages[file.path] != nil } }
        var followsReadPlan: Bool { true }
    }

    static let root = "/Users/anna/Documents"
    static let voltara = root + "/Vehicles/Voltara"
    static let old = voltara + "/2024/Invoice.pdf"
    static let invoice = ["Voltara, Inc.", "Account Number: 7701 2345 6789", "Model V"]
    static let bill = ["Q-Power", "Account Number: 4400 1122 3344"]

    static func row(_ model: VaultModel) -> VaultModel.Row? { model.rows.first { $0.value.hasPrefix("7701") } }

    /// The invoice read and its account saved, then moved to `new` (with `after` filed beside it).
    func saved(movedTo new: String, after: [String: [String]] = [:]) async throws -> (Rig, VaultModel, Shelf) {
        let rig = try Rig()
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let shelf = Shelf([Self.old: Self.invoice])
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        let find = try #require(model.finds.first { $0.value.hasPrefix("7701") }, "\(model.finds.map(\.value))")
        _ = try #require(model.confirm(find.id, as: VaultModel.Draft(find)))
        shelf.move(Self.old, to: new)
        for (path, page) in after { shelf.put(path, page) }
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(Self.row(model)?.documentMissing == true, "Refresh finds it gone")
        return (rig, model, shelf)
    }

    func expectFollowed(_ model: VaultModel, to new: String) throws {
        let row = try #require(Self.row(model))
        #expect(!row.documentMissing)
        #expect(row.documents.first?.path == new, "\(row.documents.map(\.path))")
        let entry = try #require(model.entries.first { $0.value.hasPrefix("7701") })
        #expect(entry.savedFrom == new)
        #expect(entry.facts?.sources.contains { $0.path == Self.old } == false)
        #expect(model.missingDocuments.isEmpty)
        #expect(model.refreshSources.contains(new))
    }

    @Test func aPaperFiledAwayInAnArchiveIsFollowed() async throws {
        let new = Self.voltara + "/Archive/2024 Invoice.pdf"
        let (rig, model, shelf) = try await saved(movedTo: new); defer { rig.cleanUp() }
        await model.readDocuments(with: shelf)
        #expect(!shelf.opens.contains(new), "Discover More does not open an account's Archive")
        try expectFollowed(model, to: new)
    }

    @Test func aPaperMovedOutOfTheAccountAreasIsFollowed() async throws {
        let new = Self.root + "/Purchases/Voltara/2024 Invoice.pdf"
        let (rig, model, shelf) = try await saved(movedTo: new); defer { rig.cleanUp() }
        await model.readDocuments(with: shelf)
        try expectFollowed(model, to: new)
        // Refresh opens it where it is now, though no Discover More reads accounts there.
        await model.readDocuments(with: shelf, scope: .refresh())
        #expect(model.lastReading?.missing == 0)
        #expect(Self.row(model)?.documentMissing == false)
    }

    @Test func aPaperRenamedBesideAnotherOfItsYearIsFollowed() async throws {
        let new = Self.voltara + "/2024/Invoice Mar 2024.pdf"
        let (rig, model, shelf) = try await saved(movedTo: new, after: [Self.voltara + "/2024/Invoice Dec 2024.pdf": ["Voltara, Inc.", "Thank you"]])
        defer { rig.cleanUp() }
        await model.readDocuments(with: shelf)
        #expect(!shelf.opens.contains(new), "one paper speaks for the account's year")
        try expectFollowed(model, to: new)
    }

    @Test func twoCopiesOfTheSameBytesFollowTheOriginal() async throws {
        let archived = Self.voltara + "/Archive/Invoice.pdf"
        let filed = Self.voltara + "/Invoice 2024.pdf"
        let (rig, model, shelf) = try await saved(movedTo: archived); defer { rig.cleanUp() }
        shelf.copy(archived, to: filed)
        await model.readDocuments(with: shelf)
        try expectFollowed(model, to: filed)
    }

    @Test func twoFilesOfTheSameSizeAndDateWhoseBytesDifferAreNotFollowed() async throws {
        let new = Self.voltara + "/Archive/Invoice.pdf"
        let (rig, model, shelf) = try await saved(movedTo: new); defer { rig.cleanUp() }
        let stamp = try #require(shelf.stampOf(new))
        shelf.put(Self.root + "/Purchases/Receipt.pdf", ["A receipt"], stamp: stamp, bytes: "other")
        await model.readDocuments(with: shelf)
        #expect(Self.row(model)?.documentMissing == true)
        #expect(model.entries.first?.savedFrom == Self.old)
    }

    @Test func aPaperChangedAfterItsMoveIsNotFollowed() async throws {
        let new = Self.voltara + "/Archive/Invoice.pdf"
        let (rig, model, shelf) = try await saved(movedTo: new); defer { rig.cleanUp() }
        shelf.put(new, Self.invoice + ["Paid"])
        await model.readDocuments(with: shelf)
        #expect(Self.row(model)?.documentMissing == true, "a new size or date is another file as far as it knows")
    }

    @Test func anotherSavedIDsDocumentIsNeverTakenForAMovedOne() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let utility = Self.root + "/Home/Utilities/Q-Power/2024/Bill.pdf"
        let shelf = Shelf([Self.old: Self.invoice])
        shelf.put(utility, Self.bill, stamp: try #require(shelf.stampOf(Self.old)), bytes: "bill")
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: shelf)
        for find in model.finds { _ = try #require(model.confirm(find.id, as: VaultModel.Draft(find))) }
        #expect(model.entries.count == 2)
        shelf.move(Self.old, to: Self.root + "/Outside/Invoice.pdf")
        shelf.put(Self.root + "/Outside/Invoice.pdf", Self.invoice, stamp: "changed", bytes: "x")
        await model.readDocuments(with: shelf)
        #expect(model.entries.first { $0.value.hasPrefix("4400") }?.savedFrom == utility)
        #expect(model.entries.first { $0.value.hasPrefix("7701") }?.savedFrom == Self.old, "the bill is another ID's")
    }

    @Test func aPaperOutOfReachForOneReadIsFollowedWhenItComesBack() async throws {
        let away = "/Users/anna/Desktop/Invoice.pdf"
        let (rig, model, shelf) = try await saved(movedTo: away); defer { rig.cleanUp() }
        await model.readDocuments(with: shelf)
        #expect(Self.row(model)?.documentMissing == true)
        let back = Self.voltara + "/Archive/Invoice.pdf"
        shelf.move(away, to: back)
        await model.readDocuments(with: shelf)
        try expectFollowed(model, to: back)
    }

    @Test func whatWasFollowedIsSealed() async throws {
        let new = Self.voltara + "/Archive/2024 Invoice.pdf"
        let (rig, model, shelf) = try await saved(movedTo: new); defer { rig.cleanUp() }
        await model.readDocuments(with: shelf)
        #expect(try rig.store.savedOnDisk().first?.savedFrom == new)
    }
}
