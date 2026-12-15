import Foundation
import Testing
@testable import Sync

/// A name on its way into People from the Vault (``VaultNewPerson``). Every name is made up.
@Suite struct VaultNewPersonTests {
    static let people = [
        Person(id: "anna", displayName: "Anna", fullNames: ["Anna Maria Eriksson"]),
        Person(id: "sigrid", displayName: "Sigrid", fullNames: ["Sigrid Lindqvist"], aliases: ["Mom"]),
    ]

    static func plan(_ typed: String, among people: [Person] = people) -> VaultNewPerson.Plan? {
        VaultNewPerson.plan(for: typed, among: people)
    }

    @Test func theyAreCalledByTheirGivenName() {
        #expect(Self.plan("Greta Holm") == .add(displayName: "Greta", fullNames: ["Greta Holm"]))
        #expect(Self.plan("  Greta \n Holm ") == .add(displayName: "Greta", fullNames: ["Greta Holm"]))
        #expect(Self.plan("Greta") == .add(displayName: "Greta", fullNames: []), "one word is their name already")
        #expect(Self.plan("   ") == nil)
        #expect(Self.plan("") == nil)
    }

    /// A surname written first is not what they are called: a comma says so, and so does People,
    /// when the first word is a name of somebody's that nobody goes by.
    @Test func aSurnameWrittenFirstIsNotWhatTheyAreCalled() {
        #expect(Self.plan("Holm, Greta Maria") == .add(displayName: "Greta", fullNames: ["Greta Maria Holm"]))
        #expect(Self.plan("ERIKSSON, GRETA MARIA") == .add(displayName: "Greta", fullNames: ["Greta Maria Eriksson"]))
        #expect(Self.plan("Eriksson Greta") == .add(displayName: "Greta", fullNames: ["Eriksson Greta"]))
        #expect(Self.plan("Lindqvist Eriksson") == .add(displayName: "Lindqvist", fullNames: ["Lindqvist Eriksson"]),
                "two surnames: nothing says which is the given name, so the first stands")
        #expect(Self.plan("Dr. Greta Holm") == .add(displayName: "Greta", fullNames: ["Greta Holm"]))
        #expect(Self.plan("mrs greta holm") == .add(displayName: "Greta", fullNames: ["Greta Holm"]))
        #expect(Self.plan("Greta McHolm") == .add(displayName: "Greta", fullNames: ["Greta McHolm"]), "capitals as typed are kept")
        #expect(Self.plan("G. Holm") == .add(displayName: "G. Holm", fullNames: []), "an initial is no name to be called by")
    }

    /// The name they are added by is one the Vault then matches their papers by, however the
    /// papers order it.
    @Test func theirPapersAreThenTheirs() throws {
        guard case .add(let shown, let full)? = Self.plan("ERIKSSON, GRETA MARIA") else {
            Issue.record("not added")
            return
        }
        let greta = Person(id: "greta", displayName: shown, fullNames: full)
        let registry = PersonRegistry(people: Self.people + [greta])
        #expect(registry.named(by: "ERIKSSON, GRETA MARIA") == ["greta"])
        #expect(registry.named(by: "Greta Maria Eriksson") == ["greta"])
        #expect(registry.named(by: "Greta Eriksson") == ["greta"])
        #expect(registry.named(by: "Anna Maria Eriksson") == ["anna"], "and Anna's stay hers")
    }

    /// A name someone already has is theirs, and a first name someone is already called by is
    /// left to them: the newcomer goes by their whole name, and both keep their own papers.
    @Test func aNameAlreadyInPeopleIsNeverTakenTwice() {
        #expect(Self.plan("anna maria eriksson") == .existing("anna"))
        #expect(Self.plan("Mom") == .existing("sigrid"))
        #expect(Self.plan("ANNA") == .existing("anna"))
        #expect(Self.plan("Anna Lindqvist") == .add(displayName: "Anna Lindqvist", fullNames: []))
        let both = PersonRegistry(people: Self.people + [Person(id: "anna-lindqvist", displayName: "Anna Lindqvist")])
        #expect(both.named(by: "Anna Maria Eriksson") == ["anna"])
        #expect(both.named(by: "Anna Lindqvist") == ["anna-lindqvist"])
        #expect(both.detect(in: "Anna - passport.pdf") == ["anna"], "the first Anna's files stay hers")
    }
}
