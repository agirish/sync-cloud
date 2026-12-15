import Foundation
import Testing
@testable import Sync

/// GC1: a saved ID keeps the kind its documents were read as beside the user's, and an ID an
/// older reader's default put on Other or USCIS Cases moves, once, to today's reading's kind,
/// unless the user put it where it is. Every number here is invented.
@MainActor
@Suite struct VaultReadKindsTests {
    typealias Rig = VaultModelTests.Rig
    typealias PlannedDocuments = VaultAccountModelTests.PlannedDocuments

    static let root = "/Users/anna/Documents"
    static let policyPath = root + "/Home/Insurance/2023/Renewal.pdf"
    static let policy = "HO3-1234567-02"
    static let policyPage = ["Declarations", "Policy Number: " + policy, "Policy Period: 02/19/2023 to 02/19/2024"]

    /// Saved by a build before the reading's kind was kept: `category` as that build left it.
    static func saved(_ value: String, on category: VaultCategory, from path: String, card: VaultCardID? = nil) -> VaultEntry {
        var entry = VaultEntry(title: "Policy number", value: value, note: "Renewal in May", addedAt: VaultRig.t0,
                               category: category,
                               facts: VaultReadFacts(category: category, sources: [VaultSource(path: path, role: "Declarations", rank: 30)]))
        entry.card = card
        return entry
    }

    /// What `path` reads `value` as today.
    static func copies(_ value: String, _ category: VaultCategory, at path: String) -> [String: [String: VaultFind]] {
        let find = VaultFind(title: "Read", value: value,
                             facts: VaultReadFacts(category: category, sources: [VaultSource(path: path, role: "Declarations", rank: 30)]))
        return [VaultReading.normalized(value): [path: find]]
    }

    // MARK: The rule

    @Test func aPolicyOrAVINSavedOnOtherMovesToTheKindItIsReadAsToday() {
        let vin = "1HGCM82633A004352"
        let entries = [Self.saved(Self.policy, on: .other, from: "a.pdf"), Self.saved(vin, on: .other, from: "b.pdf")]
        var copies = Self.copies(Self.policy, .insurance, at: "a.pdf")
        copies.merge(Self.copies(vin, .vehicles, at: "b.pdf")) { a, _ in a }
        let (settled, moved) = VaultReadKinds.settled(entries, copies: copies)
        #expect(moved == 2)
        #expect(settled.map(\.category) == [.insurance, .vehicles])
        #expect(settled.map(\.facts?.category) == [.insurance, .vehicles], "its reading says the same, as a record must")
        #expect(settled.map(\.readCategory) == [.insurance, .vehicles])
        #expect(settled.map(\.note) == entries.map(\.note) && settled.map(\.id) == entries.map(\.id))
    }

    @Test func oneTheUserGaveAKindStaysWhereTheyPutIt() {
        for card in [VaultCardID.builtIn(.other), .builtIn(.utilities), .custom("kind-1")] {
            let entry = Self.saved(Self.policy, on: .other, from: "a.pdf", card: card)
            let (settled, moved) = VaultReadKinds.settled([entry], copies: Self.copies(Self.policy, .insurance, at: "a.pdf"))
            #expect(moved == 0 && settled[0].category == .other && settled[0].card == card)
            #expect(settled[0].readCategory == .insurance, "settled all the same: what it is read as is kept")
        }
    }

    @Test func aWorkPermitsNumberSavedAsAUSCISCaseMovesToWorkPermits() {
        let card = "SRC9912345678"
        let entry = Self.saved(card, on: .uscisCase, from: "EAD/Card.pdf")
        let (settled, moved) = VaultReadKinds.settled([entry], copies: Self.copies(card, .ead, at: "EAD/Card.pdf"))
        #expect(moved == 1 && settled[0].category == .ead && settled[0].readCategory == .ead)
    }

    @Test func anythingElseStaysAsSaved() {
        // Read as Other today: it was never an older reader's default for anything else.
        let other = VaultReadKinds.settled([Self.saved(Self.policy, on: .other, from: "a.pdf")],
                                           copies: Self.copies(Self.policy, .other, at: "a.pdf"))
        #expect(other.moved == 0 && other.entries[0].category == .other && other.entries[0].readCategory == .other)
        // On a kind no older reader put a policy on: the user's (an older editor wrote it there).
        let health = VaultReadKinds.settled([Self.saved(Self.policy, on: .health, from: "a.pdf")],
                                            copies: Self.copies(Self.policy, .insurance, at: "a.pdf"))
        #expect(health.moved == 0 && health.entries[0].category == .health && health.entries[0].readCategory == .insurance)
        // A USCIS case is no older default for a policy, nor Other for a work permit.
        let crossed = VaultReadKinds.settled([Self.saved(Self.policy, on: .uscisCase, from: "a.pdf"),
                                              Self.saved("SRC9912345678", on: .other, from: "b.pdf")],
                                             copies: Self.copies(Self.policy, .insurance, at: "a.pdf")
                                                .merging(Self.copies("SRC9912345678", .ead, at: "b.pdf")) { a, _ in a })
        #expect(crossed.moved == 0 && crossed.entries.map(\.category) == [.uscisCase, .other])
        // Another document quoting the number is not its own: nothing is read for it yet.
        let elsewhere = Self.saved(Self.policy, on: .other, from: "a.pdf")
        let unsettled = VaultReadKinds.settled([elsewhere], copies: Self.copies(Self.policy, .insurance, at: "letter.pdf"))
        #expect(unsettled.moved == 0 && unsettled.entries == [elsewhere], "waits for its own document's reading")
        // Typed in: no document to read.
        let typed = VaultEntry(title: "Policy", value: Self.policy, addedAt: VaultRig.t0, category: .other)
        #expect(VaultReadKinds.settled([typed], copies: Self.copies(Self.policy, .insurance, at: "a.pdf")).entries == [typed])
    }

