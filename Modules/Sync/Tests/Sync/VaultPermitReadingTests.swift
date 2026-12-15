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
        let club = ["Pinecrest Wholesale", "Your membership number is 123456782"]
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

    // MARK: The review (VD8)

    static let front = ["UNITED STATES OF AMERICA", "EMPLOYMENT AUTHORIZATION CARD", "Surname", "USCIS#", "Category Card#",
                        "123-456-789 C26 SRC9912345678", "Date of Birth: 01/15/1990", "Valid From: 07/01/25",
                        "Card Expires: 06/30/27"]

    @Test func aFrontGivesItsDatesAndBirthDate() throws {
        let card = try #require(Self.read(Self.front, at: "EAD/Card Front.jpg").first { $0.category == .ead })
        #expect(card.facts.validUntil == VaultReading.calendarDate(year: 2027, month: 6, day: 30))
        #expect(card.facts.dated == VaultReading.calendarDate(year: 2025, month: 7, day: 1))
        #expect(card.facts.born == VaultReading.calendarDate(year: 1990, month: 1, day: 15))
        #expect(card.facts.details.map(\.label) == ["USCIS #", "Category", "Valid from", "Valid until"])
        // A two-digit birth year is the last century's when this one's would be in the future.
        let short = Self.front.map { $0.hasPrefix("Date of Birth") ? "Date of Birth: 01/15/90" : $0 }
        #expect(Self.read(short, at: "EAD/Card Front.jpg").first?.facts.born == VaultReading.calendarDate(year: 1990, month: 1, day: 15))
    }

    /// However Vision lays the front out, its number is the card's and never a case's.
    @Test func aFrontIsTheCardInEveryLayout() {
        let layouts = [
            ["EMPLOYMENT AUTHORIZATION CARD", "USCIS# Category Card#", "123-456-789", "C26", "SRC9912345678"],
            ["EMPLOYMENT AUTHORIZATION CARD", "USCIS# 123-456-789", "Category C26", "Card# SRC9912345678", "Card Expires 06/30/27"],
            ["USCIS#", "123-456-789", "Category", "C26", "Card#", "SRC9912345678"],
        ]
        for front in layouts {
            let finds = Self.read(front, at: "EAD/Card Front.jpg")
            #expect(finds.map(\.category) == [.ead], "\(front)")
            #expect(finds.first?.facts.details.contains { $0.label == "Category" && $0.value == .text("C26") } == true, "\(front)")
        }
    }

    /// Two people's cards scanned onto one page, fronts or backs: a work permit each, each with
    /// its own details.
    @Test func aPageOfSeveralCardsGivesEach() throws {
        let fronts = Self.front + ["EMPLOYMENT AUTHORIZATION CARD", "Surname", "USCIS#", "Category Card#",
                                   "087-654-321 C09 EAC2112345678", "Card Expires: 01/01/28"]
        let finds = Self.read(fronts, at: "EAD/Family cards.pdf")
        #expect(finds.map(\.category) == [.ead, .ead])
        let second = try #require(finds.first { $0.value == "EAC2112345678" })
        #expect(second.facts.details.contains { $0.label == "USCIS #" && $0.value == .number("087654321") })
        #expect(second.facts.details.contains { $0.label == "Category" && $0.value == .text("C09") })
        #expect(second.facts.validUntil == VaultReading.calendarDate(year: 2028, month: 1, day: 1))
        let backs = Self.zone + ["ERIKSSON<<ANNA<<<<<<<<<<<<<<<<", "IAUSA0876543210EAC2112345678<<",
                                 "9207042F2801016IND<<<<<<<<<<<3", "ERIKSSON<<LIV<<<<<<<<<<<<<<<<<"]
        let read = Self.read(backs, at: "EAD/Family cards.pdf")
        #expect(read.map(\.value) == ["SRC9912345678", "EAC2112345678"])
        #expect(read.last?.facts.born == VaultReading.calendarDate(year: 1992, month: 7, day: 4))
    }

    /// Two cards read under one title, as Vision can run two scanned side by side together: each
    /// card number is a work permit, with the USCIS # and category printed in the same order.
    @Test func twoCardsUnderOneTitleAreEachACard() throws {
        let page = ["EMPLOYMENT AUTHORIZATION CARD", "USCIS# Category Card#", "123-456-789 C26 SRC9912345678",
                    "USCIS# Category Card#", "087-654-321 C09 EAC2112345678"]
        let finds = Self.read(page, at: "EAD/Family cards.pdf")
        #expect(finds.map(\.value) == ["SRC9912345678", "EAC2112345678"] && finds.allSatisfy { $0.category == .ead })
        let second = try #require(finds.last)
        #expect(second.facts.details.contains { $0.label == "USCIS #" && $0.value == .number("087654321") })
        #expect(second.facts.details.contains { $0.label == "Category" && $0.value == .text("C09") })
    }

    /// On the card's own page the receipt reader leaves its number alone: no case's "Status" on
    /// the card, even when the file's name dates both readings alike.
    @Test func aFrontLendsNoCaseStatusToItself() throws {
        let card = try #require(Self.read(Self.front, at: "EAD/2025-07-10 EAD Card.jpg").first)
        #expect(card.category == .ead)
        #expect(!card.facts.details.contains { $0.label == "Status" })
        // A notice elsewhere on the page, for another case, is still read.
        let both = Self.read(Self.front + ["Receipt Number IOE0912345670", "Receipt Notice"], at: "EAD/2025-07-10 EAD Card.jpg")
        #expect(both.contains { $0.value == "IOE0912345670" && $0.category == .uscisCase })
    }

    /// A card's front and back are one card, in one file or two, dated by their names or not:
    /// the back speaks, and keeps the front's category.
    @Test func aCardsFrontAndBackAreOneCard() throws {
        let undated = Self.front.filter { !$0.hasPrefix("Card Expires") && !$0.hasPrefix("Valid From") }
        let inOne = try #require(VaultReading.read(pages: [undated, Self.zone], from: Self.root + "EAD/Card.pdf").finds.first)
        let inTwo = try #require(VaultCopies.merged(Self.read(undated, at: "EAD/Card Front.jpg")
                                                    + Self.read(Self.zone, at: "EAD/Card Back.jpg")))
        for card in [inOne, inTwo] {
            #expect(card.category == .ead && card.facts.primary?.role == "EAD card")
            #expect(card.facts.details.contains { $0.label == "Category" && $0.value == .text("C26") })
            #expect(card.facts.validUntil == VaultReading.calendarDate(year: 2027, month: 6, day: 30))
        }
    }

    @Test func aZoneReadWithAFillerTooManyOrTooFewIsStillRead() {
        #expect(VaultReading.permitZone(in: [Self.zone[0] + "<", Self.zone[1]])?.card == "SRC9912345678")
        #expect(VaultReading.permitZone(in: [Self.zone[0], "9001158F2706306IND<<<<<<<<<<9"])?.card == "SRC9912345678")
        #expect(VaultReading.permitZone(in: [Self.zone[0], "9001158F2706306IND<<<<<<<<<<<<9"])?.card == "SRC9912345678")
        // The fillers are never a reason to pass a wrong overall check.
        #expect(VaultReading.permitZone(in: [Self.zone[0] + "<", "9001158F2706306IND<<<<<<<<<<0"]) == nil)
    }

    /// A renewal overlaps the card it replaces, and a card's date is often only its file's name:
    /// of one person's cards, the one that runs out last is current.
    @Test func theCardRunningOutLastIsCurrent() throws {
        let old = try #require(Self.read(["IAUSA0123456784IOE0987654321<<", "8803023M2601157SWE<<<<<<<<<<<5"],
                                         at: "EAD/2024-2026/Card.pdf").first)
        let new = try #require(Self.read(["IAUSA0123456784IOE0912345670<<", "8803023M2706306SWE<<<<<<<<<<<9"],
                                         at: "EAD/2025-2027/2025-07-01 EAD Card.pdf").first)
        let inputs = [old, new].map { VaultStandingInput(id: UUID(), value: $0.value, category: .ead, facts: $0.facts, pin: nil) }
        let out = VaultStandings.compute(inputs, now: VaultReading.calendarDate(year: 2025, month: 10, day: 1)!, readFolders: [Self.root])
        #expect(out[inputs[1].id]?.tab == .current)
        #expect(out[inputs[0].id]?.tab == .archive)
    }

    /// Two fronts, neither with a name or birth date read: one USCIS #, so one person's cards,
    /// and the renewal replaces the card before it (X7).
    @Test func aRenewedFrontReplacesTheCardWithItsUSCISNumber() throws {
        func front(_ card: String, expires: String) -> [String] {
            ["EMPLOYMENT AUTHORIZATION CARD", "USCIS# Category Card#", "123-456-789 C26 \(card)", "Card Expires: \(expires)"]
        }
        let old = try #require(Self.read(front("SRC9912345678", expires: "06/30/25"), at: "EAD/2023-2025/Card Front.jpg").first)
        let new = try #require(Self.read(front("SRC9987654321", expires: "06/30/27"), at: "EAD/2025-2027/Card Front.jpg").first)
        let other = try #require(Self.read(["EMPLOYMENT AUTHORIZATION CARD", "USCIS# Category Card#",
                                            "087-654-321 C09 EAC2112345678", "Card Expires: 06/30/24"],
                                           at: "EAD/Liv/Card Front.jpg").first)
        let inputs = [old, new, other].map { VaultStandingInput(id: UUID(), value: $0.value, category: .ead, facts: $0.facts, pin: nil) }
        let out = VaultStandings.compute(inputs, now: VaultReading.calendarDate(year: 2026, month: 1, day: 1)!, readFolders: [Self.root])
        #expect(out[inputs[1].id]?.tab == .current && out[inputs[1].id]?.expired == false)
        #expect(out[inputs[0].id]?.tab == .archive)
        // Another USCIS #, another person: their only card stays current, marked expired.
        #expect(out[inputs[2].id]?.tab == .current && out[inputs[2].id]?.expired == true)
    }

    /// Only a program's letter granting it is an approval; a page that quotes one mentions it.
    @Test func aPageQuotingAKnownTravelerNumberOnlyMentionsIt() throws {
        let itinerary = ["Flight confirmation", "Passenger ERIKSSON/ANNA", "Known Traveler Number: 123456782",
                         "SkyMiles Membership # 9876543210"]
        let finds = Self.read(itinerary, at: "Travel/2026 Trips/Itinerary.pdf")
        let ktn = try #require(finds.first { $0.category == .knownTraveler })
        #expect(ktn.value == "123456782")
        #expect(ktn.facts.primary?.role == "Mentioned" && ktn.facts.primary?.rank == VaultReading.Rank.mention)
    }

    @Test func aKnownTravelerNumberIsReadUnderEachOfItsLabels() {
        for line in ["KTN: 123456782", "KTN # 123456782", "Your KTN is 123456782", "PASS ID: 123456782", "PASSID 123456782"] {
            let finds = Self.read(["Global Entry", line], at: "Global Entry/Anna/Card.pdf")
            #expect(finds.map(\.value) == ["123456782"], "\(line)")
        }
        // Never inside another word.
        #expect(Self.read(["Global Entry", "BACKTN 123456782"], at: "Global Entry/Anna/Card.pdf").isEmpty)
    }

    /// An approval that recalls the conditional approval before it is the approval.
    @Test func anApprovalMentioningTheConditionalOneIsTheApproval() throws {
        let letter = ["Global Entry", "Your application, conditionally approved in March, has been approved.",
                      "Your membership number is 123456782."]
        let find = try #require(Self.read(letter, at: "Global Entry/Anna/Approval.pdf").first)
        #expect(find.facts.primary?.role == "Approval")
        let conditional = ["Global Entry", "Your application has been conditionally approved.", "Your membership number is 123456782."]
        #expect(Self.read(conditional, at: "Global Entry/Anna/Letter.pdf").first?.facts.primary?.role == "Conditional approval")
    }

    // MARK: Whose a Known Traveler Number is (GC5)

    static let people = [Person(id: "anna", displayName: "Anna", fullNames: ["Anna Eriksson"]),
                         Person(id: "ben", displayName: "Ben", fullNames: ["Ben Eriksson"])]
    static let docs = "/Users/anna/Documents"

    static func ktn(_ lines: [String], at path: String, people: [Person] = people) -> VaultFind? {
        VaultReading.read(pages: [lines], from: root + path, under: [docs], people: people).finds
            .first { $0.category == .knownTraveler }
    }

    /// The holder a letter gives is the household member it greets, as printed; a greeting
    /// naming no one in People gives no one, and a letter filed in another person's folder gives
    /// none, so the folder speaks. A letter that greets no one leaves it to its folder.
    @Test func aKnownTravelerLetterIsTheGreetedHouseholdMembers() throws {
        let approved = ["Global Entry", "Your application has been approved.", "Your membership number is 123456782."]
        func holder(_ greeting: String?, at path: String, people: [Person] = Self.people) -> String?? {
            Self.ktn(["Global Entry"] + [greeting].compactMap { $0 } + approved.dropFirst(), at: path, people: people)
                .map(\.facts.holder)
        }
        #expect(holder("Dear ANNA ERIKSSON,", at: "Travel/Letters/Approval.pdf") == .some("ANNA ERIKSSON"))
        #expect(holder("Hello Anna Eriksson:", at: "Travel/Letters/Approval.pdf") == .some("Anna Eriksson"))
        #expect(holder("Dear Mr. Ben Eriksson,", at: "Travel/Letters/Approval.pdf") == .some("Ben Eriksson"))
        // In their own folder, the greeting is still what is printed.
        #expect(holder("Dear ANNA ERIKSSON,", at: "Global Entry/Anna/Approval.pdf") == .some("ANNA ERIKSSON"))
        for greeting in ["Dear OSKAR NILSSON,", "Dear Applicant,", "Dear Ms. Eriksson,"] {
            #expect(holder(greeting, at: "Travel/Letters/Approval.pdf") == .some(nil), "\(greeting)")
        }
        // Filed in Ben's folder, a letter greeting Anna names no one: Ben's folder says whose.
        #expect(holder("Dear ANNA ERIKSSON,", at: "Global Entry/Ben/Approval.pdf") == .some(nil))
        // No greeting, or no one in People: no name read.
        #expect(holder(nil, at: "Global Entry/Anna/Approval.pdf") == .some(nil))
        #expect(holder("Dear ANNA ERIKSSON,", at: "Travel/Letters/Approval.pdf", people: []) == .some(nil))
    }

    // MARK: TSA PreCheck (GC6)

    /// A TSA PreCheck number with letters, "TT" and seven digits, is read beside a Known Traveler
    /// Number's label on a page that says TSA PreCheck, and nowhere else.
    @Test func aTSAPreCheckNumberWithLettersIsRead() throws {
        let letter = ["TSA PreCheck", "Congratulations! You are enrolled in TSA PreCheck.",
                      "Your Known Traveler Number (KTN) is TT1234567"]
        let find = try #require(Self.read(letter, at: "Travel/TSA/Enrollment.pdf").first { $0.category == .knownTraveler })
        #expect(find.value == "TT1234567")
        #expect(find.title == "TSA PreCheck")
        #expect(find.facts.primary?.role == "Approval")
        // An O read for a zero among the digits.
        #expect(Self.read(["TSA Pre✓", "You are enrolled.", "KTN: TT12O4567"], at: "Travel/TSA/Card.pdf").map(\.value)
                == ["TT1204567"])
        // Not on a page that does not say TSA PreCheck, nor ten characters, nor away from its label.
        #expect(Self.read(["Congratulations! You are enrolled.", "Your Known Traveler Number (KTN) is TT1234567"],
                          at: "Travel/TSA/Enrollment.pdf").isEmpty)
        #expect(Self.read(["TSA PreCheck", "You are enrolled.", "Your Known Traveler Number (KTN) is TT12345678"],
                          at: "Travel/TSA/Enrollment.pdf").isEmpty)
        #expect(Self.read(["TSA PreCheck", "You are enrolled.", "Reference TT1234567"], at: "Travel/TSA/Enrollment.pdf").isEmpty)
        // An itinerary quoting it only mentions it, an airline's membership beside it.
        let itinerary = ["Flight confirmation", "TSA PreCheck", "Known Traveler Number: TT1234567",
                         "SkyMiles Membership # 9876543210"]
        let quoted = try #require(Self.read(itinerary, at: "Travel/2026 Trips/Itinerary.pdf").first { $0.category == .knownTraveler })
        #expect(quoted.value == "TT1234567" && quoted.title == "TSA PreCheck")
        #expect(quoted.facts.primary?.role == "Mentioned")
        // A Global Entry letter that mentions PreCheck still gives its nine digits as Global Entry.
        let globalEntry = ["Official Trusted Traveler Program Website", "Re: Global Entry program Membership #123456782",
                           "Your Global Entry membership number is 123456782. This number will also act as your Known Traveler",
                           "Number for your TSA PreCheck benefit."]
        let ge = Self.read(globalEntry, at: "Global Entry/Anna/Approval.pdf").filter { $0.category == .knownTraveler }
        #expect(ge.map(\.value) == ["123456782"] && ge.first?.title == "Global Entry")
        #expect(ge.first?.facts.primary?.role == "Approval")
    }
}

