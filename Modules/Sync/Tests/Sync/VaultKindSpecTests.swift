import Foundation
import Testing
@testable import Sync

/// The kinds and places as data (VT2, VT4): one row per kind, the lists made from the rows, a
/// household's kind as a row, and a place as a country's code or anywhere.
@Suite struct VaultKindSpecTests {
    @Test func everyKindHasOneRowAndTheMainViewDrawsThemInTheirOrder() {
        let kinds = VaultKindSpec.all.map(\.category)
        #expect(kinds.count == Set(kinds).count)
        #expect(Set(kinds) == Set(VaultCategory.allCases))
        #expect(VaultCategory.mainView == [.passport, .usVisa, .i94, .uscisCase, .ead, .knownTraveler, .driversLicense, .ssn,
                                           .pan, .aadhaar, .voterID, .health, .utilities, .loans, .insurance, .vehicles, .other])
        for category in VaultCategory.allCases { #expect(category.spec.category == category) }
    }

    /// Each row's words, pinned as the switches they replaced said them.
    @Test func eachKindsRowSaysWhatItAlwaysSaid() {
        typealias Words = (title: String, singular: String, symbol: String, paper: String?, group: String, label: String)
        let words: [VaultCategory: Words] = [
            .passport: ("Passports", "Passport", "globe", "passport", "travel", "Passport number"),
            .usVisa: ("Visas", "Visa", "airplane", "visa", "travel", "Visa number"),
            .i94: ("I-94 Records", "I-94 admission number", "airplane.arrival", "I-94", "travel", "Admission number"),
            .uscisCase: ("USCIS Cases", "USCIS receipt number", "doc.text", "USCIS notice", "travel", "Receipt number"),
            .ead: ("Work Permits", "Work permit (EAD)", "briefcase", "EAD card", "travel", "Card number"),
            .knownTraveler: ("Known Traveler Numbers", "Known Traveler Number", "checkmark.shield", "Global Entry letter",
                             "travel", "Known Traveler Number"),
            .driversLicense: ("Driver’s Licenses", "Driver’s license", "car", "driver’s license", "legal", "License number"),
            .ssn: ("Social Security & ITIN", "Social Security number or ITIN", "person.text.rectangle",
                   "Social Security card", "legal", "Social Security number"),
            .pan: ("PAN Cards", "PAN (India)", "indianrupeesign.circle", "PAN card", "legal", "PAN"),
            .aadhaar: ("Aadhaar", "Aadhaar number", "person.crop.rectangle", "Aadhaar", "legal", "Aadhaar number"),
            .voterID: ("Voter IDs", "Voter ID (EPIC)", "checkmark.seal", "voter ID", "legal", "EPIC number"),
            .health: ("Health & Medical", "Health or medical ID", "heart", nil, "health", "Member ID"),
            .utilities: ("Utilities & Phone", "Utility or phone account", "bolt", nil, "home", "Account number"),
            .loans: ("Loans & Mortgage", "Loan or mortgage account", "house", nil, "home", "Account number"),
            .insurance: ("Insurance", "Insurance policy", "shield", nil, "insurance", "Policy number"),
            .vehicles: ("Vehicles", "Vehicle ID or account", "car.side", nil, "insurance", "Number"),
            .other: ("Other", "Other ID", "number", nil, "home", "Number"),
        ]
        for category in VaultCategory.allCases {
            let spec = category.spec
            let expected = words[category]!
            #expect(spec.title == expected.title)
            #expect(spec.singular == expected.singular)
            #expect(spec.symbol == expected.symbol)
            #expect(spec.paper == expected.paper)
            #expect(spec.group == expected.group)
            #expect(spec.idLabel(nil, "") == expected.label)
            #expect(VaultGroups.default.group(of: category) == expected.group)
        }
        #expect(VaultCategory.usVisa.spec.idLabel(VaultReadFacts(category: .usVisa, form: "OCI"), "") == "OCI number")
        #expect(VaultCategory.usVisa.spec.idLabel(VaultReadFacts(category: .usVisa, form: "e-Visa"), "") == "Application number")
        #expect(VaultCategory.usVisa.spec.idLabel(VaultReadFacts(category: .usVisa), "") == "Control Number")
        #expect(VaultCategory.ssn.spec.idLabel(VaultReadFacts(category: .ssn, form: "ITIN"), "") == "ITIN")
        #expect(VaultCategory.driversLicense.spec.idLabel(nil, "State ID card") == "ID number")
        #expect(VaultCategory.health.spec.idLabel(VaultReadFacts(category: .health, form: "Policy number"), "") == "Policy number")
        #expect(VaultCategory.uscisCase.spec.which(nil, "", nil) == "USCIS case")
        #expect(VaultCategory.uscisCase.spec.which(nil, "", "Anna") == nil)
        #expect(VaultCategory.i94.spec.goodUntil == "Admitted until")
        #expect(VaultKindSpec.all.filter { $0.goodUntil != nil }.map(\.category) == [.i94])
        #expect(VaultKindSpec.all.filter { $0.endedWord == "Expired " }.map(\.category) == [.passport, .usVisa, .ead, .driversLicense])
    }

    /// Where a kind is used, by its document: the words its row gives each answer.
    @Test func eachKindsRowSaysWhereItIsUsed() {
        func place(_ category: VaultCategory, issuer: String? = nil, form: String? = nil) -> String {
            let read = VaultGeo.read(category, facts: VaultReadFacts(category: category, issuer: issuer, form: form))
            return "\(read.geo.rawValue): \(read.reason)"
        }
        #expect(place(.usVisa, issuer: "IND", form: "OCI") == "india: An OCI card")
        #expect(place(.usVisa, issuer: "IND", form: "e-Visa") == "india: An Indian visa")
        #expect(place(.usVisa, issuer: "GBR", form: "e-Visa") == "anywhere: Another country’s visa")
        #expect(place(.usVisa) == "us: A US visa")
        #expect(place(.driversLicense, issuer: "CAN") == "anywhere: A Canadian license")
        #expect(place(.driversLicense) == "anywhere: Its country was not read")
        #expect(place(.ssn, form: "ITIN") == "us: An IRS number")
        #expect(place(.voterID) == "india: An Election Commission card")
        #expect(VaultGeo.read(.loans, facts: nil).geo == .anywhere)
        #expect(VaultGeo.read(.loans, facts: nil).reason == "Typed in; no country chosen yet")
    }

    /// What a kind's row says becomes of the newest of its group, and of one replaced.
    @Test func eachKindsRowSaysHowANewerOneReplacesIt() {
        let now = VaultReading.calendarDate(year: 2024, month: 3, day: 1)!
        func day(_ year: Int) -> Date { VaultReading.calendarDate(year: year, month: 6, day: 15)! }
        func item(_ category: VaultCategory, _ value: String, dated: Int, until: Int?, pending: Bool = false) -> VaultStandingInput {
            var facts = VaultReadFacts(category: category, holder: "Anna Test", issuer: "USA", dated: day(dated),
                                       validUntil: until.map(day), pending: pending)
            facts.add(VaultSource(path: "/R/\(value).pdf", role: "x", rank: 1))
            return VaultStandingInput(id: UUID(), value: value, category: category, facts: facts, pin: nil)
        }
        let old = item(.health, "H1", dated: 2015, until: 2020), new = item(.health, "H2", dated: 2019, until: 2030)
        let license = item(.driversLicense, "L1", dated: 2015, until: 2019), newLicense = item(.driversLicense, "L2", dated: 2020, until: 2021)
        let decided = item(.uscisCase, "C1", dated: 2021, until: nil)
        let pending = item(.uscisCase, "C2", dated: 2021, until: nil, pending: true)
        let visa = item(.usVisa, "V1", dated: 2018, until: 2022)
        let out = VaultStandings.compute([old, new, license, newLicense, decided, pending, visa], now: now)
        #expect(out[old.id]?.reason == "Ran out Jun 2020 · replaced")
        #expect(out[new.id]?.tab == .current)
        #expect(out[license.id]?.reason == "Expired Jun 2019 · replaced")
        // The newest license, run out, stays current and is marked expired.
        #expect(out[newLicense.id]?.tab == .current && out[newLicense.id]?.expired == true)
        #expect(out[decided.id]?.tab == .archive && out[decided.id]?.reason == "Decided · Jun 2021")
        #expect(out[pending.id]?.tab == .current)
        #expect(out[visa.id]?.tab == .archive && out[visa.id]?.reason == "Expired Jun 2022")
    }

    /// A policy's terms are one policy (SQ): the latest term is current and the rest are in
    /// Archive as earlier terms, though no person was read. A number in pairs, or a member ID
    /// whose last two digits are a family member, is not a term.
    @Test func aPolicysTermsAreOnePolicy() {
        let now = VaultReading.calendarDate(year: 2026, month: 3, day: 1)!
        func item(_ value: String, form: String, dated: Int) -> VaultStandingInput {
            var facts = VaultReadFacts(category: .other, holder: nil, issuer: nil,
                                       dated: VaultReading.calendarDate(year: dated, month: 6, day: 15)!, validUntil: nil)
            facts.form = form
            facts.add(VaultSource(path: "/R/\(value).pdf", role: "x", rank: 1))
            return VaultStandingInput(id: UUID(), value: value, category: .other, facts: facts, pin: nil)
        }
        let first = item("HO3-1234567-01", form: "Policy number", dated: 2022)
        let second = item("HO3-1234567-02", form: "Policy number", dated: 2023)
        let fourth = item("HO3-1234567-04", form: "Policy number", dated: 2025)
        let fifth = item("HO3-1234567-05", form: "Policy number", dated: 2025)
        let other = item("HO3-7654321-01", form: "Policy number", dated: 2020)
        let pairsA = item("4412-55-21-07", form: "Policy number", dated: 2021)
        let pairsB = item("4412-55-21-08", form: "Policy number", dated: 2024)
        let memberA = item("123456789-01", form: "Member ID", dated: 2021)
        let memberB = item("123456789-02", form: "Member ID", dated: 2024)
        let all = [first, second, fourth, fifth, other, pairsA, pairsB, memberA, memberB]
        let out = VaultStandings.compute(all, now: now)
        // Filed under one year, the later term wins.
        #expect(out[fifth.id]?.tab == .current)
        for term in [first, second, fourth] {
            #expect(out[term.id]?.tab == .archive && out[term.id]?.reason == "An earlier term")
        }
        for alone in [other, pairsA, pairsB, memberA, memberB] {
            #expect(out[alone.id]?.tab == .current)
        }

        #expect(VaultReading.policyTerm("HO3-1234567-02", form: "Policy number")?.term == 2)
        #expect(VaultReading.policyTerm("HO3-1234567-02", form: "Policy number")?.policy == "policy:HO31234567")
        #expect(VaultReading.policyTerm("HO3 1234567 11", form: "Policy number")?.term == 11)
        #expect(VaultReading.policyTerm("HO3-1234567-02", form: "Member ID") == nil)
        #expect(VaultReading.policyTerm("4412-55-21-07", form: "Policy number") == nil)
        #expect(VaultReading.policyTerm("HO31234567", form: "Policy number") == nil)
        #expect(VaultReading.policyTerm("AB-12", form: "Policy number") == nil)
        #expect(VaultReading.policyTerm("ABCD-12", form: "Policy number") == nil, "a policy of four characters is no policy")
        #expect(VaultReading.policyTerm("", form: "Policy number") == nil)
    }

    /// An account's own life (VD3): its newest paper ends it (SS), a policy's term runs out (SQ),
    /// it falls silent for eighteen months, or a household's next account from the same issuer
    /// takes its place (SR). A pin wins over all of it.
    @Test func anAccountEndsByItsLastPaperItsTermOrSilence() {
        let now = VaultReading.calendarDate(year: 2026, month: 3, day: 1)!
        func item(_ category: VaultCategory, _ value: String, _ paths: [String], issuer: String? = "Acme",
                  until: Date? = nil, pin: VaultPin? = nil) -> VaultStandingInput {
            var facts = VaultReadFacts(category: category, form: "Account number", validUntil: until,
                                       details: issuer.map { [VaultDetail("Issued by", .text($0))] } ?? [])
            for path in paths { facts.add(VaultSource(path: path, role: "Account paper", rank: 1)) }
            return VaultStandingInput(id: UUID(), value: value, category: category, facts: facts, pin: pin)
        }
        let silent = item(.utilities, "1001", ["/D/Home/Utilities/Acme/2023/Bill.pdf"])
        let heard = item(.utilities, "1002", ["/D/Home/Utilities/Beta/2023/Bill.pdf", "/D/Home/Utilities/Beta/2025/Bill.pdf"], issuer: "Beta")
        let cancelled = item(.insurance, "1003", ["/D/Vehicles/Insurance/2025/Acme ID Card - Jun 2025-Dec 2025.pdf",
                                                  "/D/Vehicles/Insurance/2025/Acme Cancellation - Dec 2025.pdf"], issuer: "Gamma")
        let reinstated = item(.insurance, "1004", ["/D/Vehicles/Insurance/2025/Acme Cancellation - Jun 2025.pdf",
                                                   "/D/Vehicles/Insurance/2025/Acme ID Card - Dec 2025.pdf"], issuer: "Delta")
        let sold = item(.vehicles, "1005", ["/D/Vehicles/Kestrel/Tamarack/Registration 2025.pdf", "/D/Vehicles/Kestrel/Tamarack/Sold/Bill.pdf"],
                        issuer: "Tamarack")
        let bought = item(.vehicles, "1006", ["/D/Vehicles/Voltara/Bill of Sale - Jan 2026.pdf"], issuer: "Voltara")
        let ended = item(.insurance, "1007", ["/D/Home/Insurance/2025/Hearth Policy - Jan 2025-Jan 2026.pdf"],
                         issuer: "Hearth", until: VaultReading.calendarDate(year: 2026, month: 1, day: 31))
        let inForce = item(.insurance, "1008", ["/D/Home/Insurance/2026/Home Policy - Jan 2026-Jan 2027.pdf"],
                           issuer: "Home Co", until: VaultReading.calendarDate(year: 2027, month: 1, day: 31))
        let old = item(.utilities, "1009", ["/D/Home/Utilities/Wire/2024/Bill.pdf", "/D/Home/Utilities/Wire/Jul 2025 Bill.pdf"],
                       issuer: "Wire")
        let next = item(.utilities, "1010", ["/D/Home/Utilities/Wire/Sep 2025 Bill.pdf", "/D/Home/Utilities/Wire/Feb 2026 Bill.pdf"],
                        issuer: "Wire")
        let pinned = item(.utilities, "1011", ["/D/Home/Utilities/Acme/2022/Bill.pdf"], pin: .current)
        let all = [silent, heard, cancelled, reinstated, sold, bought, ended, inForce, old, next, pinned]
        let out = VaultStandings.compute(all, now: now)
        #expect(out[silent.id]?.tab == .archive && out[silent.id]?.reason == "No paper since 2023")
        #expect(out[heard.id]?.tab == .current)
        #expect(out[cancelled.id]?.tab == .archive && out[cancelled.id]?.reason == "Canceled · Dec 2025")
        #expect(out[reinstated.id]?.tab == .current, "a paper after the cancellation: in force again")
        #expect(out[sold.id]?.tab == .archive && out[sold.id]?.reason == "Sold")
        #expect(out[bought.id]?.tab == .current, "a bill of sale begins a car as often as it ends one")
        #expect(out[ended.id]?.tab == .archive && out[ended.id]?.reason == "Ended Jan 2026")
        #expect(out[inForce.id]?.tab == .current)
        #expect(out[old.id]?.tab == .archive && out[old.id]?.reason == "Replaced by a newer one")
        #expect(out[next.id]?.tab == .current)
        #expect(out[pinned.id]?.tab == .current)

        #expect(VaultStandings.endWord("/D/Home/Mortgage/Payoff Letter.pdf") == "Paid off")
        #expect(VaultStandings.endWord("/D/Home/Utilities/Acme/Account Closed.pdf") == "Closed")
        #expect(VaultStandings.endWord("/D/Vehicles/Voltara/Transfer of Title.pdf") == nil)
        #expect(VaultStandings.endWord("/D/Home/Insurance/How to cancel.pdf") == nil)
    }

    /// The dates an account's life is told by (VD3): a paper's own, read to its day when its name
    /// prints one ("Jul 18 2025"), never taken for the year's first day; a year alone, in its name
    /// or its folder, as late as it can be for when the papers stop and as early as it can be for
    /// when they start, and shown as the year; a Sale folder counts however deep the paper is
    /// filed in it; and eighteen months of silence, not a day less.
    @Test func anAccountsPapersAreDatedNoEarlierThanTheyCanBe() {
        let now = VaultReading.calendarDate(year: 2026, month: 12, day: 13)!
        func item(_ category: VaultCategory, _ value: String, _ paths: [String], issuer: String = "Acme") -> VaultStandingInput {
            var facts = VaultReadFacts(category: category, form: "Account number",
                                       details: [VaultDetail("Issued by", .text(issuer))])
            for path in paths { facts.add(VaultSource(path: path, role: "Account paper", rank: 1)) }
            return VaultStandingInput(id: UUID(), value: value, category: category, facts: facts, pin: nil)
        }
        #expect(VaultStandings.paperDate("/D/Vehicles/Voltara/Charging/Invoice - Jul 18 2025.pdf")
                == VaultReading.calendarDate(year: 2025, month: 7, day: 18))
        #expect(VaultStandings.paperDate("/D/Vehicles/Kestrel/Registration/Registration 2025.pdf")
                == VaultReading.calendarDate(year: 2025, month: 12, day: 31))
        #expect(VaultStandings.paperDate("/D/Vehicles/Kestrel/Registration/Registration 2025.pdf", latest: false)
                == VaultReading.calendarDate(year: 2025, month: 1, day: 1))
        #expect(VaultStandings.paperDate("/D/Home/Utilities/Acme/2025/Bill.pdf", latest: false)
                == VaultReading.calendarDate(year: 2025, month: 1, day: 1))
        // fileDate itself is unchanged: the year alone, as every other reader takes it.
        #expect(VaultReading.fileDate("/D/Invoice - Jul 18 2025.pdf") == VaultReading.calendarDate(year: 2025, month: 1, day: 1))

        // Seventeen months since a paper named for its day: current. Taken for January, it was not.
        let heard = item(.vehicles, "2001", ["/D/Vehicles/Voltara/Charging/Invoice - Jul 18 2025.pdf"], issuer: "Volt")
        // A year alone in the name runs to its end: 2025's papers are not yet silent.
        let registered = item(.vehicles, "2002", ["/D/Vehicles/Kestrel/Registration/Registration 2025.pdf"], issuer: "DMV")
        // Eighteen months and two weeks since the last day of its last paper's month.
        let silent = item(.utilities, "2003", ["/D/Home/Utilities/Wave/Bill - May 2025.pdf"], issuer: "Wave")
        let justHeard = item(.utilities, "2004", ["/D/Home/Utilities/Tide/Bill - Jul 2025.pdf"], issuer: "Tide")
        // Sold, its papers filed inside the Sale folder; the month its name gives.
        let sold = item(.vehicles, "2005", ["/D/Vehicles/Kestrel/Glide/Registration/Registration 2024.pdf",
                                            "/D/Vehicles/Kestrel/Glide/Sale/Drivewell/Pickup - Jul 18 2025.pdf"], issuer: "Glide")
        // Canceled with only its folder's year: the reason gives no month it cannot know.
        let canceled = item(.insurance, "2006", ["/D/Vehicles/Insurance/2026/Gamma ID Card - Jun 2026.pdf",
                                                 "/D/Vehicles/Insurance/2026/Gamma Cancellation.pdf"], issuer: "Gamma")
        // The household's next account from one issuer, its papers only in a year folder: it may
        // have begun any time that year, so the account whose papers stop in March is not taken
        // for replaced by it.
        let first = item(.utilities, "2007", ["/D/Home/Utilities/Wire/Bill - Mar 2026.pdf"], issuer: "Wire")
        let second = item(.utilities, "2008", ["/D/Home/Utilities/Wire/2026/Welcome.pdf"], issuer: "Wire")
        let all = [heard, registered, silent, justHeard, sold, canceled, first, second]
        let out = VaultStandings.compute(all, now: now)
        #expect(out[heard.id]?.tab == .current)
        #expect(out[registered.id]?.tab == .current)
        #expect(out[silent.id]?.tab == .archive && out[silent.id]?.reason == "No paper since May 2025")
        #expect(out[justHeard.id]?.tab == .current)
        #expect(out[sold.id]?.tab == .archive && out[sold.id]?.reason == "Sold · Jul 2025")
        #expect(out[canceled.id]?.tab == .archive && out[canceled.id]?.reason == "Canceled · 2026")
        #expect(out[first.id]?.tab == .current && out[second.id]?.tab == .current)

        #expect(VaultStandings.endWord("/D/Vehicles/Kestrel/Tamarack/Sale/Drivewell/Purchase Agreement.pdf") == "Sold")
        #expect(VaultStandings.endWord("/D/Vehicles/Kestrel/Tamarack/For Sale Ads/Listing.pdf") == nil)
        #expect(VaultStandings.endWord("/D/Health/FSA/2019/1. Jan 2019 (Closed Account).pdf") == "Closed")
        #expect(VaultStandings.endWord("/D/Home/Lease/Lease Termination - Jun 2020.pdf") == "Ended")
        #expect(VaultStandings.endWord("/D/Home/Mortgage/Loan Transferred to Ironleaf.pdf") == "Transferred")
        #expect(VaultStandings.endWord("/D/Home/Mortgage/Account Paid Off.pdf") == "Paid off")
        #expect(VaultStandings.endWord("/D/Home/Insurance/Policy Cancelled.pdf") == "Canceled")
        #expect(VaultStandings.endWord("/D/Home/Insurance/Cancels.pdf") == nil)
    }

    /// A paper whose name gives only its month counts toward silence from that month's last day,
    /// as a year folder counts from Dec 31 (GC4): 18 months and two weeks after its 1st, it is not
    /// yet silent. Nothing else moves: the reason still names the month, and a paper named for a
    /// later day of that month is still the newest.
    @Test func aMonthOnlyPaperCountsTowardSilenceFromItsMonthsEnd() {
        let now = VaultReading.calendarDate(year: 2026, month: 9, day: 15)!
        func item(_ value: String, _ paths: [String], issuer: String, category: VaultCategory = .utilities)
            -> VaultStandingInput {
            var facts = VaultReadFacts(category: category, form: "Account number",
                                       details: [VaultDetail("Issued by", .text(issuer))])
            for path in paths { facts.add(VaultSource(path: path, role: "Account paper", rank: 1)) }
            return VaultStandingInput(id: UUID(), value: value, category: category, facts: facts, pin: nil)
        }
        #expect(VaultStandings.latestDate("/D/Home/Utilities/Wave/Statement - Mar 2025.pdf")
                == VaultReading.calendarDate(year: 2025, month: 3, day: 31))
        #expect(VaultStandings.latestDate("/D/Home/Utilities/Wave/2025-02.pdf")
                == VaultReading.calendarDate(year: 2025, month: 2, day: 28))
        #expect(VaultStandings.latestDate("/D/Home/Utilities/Wave/Invoice - Mar 18 2025.pdf")
                == VaultReading.calendarDate(year: 2025, month: 3, day: 18))
        #expect(VaultStandings.latestDate("/D/Home/Utilities/Wave/2025/Bill.pdf")
                == VaultReading.calendarDate(year: 2025, month: 12, day: 31))
        // The date papers are ordered by keeps the 1st.
        #expect(VaultStandings.paperDate("/D/Home/Utilities/Wave/Statement - Mar 2025.pdf")
                == VaultReading.calendarDate(year: 2025, month: 3, day: 1))

        // Mar 1 2025 is 18 months and two weeks before now; Mar 31 is not yet 18 months.
        let heard = item("3001", ["/D/Home/Utilities/Wave/Statement - Mar 2025.pdf"], issuer: "Wave")
        // A month earlier is silent, and the reason still names its month.
        let silent = item("3002", ["/D/Home/Utilities/Tide/Statement - Feb 2025.pdf"], issuer: "Tide")
        // The newest paper is still told by the 1st: a sale named for a later day that month,
        // beside a bill named for the month, ends the car.
        let sold = item("3003", ["/D/Vehicles/Kestrel/Civic/Bill - Jul 2026.pdf",
                                 "/D/Vehicles/Kestrel/Civic/Sale/Pickup - Jul 18 2026.pdf"], issuer: "Civic", category: .vehicles)
        let out = VaultStandings.compute([heard, silent, sold], now: now)
        #expect(out[heard.id]?.tab == .current, "\(String(describing: out[heard.id]?.reason))")
        #expect(out[silent.id]?.tab == .archive && out[silent.id]?.reason == "No paper since Feb 2025")
        #expect(out[sold.id]?.tab == .archive && out[sold.id]?.reason == "Sold · Jul 2026")
    }

    /// Only a number's own papers end it (VD3 review): a car's VIN and a mortgage's loan number
    /// are printed on insurers' papers, whose cancellation ends a policy, not the car or the loan;
    /// on a tie for newest, a paper that ends nothing keeps it; a loan is not ended by a PMI
    /// termination or a servicing transfer; and a number still good by its own date is never
    /// silent. Every name and number is made up.
    @Test func anAccountIsEndedOnlyByItsOwnPapersAndNeverSilentWhileGood() {
        func item(_ category: VaultCategory, _ value: String, _ paths: [String], form: String = "Account number",
                  until: Date? = nil, rank: Int = 1) -> VaultStandingInput {
            var facts = VaultReadFacts(category: category, form: form, validUntil: until,
                                       details: [VaultDetail("Issued by", .text("Acme"))])
            for path in paths { facts.add(VaultSource(path: path, role: "Account paper", rank: rank)) }
            return VaultStandingInput(id: UUID(), value: value, category: category, facts: facts, pin: nil)
        }
        let now = VaultReading.calendarDate(year: 2026, month: 8, day: 1)!
        // A car's old insurer's cancellation, filed under its Insurance, is the newest paper
        // printing its VIN.
        let vin = item(.vehicles, "1HGCM82633A004352", ["/D/Vehicles/Glide/Insurance/Zephyr Declarations - Jun 2026-Dec 2026.pdf",
                                                        "/D/Vehicles/Glide/Insurance/Corvane Cancellation - Jul 2026.pdf"],
                       form: "VIN")
        // The new insurer's declarations and the old one's cancellation, the same month, filed
        // beside the car's own papers, not under Insurance: the tie keeps it.
        let tied = item(.vehicles, "5YJ3E1EA7KF317000", ["/D/Vehicles/Model 3/Zephyr Declarations - Jul 2026-Jan 2027.pdf",
                                                         "/D/Vehicles/Model 3/Corvane Cancellation - Jul 2026.pdf"], form: "VIN")
        // The home insurer's cancellation prints the mortgagee's loan number.
        let loan = item(.loans, "0123456789", ["/D/Home/Mortgage/2026/Statement - Jun 2026.pdf",
                                               "/D/Home/Insurance/Hearth/Policy Cancellation - Jul 2026.pdf"], form: "Loan number")
        let pmi = item(.loans, "0123456790", ["/D/Home/Mortgage/Statement - Jun 2026.pdf",
                                              "/D/Home/Mortgage/PMI Termination Letter - Jul 2026.pdf"], form: "Loan number")
        let moved = item(.loans, "0123456791", ["/D/Home/Mortgage/Statement - Jun 2026.pdf",
                                                "/D/Home/Mortgage/Loan Transferred to Northwind - Jul 2026.pdf"], form: "Loan number")
        // Its own payoff still ends a loan, and a car's own cancellation filed with it a policy.
        let paid = item(.loans, "0123456792", ["/D/Home/Mortgage/Statement - Jun 2026.pdf",
                                               "/D/Home/Mortgage/Payoff Letter - Jul 2026.pdf"], form: "Loan number")
        let policy = item(.insurance, "AP-4455667", ["/D/Vehicles/Insurance/Corvane ID Card - Jan 2026-Jul 2026.pdf",
                                                     "/D/Vehicles/Insurance/Corvane Cancellation - Jul 2026.pdf"],
                          form: "Policy number")
        // A paper that only names the number (a mention) ends nothing.
        let named = item(.utilities, "77001234", ["/D/Home/Utilities/Wave/Cancellation - Jul 2026.pdf"],
                         rank: VaultReading.Rank.mention)
        // A term life policy good to 2043, its one paper from 2023: in force, never silent.
        let life = item(.insurance, "LT-88812345", ["/D/Home/Insurance/Life/Policy - Jan 2023.pdf"], form: "Policy number",
                        until: VaultReading.calendarDate(year: 2043, month: 1, day: 31))
        let lapsed = item(.utilities, "77001235", ["/D/Home/Utilities/Wave/Bill - Jan 2023.pdf"],
                          until: VaultReading.calendarDate(year: 2026, month: 1, day: 31))
        let all = [vin, tied, loan, pmi, moved, paid, policy, named, life, lapsed]
        let out = VaultStandings.compute(all, now: now)
        for current in [vin, tied, loan, pmi, moved, named, life] {
            #expect(out[current.id]?.tab == .current, "\(current.value): \(String(describing: out[current.id]?.reason))")
        }
        #expect(out[paid.id]?.reason == "Paid off · Jul 2026")
        #expect(out[policy.id]?.reason == "Canceled · Jul 2026")
        #expect(out[lapsed.id]?.reason == "No paper since Jan 2023", "a date run out keeps nothing current")
    }

    @Test func onlyAnAccountsKindCanChange() {
        let accounts: [VaultCategory] = [.health, .utilities, .loans, .insurance, .vehicles, .other]
        #expect(VaultKinds.changeable == accounts)
        #expect(VaultReading.accountCategories == Set(accounts))
        for category in VaultCategory.allCases {
            #expect(VaultKinds.canChange(from: category) == accounts.contains(category))
            // An account's paper is never named in People's "On …", an identity paper's always is.
            #expect((category.spec.paper == nil) == accounts.contains(category))
        }
        // A utility's, a loan's, a policy's or a car's number read with no name is the household's;
        // a member ID is not.
        #expect(VaultKindSpec.all.filter(\.isHouseholdsWhenNameless).map(\.category)
                == [.utilities, .loans, .insurance, .vehicles])
    }

    @Test func theAppsGroupsKeepTheirNamesAndColors() {
        #expect(VaultGroups.default.order == ["travel", "legal", "health", "home", "insurance", VaultGroups.contact])
        #expect(VaultGroups.default.order.map(VaultGroups.default.name)
                == ["Travel & Immigration", "Legal & IDs", "Health", "Home & Money", "Insurance & Vehicles", "Contact"])
        #expect(VaultGroups.default.order.map { VaultColors.appGroups[$0] } == [.blue, .violet, .rose, .green, .teal, .clay])
    }

    @Test func aKindTheHouseholdMadeIsDrawnWithItsOwnNameAndATag() {
        let kinds = VaultKinds(custom: [VaultCustomKind(id: "k1", name: "Memberships", group: "health")])
        #expect(kinds.title(of: .custom("k1")) == "Memberships")
        #expect(kinds.symbol(of: .custom("k1")) == "tag")
        #expect(kinds.group(of: .custom("k1"), in: .default) == "health")
        // One no longer kept is titled Other, with a household kind's tag, in whatever group
        // Other is in now.
        var groups = VaultGroups.default
        groups.groupOf[.other] = "legal"
        #expect(kinds.title(of: .custom("k2")) == "Other")
        #expect(kinds.symbol(of: .custom("k2")) == "tag")
        #expect(kinds.group(of: .custom("k2"), in: groups) == "legal")
        #expect(kinds.title(of: .builtIn(.passport)) == "Passports")
        #expect(kinds.symbol(of: .builtIn(.passport)) == "globe")
    }

    @Test func aKindsRowPrintsAndHidesItsNumber() {
        #expect(VaultMask.printed("123456789", as: .ssn) == ["123", "45", "6789"])
        #expect(VaultMask.printed("ABCDE1234F", as: .pan) == ["ABCDE", "1234", "F"])
        // A kind with no pattern of its own, or a length its pattern does not fit, goes in fours.
        #expect(VaultMask.printed("123456789", as: .passport) == VaultMask.printed("123456789", as: nil))
        #expect(VaultMask.printed("12345678", as: .ssn) == VaultMask.printed("12345678", as: nil))
        #expect(VaultKindSpec.all.filter(\.hidesEnding).map(\.category) == [.ssn, .aadhaar])
    }

    @Test func aPlaceIsACountrysCodeOrAnywhere() throws {
        #expect(VaultGeo.anywhere.code == nil)
        let codes = VaultGeo.countries.compactMap(\.code)
        #expect(codes.count == VaultGeo.countries.count)
        #expect(Set(codes).count == codes.count)
        for country in VaultGeo.countries {
            #expect(country.code?.count == 2)
            #expect(VaultGeo(code: country.code!) == country)
            #expect(VaultGeo(rawValue: country.rawValue) == country)
        }
        #expect(VaultGeo(code: "XX") == nil)
        #expect(VaultGeo(code: "US")?.title == "United States")
        #expect(VaultGeo(code: "IN")?.title == "India")
        #expect(VaultGeo.allCases == [.us, .india, .anywhere])
        #expect(VaultGeo.home == .us)
    }

    /// The names the first builds stored stay the names written and read; one this build does
    /// not know fails to decode, as an enum's did, so the record goes back untouched (VT30).
    @Test func aPlaceIsStoredByTheNameTheFirstBuildsWrote() throws {
        struct Box: Codable, Equatable { var geo: VaultGeo? }
        for (geo, name) in [(VaultGeo.us, "us"), (.india, "india"), (.anywhere, "anywhere")] {
            let data = try JSONEncoder().encode(Box(geo: geo))
            #expect(String(decoding: data, as: UTF8.self) == "{\"geo\":\"\(name)\"}")
            #expect(try JSONDecoder().decode(Box.self, from: data) == Box(geo: geo))
        }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Box.self, from: Data("{\"geo\":\"gb\"}".utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Box.self, from: Data("{\"geo\":\"US\"}".utf8)) }
    }

    @Test func theWhereChoiceListsEachCountryThenAll() {
        #expect(VaultGeoFilter.allCases.map(\.rawValue) == ["us", "india", "all"])
        #expect(VaultGeoFilter(rawValue: "all") == .all)
        #expect(VaultGeoFilter(rawValue: "anywhere") == nil)
        #expect(VaultGeoFilter.showing(.india) == .india && VaultGeoFilter.showing(.anywhere) == nil)
        // A country with no view of its own would be passed over by "N more in …".
        #expect(VaultGeo.countries.allSatisfy { VaultGeoFilter.showing($0) != nil })
        #expect(VaultGeoFilter.all.title == "Every Country")
        #expect(VaultGeoFilter.india.title == "India")
        #expect(VaultGeoFilter.us.shows(.anywhere) && VaultGeoFilter.us.shows(.us) && !VaultGeoFilter.us.shows(.india))
        #expect(VaultGeo.allCases.allSatisfy(VaultGeoFilter.all.shows))
    }
}