    @Test func anIDIsSettledOnceSoALaterMoveBackToOtherIsKept() {
        let copies = Self.copies(Self.policy, .insurance, at: "a.pdf")
        var entry = VaultReadKinds.settled([Self.saved(Self.policy, on: .other, from: "a.pdf")], copies: copies).entries[0]
        #expect(entry.category == .insurance)
        entry.category = .other
        let again = VaultReadKinds.settled([entry], copies: copies)
        #expect(again.moved == 0 && again.entries == [entry])
    }

    // MARK: In the Vault

    /// The whole of it in the model: a legacy policy on Other moves at the first read that has its
    /// reading, and is written so; moved back to Other in the editor, it stays there through a
    /// later open and read.
    @Test func aSavedPolicyMovesOnceAndTheUsersMoveBackIsKept() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let legacy = Self.saved(Self.policy, on: .other, from: Self.policyPath)
        try rig.seed([legacy])
        let documents = PlannedDocuments(pages: [Self.policyPath: Self.policyPage])

        let model = rig.model()
        await model.opened()
        #expect(model.entries.first?.category == .other, "nothing read yet: nothing to settle it by")
        await model.readDocuments(with: documents)
        let moved = try #require(model.entries.first)
        #expect(moved.category == .insurance && moved.readCategory == .insurance && moved.note == legacy.note)
        #expect(model.rows.first?.card == .builtIn(.insurance))
        #expect(try rig.store.loadDocument()?.document.entries().first?.category == .insurance, "written")

        var draft = VaultModel.Draft(moved)
        draft.category = .other
        #expect(await model.update(moved.id, to: draft))
        model.closed()

        let again = rig.model()
        await again.opened()
        await again.readDocuments(with: documents)
        let kept = try #require(again.entries.first)
        #expect(kept.category == .other && kept.readCategory == .insurance)
        #expect(again.rows.first?.card == .builtIn(.other))
    }

    /// Moved by hand before its document was read again: settled then, so the read that follows
    /// does not move it, though its old place was no older reader's default.
    @Test func aMoveInTheEditorBeforeTheReadIsNeverUndoneByIt() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let legacy = Self.saved(Self.policy, on: .health, from: Self.policyPath)
        try rig.seed([legacy])
        let model = rig.model()
        await model.opened()
        var draft = VaultModel.Draft(try #require(model.entries.first))
        draft.category = .other
        #expect(await model.update(legacy.id, to: draft))
        #expect(model.entries.first?.readCategory == .health, "nothing read for it yet: settled as it was saved")
        await model.readDocuments(with: PlannedDocuments(pages: [Self.policyPath: Self.policyPage]))
        #expect(model.entries.first?.category == .other)
    }

    /// The notice that a kind was merged stays through the write that settles IDs at a read.
    @Test func theFoldsNoticeOutlastsASettlingRead() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        try VaultKindFoldTests.seed(rig, [Self.saved(Self.policy, on: .other, from: Self.policyPath)],
                                    kinds: [VaultKindFoldTests.insurance])
        let model = VaultDocumentModelTests.model(rig)
        await model.opened()
        let said = try #require(model.notice)
        await model.readDocuments(with: PlannedDocuments(pages: [Self.policyPath: Self.policyPage]))
        #expect(model.entries.first?.category == .insurance, "settled, and written")
        #expect(model.notice == said)
    }

    /// From now on a confirmed ID keeps what it was read as beside the editor's kind.
    @Test func aConfirmedIDKeepsTheKindItWasReadAs() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let documents = PlannedDocuments(pages: [Self.policyPath: Self.policyPage])
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: documents)
        let find = try #require(model.finds.first { $0.value == Self.policy })
        #expect(find.category == .insurance)
        var draft = model.confirmationDraft(find)
        draft.category = .other
        let id = try #require(model.confirm(find.id, as: draft))
        #expect(model.entry(id: id)?.category == .other && model.entry(id: id)?.readCategory == .insurance)
        model.closed()

        let again = rig.model()
        await again.opened()
        await again.readDocuments(with: documents)
        #expect(again.entry(id: id)?.category == .other, "the user's kind, never moved")
        #expect(again.entry(id: id)?.readCategory == .insurance, "kept through the document")
    }
}
