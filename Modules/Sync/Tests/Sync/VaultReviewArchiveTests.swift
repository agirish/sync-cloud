import Foundation
import Testing
@testable import Sync

/// A second review's findings in the Vault's archiving and dating of accounts. Invented data only.
@Suite struct VaultReviewArchiveTests {
    func item(_ category: VaultCategory, _ value: String, _ paths: [String], form: String = "Account number",
              issuer: String = "Acme", until: Date? = nil, assignment: VaultAssignment? = nil) -> VaultStandingInput {
        var facts = VaultReadFacts(category: category, form: form, validUntil: until,
                                   details: [VaultDetail("Issued by", .text(issuer))])
        for path in paths { facts.add(VaultSource(path: path, role: "Account paper", rank: 1)) }
        return VaultStandingInput(id: UUID(), value: value, category: category, facts: facts, pin: nil,
                                  assignment: assignment)
    }

    /// The doc comment on endsIt: "A loan is not ended by a termination (PMI, an escrow waiver,
    /// autopay) ... only a payoff, a closing or a sale ends one." A PMI or autopay *cancellation*
    /// ends one.
    @Test func aPMICancellationDoesNotEndALoan() {
        let now = VaultReading.calendarDate(year: 2026, month: 8, day: 1)!
        let loan = item(.loans, "0123456700", ["/D/Home/Mortgage/Statement - Jun 2026.pdf",
                                               "/D/Home/Mortgage/PMI Cancellation - Jul 2026.pdf"], form: "Loan number")
        let out = VaultStandings.compute([loan], now: now)
        #expect(out[loan.id]?.tab == .current, "\(String(describing: out[loan.id]?.reason))")
    }

    @Test func anAutopayCancellationDoesNotEndALoan() {
        let now = VaultReading.calendarDate(year: 2026, month: 8, day: 1)!
        let loan = item(.loans, "0123456701", ["/D/Home/Mortgage/Statement - Jun 2026.pdf",
                                               "/D/Home/Mortgage/Autopay Cancellation - Jul 2026.pdf"], form: "Loan number")
        let out = VaultStandings.compute([loan], now: now)
        #expect(out[loan.id]?.tab == .current, "\(String(describing: out[loan.id]?.reason))")
    }

    /// The commit body of ca82fa239: never "a servicing transfer". A notice that the loan was sold
    /// to a new owner (the servicer keeps it going) ends it as "Sold".
    @Test func aLoanSoldNoticeDoesNotEndALoan() {
        let now = VaultReading.calendarDate(year: 2026, month: 8, day: 1)!
        let loan = item(.loans, "0123456702", ["/D/Home/Mortgage/Statement - Jun 2026.pdf",
                                               "/D/Home/Mortgage/Notice Your Loan Was Sold - Jul 2026.pdf"], form: "Loan number")
        let out = VaultStandings.compute([loan], now: now)
        #expect(out[loan.id]?.tab == .current, "\(String(describing: out[loan.id]?.reason))")
    }

    /// ca82fa239: "one company's dental and vision plans stay apart". The household-replacement
    /// pass keys by card|form|issuer, without the plan, so a vision plan that starts after the
    /// dental plan's latest paper archives the live dental plan.
    @Test func aHouseholdsVisionPlanDoesNotReplaceItsDentalPlan() {
        let now = VaultReading.calendarDate(year: 2026, month: 12, day: 1)!
        let dental = item(.health, "DN100200", ["/D/Health/Dental/Acme/Card - Jan 2025.pdf",
                                                "/D/Health/Dental/Acme/EOB - Jun 2026.pdf"],
                          form: "Member ID", assignment: .household)
        let vision = item(.health, "VS300400", ["/D/Health/Vision/Acme/Card - Sep 2026.pdf"],
                          form: "Member ID", assignment: .household)
        let out = VaultStandings.compute([dental, vision], now: now)
        #expect(out[dental.id]?.tab == .current, "\(String(describing: out[dental.id]?.reason))")
        #expect(out[vision.id]?.tab == .current)
    }

    /// A bundled insurer: the household's home policy, in force to Jul 2026 by its own date, is
    /// archived as "Replaced by a newer one" because the same insurer's auto policy began later.
    /// The replacement pass ignores both the plan and validUntil.
    @Test func anInForceHomePolicyIsNotReplacedByTheSameInsurersAutoPolicy() {
        let now = VaultReading.calendarDate(year: 2026, month: 3, day: 1)!
        let home = item(.insurance, "HP-5550001", ["/D/Home/Insurance/Acme/Declarations - Jul 2025.pdf"],
                        form: "Policy number", until: VaultReading.calendarDate(year: 2026, month: 7, day: 31),
                        assignment: .household)
        let auto = item(.insurance, "AP-5550002", ["/D/Vehicles/Insurance/Acme/Declarations - Jan 2026.pdf"],
                        form: "Policy number", until: VaultReading.calendarDate(year: 2026, month: 7, day: 31),
                        assignment: .household)
        let out = VaultStandings.compute([home, auto], now: now)
        #expect(out[home.id]?.tab == .current, "\(String(describing: out[home.id]?.reason))")
        #expect(out[auto.id]?.tab == .current)
    }

