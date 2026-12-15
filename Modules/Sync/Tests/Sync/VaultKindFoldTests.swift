import Foundation
import Testing
@testable import Sync

/// GC3: a kind the household made before the app had one of the same name ("Insurance",
/// "Vehicles", "Work Permits", "Known Traveler Numbers") is folded into the app's, once, its IDs
/// keeping what the user gave them, and the Vault says so. Every number here is invented.
@MainActor
@Suite struct VaultKindFoldTests {
    typealias Rig = VaultModelTests.Rig

    static let insurance = VaultCustomKind(id: "kind-insurance", name: "Insurance", group: "home")
    static let permits = VaultCustomKind(id: "kind-permits", name: " work permit (EAD) ", group: "travel")
    static let pets = VaultCustomKind(id: "kind-pets", name: "Pets", group: "home")

    /// Read as Other, on `card`.
    static func account(_ value: String, note: String, on card: VaultCardID?, pin: VaultPin? = nil) -> VaultEntry {
        var entry = VaultEntry(title: "Account", value: value, note: note, addedAt: VaultRig.t0, category: .other,
                               facts: VaultReadFacts(category: .other, sources: [VaultSource(path: "Home/\(value).pdf", role: "Letter", rank: 30)]))
        entry.card = card
        entry.pin = pin
        return entry
    }

    /// A Vault document holding `entries`, `finds` and `kinds`, sealed under the fixture key.
    static func seed(_ rig: Rig, _ entries: [VaultEntry], finds: [VaultFind] = [], lessons: [String: VaultCardID] = [:],
                     kinds: [VaultCustomKind]) throws {
        rig.keychain.itemData = VaultFormatTests.key.withUnsafeBytes { Data($0) }
        let document = VaultDocument(entries: entries, state: VaultReadingState(finds: finds, lessons: lessons), setAside: .init(),
                                     kinds: kinds, savedAt: VaultRig.t0)
        try VaultDocumentModelTests.documentStore(rig).saveDocument(document, expecting: .absent)
    }

    // MARK: Which kinds

    @Test func aKindIsFoldedWhenItsNameIsAnAppKindsTitleOrSingular() {
        let kinds = VaultKinds(custom: [Self.insurance, Self.permits, Self.pets,
                                        VaultCustomKind(id: "k-vehicles", name: "VEHICLES", group: "home"),
                                        VaultCustomKind(id: "k-ktn", name: "Known Traveler Numbers", group: "travel"),
                                        VaultCustomKind(id: "k-near", name: "Car insurance", group: "home")])
        #expect(kinds.namedAsAppKinds.map(\.kind.id) == ["kind-insurance", "kind-permits", "k-vehicles", "k-ktn"])
        #expect(kinds.namedAsAppKinds.map(\.into) == [.insurance, .ead, .vehicles, .knownTraveler])
    }

    @Test func anIDGoesWhereTheEditorsKindWouldPutIt() {
        #expect(VaultKinds.folded(category: .other, read: true, into: .insurance) == (.other, .builtIn(.insurance)))
        #expect(VaultKinds.folded(category: .other, read: false, into: .insurance) == (.insurance, nil), "typed in: it is that kind")
        #expect(VaultKinds.folded(category: .other, read: true, into: .ead) == (.ead, nil), "a kind its reader decides")
    }

    // MARK: In the Vault

    @Test func aCustomInsuranceKindFoldsIntoInsuranceWithItsIDsAndTheirNotes() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let home = Self.account("HO3-1234567-02", note: "Renewal in May", on: .custom(Self.insurance.id), pin: .current)
        var umbrella = Self.account("UMB-7654321", note: "Umbrella, with the agent", on: .custom(Self.insurance.id))
        umbrella.assignment = .household
        let cat = Self.account("PET-000111", note: "Chip", on: .custom(Self.pets.id))
        let waiting = VaultFind(title: "Policy", value: "AUTO-5550001",
                                facts: VaultReadFacts(category: .other, sources: [VaultSource(path: "Home/Auto.pdf", role: "Letter", rank: 30)]),
                                card: .custom(Self.insurance.id))
        try Self.seed(rig, [home, umbrella, cat], finds: [waiting],
                      lessons: ["/Home/Insurance/Acme": .custom(Self.insurance.id), "/Home/Pets": .custom(Self.pets.id)],
                      kinds: [Self.insurance, Self.pets])

