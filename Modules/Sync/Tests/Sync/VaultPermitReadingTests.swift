import Foundation
import Testing
@testable import Sync

/// VD8: a work permit and a Known Traveler Number, each on a kind of its own. Every number here
/// is invented; the zone's check digits are worked out for them.
@Suite struct VaultPermitReadingTests {
    static let root = "/Users/anna/Documents/Immigration/"
    static let zone = ["IAUSA1234567897SRC9912345678<<", "9001158F2706306IND<<<<<<<<<<<9"]

    static func read(_ lines: [String], at path: String) -> [VaultFind] {
        VaultReading.read(pages: [lines], from: root + path).finds
    }

    @Test func anEADCardsBackGivesItsCardNumberUSCISNumberBirthAndExpiry() throws {
        let back = ["This card is not evidence of U.S. citizenship or permanent residence.",
                    "The person identified is authorized to work in the U.S. for the validity of this card."] + Self.zone
        let finds = Self.read(back, at: "Authorization/H-4 EAD/2025-2027/Approval/Card.pdf")
        let card = try #require(finds.first { $0.category == .ead })
        #expect(card.value == "SRC9912345678")
        #expect(card.title == "Work permit (EAD)")
        #expect(card.facts.validUntil == VaultReading.calendarDate(year: 2027, month: 6, day: 30))
        #expect(card.facts.born == VaultReading.calendarDate(year: 1990, month: 1, day: 15))
        #expect(card.facts.details.contains { $0.label == "USCIS #" && $0.value == .number("123456789") })
        // Its number is the receipt number of the application it was made for: never a case too.
        #expect(!finds.contains { $0.category == .uscisCase })
        #expect(card.category.spec.group == "travel")
    }

    @Test func aZoneThatFailsItsChecksIsNotRead() {
        // One digit of the card number misread: the overall check catches it.
        let misread = ["IAUSA1234567897SRC9912345679<<", Self.zone[1]]
        #expect(VaultReading.permitZone(in: misread) == nil)
        // The USCIS #'s own check, with the overall check worked out to agree.
        #expect(VaultReading.permitZone(in: ["IAUSA1234567890SRC9912345678<<", "9001158F2706306IND<<<<<<<<<<<0"]) == nil)
        #expect(VaultReading.permitZone(in: Self.zone)?.card == "SRC9912345678")
        // Vision dropped the trailing fillers: still the zone.
        #expect(VaultReading.permitZone(in: ["IAUSA1234567897SRC9912345678", Self.zone[1]])?.alien == "123456789")
    }

    @Test func anEADCardsFrontGivesItsCardNumberCategoryAndUSCISNumber() throws {
        let front = ["UNITED STATES OF AMERICA", "EMPLOYMENT AUTHORIZATION CARD", "Surname", "USCIS#", "Category Card#",
                     "123-456-789 C26 SRC9912345678", "Valid From: 07/01/25", "Card Expires: 06/30/27"]
        let finds = Self.read(front, at: "Authorization/H-4 EAD/2025-2027/Approval/Card Page 1.jpg")
        let card = try #require(finds.first { $0.category == .ead })
        #expect(card.value == "SRC9912345678")
        #expect(card.facts.details.contains { $0.label == "Category" && $0.value == .text("C26") })
        #expect(card.facts.details.contains { $0.label == "USCIS #" && $0.value == .number("123456789") })
        #expect(card.facts.primary?.role == "EAD card front")
        #expect(!finds.contains { $0.category == .uscisCase })
    }

    @Test func aNoticeAboutTheApplicationIsStillACase() {
        // An approval notice prints the same receipt number: there it is the case's.
        let notice = ["I-797A, Notice of Action", "Receipt Number SRC9912345678", "Case Type I765 - APPLICATION FOR EMPLOYMENT AUTHORIZATION",
                      "Approval Notice"]
        let finds = Self.read(notice, at: "Authorization/H-4 EAD/2025-2027/Approval/Approval Notice.pdf")
        #expect(finds.contains { $0.category == .uscisCase && $0.value == "SRC9912345678" })
        #expect(!finds.contains { $0.category == .ead })
    }

