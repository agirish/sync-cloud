import Foundation
import Testing
@testable import Sync

/// A name on its way into People from the Vault (``VaultNewPerson``). Every name is made up.
@Suite struct VaultNewPersonTests {
    static let people = [
        Person(id: "anna", displayName: "Anna", fullNames: ["Anna Maria Eriksson"]),
        Person(id: "sigrid", displayName: "Sigrid", fullNames: ["Sigrid Henrik Lindqvist"], aliases: ["Mom"]),
    ]

    static func plan(_ typed: String, among people: [Person] = people) -> VaultNewPerson.Plan? {
        VaultNewPerson.plan(for: typed, among: people)
    }

    @Test func theyAreCalledByTheNamesFirstWord() {
        #expect(Self.plan("Greta Holm") == .add(displayName: "Greta", fullNames: ["Greta Holm"]))
        #expect(Self.plan("  Greta \n Holm ") == .add(displayName: "Greta", fullNames: ["Greta Holm"]))
        #expect(Self.plan("Greta") == .add(displayName: "Greta", fullNames: []), "one word is their name already")
        #expect(Self.plan("Dr. Greta Holm") == .add(displayName: "Greta", fullNames: ["Greta Holm"]))
        #expect(Self.plan("mrs greta holm") == .add(displayName: "Greta", fullNames: ["Greta Holm"]))
        #expect(Self.plan("Greta McHolm") == .add(displayName: "Greta", fullNames: ["Greta McHolm"]), "capitals as typed are kept")
        #expect(Self.plan("D'ARCY HOLM") == .add(displayName: "D'Arcy", fullNames: ["D'Arcy Holm"]))
        #expect(Self.plan("GRETA HOLM II") == .add(displayName: "Greta", fullNames: ["Greta Holm II"]))
        #expect(Self.plan("G. Holm") == .add(displayName: "G. Holm", fullNames: []), "an initial is no name to be called by")
    }

    /// Only a comma says a surname is written first. A first word that is a surname or a middle
    /// name in People is as often a given name: a father's, where his children take it.
    @Test func onlyACommaPutsTheSurnameFirst() {
        #expect(Self.plan("Holm, Greta Maria") == .add(displayName: "Greta", fullNames: ["Greta Maria Holm"]))
        #expect(Self.plan("ERIKSSON, GRETA MARIA") == .add(displayName: "Greta", fullNames: ["Greta Maria Eriksson"]))
        #expect(Self.plan("Greta Holm, Jr.") == .add(displayName: "Greta", fullNames: ["Greta Holm Jr"]), "a suffix is no given name")
        #expect(Self.plan("HENRIK OLOF") == .add(displayName: "Henrik", fullNames: ["Henrik Olof"]),
                "Sigrid's father, whose given name is her middle name")
        #expect(Self.plan("Maria Holm") == .add(displayName: "Maria", fullNames: ["Maria Holm"]))
        #expect(Self.plan("Eriksson Greta") == .add(displayName: "Eriksson", fullNames: ["Eriksson Greta"]),
                "nothing says which word is the given name, so the first stands")
    }

    /// What holds no one name adds no one: nothing to be called by, or two holders.
    @Test func whatIsNoNameAddsNoOne() {
        for typed in ["", "   ", "?", "-", "🙂", "123", ".", "Mr.", "Dr. ", "G.", "g"] {
            #expect(Self.plan(typed) == nil, "\(typed)")
            #expect(!VaultNewPerson.isOneName(typed))
        }
        #expect(Self.plan("GRETA ERIKSSON AND MATTIAS ERIKSSON") == nil, "two holders are two people")
        #expect(Self.plan("Greta & Mattias Holm") == nil)
        #expect(Self.plan("Greta Holm or Mattias Holm") == nil)
        #expect(Self.plan("Or Holm") == .add(displayName: "Or", fullNames: ["Or Holm"]), "a name that starts with one of those words")
        #expect(VaultNewPerson.isOneName("Greta"))
    }

    /// The name they are added by is one the Vault then matches their papers by, however it
    /// was printed, and nobody else's papers move.
    @Test func theirPapersAreThenTheirs() throws {
        for typed in ["ERIKSSON, GRETA MARIA", "Greta Maria Eriksson", "G. Holm", "D'ARCY HOLM", "Eriksson Greta", "Henrik Olof",
                      "Greta Holm, Jr.", "Maria Holm"] {
            guard case .add(let shown, let full)? = Self.plan(typed) else {
                Issue.record("\(typed): not added")
                continue
            }
            let registry = PersonRegistry(people: Self.people + [Person(id: "new", displayName: shown, fullNames: full)])
            #expect(registry.named(by: typed) == ["new"], "\(typed)")
            #expect(registry.named(by: "Anna Maria Eriksson") == ["anna"], "\(typed): Anna's stay hers")
            #expect(registry.named(by: "Sigrid Henrik Lindqvist") == ["sigrid"], "\(typed): Sigrid's stay hers")
        }
        let registry = PersonRegistry(people: Self.people + [Person(id: "greta", displayName: "Greta", fullNames: ["Greta Maria Eriksson"])])
        #expect(registry.named(by: "Greta Eriksson") == ["greta"])
        #expect(registry.named(by: "Anna Eriksson") == ["anna"])
    }

    /// A name someone already has, whole or shortened, is theirs and adds no one. A first name
    /// someone already goes by, as a name or an alias, is left to them: the newcomer goes by
    /// their whole name, and both keep their own papers.
    @Test func aNameAlreadyInPeopleIsNeverTakenTwice() {
        for typed in ["anna maria eriksson", "ANNA", "anna eriksson", "Anna Maria Eriksson.", "ERIKSSON, ANNA", "A. M. Eriksson",
                      "Eriksson Anna"] {
            #expect(Self.plan(typed) == .existing("anna"), "\(typed)")
        }
        #expect(Self.plan("Mom") == .existing("sigrid"))
        #expect(Self.plan("Anna Lindqvist") == .add(displayName: "Anna Lindqvist", fullNames: []), "another Anna, by her own surname")
        #expect(Self.plan("Mom Holm") == .add(displayName: "Mom Holm", fullNames: []), "what Sigrid is called is hers too")
        let mom = [Person(id: "mom", displayName: "Mom", fullNames: ["Sigrid Lindqvist"])]
        #expect(Self.plan("Sigrid Holm", among: mom) == .add(displayName: "Sigrid Holm", fullNames: []),
                "a first name she goes by on her papers, whatever the tree calls her")
        let both = PersonRegistry(people: Self.people + [Person(id: "anna-lindqvist", displayName: "Anna Lindqvist")])
        #expect(both.named(by: "Anna Maria Eriksson") == ["anna"])
        #expect(both.named(by: "Anna Lindqvist") == ["anna-lindqvist"])
        #expect(both.detect(in: "Anna - passport.pdf") == ["anna"], "the first Anna's files stay hers")
    }
}