        let model = VaultDocumentModelTests.model(rig)
        await model.opened()
        #expect(model.kinds.custom == [Self.pets], "folded and gone; Pets untouched")
        let folded = model.entries.filter { $0.id != cat.id }
        #expect(folded.map(\.card) == [.builtIn(.insurance), .builtIn(.insurance)])
        #expect(folded.map(\.category) == [.other, .other], "what each was read as is kept")
        #expect(folded.map(\.note) == [home.note, umbrella.note] && folded.map(\.pin) == [.current, nil])
        #expect(folded.last?.assignment == .household)
        #expect(model.entry(id: cat.id)?.card == .custom(Self.pets.id))
        #expect(model.rows.filter { $0.card == .builtIn(.insurance) }.count == 3, "both saved IDs and the waiting one")
        #expect(model.finds.first?.card == .builtIn(.insurance))
        #expect(model.notice == "Your kind “Insurance” was merged into the Vault’s own Insurance, with its 3 IDs.")

        let document = try VaultDocumentModelTests.document(rig)
        #expect(document.kinds == [Self.pets])
        #expect(try document.entries().filter { $0.id != cat.id }.map(\.card) == [.builtIn(.insurance), .builtIn(.insurance)])
        #expect(document.lessons == ["/Home/Insurance/Acme": .builtIn(.insurance), "/Home/Pets": .custom(Self.pets.id)])
        let entries = model.entries
        model.closed()

        // Once: opened again, there is nothing to fold, nothing written and nothing said.
        let again = VaultDocumentModelTests.model(rig)
        await again.opened()
        #expect(again.notice == nil && again.documentWrites == 0)
        #expect(again.entries == entries && again.kinds.custom == [Self.pets])
    }

    /// A kind its reader decides (Work Permits) holds no account by choice of card: an ID saved
    /// on the household's kind becomes that kind, as the editor's Kind makes it; a waiting one,
    /// whose kind is its reading, goes back to it until it is saved.
    @Test func aCustomWorkPermitsKindFoldsIntoWorkPermits() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let card = Self.account("A123456789", note: "Front and back", on: .custom(Self.permits.id))
        var typed = VaultEntry(title: "EAD", value: "SRC9912345678", note: "Typed", addedAt: VaultRig.t0, category: .other)
        typed.card = .custom(Self.permits.id)
        let waiting = VaultFind(title: "Number", value: "IOE0912345678",
                                facts: VaultReadFacts(category: .other, sources: [VaultSource(path: "Home/IOE.pdf", role: "Letter", rank: 30)]),
                                card: .custom(Self.permits.id))
        try Self.seed(rig, [card, typed], finds: [waiting], kinds: [Self.permits])
        let model = VaultDocumentModelTests.model(rig)
        await model.opened()
        #expect(model.kinds.custom.isEmpty)
        #expect(model.entries.map(\.category) == [.ead, .ead] && model.entries.map(\.card) == [nil, nil])
        #expect(model.entries.map(\.note) == [card.note, typed.note])
        #expect(model.finds.first?.card == nil && model.finds.first?.category == .other)
        #expect(model.notice == "Your kind “work permit (EAD)” was merged into the Vault’s own Work Permits, with its 3 IDs.")
    }

    /// The kind's color: the app kind's from now on when that has none of its own, so its IDs
    /// keep the color they were drawn in; else the app kind's own stays, and the folded one's goes.
    @Test func aFoldedKindsColorGoesToTheAppKindUnlessThatHasItsOwn() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let vehicles = VaultCustomKind(id: "kind-vehicles", name: "Vehicles", group: "home")
        try Self.seed(rig, [Self.account("HO3-1234567-02", note: "", on: .custom(Self.insurance.id)),
                            Self.account("LEASE-1234", note: "", on: .custom(vehicles.id))],
                      kinds: [Self.insurance, vehicles, Self.pets])
        VaultColors(cards: [VaultCardID.custom(Self.insurance.id).key: .tint(.rose),
                            VaultCardID.custom(vehicles.id).key: .tint(.plum),
                            VaultCardID.builtIn(.vehicles).key: .tint(.olive),
                            VaultCardID.custom(Self.pets.id).key: .plain]).save(to: rig.defaults)
        let model = VaultDocumentModelTests.model(rig)
        await model.opened()
        #expect(model.colors.own(.builtIn(.insurance)) == .tint(.rose), "the folded kind's, which Insurance lacked")
        #expect(model.colors.own(.builtIn(.vehicles)) == .tint(.olive), "Vehicles' own stays")
        #expect(model.colors.own(.custom(Self.insurance.id)) == nil && model.colors.own(.custom(vehicles.id)) == nil)
        #expect(model.colors.own(.custom(Self.pets.id)) == .plain)
        #expect(VaultColors.load(from: rig.defaults) == model.colors, "kept")
        #expect(model.notice == "Your kind “Insurance” was merged into the Vault’s own Insurance, with its ID."
                + " Your kind “Vehicles” was merged into the Vault’s own Vehicles, with its ID.")
    }
}