    /// The card and the notices about its application carry one number: one row, the card's,
    /// whichever side of the card was read.
    @Test func theCardAndItsApplicationsNoticesAreOneWorkPermit() throws {
        let notice = Self.read(["I-797A, Notice of Action", "Receipt Number SRC9912345678", "Approval Notice"],
                               at: "Authorization/H-4 EAD/2025-2027/Approval/Approval Notice.pdf")
        let back = Self.read(Self.zone, at: "Authorization/H-4 EAD/2025-2027/Approval/Card.pdf")
        let front = Self.read(["EMPLOYMENT AUTHORIZATION CARD", "USCIS#", "Category Card#", "123-456-789 C26 SRC9912345678"],
                              at: "Authorization/H-4 EAD/2025-2027/Approval/Card Page 1.jpg")
        for card in [back, front] {
            let merged = try #require(VaultCopies.merged(notice + card))
            #expect(merged.category == .ead)
            #expect(merged.facts.sources.count == 2)
        }
    }

    @Test func aGlobalEntryLetterGivesItsKnownTravelerNumber() throws {
        let approval = ["Official Trusted Traveler Program Website", "Re: Global Entry program Membership #123456782",
                        "Your Global Entry membership number is 123456782. This number will also act as your Known Traveler",
                        "Number for your TSA Pre-Check benefit."]
        let finds = Self.read(approval, at: "Global Entry/Anna/Approval/Approval.pdf")
        let ktn = try #require(finds.first { $0.category == .knownTraveler })
        #expect(finds.filter { $0.category == .knownTraveler }.count == 1, "one number, printed twice")
        #expect(ktn.value == "123456782")
        #expect(ktn.title == "Global Entry")
        #expect(ktn.facts.primary?.role == "Approval")
        // A conditional approval gives the same number, braces and all, from a lesser paper; its
        // wording says so even when its file's name does not.
        let conditional = ["Re: Your application for the Global Entry Program Membership #123456782",
                           "Your Global Entry membership number is {123456782}. Once your account is approved, this will become your Known",
                           "Traveler Number (KTN)"]
        let early = try #require(Self.read(conditional, at: "Global Entry/Anna/Approval/Letter 2.pdf").first)
        #expect(early.value == "123456782" && early.category == .knownTraveler)
        #expect(early.facts.primary?.role == "Conditional approval")
        #expect((early.facts.primary?.rank ?? 0) < (ktn.facts.primary?.rank ?? 0))
    }

    @Test func aMembershipNumberElsewhereIsNoKnownTravelerNumber() {
        // A club's, or a page with nine digits beside "membership" that names no program.
        let club = ["Costco Wholesale", "Your membership number is 123456782"]
        #expect(!Self.read(club, at: "Global Entry/Anna/Notes.pdf").contains { $0.category == .knownTraveler })
        #expect(VaultReading.knownTravelerNumbers(on: PrintedPage(club), from: Self.root + "x.pdf").isEmpty)
        // Ten digits is not one.
        let long = ["Global Entry", "Your Global Entry membership number is 1234567820"]
        #expect(VaultReading.knownTravelerNumbers(on: PrintedPage(long), from: Self.root + "x.pdf").isEmpty)
    }

    @Test func bothKindsAreTravelAndImmigrationsAndHomedInTheirFolders() {
        for category in [VaultCategory.ead, .knownTraveler] {
            #expect(category.spec.group == "travel")
            #expect(!category.spec.isAccount)
        }
        let card = VaultSource(path: Self.root + "Authorization/H-4 EAD/Card.pdf", role: "", rank: 0)
        let loose = VaultSource(path: Self.root + "Card.pdf", role: "", rank: 0)
        #expect(card.placement(for: .ead) > loose.placement(for: .ead))
        let letter = VaultSource(path: Self.root + "Global Entry/Anna/Approval.pdf", role: "", rank: 0)
        #expect(letter.placement(for: .knownTraveler) > loose.placement(for: .knownTraveler))
    }
}