/// GC5 in the rows: each person's Known Traveler Numbers are theirs, by the folder a letter is
/// filed in or the household member it greets, and weighed per person: one current each, an
/// older number of theirs in Archive. Every name and number is made up.
@MainActor
@Suite struct VaultKnownTravelerOwnerTests {
    typealias Rig = VaultModelTests.Rig
    static let root = "/Users/anna/Documents"

    @Test func eachPersonsKnownTravelerNumberIsTheirsAndWeighedAsTheirs() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let model = rig.model()
        model.people = VaultPermitReadingTests.people
        await model.opened()
        let approved = ["Global Entry", "Your application has been approved."]
        let at = Self.root + "/Immigration/Global Entry/"
        let pages = [
            at + "Anna/Approval - Mar 2024.pdf": approved + ["Your membership number is 123456782."],
            at + "Ben/Approval - Mar 2024.pdf": approved + ["Your membership number is 223456781."],
            at + "Anna/Old/Approval - Jan 2019.pdf": approved + ["Your membership number is 923456780."],
            // Filed in no one's folder, greeting Ben, newer than his other letter.
            at + "Approval - Jun 2025.pdf": ["Global Entry", "Dear BEN ERIKSSON,", "Your application has been approved.",
                                             "Your membership number is 323456789."],
            // Greeting someone not in People: nobody's in particular.
            at + "Letters/Approval - Jun 2025.pdf": ["Global Entry", "Dear OSKAR NILSSON,", "Your application has been approved.",
                                                     "Your membership number is 423456788."],
        ]
        await model.readDocuments(with: VaultAccountModelTests.PlannedDocuments(pages: pages))
        func row(_ value: String) throws -> VaultModel.Row { try #require(model.rows.first { $0.value == value }) }
        #expect(try row("123456782").personID == "anna" && row("923456780").personID == "anna")
        #expect(try row("223456781").personID == "ben" && row("323456789").personID == "ben")
        #expect(try row("423456788").personID == nil)
        #expect(try row("123456782").standing.tab == .current && row("923456780").standing.tab == .archive)
        #expect(try row("323456789").standing.tab == .current && row("223456781").standing.tab == .archive)
        #expect(try row("423456788").standing.tab == .current)
    }
}
