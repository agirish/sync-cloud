import Foundation
import Testing
@testable import Sync

/// The household matcher, pinned against a roster shaped like the real one, because the hard cases
/// are the way these six names overlap: `father` is one person's first name and three others'
/// surname, and `elder` is Dad's first name and two others' surname. Every test below fails under
/// the obvious rule, intersecting the file's tokens with a set of known person words.
@Suite struct PersonRegistryTests {

    /// The household, overlaps and all, so a rule that only works on tidy invented names can't pass.
    static let household = PersonRegistry(people: [
        Person(id: "father", displayName: "Father", relationship: "me",
               fullNames: ["Father Elder"]),
        Person(id: "mother", displayName: "Mother", relationship: "wife",
               fullNames: ["Mother Maiden", "Mother Inlaw Maiden", "Mother I Maiden", "Mother Father"]),
        Person(id: "daughter", displayName: "Daughter", relationship: "daughter",
               fullNames: ["Daughter Father"]),
        Person(id: "son", displayName: "Son", relationship: "son",
               fullNames: ["Son Father"]),
        Person(id: "granny", displayName: "Granny", relationship: "mother",
               fullNames: ["Granny Elder"], aliases: ["Mom", "Mother"]),
        Person(id: "elder", displayName: "Elder", relationship: "father",
               fullNames: ["Elder Forebear"], aliases: ["Dad", "Grandad"]),
    ])

    // MARK: - The lattice

    /// The case for phrase matching: "Daughter Father" is the daughter's full name, and `father` is
    /// also her father's given name, so a token intersection reports both. The phrase consumes the
    /// surname: Daughter alone.
    @Test func aFullNameConsumesItsSurname() {
        #expect(Self.household.detect(in: "Daughter Father - OCI Card") == ["daughter"])
        #expect(Self.household.detect(in: "Son Father Report Card 2026") == ["son"])
        #expect(Self.household.detect(in: "Mother Father PAN") == ["mother"])
    }

    /// The mirror: his own full name is not his daughter's. Without it, any rule that preferred
    /// whichever person sorted first would pass for "longest wins".
    @Test func hisOwnFullNameIsHisAlone() {
        #expect(Self.household.detect(in: "Father Elder - Passport.pdf") == ["father"])
        #expect(Self.household.detect(in: "Elder Forebear - OCI") == ["elder"])
        #expect(Self.household.detect(in: "Granny Elder - Visa") == ["granny"])
    }

    /// A shared token standing alone reads as the person whose given name it is: `elder` alone is
    /// Dad, not Mom or Father, whose surname it is.
    @Test func aSharedTokenAloneIsTheGivenName() {
        #expect(Self.household.detect(in: "Elder - Aadhaar.pdf") == ["elder"])
        #expect(Self.household.detect(in: "Father W2 2025") == ["father"])
    }

    /// A token unique to one person attributes them from anywhere in the string: the signal that
    /// survives when a document prints a surname with no given name.
    @Test func aUniqueTokenAttributesFromAnywhere() {
        #expect(Self.household.detect(in: "Statement for Maiden, S.") == ["mother"])
        #expect(Self.household.detect(in: "FOREBEAR pension order") == ["elder"])
    }

    /// A name line is one person's name, so a surname or a middle name there says only whose
    /// family the holder is of: Mother's sibling shares both of hers, which nobody else in the
    /// household has, and any text carrying them is Mother's paper to `detect`.
    @Test func aNameLineIsAPersonsOnlyByANameTheyGoBy() {
        #expect(Self.household.detect(in: "Sibling Inlaw Maiden") == ["mother"])
        #expect(Self.household.named(by: "Sibling Inlaw Maiden") == [])
        #expect(Self.household.detect(in: "FOREBEAR") == ["elder"])
        #expect(Self.household.named(by: "FOREBEAR") == [], "a surname alone names a family")
        // Their own names still do, however a paper orders or shortens them.
        #expect(Self.household.named(by: "Mother Inlaw Maiden") == ["mother"])
        #expect(Self.household.named(by: "MAIDEN, MOTHER") == ["mother"])
        #expect(Self.household.named(by: "Mother J. Maiden") == ["mother"], "her given name, with no form of hers matched whole")
        #expect(Self.household.named(by: "Elder Forebear") == ["elder"])
        #expect(Self.household.named(by: "Grandad Forebear") == ["elder"], "what he is called counts as a name he goes by")
        #expect(Self.household.named(by: "Daughter Father") == ["daughter"], "the phrase still spends her father's name")
    }