    /// 70fa53db0: "not a bill of sale or a transfer in a name, which as often begin one". A used
    /// car's "Title Transferred" paper, the day it is bought, archives it.
    @Test func aTitleTransferredToTheHouseholdDoesNotEndACar() {
        let now = VaultReading.calendarDate(year: 2026, month: 12, day: 1)!
        let car = item(.vehicles, "1HGCM82633A004399", ["/D/Vehicles/Civic/Bill of Sale - Nov 2026.pdf",
                                                        "/D/Vehicles/Civic/Title Transferred - Nov 20 2026.pdf"],
                       form: "VIN")
        let out = VaultStandings.compute([car], now: now)
        #expect(out[car.id]?.tab == .current, "\(String(describing: out[car.id]?.reason))")
    }

    /// "paid off" is matched as a substring of the joined words: "Prepaid Offer" reads as a payoff.
    @Test func aPrepaidOfferIsNotAPayoff() {
        #expect(VaultStandings.endWord("/D/Home/Phone/Mint/Prepaid Offer - Nov 2026.pdf") == nil)
        let now = VaultReading.calendarDate(year: 2026, month: 12, day: 1)!
        let phone = item(.utilities, "88001234", ["/D/Home/Phone/Mint/Bill - Oct 2026.pdf",
                                                  "/D/Home/Phone/Mint/Prepaid Offer - Nov 2026.pdf"])
        let out = VaultStandings.compute([phone], now: now)
        #expect(out[phone.id]?.tab == .current, "\(String(describing: out[phone.id]?.reason))")
    }

    /// ca82fa239: "never an insurer's cancellation of a car". Filed beside the car rather than
    /// under an Insurance folder, the old insurer's cancellation, newer than the new insurer's
    /// declarations, archives the car's VIN.
    @Test func anInsurersCancellationFiledBesideTheCarDoesNotEndIt() {
        let now = VaultReading.calendarDate(year: 2026, month: 8, day: 1)!
        let car = item(.vehicles, "5YJ3E1EA7KF317099", ["/D/Vehicles/Model 3/Zephyr Declarations - Jun 2026-Dec 2026.pdf",
                                                        "/D/Vehicles/Model 3/Corvane Cancellation - Jul 2026.pdf"],
                       form: "VIN")
        let out = VaultStandings.compute([car], now: now)
        #expect(out[car.id]?.tab == .current, "\(String(describing: out[car.id]?.reason))")
    }
    /// The weighing key's plan (ca82fa239) is only the kind folders: a household's homeowners and
    /// umbrella policies from one insurer, both filed Home/Insurance/Acme and both in force, weigh
    /// against each other, and the older is archived as "Replaced by a newer one".
    @Test func twoLivePoliciesFromOneInsurerUnderOneKindFolderStayCurrent() {
        let now = VaultReading.calendarDate(year: 2026, month: 6, day: 1)!
        var home = item(.insurance, "HO-7770001", ["/D/Home/Insurance/Acme/Homeowners Declarations - Mar 2026.pdf"],
                        form: "Policy number", until: VaultReading.calendarDate(year: 2027, month: 3, day: 1),
                        assignment: .household)
        home.facts?.dated = VaultReading.calendarDate(year: 2026, month: 3, day: 1)
        var umbrella = item(.insurance, "UM-7770002", ["/D/Home/Insurance/Acme/Umbrella Declarations - Jan 2026.pdf"],
                            form: "Policy number", until: VaultReading.calendarDate(year: 2027, month: 1, day: 1),
                            assignment: .household)
        umbrella.facts?.dated = VaultReading.calendarDate(year: 2026, month: 1, day: 1)
        let out = VaultStandings.compute([home, umbrella], now: now)
        #expect(out[home.id]?.tab == .current)
        #expect(out[umbrella.id]?.tab == .current, "\(String(describing: out[umbrella.id]?.reason))")
    }

    /// A term range "Jun 15-Dec 15 2026" is dated by its end (Dec 15 2026), not its start, so a
    /// card for a term later canceled outranks the cancellation and the policy stays current.
    @Test func aTermRangeIsDatedByItsStart() {
        #expect(VaultStandings.paperDate("/D/Vehicles/Insurance/Acme ID Card - Jun 15-Dec 15 2026.pdf")
                == VaultReading.calendarDate(year: 2026, month: 6, day: 15))
        let now = VaultReading.calendarDate(year: 2026, month: 9, day: 1)!
        let policy = item(.insurance, "AP-9990001", ["/D/Vehicles/Insurance/Acme ID Card - Jun 15-Dec 15 2026.pdf",
                                                     "/D/Vehicles/Insurance/Acme Cancellation - Aug 2026.pdf"],
                          form: "Policy number")
        let out = VaultStandings.compute([policy], now: now)
        #expect(out[policy.id]?.tab == .archive, "\(String(describing: out[policy.id]?.reason))")
    }
}
