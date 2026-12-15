import Foundation
import Sync
import Testing
@testable import SyncCloud

/// What Belongs To offers under the people and Household: the document's name to add in one
/// click, and the way back from a choice. Every name and number is made up.
@MainActor
@Suite struct VaultBelongsToTests {
    typealias Shelf = VaultRefreshPanelTests.Shelf

    static let anna = Person(id: "anna", displayName: "Anna", fullNames: ["Anna Maria Eriksson"])
    static let named = VaultRefreshPanelTests.root + "/Health/Visitor Insurance/card.pdf"
    static let nameless = VaultRefreshPanelTests.root + "/Health/Vision/ID Cards/card.pdf"

    /// A Vault that read a relative's card, who shares Anna's middle name and surname, and a card
    /// printing no name at all.
    static func read() async throws -> (rig: (model: VaultModel, defaults: UserDefaults, proof: VaultFakeAuthenticator, cleanUp: () -> Void),
                                        relative: UUID, nameless: UUID) {
        let rig = try await VaultPanelRenderTests.rig()
        rig.model.people = [anna, Person(id: "erik", displayName: "Erik")]
        VaultReadFolders.add(VaultRefreshPanelTests.root, in: rig.defaults)
        await rig.model.readDocuments(with: Shelf([
            named: ["Harbor Visitors Plan", "Member Name: GRETA MARIA ERIKSSON", "Member ID: XZB123456789", "Group Number: 0012345"],
            nameless: ["Clear Vision", "Member ID: VSP99887766", "Group Number: 0044"],
        ]))
        let relative = try #require(rig.model.rows.first { $0.value == "XZB123456789" }?.id)
        let nameless = try #require(rig.model.rows.first { $0.value == "VSP99887766" }?.id)
        return (rig, relative, nameless)
    }

    static func offers(_ model: VaultModel, _ id: UUID) throws -> (addNamed: String?, reset: String?, matches: Int) {
        VaultCard.belongsToOffers(try #require(model.rows.first { $0.id == id }), people: model.people)
    }

    @Test func aRelativesCardIsNobodysAndOffersToAddThem() async throws {
        let (rig, relative, _) = try await Self.read(); defer { rig.cleanUp() }
        let row = try #require(rig.model.rows.first { $0.id == relative })
        let holder = try #require(row.facts?.holder)
        #expect(holder.caseInsensitiveCompare("Greta Maria Eriksson") == .orderedSame)
        #expect(row.personID == nil, "Anna's middle name and surname do not make it hers")
        let offers = try Self.offers(rig.model, relative)
        #expect(offers.addNamed == holder)
        #expect(offers.matches == 0, "the menu's title says Not in People")
        #expect(offers.reset == nil, "nothing was chosen, so there is nothing to go back from")
    }

    /// Given to Anna by hand, it can still be let go of, and its own person still be added.
    @Test func aChoiceCanAlwaysBeTakenBack() async throws {
        let (rig, relative, nameless) = try await Self.read(); defer { rig.cleanUp() }
        rig.model.assign(relative, to: .person("anna"))
        #expect(rig.model.rows.first { $0.id == relative }?.personID == "anna")
        var offers = try Self.offers(rig.model, relative)
        #expect(offers.reset == "As the Document Says")
        #expect(offers.addNamed != nil)
        rig.model.assign(relative, to: nil)
        #expect(rig.model.rows.first { $0.id == relative }?.personID == nil)

        // A card with no name: no document's name to go back to, and still a way back.
        #expect(try Self.offers(rig.model, nameless).reset == nil)
        rig.model.assign(nameless, to: .person("erik"))
        offers = try Self.offers(rig.model, nameless)
        #expect(offers.reset == "Let the Vault Choose")
        #expect(offers.addNamed == nil)
        rig.model.assign(nameless, to: nil)
        #expect(rig.model.rows.first { $0.id == nameless }?.personID == nil)
    }

    /// Made the household's, a card is nobody's alone whoever it names: no offer to add them,
    /// and the way back is still there.
    @Test func aHouseholdsCardDoesNotOfferItsName() async throws {
        let (rig, relative, _) = try await Self.read(); defer { rig.cleanUp() }
        rig.model.assign(relative, to: .household)
        let offers = try Self.offers(rig.model, relative)
        #expect(offers.addNamed == nil)
        #expect(offers.reset == "As the Document Says")
    }

    /// Added by the name on the card, they are called by their given name, the card is theirs
    /// with nothing chosen, and Anna's own papers stay hers.
    @Test func addedByTheCardsNameTheCardIsTheirsWithNothingChosen() async throws {
        let (rig, relative, nameless) = try await Self.read(); defer { rig.cleanUp() }
        let holder = try #require(rig.model.rows.first { $0.id == relative }?.facts?.holder)
        #expect(VaultNewPerson.plan(for: holder, among: rig.model.people)
                == .add(displayName: "Greta", fullNames: ["Greta Maria Eriksson"]))
        let greta = Person(id: "greta", displayName: "Greta", fullNames: ["Greta Maria Eriksson"])
        rig.model.people = rig.model.people + [greta]
        rig.model.give(relative, to: "greta")
        var row = try #require(rig.model.rows.first { $0.id == relative })
        #expect(row.personID == "greta" && row.assignment == nil)
        #expect(try Self.offers(rig.model, relative).reset == nil, "nothing chosen, so nothing to take back")
        // A card that prints no name, or another's, is theirs only by choice.
        rig.model.give(nameless, to: "greta")
        row = try #require(rig.model.rows.first { $0.id == nameless })
        #expect(row.personID == "greta" && row.assignment == .person("greta"))
        rig.model.give(relative, to: "erik")
        row = try #require(rig.model.rows.first { $0.id == relative })
        #expect(row.personID == "erik" && row.assignment == .person("erik"))
        // An ID is there to be given while the Vault holds it, and not one it never had.
        #expect(rig.model.canChoose(for: nameless))
        #expect(!rig.model.canChoose(for: UUID()))
    }