    /// A bank prints initials: with her surname, the initial of her given name is her, as long as
    /// nothing else on the line is someone else's word. Another initial, or another given name
    /// beside the same surname, is a relative.
    @Test func anInitialStandsForAGivenNameOnlyBesideTheirOwnWords() {
        #expect(Self.household.named(by: "M. I. Maiden") == ["mother"])
        #expect(Self.household.named(by: "MAIDEN M") == ["mother"])
        #expect(Self.household.named(by: "S. I. Maiden") == [], "no name of hers starts with S")
        #expect(Self.household.named(by: "I. Maiden") == [], "her middle initial is not a name she goes by")
        #expect(Self.household.named(by: "Inlaw Maiden") == [], "her middle name and surname alone: a parent's name, under a patronymic")
        #expect(Self.household.named(by: "M. Sibling Maiden") == [], "a whole word that is not hers")
        #expect(Self.household.named(by: "E. Forebear") == ["elder"])
    }

    /// Which words a person goes by is read from how their names are written, not declared: a
    /// surname stays one when a full name puts it first, or when the tree calls them by their
    /// whole name; someone called by a middle name still answers to their first.
    @Test func aSurnameIsNeverANameTheyGoByHoweverItIsWritten() {
        let people = PersonRegistry(people: [
            Person(id: "sigrid", displayName: "Sigrid", fullNames: ["Sigrid Lindqvist", "Lindqvist Sigrid"]),
            Person(id: "greta", displayName: "Greta Maria Eriksson"),
            Person(id: "anna", displayName: "Anna"),
            Person(id: "majken", displayName: "Majken", fullNames: ["Ingrid Majken Holm"]),
        ])
        #expect(people.named(by: "Lindqvist Sigrid") == ["sigrid"])
        #expect(people.named(by: "Henrik Lindqvist") == [], "the surname starts one of her full names, and is still a surname")
        #expect(people.named(by: "Greta Eriksson") == ["greta"])
        #expect(people.named(by: "Anna Maria Eriksson") == ["anna"], "her mother's middle name and surname are not her mother")
        #expect(people.named(by: "Ingrid Holm") == ["majken"])
        #expect(people.named(by: "Majken Holm") == ["majken"])
        #expect(people.named(by: "Astrid Holm") == [])
    }

    /// A given name counts where a given name is printed: first, or after their own surname.
    /// Behind somebody else's name it is that somebody's surname, or their father's name.
    @Test func aGivenNameBehindAnotherNameIsASurname() {
        #expect(Self.household.named(by: "Uncle Elder") == [], "an Elder by family, not Dad")
        #expect(Self.household.named(by: "Uncle Elder Forebear") == [], "his whole name, behind another's given name")
        #expect(Self.household.named(by: "ELDER, FATHER") == ["father"], "surname first: Dad's given name is the surname here")
        #expect(Self.household.named(by: "Father K Elder") == ["father"])
        #expect(Self.household.named(by: "Father Elder Forebear") == ["father"])
        #expect(Self.household.named(by: "G. Forebear") == [], "Grandad is what the tree calls him, never an initial on a paper")
        #expect(Self.household.named(by: "Mr. E. Forebear") == ["elder"], "a title is no part of the name")
        #expect(Self.household.named(by: "Dr Uncle Forebear") == [])
        // Joint holders are each read alone, and a paper of two people is no one's.
        #expect(Self.household.named(by: "Father Elder and Mother Maiden") == ["father", "mother"])
        #expect(Self.household.named(by: "Father Elder & Uncle Elder") == ["father"])
    }

    /// Two people with one first name are told apart by the rest of the line; with nothing else
    /// on it, a file's name means the one the tree calls by that word alone.
    @Test func twoPeopleWithOneFirstNameAreToldApartByTheRest() {
        let people = PersonRegistry(people: [
            Person(id: "anna", displayName: "Anna", fullNames: ["Anna Maria Eriksson"]),
            Person(id: "anna-lindqvist", displayName: "Anna Lindqvist"),
        ])
        #expect(people.named(by: "Anna Eriksson") == ["anna"])
        #expect(people.named(by: "LINDQVIST, ANNA") == ["anna-lindqvist"])
        #expect(people.named(by: "Anna Holm") == ["anna", "anna-lindqvist"], "either, so the caller has no one")
        #expect(people.detect(in: "Anna - passport.pdf") == ["anna"])
        #expect(people.detect(in: "Anna Lindqvist - passport.pdf") == ["anna-lindqvist"])
        #expect(people.detect(in: "Lindqvist - insurance.pdf") == ["anna-lindqvist"])
        // Neither is called by the word alone: it names no one, as before.
        let both = PersonRegistry(people: [Person(id: "a", displayName: "Anna Eriksson"),
                                           Person(id: "b", displayName: "Anna Lindqvist")])
        #expect(both.detect(in: "Anna - passport.pdf") == [])
    }

