import Foundation
import Testing
@testable import Sync

/// A second review's findings in the Vault's kinds and permits. Every name and number here is invented.
@MainActor
@Suite struct VaultReviewKindTests {
    typealias Rig = VaultModelTests.Rig

    // MARK: Fold: a kind renamed now, to a non-account app kind's name

    /// The fold's own doc says a kind "can no longer be made or renamed so"; Customize Groups'
    /// rename goes through `setKinds`, which takes any name. At the next open the renamed kind is
    /// folded, and a bank account read off a statement becomes a Passport.
    @Test func aKindRenamedAsAnAppKindKeepsItsName() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let mine = VaultCustomKind(id: "kind-docs", name: "Travel docs", group: "home")
        let account = VaultKindFoldTests.account("CHK-0042-7781", note: "Joint", on: .custom(mine.id))
        try VaultKindFoldTests.seed(rig, [account], kinds: [mine])
        let model = VaultDocumentModelTests.model(rig)
        await model.opened()
        var renamed = mine
        renamed.name = "Passports"
        model.setKinds(VaultKinds(custom: [renamed]))
        #expect(model.kinds.custom.first?.name != "Passports", "rename to an app kind's name is accepted")
        model.closed()

        let again = VaultDocumentModelTests.model(rig)
        await again.opened()
        let entry = try #require(again.entry(id: account.id))
        #expect(entry.category != .passport, "a read bank account became a Passport")
    }

    // MARK: MRZ: two cards' backs side by side

    static func composite(_ line1: String, _ line2: String) -> String {
        let p1 = Array(line1 + String(repeating: "<", count: 30 - line1.count))
        let l2 = Array(line2)
        return String(p1[5..<30]) + String(l2[0..<7]) + String(l2[8..<15]) + String(l2[18..<29])
    }

    /// Vision reads two backs scanned side by side row by row: A1, B1, A2, B2. For B1 the reader
    /// tries A2 first, and A2's overall check passes for B one time in ten: B is given A's birth
    /// date and expiry.
    @Test func sideBySideBacksKeepTheirOwnDates() throws {
        let a1 = "IAUSA1234567897SRC9912345678<<"
        let a2 = "9001158F2706306IND<<<<<<<<<<<9"
        let alienB = "087654321"
        let bornB = "920704", expB = "280101"
        var found: (b1: String, b2: String)?
        for digit in 0...9 {
            let card = "EAC211234567\(digit)"
            let b1 = "IAUSA" + alienB + String(MachineZone.checkDigit(alienB)) + card + "<<"
            guard MachineZone.checkDigit(Self.composite(b1, a2)) == 9 else { continue }
            let body = bornB + String(MachineZone.checkDigit(bornB)) + "F" + expB + String(MachineZone.checkDigit(expB))
                + "IND" + String(repeating: "<", count: 11)
            let b2 = body + String(MachineZone.checkDigit(Self.composite(b1, body + "0")))
            found = (b1, b2)
        }
        let (b1, b2) = try #require(found)
        // Each card alone reads right.
        #expect(VaultReading.permitZone(in: [b1, b2])?.born == VaultReading.calendarDate(year: 1992, month: 7, day: 4))
        let zones = VaultReading.permitZones(in: [a1, b1, a2, b2])
        let b = try #require(zones.first { $0.card.hasPrefix("EAC") })
        #expect(b.born == VaultReading.calendarDate(year: 1992, month: 7, day: 4), "B took A's birth date")
        #expect(b.expires == VaultReading.calendarDate(year: 2028, month: 1, day: 1), "B took A's expiry")
    }

    // MARK: Fronts: a notice's receipt number on its own line

    /// An expired card scanned with the I-797C that extends it, the receipt number in its box
    /// under its "Receipt Number" header: the notice's number is taken for a second card, and the
    /// real card loses its USCIS #, category, dates and birth date.
    @Test func aCardScannedWithItsExtensionNoticeIsOneCard() throws {
        let page = ["UNITED STATES OF AMERICA", "EMPLOYMENT AUTHORIZATION CARD", "Surname", "USCIS#", "Category Card#",
                    "123-456-789 C26 SRC9912345678", "Date of Birth: 01/15/1990", "Valid From: 07/01/23",
                    "Card Expires: 06/30/25",
                    "I-797C, Notice of Action", "Receipt Number", "IOE0912345670",
                    "Case Type I765 - APPLICATION FOR EMPLOYMENT AUTHORIZATION", "Receipt Notice"]
        let finds = VaultReading.read(pages: [page], from: "/Users/anna/Documents/Immigration/EAD/Card and extension.pdf").finds
        #expect(finds.filter { $0.category == .ead }.map(\.value) == ["SRC9912345678"], "the notice's number is no card")
        let card = try #require(finds.first { $0.value == "SRC9912345678" })
        #expect(card.facts.validUntil == VaultReading.calendarDate(year: 2025, month: 6, day: 30))
        #expect(card.facts.details.contains { $0.label == "USCIS #" })
    }

    // MARK: GC5: a greeting with accents

    /// People holds "José Núñez" and the letter greets him so: the greeting's ASCII-only name
    /// pattern never matches, so no one is read.
    @Test func aGreetingWithAccentsNamesItsPerson() {
        let people = [Person(id: "jose", displayName: "José", fullNames: ["José Núñez"])]
        let lines = ["Global Entry", "Dear José Núñez,", "Your application has been approved.",
                     "Your membership number is 123456782."]
        let holder = VaultReading.travelerHolder(on: PrintedPage(lines), from: "/Users/anna/Documents/Travel/Approval.pdf",
                                                 under: ["/Users/anna/Documents"], people: people)
        #expect(holder == "José Núñez")
    }
}
