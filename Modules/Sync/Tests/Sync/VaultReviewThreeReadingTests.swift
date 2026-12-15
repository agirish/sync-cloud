import Foundation
import Testing
@testable import Sync

/// A third review's findings in the Vault's document readers. Every name and number is invented.
@Suite struct VaultReviewThreeReadingTests {
    static let root = "/Users/anna/Documents/"

    static func loan(_ path: String, _ pages: [String]...) -> VaultFind? {
        VaultReading.read(pages: pages, from: root + path).finds.first { $0.facts.form == "Loan number" }
    }

    // A folder named for its insurer ("Voltara Insurance") is an issuer's folder, not a kind's.
    @Test func insurerNamedFolderStaysTheIssuer() {
        let page = PrintedPage(["Northgate Underwriters Insurance Company", "Policy Number: TSL1234567"])
        let issuer = VaultReading.accountIssuer(Self.root + "Vehicles/Voltara Insurance/Declarations.pdf", page: page)
        #expect(issuer == "Voltara Insurance")
    }

    // "Lienholder 1st Source Bank": the ordinal is the lender's, not a "Mortgagee 1" number.
    @Test func lenderNameStartingWithAnOrdinal() {
        let found = Self.loan("Vehicles/NORVO/2025/Declarations.pdf",
                              ["NORVO", "Lienholder 21st Mortgage Corp", "Loan Number: 7712345678"])
        #expect(found?.title == "21st Mortgage Corp · Loan number")
    }

    // A one-year term named "Jun 15-Jun 15 2027" starts Jun 15 2026.
    @Test func yearLongRangeStartsTheYearBefore() {
        let got = VaultReading.nameDate("/x/Policy Jun 15-Jun 15 2027.pdf")?.date
        #expect(got == VaultReading.calendarDate(year: 2026, month: 6, day: 15))
    }

    // A range over a new year starts the year before its end; silence counts from its end.
    @Test func aRangeOverANewYearStartsTheYearBefore() {
        #expect(VaultReading.nameDate("/x/Bill Dec 15-Jan 14 2027.pdf")?.date == VaultReading.calendarDate(year: 2026, month: 12, day: 15))
        #expect(VaultStandings.latestDate("/x/Bill Dec 15-Jan 14 2027.pdf") == VaultReading.calendarDate(year: 2027, month: 1, day: 14))
        #expect(VaultReading.nameRangeEnd("/x/Bill - Jan 14 2027.pdf") == nil)
    }

    // Two people's numbers labelled "Policy Number" with a family suffix, each read with its own
    // birth date, are two people's, not two terms of one policy.
    @Test func familySuffixesWithTwoBirthDatesAreTwoPeople() {
        let now = VaultReading.calendarDate(year: 2026, month: 3, day: 1)!
        func item(_ value: String, born: Int) -> VaultStandingInput {
            var facts = VaultReadFacts(category: .health, holder: nil,
                                       born: VaultReading.calendarDate(year: born, month: 4, day: 3)!, issuer: nil,
                                       dated: VaultReading.calendarDate(year: 2025, month: 6, day: 15)!, validUntil: nil)
            facts.form = "Policy number"
            facts.add(VaultSource(path: "/R/Health/Card.pdf", role: "ID card", rank: 1))
            return VaultStandingInput(id: UUID(), value: value, category: .health, facts: facts, pin: nil)
        }
        let parent = item("12345678-01", born: 1988)
        let child = item("12345678-02", born: 2015)
        let out = VaultStandings.compute([parent, child], now: now)
        #expect(out[parent.id]?.tab == .current)
        #expect(out[child.id]?.tab == .current)
    }
}

@Suite struct VaultReviewThreeTermTests {
    static let root = "/Users/anna/Documents/"