    /// A scan misreads a letter: the given name one letter off is still theirs when everything
    /// else on the line is, the name is long enough to tell, and it is no one else's in People.
    @Test func aGivenNameOneLetterOffIsAMisreading() {
        let people = PersonRegistry(people: [
            Person(id: "anna", displayName: "Anna", fullNames: ["Anna Maria Eriksson"]),
            Person(id: "tom", displayName: "Tom", fullNames: ["Tom Eriksson"]),
        ])
        #expect(people.named(by: "Amna Maria Eriksson") == ["anna"])
        #expect(people.named(by: "Annna Eriksson") == ["anna"], "a letter read twice")
        #expect(people.named(by: "Ann Eriksson") == [], "three letters are too few to call a misreading")
        #expect(people.named(by: "Amna Svensdotter") == [], "nothing else on the line is hers")
        #expect(people.named(by: "Amna") == [], "one word is too little to go on")
        #expect(people.named(by: "Greta Maria Eriksson") == [])
        #expect(people.named(by: "Tim Eriksson") == [], "three letters are too few: Tim is not Tom")
        let sisters = PersonRegistry(people: [
            Person(id: "anna", displayName: "Anna", fullNames: ["Anna Eriksson"]),
            Person(id: "anne", displayName: "Anne", fullNames: ["Anne Eriksson"]),
        ])
        #expect(sisters.named(by: "Anne Eriksson") == ["anne"], "her sister's name is not a misreading of hers")
        #expect(PersonRegistry.oneLetterApart("anna", "amna") && PersonRegistry.oneLetterApart("anna", "ann")
                && PersonRegistry.oneLetterApart("ann", "anna") && PersonRegistry.oneLetterApart("anna", "annas"))
        #expect(!PersonRegistry.oneLetterApart("anna", "anna") && !PersonRegistry.oneLetterApart("anna", "amma")
                && !PersonRegistry.oneLetterApart("anna", "an") && !PersonRegistry.oneLetterApart("anna", "nana"))
    }

    /// The words a person goes by, where the names alone must say which is the given name.
    @Test func whichWordsAPersonGoesByIsReadOffTheirNames() {
        let people = PersonRegistry(people: [
            Person(id: "sigrid", displayName: "Sigrid", fullNames: ["Lindqvist Sigrid"]),
            Person(id: "lisa", displayName: "Lisa", fullNames: ["Anna Elisabeth Holm", "Elisabeth Holm"]),
            Person(id: "greta", displayName: "Greta", aliases: ["Greta Eriksson", "Nana"]),
        ])
        #expect(people.named(by: "Henrik Lindqvist") == [], "her one full name is written surname first")
        #expect(people.named(by: "S. Lindqvist") == ["sigrid"])
        #expect(people.named(by: "L. Lindqvist") == [], "the surname gives no initial")
        #expect(people.named(by: "Elisabeth Holm") == ["lisa"], "a middle name she also signs with, since a name of hers starts with it")
        #expect(people.named(by: "Anna Holm") == ["lisa"])
        #expect(people.named(by: "Maria Eriksson") == [], "an alias of two words is a name: only its first word is gone by")
        #expect(people.named(by: "Nana Eriksson") == ["greta"])
    }

    /// A folder is a person's by a whole name of theirs or a name they go by. A surname alone is
    /// the family's folder, or a relative's.
    @Test func aFolderIsAPersonsOnlyByANameTheyGoBy() {
        let people = PersonRegistry(people: [
            Person(id: "sigrid", displayName: "Sigrid", fullNames: ["Sigrid Lindqvist"]),
            Person(id: "anna", displayName: "Anna", fullNames: ["Anna Maria Eriksson"]),
        ])
        #expect(people.named(inFolder: "Sigrid") == ["sigrid"])
        #expect(people.named(inFolder: "Sigrid Lindqvist") == ["sigrid"])
        #expect(people.named(inFolder: "2026 - Sigrid and Anna") == ["sigrid", "anna"])
        #expect(people.detect(in: "Lindqvist") == ["sigrid"])
        #expect(people.named(inFolder: "Lindqvist") == [])
        #expect(people.named(inFolder: "Greta Lindqvist") == [])
        #expect(people.named(inFolder: "2021 - Lindqvist, Greta and Mattias") == [])
    }

    /// Mom is Granny: a file named `Mom - passport.pdf` must resolve to the same person as a folder
    /// whose axis says `Granny`, or the cross-person veto fires against the correct folder.
    @Test func aRelationshipAliasIsTheSamePerson() {
        #expect(Self.household.detect(in: "Mom - passport.pdf") == ["granny"])
        #expect(Self.household.detect(in: "Dad medical records") == ["elder"])
        #expect(Self.household.person(forAxisValue: "Granny") == "granny")
        #expect(Self.household.person(forAxisValue: "Mom") == "granny")
    }

    /// A longer name form wins over a shorter one inside it, a different rule from consuming the
    /// span. With *Mother Inlaw Maiden* and *Inlaw Maiden* on one roster, matching shortest-first
    /// would attribute her PAN card to him as well. Only the longest match may claim the span.
    @Test func aLongerNameFormWinsOverAShorterOneInsideIt() {
        let withInLaw = PersonRegistry(people: [
            Person(id: "mother", displayName: "Mother",
                   fullNames: ["Mother Inlaw Maiden", "Mother Maiden"]),
            Person(id: "inlaw", displayName: "Inlaw", fullNames: ["Inlaw Maiden"]),
        ])
        #expect(withInLaw.detect(in: "Mother Inlaw Maiden - PAN card") == ["mother"])
        // The shorter name still matches on its own: the rule is precedence, not suppression.
        #expect(withInLaw.detect(in: "Inlaw Maiden - lease") == ["inlaw"])
    }

    /// A document naming two people names both: the veto is about contradiction, and a joint
    /// document must not be forced onto one of them.
    @Test func aJointDocumentNamesBoth() {
        #expect(Self.household.detect(in: "Father Elder and Mother Maiden - Grant Deed")
                == ["father", "mother"])
    }

    /// Nobody named is the ordinary state for a scan, and it must stay empty rather than falling
    /// back to a nearest match.
    @Test func aFileNamingNobodyDetectsNobody() {
        #expect(Self.household.detect(in: "Scan 2026-08-02").isEmpty)
        #expect(Self.household.detect(in: "").isEmpty)
        #expect(PersonRegistry(people: []).detect(in: "Daughter Father").isEmpty)
    }

    /// An initial is part of a phrase and never a key on its own: "Mother I Maiden" matches her, but
    /// a stray "R" in some other document names nobody.
    @Test func anInitialIsNeverAStandaloneKey() {
        #expect(Self.household.detect(in: "Mother I Maiden - PAN card") == ["mother"])
        #expect(Self.household.detect(in: "Form R - schedule").isEmpty)
    }

    /// Separators are not significant: names come with commas, underscores and hyphens, and the
    /// phrase has to survive all of them.
    @Test func phrasesMatchAcrossSeparators() {
        #expect(Self.household.detect(in: "daughter_father-oci.pdf") == ["daughter"])
        #expect(Self.household.detect(in: "SON FATHER") == ["son"])
    }

    // MARK: - The derived split, and what Settings shows

    /// Strong vs shared is computed, never declared: adding a person must be able to demote a
    /// token, so the split is derived from the roster on every build.
    @Test func theStrongWeakSplitIsDerivedFromTheRoster() {
        let breakdown = Self.household.tokenBreakdown(for: "daughter")
        #expect(breakdown.unique == ["daughter"])
        #expect(breakdown.shared == ["father"])
        #expect(Self.household.othersSharing("father", with: "daughter") == 3)

        // A roster where the surname is nobody else's makes the same token unique.
        let smaller = PersonRegistry(people: [
            Person(id: "daughter", displayName: "Daughter", fullNames: ["Daughter Father"]),
        ])
        #expect(smaller.tokenBreakdown(for: "daughter").shared.isEmpty)
        #expect(smaller.tokenBreakdown(for: "daughter").unique == ["daughter", "father"])
    }

    /// An axis value the registry can't pin to exactly one person resolves to nil rather than
    /// guessing: the veto reads this, and a wrong resolution refuses a correct folder.
    @Test func anUnresolvableAxisValueIsNil() {
        #expect(Self.household.person(forAxisValue: "Ilse") == nil)
        #expect(Self.household.person(forAxisValue: "Father and Mother") == nil)
    }

    // MARK: - Seeding from a profile with no people.json

    /// The seed carries the alias map, which matters even with no `people.json`: `mom` and
    /// `granny` become one person rather than two tokens in a bag.
    @Test func seedingFromAProfilePairsAliasesWithTheirPerson() {
        let profile = FolderProfile(profileId: "t", root: "~", folders: [:],
                                    personTokens: ["father", "mother", "mom", "granny"],
                                    personAliases: ["mom": "granny"])
        let seeded = PersonRegistry.seeded(from: profile)
        #expect(seeded.source == .profileAxis)
        #expect(Set(seeded.people.map(\.id)) == ["father", "mother", "granny"])
        #expect(seeded.detect(in: "Mom - passport.pdf") == ["granny"])
        #expect(seeded.person(forAxisValue: "Granny") == "granny")
        // No full names to work with, so a bare surname reaches nobody: the honest outcome, and
        // the reason `people.json` is worth writing.
        #expect(seeded.detect(in: "Maiden statement").isEmpty)
    }
}
