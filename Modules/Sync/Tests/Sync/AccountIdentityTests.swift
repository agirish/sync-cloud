import Testing
import Foundation
@testable import Sync

/// The reader and the account index. Pages are made up, shaped like the statements the design
/// was measured on: the label on the line before the number (a brokerage), masked card numbers, a
/// checking statement that names *another* account in a transfer line, trust and due dates that
/// are not periods, a taxpayer number, a routing number.
@Suite struct AccountIdentityTests {

    // MARK: Reader

    @Test func aLabelledNumberOnTheNextLineIsTheStatementsOwn() {
        let page = """
        Brookes One® Trust Account of
        A PERSON TTEE
        U/A DTD 02/24/2024
        Account Number
        1234-5678
        Statement Period
        March 1-31, 2026
        """
        let f = DocumentFacts(page: page)
        #expect(f.ownNumbers.map(\.digits) == ["12345678"])
        #expect(f.kind == .statement)
        #expect(f.period == .init(year: 2026, month: 3, day: 31), "the trust date is not the period")
    }

    @Test func aMaskedCardNumberAndTheClosingDateNotTheDueDate() {
        let page = """
        Manage your account online at: www.examplebank.com
        Payment Due Date 04/22/2026
        Opening/Closing Date 02/20/26 - 03/19/26
        Account Number: XXXX XXXX XXXX 1833
        """
        let f = DocumentFacts(page: page)
        #expect(f.ownNumbers.contains { $0.digits == "1833" && $0.masked })
        #expect(f.period == .init(year: 2026, month: 3, day: 19), "\(String(describing: f.period))")
    }

    @Test func aTransferLineNamesAnotherAccountNotThisOne() {
        let page = """
        Total Checking
        February 13, 2026 through March 12, 2026
        Account Number:
        A PERSON
        09/04 Online Realtime Transfer To Boa Checking 6701 Transaction#: 79725827276
        """
        let f = DocumentFacts(page: page)
        #expect(f.ownNumbers.isEmpty, "a mention is not the page's own number: \(f.ownNumbers)")
        #expect(f.period == .init(year: 2026, month: 3, day: 12))
    }