    // A lender's own statement that asks to be named as mortgagee keeps its own name.
    @Test func lendersOwnStatementProseIsNoLienholder() {
        let finds = VaultReading.read(pages: [["Wrenfield Home Mortgage Corp.",
                                               "Please list us as mortgagee on your homeowners policy",
                                               "Loan Number: 512345678"]],
                                      from: Self.root + "Home/Mortgage/Wrenfield Home/2025/Statement - Mar 2025.pdf").finds
        let loan = finds.first { $0.facts.form == "Loan number" }
        #expect(loan?.title == "Wrenfield Home · Loan number")
    }

    // A car ends only with its sale or a lease's end, not its insurer's termination notice.
    @Test func insurersTerminationNoticeDoesNotEndTheCar() {
        let now = VaultReading.calendarDate(year: 2027, month: 1, day: 10)!
        var facts = VaultReadFacts(category: .vehicles, form: "VIN")
        facts.add(VaultSource(path: Self.root + "Vehicles/Model 3/Registration - Jan 2026.pdf", role: "Account paper", rank: 1))
        facts.add(VaultSource(path: Self.root + "Vehicles/Model 3/NORVO Termination Notice - Dec 2026.pdf",
                              role: "Account paper", rank: 1))
        #expect(VaultStandings.ended(facts, now: now, readFolders: [Self.root.dropLast().description]) == nil)
    }

    // A loan ends only with a payoff, a closing or a sale: not an escrow account's closure.
    @Test func escrowClosureDoesNotEndTheLoan() {
        let now = VaultReading.calendarDate(year: 2026, month: 5, day: 10)!
        var facts = VaultReadFacts(category: .loans, form: "Loan number")
        facts.add(VaultSource(path: Self.root + "Home/Mortgage/Wrenfield Home/Statement - Feb 2026.pdf", role: "Account paper", rank: 1))
        facts.add(VaultSource(path: Self.root + "Home/Mortgage/Wrenfield Home/Escrow Account Closure - Mar 2026.pdf",
                              role: "Account paper", rank: 1))
        #expect(VaultStandings.ended(facts, now: now, readFolders: [Self.root.dropLast().description]) == nil)
    }

    // A bill named for its period ("Jan 5-Feb 4 2025") came after Feb 4: 17 months later it is
    // not yet 18 months silent.
    @Test func aRangeBillIsSilentFromItsPeriodsEnd() {
        let now = VaultReading.calendarDate(year: 2026, month: 7, day: 20)!
        var facts = VaultReadFacts(category: .utilities, form: "Account number")
        facts.add(VaultSource(path: Self.root + "Home/Utilities/LVMUD/Bill Jan 5-Feb 4 2025.pdf", role: "Account paper", rank: 1))
        #expect(VaultStandings.ended(facts, now: now, readFolders: [Self.root.dropLast().description]) == nil)
    }
}

@Suite struct VaultReviewThreeOwnerTests {
    static let root = "/Users/anna/Documents/"

    // Two numbers the user assigned to two different people are still weighed as one policy.
    @Test func chosenOwnersStillWeighedAsOnePolicy() {
        let now = VaultReading.calendarDate(year: 2026, month: 3, day: 1)!
        func item(_ value: String, who: String, year: Int) -> VaultStandingInput {
            var facts = VaultReadFacts(category: .insurance, form: "Policy number",
                                       dated: VaultReading.calendarDate(year: year, month: 6, day: 15)!)
            facts.add(VaultSource(path: "/R/Vehicles/Insurance/\(value).pdf", role: "x", rank: 1))
            return VaultStandingInput(id: UUID(), value: value, category: .insurance, facts: facts, pin: nil,
                                      assignment: .person(who), isChosen: true)
        }
        let anna = item("AUTO-7731234-01", who: "anna", year: 2024)
        let liv = item("AUTO-7731234-02", who: "liv", year: 2025)
        let out = VaultStandings.compute([anna, liv], now: now)
        #expect(out[anna.id]?.tab == .current, "\(String(describing: out[anna.id]?.reason))")
    }

}
