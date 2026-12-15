import Foundation
import Testing
@testable import Sync

/// A second review's findings in the Vault's account-number reading. Every name and number is made up.
@Suite struct VaultReviewAccountTests {
    static let root = "/Users/anna/Documents/"
    static let dec = "Vehicles/NORVO/2025/Declarations.pdf"

    static func loan(_ path: String, _ pages: [String]...) -> VaultFind? {
        VaultReading.read(pages: pages, from: root + path).finds.first { $0.facts.form == "Loan number" }
    }

    // MARK: Lienholder names (9e31aaeb0, lienParty)

    @Test func lienholderNameAndAddressLabel() {
        let found = Self.loan(Self.dec, ["NORVO", "Lienholder Name and Address: Lakeside Credit Union", "Loan Number: 7712345678"])
        #expect(found?.title == "Lakeside Credit Union · Loan number")
    }

    @Test func lienholderSlashLossPayeeLabel() {
        let found = Self.loan(Self.dec, ["NORVO", "Lienholder/Loss Payee: Lakeside Credit Union", "Loan Number: 7712345678"])
        #expect(found?.title == "Lakeside Credit Union · Loan number")
    }

    @Test func mortgageeClauseLabel() {
        let found = Self.loan("Home/Insurance/2025/Marten Declarations.pdf",
                              ["Marten Insurance Services", "Mortgagee Clause: Lakeside Credit Union ISAOA/ATIMA",
                               "Loan Number: 512345678"])
        #expect(found?.title == "Lakeside Credit Union · Loan number")
    }

    @Test func lienholderInformationWithColonAndName() {
        let found = Self.loan(Self.dec, ["NORVO", "Lienholder Information: Lakeside Credit Union", "Loan Number: 7712345678"])
        #expect(found?.title == "Lakeside Credit Union · Loan number")
    }

    @Test func additionalInterestTypeIsNoName() {
        let found = Self.loan(Self.dec, ["NORVO", "Additional Interest Type: Loss Payee", "Loan Number: 7712345678"])
        #expect(found?.title == "Loan number")
    }

    @Test func numberedMortgagee() {
        let found = Self.loan("Home/Insurance/2025/Marten Declarations.pdf",
                              ["Marten Insurance Services", "Mortgagee 1: Lakeside Credit Union", "Loan Number: 512345678"])
        #expect(found?.title == "Lakeside Credit Union · Loan number")
    }

    @Test func lenderWhoseNameHoldsTheWordLoan() {
        let found = Self.loan("Home/Insurance/2025/Marten Declarations.pdf",
                              ["Marten Insurance Services", "Mortgagee: Brightwater Loan Services, LLC ISAOA/ATIMA",
                               "Loan Number: 512345678"])
        #expect(found?.title == "Brightwater Loan Services, LLC · Loan number")
    }

    /// The VT53 merge (ca82fa239, 9e31aaeb0): the cover's "Account Number" speaks, and keeps the
    /// insurer's folder as issuer when the insurer's folder is not called Insurance.
    @Test func vt53MergeOutsideAnInsuranceFolderKeepsTheInsurer() {
        let finds = VaultReading.read(pages: [["Marten Insurance Services", "Account Number: 512345678"],
                                              ["Mortgagee: Lakeside Credit Union", "Loan Number: 512345678"]],
                                      from: Self.root + "Home/Marten/2025/Evidence of Insurance.pdf").finds
        #expect(finds.map(\.title) == ["Lakeside Credit Union · Loan number"])
    }

    // MARK: Issuers (777867f9f)

    /// A year folder below a person's folder (or straight under the area) is taken for the issuer,
    /// and the page, which names the plan, is never asked.
    @Test func aYearFolderIsNoIssuer() {
        let people = [Person(id: "sigrid", displayName: "Sigrid")]
        let page = PrintedPage(["Alderwood Health", "Member ID: W123456789"])
        let issuer = VaultReading.accountIssuer(Self.root + "Health/Sigrid/2025/Alderwood Card.pdf", page: page,
                                                under: [], people: people)
        #expect(issuer != "2025")
        let bare = VaultReading.accountIssuer(Self.root + "Health/2025/Alderwood Card.pdf", page: page)
        #expect(bare != "2025")
        let finds = VaultReading.read(pages: [page.lines], from: Self.root + "Health/Sigrid/2025/Alderwood Card.pdf",
                                      people: people).finds
        #expect(finds.first?.title.hasPrefix("2025") == false)
    }

    /// "Medical Insurance" is an insurance folder (isInsuranceFolder) but not a kind folder, so it
    /// is taken for who issued the plan.
    @Test func aKindOfInsuranceFolderIsNoIssuer() {
        let page = PrintedPage(["Corvane Health Plan", "Member ID: W123456789"])
        let issuer = VaultReading.accountIssuer(Self.root + "Health/Medical Insurance/2025/Corvane ID Card.pdf", page: page)
        #expect(issuer == "Corvane")
    }
}

/// 934b5ecd5: "A policy renewed under a new term number is one policy … with or without a person read."
@Suite struct VaultReviewTermTests {
    @Test func aTermReadWithAPersonAndTheNextWithoutAreOnePolicy() {
        let now = VaultReading.calendarDate(year: 2026, month: 3, day: 1)!
        func item(_ value: String, holder: String?, dated: Int) -> VaultStandingInput {
            var facts = VaultReadFacts(category: .other, holder: holder, issuer: nil,
                                       dated: VaultReading.calendarDate(year: dated, month: 6, day: 15)!, validUntil: nil)
            facts.form = "Policy number"
            facts.add(VaultSource(path: "/R/\(value).pdf", role: "x", rank: 1))
            return VaultStandingInput(id: UUID(), value: value, category: .other, facts: facts, pin: nil)
        }
        let older = item("HO3-1234567-01", holder: "Anna Example", dated: 2024)
        let newer = item("HO3-1234567-02", holder: nil, dated: 2025)
        let out = VaultStandings.compute([older, newer], now: now)
        #expect(out[newer.id]?.tab == .current)
        #expect(out[older.id]?.tab == .archive && out[older.id]?.reason == "An earlier term")
    }
}