    @Test func taxpayerAndRoutingNumbersAreNeverTheAccounts() {
        let page = """
        Form 1099-R 2025
        RECIPIENT'S TIN xxx-xx-8508
        Routing Number 021000021
        Account number 4433
        """
        let f = DocumentFacts(page: page)
        #expect(f.kind == .taxForm)
        #expect(f.period?.year == 2025)
        #expect(!f.ownNumbers.contains { $0.digits.hasSuffix("8508") }, "a taxpayer number")
        #expect(!f.ownNumbers.contains { $0.digits == "021000021" }, "a labelled routing number")
        #expect(DocumentFacts(page: "Account Number 021000021").ownNumbers.map(\.digits) == ["021000021"],
                "nine digits passing the checksum may still be the account's own")
        #expect(DocumentFacts(page: "Card ending **** **** **** 1946").ownNumbers.contains { $0.digits == "1946" },
                "a masked ending that reads like a year is still an ending")
        #expect(!DocumentFacts(page: "XXX2468 XXX-XX-8508").ownNumbers.contains { $0.digits.hasSuffix("8508") },
                "a taxpayer mask inside a masked run")
        #expect(DocumentFacts(page: "Savings account ******4824").ownNumbers.contains { $0.digits == "4824" },
                "a contiguous mask is an account's, not a taxpayer's")
        #expect(!DocumentFacts(page: "Transfer to SAV account ******4824").ownNumbers.contains { $0.digits == "4824" },
                "on a transfer line, masked or not, it is the other account's")
        #expect(DocumentFacts(page: "Card XXXXXXXXXXXX1833").ownNumbers.contains { $0.digits == "1833" })
        #expect(!DocumentFacts(page: "Card XXXX XXXX XXXX 1833\n01/03 Payment").ownNumbers.contains { $0.digits.hasSuffix("6801") },
                "a mask doesn't run onto the next line")
        #expect(f.ownNumbers.contains { $0.digits == "4433" })
    }

    @Test func periodLabelsAreWordsAndFormsPrintTheirYear() {
        let fairmont = DocumentFacts(page: "INVESTMENT REPORT\nJanuary 1, 2025 - December 31, 2025\nAccount Number: Z26-221746")
        #expect(fairmont.period == .init(year: 2025, month: 12, day: 31), "“vest” is not in “investment”")
        let w2 = DocumentFacts(page: "Form W-2 Wage and Tax Statement OMB No. 1545-0008\nEmployee 2024 Form W-2")
        #expect(w2.kind == .taxForm && w2.period?.year == 2024, "\(String(describing: w2.period))")
        let lines = DocumentFacts(page: "Statement Period\nFebruary 28, 2026 to\nMarch 31, 2026")
        #expect(lines.period == .init(year: 2026, month: 3, day: 31))
    }

    @Test func billingRangesAreStatementPeriods() {
        #expect(DocumentFacts(page: "Account Summary 12/28/2025 - 01/27/2026").period == .init(year: 2026, month: 1, day: 27))
        #expect(DocumentFacts(page: "for February 26, 2026 to March 27, 2026").kind == .statement)
        #expect(DocumentFacts(page: "Lease Maturity Date 06/25/2027").period == nil, "a maturity is no period")
        #expect(DocumentFacts(page: "Dear customer, thank you.").kind == .other)
    }

    // MARK: Index

    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    private func file(_ path: String) -> FileNode {
        FileNode(id: "/D/" + path, name: (path as NSString).lastPathComponent, isDirectory: false, fileSize: 9000)
    }
    private func dir(_ path: String, _ children: [FileNode]) -> FileNode {
        FileNode(id: "/D/" + path, name: (path as NSString).lastPathComponent, isDirectory: true, children: children)
    }
    private func monthly(_ folder: String, _ template: (Int) -> String, months: ClosedRange<Int> = 1...6) -> [FileNode] {
        months.map { file(folder + "/" + template($0)) }
    }

    private var tree: [FileNode] {
        let boa = "Finance/US/Bank Accounts/Bank of Westmark"
        let hollis = "Finance/US/Credit Accounts/Hollis"
        let brookes = "Finance/US/Investments/Halden Brookes"
        return [dir("Finance", [dir("Finance/US", [
            dir("Finance/US/Bank Accounts", [dir(boa, [
                dir(boa + "/Checking 6701", [dir(boa + "/Checking 6701/2025",
                    monthly(boa + "/Checking 6701/2025") { String(format: "eStmt_2025-%02d-28.pdf", $0) })]),
                dir(boa + "/Savings 6587", [dir(boa + "/Savings 6587/2025",
                    monthly(boa + "/Savings 6587/2025") { String(format: "eStmt_2025-%02d-28.pdf", $0) })]),
            ])]),
            dir("Finance/US/Credit Accounts", [dir(hollis, [
                dir(hollis + "/Credit 1833", [dir(hollis + "/Credit 1833/2025",
                    monthly(hollis + "/Credit 1833/2025") { String(format: "%02d. ", $0) + Self.months[$0 - 1] + " 2025.pdf" })]),
                dir(hollis + "/Other 4859", [dir(hollis + "/Other 4859/2025",
                    monthly(hollis + "/Other 4859/2025") { String(format: "%02d. ", $0) + Self.months[$0 - 1] + " 2025.pdf" })]),
            ])]),
            dir("Finance/US/Investments", [dir(brookes, [
                dir(brookes + "/Traditional IRA 9312",
                    monthly(brookes + "/Traditional IRA 9312") { String(format: "Brokerage Statement_2025-%02d-28_863.PDF", $0) }),
                dir(brookes + "/Archive", [dir(brookes + "/Archive/Roth IRA 2912",
                    monthly(brookes + "/Archive/Roth IRA 2912") { String(format: "Brokerage Statement_2025-%02d-28_336.PDF", $0) })]),
            ])]),
        ])]),
        // Digits that aren't accounts: no statements below them, or a form number.
        dir("Work", [dir("Work/Release Notes", [dir("Work/Release Notes/2602", [file("Work/Release Notes/2602/notes.pdf")])])]),
        dir("Taxes", [dir("Taxes/Form 1099-B", monthly("Taxes/Form 1099-B") { "\($0). cs-1 - Mar 2025.csv" })]),
        dir("Bank Accounts", [dir("Bank Accounts/Hollis", [dir("Bank Accounts/Hollis/Savings 4859",
            monthly("Bank Accounts/Hollis/Savings 4859") { String(format: "Statement 2025-%02d.pdf", $0) })]),
            dir("Bank Accounts/Discover", [dir("Bank Accounts/Discover/Archive", [dir("Bank Accounts/Discover/Archive/Savings 4824",
                monthly("Bank Accounts/Discover/Archive/Savings 4824") { String(format: "Statement 2025-%02d.pdf", $0) })])]),
            dir("Bank Accounts/Bank of Westmark", [dir("Bank Accounts/Bank of Westmark/Savings 4859",
                monthly("Bank Accounts/Bank of Westmark/Savings 4859") { String(format: "eStmt_2025-%02d-28.pdf", $0) })])]),
        ]
    }

    @Test func accountsAreFolderDigitsAboveARegularStatementFamily() {
        let index = AccountIndex.build(tree: tree)
        let roots = Set(index.accounts.map(\.root))
        #expect(roots.contains("Finance/US/Bank Accounts/Bank of Westmark/Checking 6701"))
        #expect(roots.contains("Finance/US/Investments/Halden Brookes/Traditional IRA 9312"))
        #expect(!roots.contains { $0.contains("Release Notes") }, "no statements below it")
        #expect(!roots.contains { $0.contains("Form 1099") }, "a form number, not an account")
        let roth = index.accounts.first { $0.root.hasSuffix("Roth IRA 2912") }
        #expect(roth?.archived == true && roth?.institution == "halden brookes")
        #expect(index.accounts.first { $0.root.hasSuffix("Checking 6701") }?.institution == "bank of westmark")
        #expect(index.institutionTokens["bank of westmark"] == ["westmark"], "category words (bank, accounts) don't name it")
    }

    @Test func aStatementFromTheRightBankIsHigh() {
        let index = AccountIndex.build(tree: tree)
        let page = """
        Halden Brookes & Co., Inc.
        Account Number
        9999-9312
        Statement Period
        March 1-31, 2026
        """
        guard case .high(let account, _) = index.match(DocumentFacts(page: page)) else {
            Issue.record("expected High, got \(index.match(DocumentFacts(page: page)))"); return
        }
        #expect(account.root.hasSuffix("Traditional IRA 9312"))
    }

    @Test func aMaskedNumberThePageOnlyMentionsNeverDecides() {
        let index = AccountIndex.build(tree: tree)
        // Its own number is labelled and matches nothing here; the masked one is a transfer's target.
        let merrow = DocumentFacts(page: """
        Merrow by Tolland Pryce Online Savings Statement
        Statement Period January 1, 2026 - January 31, 2026
        Account Number 613489776474
        Transfer to WAYFARE BANK SAV account ******4824
        """)
        #expect(!merrow.ownNumbers.contains { $0.digits == "4824" }, "a transfer line's number is never the page's own")
        #expect(index.match(merrow) == .none, "\(index.match(merrow))")
    }

    @Test func theSameEndingAtTwoBanksIsDecidedByTheBankNamedOnThePage() {
        let index = AccountIndex.build(tree: tree)
        let boaPage = DocumentFacts(page: "Bank of Westmark\nfor February 26, 2026 to March 27, 2026\nAccount number: 1111 2222 4859")
        guard case .high(let a, _) = index.match(boaPage) else { Issue.record("\(index.match(boaPage))"); return }
        #expect(a.root == "Bank Accounts/Bank of Westmark/Savings 4859")
    }

    @Test func theSameEndingTwiceAtOneBankIsAmbiguous() {
        let index = AccountIndex.build(tree: tree)
        let hollisPage = """
        Hollis Freedom
        Opening/Closing Date 02/20/26 - 03/19/26
        Account Number: XXXX XXXX XXXX 4859
        """
        // `Credit Accounts/Hollis/Other 4859` and `Bank Accounts/Hollis/Savings 4859`: two Hollis
        // accounts, one ending, so the page can't say which.
        if case .ambiguous(let accounts) = index.match(DocumentFacts(page: hollisPage)) {
            #expect(accounts.count == 2)
        } else {
            Issue.record("expected ambiguous, got \(index.match(DocumentFacts(page: hollisPage)))")
        }
    }

    @Test func anotherBanksPageNeverMatchesByANumberItMentions() {
        let index = AccountIndex.build(tree: tree)
        // A Hollis page that labels a transfer's target with a number ending 6701.
        let page = """
        Hollis Total Checking. Hollis.com. Hollis Bank.
        February 13, 2026 through March 12, 2026
        Transfer to account ending in 6701 at Bank of Westmark
        """
        #expect(index.match(DocumentFacts(page: page)) == .none,
                "the page is mostly Hollis's: \(index.match(DocumentFacts(page: page))) \(index.institutionTokens)")
    }

    @Test func aTaxFormOrAPageNamingNoBankIsOnlyMedium() {
        let index = AccountIndex.build(tree: tree)
        let tax = DocumentFacts(page: "Halden Brookes\nForm 1099 Composite\nTax Year 2025\nAccount Number\n9999-9312")
        if case .medium(_, _, let why) = index.match(tax) { #expect(why == .notAStatement) } else { Issue.record("\(index.match(tax))") }
        let silent = DocumentFacts(page: "Statement Period March 1-31, 2026\nAccount Number\n9999-9312")
        if case .medium(_, _, let why) = index.match(silent) { #expect(why == .institutionSilent) } else { Issue.record("\(index.match(silent))") }
    }

    @Test func wordsMatchOnBoundaries() {
        #expect(AccountIndex.wordCount("hollis", in: "your purchases this month") == 0)
        #expect(AccountIndex.wordCount("hollis", in: "hollis.com and hollis bank") == 2)
    }

    @Test func familiesNeedACadence() {
        let quarterly = (0..<4).map { StatementFamily.Member(name: "q", folder: "", period: .init(year: 2025, month: 1 + 3 * $0)) }
        #expect(StatementFamily.isRegular(quarterly), "quarterly counts")
        let yearly = (0..<4).map { StatementFamily.Member(name: "y", folder: "", period: .init(year: 2020 + $0, month: 12)) }
        #expect(!StatementFamily.isRegular(yearly), "a yearly form is no statement family")
        #expect(StatementFamily.period(ofName: "Statement01302026.pdf", folder: "") == .init(year: 2026, month: 1, day: 30))
        #expect(StatementFamily.period(ofName: "05. May.pdf", folder: "Credit/2024") == .init(year: 2024, month: 5))
        #expect(StatementFamily.period(ofName: "Statement 2025-11.pdf", folder: "") == .init(year: 2025, month: 11))
    }

    /// `ending` is a label only as a word: inside `pending` it dated a statement by a pending
    /// charge's day. The range the page prints is the period.
    @Test func endingInsidePendingIsNotAPeriodLabel() {
        let page = "Account summary\nfor February 26, 2026 to March 27, 2026\nPending 04/02/2026 $12.00"
        #expect(DocumentFacts(page: page).period == .init(year: 2026, month: 3, day: 27))
        // Control: the word itself still labels a date.
        #expect(DocumentFacts(page: "Account summary\nPeriod ending 03/27/2026").period?.month == 3)
    }

    /// A year-to-date range is the year's, even labelled a period and printed first.
    @Test func aYearToDateRangeIsNeverTheStatementPeriod() {
        let page = "Account summary\nYear-to-date period 01/01/2026 - 04/02/2026\nClosing Date 03/28/2026"
        #expect(DocumentFacts(page: page).period == .init(year: 2026, month: 3, day: 28))
        let ytd = "Account summary\nYTD period 01/01/2026 - 04/02/2026\nClosing Date 03/28/2026"
        #expect(DocumentFacts(page: ytd).period?.month == 3)
    }

    /// The period's start is kept with its end, and three more ways of printing it are read:
    /// two-digit dashed dates, an em dash, and two months with the year once at the end.
    @Test func aPeriodsStartIsReadInEveryForm() {
        typealias P = DocumentFacts.Period
        func range(_ page: String) -> (P?, P?) { let f = DocumentFacts(page: page); return (f.periodStart, f.period) }
        let dashed = range("Account summary\nStatement Period 04-26-13 through 05-28-13")
        #expect(dashed.0 == P(year: 2013, month: 4, day: 26) && dashed.1 == P(year: 2013, month: 5, day: 28))
        let emDash = range("Account summary\nStatement Period: January 1, 2026 \u{2014} March 31, 2026")
        #expect(emDash.0 == P(year: 2026, month: 1, day: 1) && emDash.1 == P(year: 2026, month: 3, day: 31))
        let yearOnce = range("Account summary\nMay 29 - June 28, 2016")
        #expect(yearOnce.0 == P(year: 2016, month: 5, day: 29) && yearOnce.1 == P(year: 2016, month: 6, day: 28))
        let acrossYears = range("Account summary\nDecember 15 - January 14, 2016")
        #expect(acrossYears.0 == P(year: 2015, month: 12, day: 15))
        let slashes = range("Statement Period 02/01/2026 - 02/28/2026")
        #expect(slashes.0 == P(year: 2026, month: 2, day: 1) && slashes.1 == P(year: 2026, month: 2, day: 28))
        #expect(range("Account summary\nClosing Date 01/27/2026").0 == nil, "a single date has no start")
    }

    /// A Unicode minus reads as the hyphen it stands for: one number, whichever the PDF printed.
    @Test func aUnicodeMinusReadsAsAHyphen() {
        let hyphen = DocumentFacts.ownNumbers(in: "Account Number: 946261935-01").map(\.digits)
        let minus = DocumentFacts.ownNumbers(in: "Account Number: 946261935\u{2212}01").map(\.digits)
        #expect(!hyphen.isEmpty && minus == hyphen, "\(minus) vs \(hyphen)")
    }

    /// A folder named like an account beside a real one counts before it holds statements: the
    /// folder he made when the new card arrived. Not on its own, and not a form folder.
    @Test func aNewAccountFolderBesideAnAccountCounts() {
        let bank = "Credit Accounts/Bank of Westmark"
        func tree(_ extra: [FileNode]) -> [FileNode] {
            [dir("Credit Accounts", [dir(bank, [
                dir(bank + "/Credit 7189", [dir(bank + "/Credit 7189/2025",
                    (1...6).map { file(bank + String(format: "/Credit 7189/2025/%02d. ", $0) + ["Jan","Feb","Mar","Apr","May","Jun"][$0 - 1] + " 2025.pdf") })]),
            ] + extra)])]
        }
        let index = AccountIndex.build(tree: tree([dir(bank + "/Credit 4321 (Mother)", [])]))
        #expect(index.accounts.contains { $0.root == bank + "/Credit 4321 (Mother)" && $0.identities.contains("4321") },
                "\(index.accounts.map(\.root))")
        let alone = AccountIndex.build(tree: [dir("Misc", [dir("Misc/Credit 4321", [])])])
        #expect(alone.accounts.isEmpty, "no account beside it, so nothing says accounts live here")
        let form = AccountIndex.build(tree: tree([dir(bank + "/Form 1099", [])]))
        #expect(!form.accounts.contains { $0.root.hasSuffix("Form 1099") })
    }

    // MARK: Tier 3: accounts named without digits

    @Test func anAccountNamedWithoutDigitsIsLearnedFromItsStatements() throws {
        let marlo = "Finance/US/Credit Accounts/Marlo/Statements"
        let tamarack = "Vehicles/Subaru/Tamarack/Statements"
        let boaFolder = "Finance/US/Bank Accounts/Bank of Westmark"
        let t = [
            dir("Finance", [dir("Finance/US", [
                dir("Finance/US/Bank Accounts", [dir(boaFolder, [dir(boaFolder + "/Checking 6701", [dir(boaFolder + "/Checking 6701/2025",
                    monthly(boaFolder + "/Checking 6701/2025") { String(format: "eStmt_2025-%02d-28.pdf", $0) })])])]),
                dir("Finance/US/Credit Accounts", [dir("Finance/US/Credit Accounts/Marlo", [dir(marlo, [dir(marlo + "/2025",
                    monthly(marlo + "/2025") { "\(Self.months[$0 - 1]) 2025.pdf" })])])]),
            ])]),
            dir("Vehicles", [dir("Vehicles/Subaru", [dir("Vehicles/Subaru/Tamarack", [dir(tamarack,
                monthly(tamarack) { String(format: "Statement 2025-%02d.pdf", $0) })])])]),
        ]
        let named = AccountIndex.build(tree: t)
        let samples = named.unnamedSamples(tree: t)
        #expect(samples.contains { $0.file.hasPrefix(marlo) } && samples.contains { $0.file.hasPrefix(tamarack) },
                "statements are sampled where they sit: \(samples.map(\.file))")
        let marloPage = DocumentFacts(page: "Marlo Pinecrest Card\nBilling Period: 01/04/26-02/03/26\nAccount number ending in: 9601")
        // A loan statement printing the checking account it is paid from, on every statement.
        let loanPage = DocumentFacts(page: "Subaru Financial Services\nStatement Date 03/10/2026\nPaid from account ending in 6701\nAccount Number 4404405")
        let read = samples.compactMap { s -> (sample: AccountIndex.Sample, facts: DocumentFacts)? in
            if s.file.hasPrefix(marlo) { return (s, marloPage) }
            if s.file.hasPrefix(tamarack) { return (s, loanPage) }
            return nil
        }
        let index = named.adding(read: read)
        let marloAccount = try #require(index.accounts.first { $0.root.hasPrefix("Finance/US/Credit Accounts/Marlo") }, "\(index.accounts.map(\.root)) \(read.map { $0.facts.kind }) \(read.map { $0.facts.ownNumbers })")
        #expect(marloAccount.root == marlo, "the folder holding the statements that print it")
        #expect(marloAccount.identities == ["9601"] && marloAccount.institution == "marlo", "\(marloAccount)")
        #expect(!index.accounts.contains { $0.root.hasPrefix("Vehicles") && $0.identities.contains("6701") },
                "6701 is a named account's; a loan paid from it doesn't take it")
        guard case .high(let a, _) = index.match(DocumentFacts(page: "Marlo\nBilling Period: 02/04/26-03/03/26\nAccount number ending in: 9601")) else {
            Issue.record("a Marlo statement should match Marlo"); return
        }
        #expect(a.root == marloAccount.root)
        // And BoA's own statement is still BoA's alone.
        let boa = DocumentFacts(page: "Bank of Westmark\nfor February 26, 2026 to March 27, 2026\nAccount number: 2370 2420 6701")
        guard case .high(let b, _) = index.match(boa) else { Issue.record("\(index.match(boa))"); return }
        #expect(b.root.hasSuffix("Checking 6701"))
    }
    @Test func aServicerNamedBelowTheHeaderStillNamesTheBank() throws {
        // `Home/Mortgage/Statements` of Hollis mortgage statements, whose page 1 names Hollis only
        // around its 1,000th character. The header alone said `mortgage statement`, so the bank was
        // learned as `mortgage` whenever that line fell just out of range.
        let hollis = "Finance/US/Credit Accounts/Hollis"
        let home = "Home/Mortgage/Statements"
        let t = [
            dir("Finance", [dir("Finance/US", [dir("Finance/US/Credit Accounts", [dir(hollis, [
                dir(hollis + "/Credit 9592", [dir(hollis + "/Credit 9592/2025",
                    monthly(hollis + "/Credit 9592/2025") { String(format: "%02d. %@ 2025.pdf", $0, Self.months[$0 - 1]) })])])])])]),
            dir("Home", [dir("Home/Mortgage", [dir(home, [dir(home + "/2025",
                monthly(home + "/2025") { String(format: "2025%02d16-statements-3419-.pdf", $0) })])])]),
        ]
        let named = AccountIndex.build(tree: t)
        let page = "Mortgage Statement\nStatement date 03/16/2026\nLoan number 7100003419\n"
            + String(repeating: "Escrow and payment details for this period. ", count: 24)
            + "\nHollis Morgan Hollis Bank, N.A. is the servicer of this loan."
        let facts = DocumentFacts(page: page)
        #expect(!facts.header.contains("hollis"), "the bank must sit past the header for this to test anything")
        let read = named.unnamedSamples(tree: t).filter { $0.file.hasPrefix(home) }.map { (sample: $0, facts: facts) }
        #expect(!read.isEmpty)
        let account = try #require(named.adding(read: read).accounts.first { $0.root == home })
        #expect(account.institution == "hollis", "\(account)")
    }

    // MARK: ScholarPath: a bank named only below the header

    /// `Finance/US/Investments/ScholarPath/{Daughter,Son}`, Daughter's 529 statements filed by year,
    /// Son's folder holding no statements yet, and Brookes's IRA beside them under `Investments`.
    /// "Daughter" and "Son" name folders all over a family's tree, as household names do.
    private var scholarPathTree: [FileNode] {
        let inv = "Finance/US/Investments"
        let ss = inv + "/ScholarPath"
        let brookes = inv + "/Halden Brookes"
        let quarters = [3, 6, 9, 12]
        let household = (1...8).map { dir("P\($0)", [dir("P\($0)/Daughter", []), dir("P\($0)/Son", [])]) }
        return [dir("Finance", [dir("Finance/US", [dir(inv, [
            dir(brookes, [dir(brookes + "/Traditional IRA 9312",
                monthly(brookes + "/Traditional IRA 9312") { String(format: "Brokerage Statement_2025-%02d-28_863.PDF", $0) })]),
            dir(ss, [
                dir(ss + "/Daughter", [2024, 2025].map { y in dir(ss + "/Daughter/\(y)", quarters.map { m in
                    file(ss + "/Daughter/\(y)/" + String(format: "%02d. %@ %d.pdf", m, Self.months[m - 1], y)) }) }),
                dir(ss + "/Son", [file(ss + "/Son/confirmPDF.cs-2.pdf")]),
            ]),
        ])])])] + household
    }

    /// A ScholarPath quarterly statement as page 1 reads: the header is the owner's address and
    /// performance boilerplate about "your investments"; the plan is named in a footnote.
    static func scholarPathPage(account: String, beneficiary: String, period: String) -> String {
        "Father Elder\n18450 Oak Hollow\nSpringfield, CA 90210\nAccount Statement\nStatement Period: \(period)\n"
            + String(repeating: "Your personal performance is based on the performance of your investments. ", count: 14)
            + "\nAccount Owner: Father Elder\nBeneficiary: \(beneficiary)\nAccount #: \(account)\nAccount Type: Individual 529\n"
            + "Assets are allocated to a funding agreement issued by Teachers Insurance and Annuity Association of America "
            + "and guaranteed to the ScholarPath Investment Board.\nscholarpath529.com 1-800-555-0142"
    }

    private func scholarPathIndex() -> AccountIndex {
        let t = scholarPathTree
        let named = AccountIndex.build(tree: t)
        let page = DocumentFacts(page: Self.scholarPathPage(account: "387157915-01", beneficiary: "Daughter Father",
                                                             period: "1/1/2025 - 3/31/2025"))
        let read = named.unnamedSamples(tree: t).filter { $0.file.contains("ScholarPath/Daughter") }.map { (sample: $0, facts: page) }
        return named.adding(read: read)
    }

    @Test func aBankNamedOnlyInAFootnoteIsTheBankNotTheCategoryAboveIt() throws {
        let page = DocumentFacts(page: Self.scholarPathPage(account: "387157915-01", beneficiary: "Daughter Father",
                                                             period: "1/1/2025 - 3/31/2025"))
        #expect(!page.header.contains("scholarpath") && page.header.contains("investments"),
                "the header must name the category and not the plan for this to test anything")
        let index = scholarPathIndex()
        let daughter = try #require(index.accounts.first { $0.root.hasSuffix("ScholarPath/Daughter") }, "\(index.accounts.map(\.root))")
        #expect(daughter.identities == ["1501"] && daughter.institution == "scholarpath", "\(daughter)")
        // Her next statement, its plan named only in the footnote, is hers at High.
        let next = DocumentFacts(page: Self.scholarPathPage(account: "387157915-01", beneficiary: "Daughter Father",
                                                             period: "1/1/2026 - 3/31/2026"))
        guard case .high(let a, _) = index.match(next) else { Issue.record("\(index.match(next))"); return }
        #expect(a.root == daughter.root)
    }

    /// Son's statements print a number no folder holds. The folder they came from and the
    /// footnote name ScholarPath, and the page names Son: his folder there, laid out like
    /// Daughter's, ahead of a word match on "Association" (an HOA's).
    @Test func aNewNumberAtAKnownBankGoesToThePersonsFolderThere() throws {
        let t = scholarPathTree + [dir("Home", [dir("Home/HOA", [file("Home/HOA/Master Association.pdf")])])]
        let index = scholarPathIndex()
        let path = "/D/TODO/Finance/ScholarPath 529/529 7915-02/2026/03. Mar 2026.pdf"
        let hoa = FilingDestination(path: "/D/Home/HOA", base: .medium, evidence: .content,
                                    reasons: ["Matched “association” read from the file"], newSegments: [])
        let card = FilingSuggestion(filePath: path, fileName: "03. Mar 2026.pdf", size: 1, modificationDate: nil,
                                    candidates: [hoa], providerRoot: "/D")
        let page = Self.scholarPathPage(account: "387157915-02", beneficiary: "Son Father", period: "1/1/2026 - 3/31/2026")
        let registry = PersonRegistry(people: [
            Person(id: "father", displayName: "Father", fullNames: ["Father Elder"]),
            Person(id: "daughter", displayName: "Daughter", fullNames: ["Daughter Father"]),
            Person(id: "son", displayName: "Son", fullNames: ["Son Father"]),
        ])
        func place(registry: PersonRegistry?) throws -> FilingDestination {
            let (out, _) = FileSyncManager.applyingAccounts([card], index: index, snippets: [path: page], taxonomy: t,
                                                            root: "/D", scannedFolder: "/D/TODO", registry: registry)
            return try #require(out.first?.best)
        }
        let best = try place(registry: registry)
        #expect(best.path == "/D/Finance/US/Investments/ScholarPath/Son/2026", "\(best.path) \(best.reasons)")
        #expect(best.confidence == .medium && best.newSegments == ["2026"] && best.account?.ending == "1502")
        #expect(best.proposedName == "03. Mar 2026.pdf", "named like Daughter's")
        // With no people known, the bank's own folder, still ahead of the HOA.
        let bankOnly = try place(registry: nil)
        #expect(bankOnly.path == "/D/Finance/US/Investments/ScholarPath" && bankOnly.confidence == .medium,
                "\(bankOnly.path) \(bankOnly.reasons)")
    }

    /// An insurer no account folder names. The inbox folder names CORVEX, and so does the page;
    /// `Vehicles/Subaru/Insurance` holds the files named for it, so that is the home, ahead of a
    /// page word matched in a medical folder. The policy number the inbox folder names makes it
    /// that account's.
    @Test func aCompanyTheInboxNamesGoesWhereItsFilesAre() throws {
        let ins = "Vehicles/Subaru/Insurance"
        let t = scholarPathTree + [
            dir("Vehicles", [dir("Vehicles/Subaru", [dir(ins, [
                file(ins + "/CORVEX Declarations - Jan 2026 to Jul 2026.pdf"), file(ins + "/CORVEX Letter - Feb 2026.pdf"),
                file(ins + "/Proof_of_Insurance.pdf")])])]),
            dir("Home", [dir("Home/Insurance", [file("Home/Insurance/Corvex-Hearthside Condo Policy 44908159.pdf")])]),
        ]
        let index = AccountIndex.build(tree: t)
        let path = "/D/TODO/Finance/CORVEX/Auto 0596/2026/05. May 2026 - ID Card.pdf"
        let corvane = FilingDestination(path: "/D/Health/Medical/Corvane/Bills/2026", base: .low, evidence: .measuredContent,
                                       reasons: ["Fits how this folder is used"], newSegments: [])
        let card = FilingSuggestion(filePath: path, fileName: "05. May 2026 - ID Card.pdf", size: 1, modificationDate: nil,
                                    candidates: [corvane], providerRoot: "/D")
        let page = "Policy Number: 4271-38-05-96\nCORVEX Protection Insurance Company\nImportant Information\nPlease send"
        let (out, _) = FileSyncManager.applyingAccounts([card], index: index, snippets: [path: page], taxonomy: t,
                                                        root: "/D", scannedFolder: "/D/TODO")
        let best = try #require(out.first?.best)
        #expect(best.path == "/D/" + ins && best.confidence == .medium, "\(best.path) \(best.reasons)")
        #expect(best.account?.ending == "0596", "the policy number its inbox folder names")
        // A header naming a bank the tree knows (the card it is paid with) doesn't make it that bank's.
        let ardex = try #require(FileSyncManager.applyingAccounts([card], index: index,
                                                                 snippets: [path: "Halden Brookes statement credit\n" + page],
                                                                 taxonomy: t, root: "/D", scannedFolder: "/D/TODO").suggestions.first?.best)
        #expect(ardex.path == "/D/" + ins, "\(ardex.path) \(ardex.reasons)")
        // Sorting a folder that isn't an inbox, CORVEX's papers already in it are no home.
        let downloads = "Downloads/CORVEX/Auto 0596/2026"
        let sortedTree = t + [dir("Downloads", [dir("Downloads/CORVEX", [dir("Downloads/CORVEX/Auto 0596", [dir(downloads,
            (1...5).map { file(downloads + "/CORVEX Bill \($0).pdf") })])])])]
        let loose = "/D/" + downloads + "/05. May 2026 - ID Card.pdf"
        let fromDownloads = FilingSuggestion(filePath: loose, fileName: "05. May 2026 - ID Card.pdf", size: 1,
                                             modificationDate: nil, candidates: [corvane], providerRoot: "/D")
        let notHere = try #require(FileSyncManager.applyingAccounts([fromDownloads], index: index, snippets: [loose: page],
                                                                    taxonomy: sortedTree, root: "/D",
                                                                    scannedFolder: "/D/Downloads").suggestions.first?.best)
        #expect(notHere.path == "/D/" + ins, "\(notHere.path)")
        // A page that doesn't name the company is left to the other signals.
        let silent = FileSyncManager.applyingAccounts([card], index: index, snippets: [path: "Important Information\nPlease send"],
                                                      taxonomy: t, root: "/D", scannedFolder: "/D/TODO").suggestions
        #expect(silent.first?.best?.path == corvane.path)
    }
}