    /// Given to Anna before its own person could be added, the card is that person's once they
    /// are: the choice for Anna is taken back, and nothing is chosen in its place.
    @Test func addingTheirOwnPersonTakesAnEarlierChoiceBack() async throws {
        let (rig, relative, _) = try await Self.read(); defer { rig.cleanUp() }
        rig.model.assign(relative, to: .person("anna"))
        #expect(try Self.offers(rig.model, relative).addNamed != nil)
        rig.model.people = rig.model.people + [Person(id: "greta", displayName: "Greta", fullNames: ["Greta Maria Eriksson"])]
        #expect(rig.model.rows.first { $0.id == relative }?.personID == "anna", "a choice outlasts People changing")
        rig.model.give(relative, to: "greta")
        let row = try #require(rig.model.rows.first { $0.id == relative })
        #expect(row.personID == "greta" && row.assignment == nil)
        #expect(rig.model.peopleRegistry.named(by: "Greta Maria Eriksson") == ["greta"], "People's names are compiled again when People changes")
    }

    /// A line of two holders, or of no name, is not one person to add in a click.
    @Test func aLineThatIsNoOneNameIsNotOfferedToAdd() async throws {
        let (rig, relative, _) = try await Self.read(); defer { rig.cleanUp() }
        var row = try #require(rig.model.rows.first { $0.id == relative })
        for holder in ["GRETA ERIKSSON AND MATTIAS ERIKSSON", "Greta & Mattias Holm", "G.", "—"] {
            row.facts?.holder = holder
            let offers = VaultCard.belongsToOffers(row, people: rig.model.people)
            #expect(offers.addNamed == nil && offers.matches == 0, "\(holder)")
        }
        row.facts?.holder = "Mattias Holm"
        #expect(VaultCard.belongsToOffers(row, people: rig.model.people).addNamed == "Mattias Holm")
    }

    /// Someone People already lists by the document's name is not offered again.
    @Test func aNameInPeopleIsNotOfferedAgain() async throws {
        let (rig, relative, _) = try await Self.read(); defer { rig.cleanUp() }
        rig.model.people = rig.model.people + [Person(id: "greta", displayName: "Greta", fullNames: ["Greta Maria Eriksson"])]
        #expect(rig.model.rows.first { $0.id == relative }?.personID == "greta", "her whole name outweighs the words it shares")
        #expect(try Self.offers(rig.model, relative).addNamed == nil)
    }
}
