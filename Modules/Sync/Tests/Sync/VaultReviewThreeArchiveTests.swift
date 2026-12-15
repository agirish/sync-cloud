import Foundation
import Testing
@testable import Sync

/// A third review's findings in the Vault's Current and Archive rules. Invented data only.
@Suite struct VaultReviewThreeArchiveTests {
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { VaultReading.calendarDate(year: y, month: m, day: d)! }

    /// An account as the reader makes it: dated by its newest paper's name or year folder.
    func item(_ category: VaultCategory, _ value: String, _ paths: [String], form: String = "Account number",
              issuer: String = "Acme", until: Date? = nil, holder: String? = nil, born: Date? = nil,
              assignment: VaultAssignment? = nil, pin: VaultPin? = nil) -> VaultStandingInput {
        let dated = paths.compactMap { VaultStandings.paperDate($0, latest: false) }.max()
        var facts = VaultReadFacts(category: category, holder: holder, born: born, form: form, dated: dated,
                                   validUntil: until, details: [VaultDetail("Issued by", .text(issuer))])
        for path in paths { facts.add(VaultSource(path: path, role: "Account paper", rank: 1)) }
        return VaultStandingInput(id: UUID(), value: value, category: category, facts: facts, pin: pin,
                                  assignment: assignment)
    }

    // 1. The household pass leaves out an account in force, so a new policy in force can no
    //    longer replace the same insurer's old one (nameless: no person, as a policy prints none).
    @Test func aNewPolicyInForceReplacesTheSameInsurersOldOne() {
        let now = day(2026, 9, 1)
        let old = item(.insurance, "AP4410001", ["/D/Home/Insurance/Acme/2025/Auto Policy Change.pdf"],
                       form: "Policy number")
        let new = item(.insurance, "AP4410002", ["/D/Home/Insurance/Acme/Auto Declarations - Jun 2026.pdf"],
                       form: "Policy number", until: day(2026, 12, 31))
        for items in [[old, new], [new, old]] {
            let out = VaultStandings.compute(items, now: now)
            #expect(out[new.id]?.tab == .current)
            #expect(out[old.id]?.tab == .archive, "\(String(describing: out[old.id]?.reason))")
        }
    }

    // 2. A car's loan on Vehicles (accountCategory: "a car's loan on Vehicles") is not ended by
    //    its payoff: endsIt lets a vehicle end only by "Sold" or "Ended".
    @Test func aCarLoanOnVehiclesEndsWithItsPayoff() {
        let now = day(2026, 6, 1)
        let loan = item(.vehicles, "7700123456", ["/D/Vehicles/Tamarack/Statement - Jan 2026.pdf",
                                                  "/D/Vehicles/Tamarack/Payoff Letter - Mar 2026.pdf"], form: "Loan number")
        let out = VaultStandings.compute([loan], now: now)
        #expect(out[loan.id]?.tab == .archive, "\(String(describing: out[loan.id]?.reason))")
    }

    // 3. "a car only with its sale or a lease's end": any termination in a car's folder ends its VIN.
    @Test func aWarrantyTerminationDoesNotEndACar() {
        let now = day(2026, 6, 1)
        let car = item(.vehicles, "1HGCM82633A004352", ["/D/Vehicles/Tamarack/Registration - Jan 2026.pdf",
                                                        "/D/Vehicles/Tamarack/Extended Warranty Termination - Mar 2026.pdf"],
                       form: "VIN")
        let out = VaultStandings.compute([car], now: now)
        #expect(out[car.id]?.tab == .current, "\(String(describing: out[car.id]?.reason))")
    }

    // 3b. A car's loan on Vehicles is ended by an autopay termination, which keeps a loan going.
    @Test func anAutopayTerminationDoesNotEndACarLoan() {
        let now = day(2026, 6, 1)
        let loan = item(.vehicles, "7700123457", ["/D/Vehicles/Tamarack/Statement - Jan 2026.pdf",
                                                  "/D/Vehicles/Tamarack/Autopay Termination - Mar 2026.pdf"], form: "Loan number")
        let out = VaultStandings.compute([loan], now: now)
        #expect(out[loan.id]?.tab == .current, "\(String(describing: out[loan.id]?.reason))")
    }

    // 4. Policy grouping now ignores the person: two people's policies numbered -01 and -02
    //    (a member suffix) are taken as one policy's terms, and one person's goes to Archive.
    @Test func twoPeoplesPoliciesWithMemberSuffixesStayApart() {
        let now = day(2026, 6, 1)
        let mom = item(.health, "VI2026884-01", ["/D/Health/Visitor Insurance/Acme/Ingrid Card - Jan 2026.pdf"],
                       form: "Policy number", holder: "Ingrid Lindqvist", born: day(1958, 3, 4))
        let dad = item(.health, "VI2026884-02", ["/D/Health/Visitor Insurance/Acme/Nils Card - Jan 2026.pdf"],
                       form: "Policy number", holder: "Nils Lindqvist", born: day(1956, 9, 21))
        let out = VaultStandings.compute([mom, dad], now: now)
        #expect(out[mom.id]?.tab == .current, "\(String(describing: out[mom.id]?.reason))")
        #expect(out[dad.id]?.tab == .current, "\(String(describing: out[dad.id]?.reason))")
    }

    // 5. inForce compares with UTC midnight; hasRunOut says a term is good through its whole last
    //    day "not only until midnight in UTC". On its last day (an hour past UTC midnight), the
    //    older of two household policies of one insurer is "Replaced", an hour earlier Current.
    @Test func aPolicyOnItsLastDayIsStillInForce() {
        let last = day(2026, 6, 15)
        let now = last.addingTimeInterval(3600)
        #expect(!VaultReading.hasRunOut(last, now: now))
        let umbrella = item(.insurance, "UM7770002", ["/D/Home/Insurance/Acme/Umbrella Declarations - Jun 2025.pdf"],
                            form: "Policy number", until: last, assignment: .household)
        let home = item(.insurance, "HO7770001", ["/D/Home/Insurance/Acme/Homeowners Declarations - Mar 2026.pdf"],
                        form: "Policy number", until: day(2027, 3, 1), assignment: .household)
        let before = VaultStandings.compute([umbrella, home], now: last.addingTimeInterval(-3600))
        #expect(before[umbrella.id]?.tab == .current)
        let out = VaultStandings.compute([umbrella, home], now: now)
        #expect(out[umbrella.id]?.tab == .current, "\(String(describing: out[umbrella.id]?.reason))")
    }
}
