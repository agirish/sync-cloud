import Foundation
import Testing
@testable import Sync

/// Which files Read Documents opens (``VaultReadPlan``), and the account numbers it reads from
/// a household's papers under Health, Home, Vehicles and School. Every number is made up.
@Suite struct VaultReadPlanTests {
    static let docs = "/Users/anna/Documents"
    static func url(_ path: String) -> URL { URL(fileURLWithPath: docs + "/" + path) }

    static func plan(_ paths: [String], modified: [String: Date] = [:]) -> [VaultReadPlan.Step] {
        VaultReadPlan(files: paths.map(url), modified: { modified[$0.path] }).steps
    }

    static func names(_ steps: [VaultReadPlan.Step]) -> [String] {
        steps.map { String($0.file.path.dropFirst(docs.count + 1)) }
    }

    @Test func identityPapersAreReadWhole() {
        let paths = ["Immigration/Passport/Anna/scan.pdf", "Immigration/Visa/US/foil.jpg", "Legal/US/Driver License/front.pdf"]
        #expect(Self.names(Self.plan(paths)) == paths)
        #expect(Self.plan(paths).allSatisfy { $0.account == nil })
    }

    @Test func anAccountIsReadOncePerYearNewestFirst() {
        let paths = ["Home/Utilities/LVMUD/2024/Jan.pdf", "Home/Utilities/LVMUD/2024/Feb.pdf",
                     "Home/Utilities/LVMUD/2025/Mar.pdf", "Home/Utilities/LVMUD/2026/Apr.pdf"]
        let modified = [Self.url(paths[0]).path: VaultReadingTests.day(2024, 1, 20),
                        Self.url(paths[1]).path: VaultReadingTests.day(2024, 2, 20)]
        let steps = Self.plan(paths, modified: modified)
        // 2024's newest stands for it; the years newest first, all one account.
        #expect(Self.names(steps) == ["Home/Utilities/LVMUD/2026/Apr.pdf", "Home/Utilities/LVMUD/2025/Mar.pdf",
                                      "Home/Utilities/LVMUD/2024/Feb.pdf"])
        #expect(Set(steps.map(\.account)).count == 1, "a month's bill and the next month's are one account")
    }

    @Test func papersOfDifferentAccountsInOneFolderAreReadEach() {
        let june = VaultReadingTests.day(2025, 6, 1)
        let cards = ["Health/Insurance/ID Cards/Delta.pdf", "Health/Insurance/ID Cards/Corvane.pdf",
                     "Health/Insurance/ID Cards/VSP.pdf"]
        let steps = Self.plan(cards, modified: Dictionary(uniqueKeysWithValues: cards.map { (Self.url($0).path, june) }))
        #expect(Set(Self.names(steps)) == Set(cards), "three plans' cards, one year: three accounts")
        let bills = Self.plan(["Home/Utilities/PVE 2024.pdf", "Home/Utilities/LVMUD 2024.pdf",
                               "Home/Utilities/PVE Statement 2024-03.pdf"])
        #expect(bills.count == 2, "PV&E's two bills of 2024 are one account, LVMUD's another")
        #expect(VaultReadPlan.paperName("PVE_eBill_Apr 2024") == VaultReadPlan.paperName("PVE Statement 2024-03"))
    }

    @Test func onlyFoldersBelowTheReadFolderSayWhatAPaperIs() {
        // Read from a disk mounted under "Service" and an "Archive": neither is a record folder here.
        let root = "/Volumes/Archive/Service/Documents"
        let steps = VaultReadPlan(files: [URL(fileURLWithPath: root + "/Home/Utilities/LVMUD/2025/a.pdf")], under: [root]).steps
        #expect(steps.count == 1)
        // The read folder is an area itself.
        #expect(VaultReadPlan.area(of: Self.docs + "/Health/Medical/card.pdf", under: [Self.docs + "/Health"]) == .accounts)
        // An area's own subfolder named like another area stays in its area.
        #expect(VaultReadPlan.area(of: Self.docs + "/Home/Legal/Deed.pdf", under: [Self.docs]) == .accounts)
        #expect(VaultReadPlan.area(of: Self.docs + "/Home/Legal/Deed.pdf") == .accounts, "the reader, with no read folder, agrees")
    }

    @Test func aYearComesFromTheFolderElseTheNameElseTheFileDate() {
        let steps = Self.plan(["Vehicles/Subaru/Insurance/Renewal 2023.pdf", "Vehicles/Subaru/Insurance/Renewal 2022.pdf",
                               "Vehicles/Subaru/Insurance/Card.pdf"],
                              modified: [Self.url("Vehicles/Subaru/Insurance/Card.pdf").path: VaultReadingTests.day(2021, 6, 1)])
        #expect(steps.count == 3, "three years, three papers")
    }

    @Test func recordsHomeworkAndBylawsAreNeverOpened() {
        let paths = ["Health/Medical/Anna/Test Results/2024/CBC.pdf", "Health/Medical/Anna/Visits/note.pdf",
                     "Home/HOA/CC&Rs/Master/bylaws.pdf", "School/US/Liv/Homework/math.pdf",
                     "Vehicles/Subaru/Accord/Brochures/2019.pdf"]
        #expect(Self.plan(paths).isEmpty)
    }

    @Test func atSchoolOnlyPapersNamedForAStudentsNumber() {
        let steps = Self.plan(["School/US/Liv/Twin Willow/Report Card 2025.pdf", "School/US/Liv/Twin Willow/Field trip.pdf",
                               "School/US/Liv/Twin Willow/Student ID 2024.jpg", "School/US/Liv/Twin Willow/Enrollment 2023.pdf"])
        #expect(Set(Self.names(steps)) == ["School/US/Liv/Twin Willow/Report Card 2025.pdf",
                                          "School/US/Liv/Twin Willow/Student ID 2024.jpg",
                                          "School/US/Liv/Twin Willow/Enrollment 2023.pdf"])
    }

    @Test func elsewhereOnlyFilesNamedAsAnID() {
        let paths = ["Travel/Trips/India/Passport copy.pdf", "Travel/Trips/India/Itinerary.pdf",
                     "Finance/US/Hollis/2025/Statement.pdf", "Work/Visa letter.pdf", "Scans/DL back.jpg"]
        #expect(Self.names(Self.plan(paths)) == ["Travel/Trips/India/Passport copy.pdf", "Work/Visa letter.pdf", "Scans/DL back.jpg"])
    }
}

@Suite struct VaultAccountReadingTests {
    static func read(_ lines: [String], at path: String) -> [VaultFind] {
        VaultReading.finds(in: lines, from: "/Users/anna/Documents/" + path)
    }

    /// VT53: a mortgage's number an insurance cover sheet labels "Account Number" (Other) and its
    /// next page "Loan Number" (Loans) is a loan number, whichever page comes first, and across
    /// two files as within one. Other is no kind. Every number is made up.
    @Test func aNumberReadAsOtherAndAsALoanIsALoan() throws {
        let path = "/Users/anna/Documents/Home/Insurance/2025/cover.pdf"
        let cover = ["Insurance cover sheet", "Account Number: 0123456789"]
        let statement = ["Mortgage statement", "Loan Number: 0123456789"]
        for pages in [[cover, statement], [statement, cover]] {
            let finds = VaultReading.read(pages: pages, from: path).finds
            #expect(finds.count == 1)
            #expect(finds.first?.category == .loans)
            #expect(finds.first?.title.hasSuffix("Loan number") == true)
        }
        let other = try #require(VaultReading.read(pages: [cover], from: path).finds.first)
        let loan = try #require(VaultReading.read(pages: [statement], from: "/Users/anna/Documents/Home/Mortgage/2025/Apr.pdf").finds.first)
        #expect(other.category == .other && loan.category == .loans)
        for copies in [[other, loan], [loan, other]] {
            let merged = try #require(VaultCopies.merged(copies))
            // The cover speaks (by name), so the rule, not the order, makes it a loan.
            #expect(merged.facts.spokenBy == path)
            #expect(merged.facts.category == .loans)
            // Named by the kind's name alone: the cover is an insurer's paper, and the insurer it
            // names did not issue the loan (VD7; before it, "Insurance · Loan number").
            #expect(merged.title == "Loan number")
            #expect(!merged.facts.details.contains { $0.label == "Issued by" && $0.value == .text("Insurance") })
            #expect(merged.facts.form == "Loan number")
        }
        // A cover sheet filed elsewhere still names who issued it, as its details say.
        let escrow = try #require(VaultReading.read(pages: [cover], from: "/Users/anna/Documents/Home/Escrow/2025/cover.pdf").finds.first)
        #expect(escrow.category == .other)
        let named = try #require(VaultCopies.merged([escrow, loan]))
        #expect(named.facts.spokenBy == escrow.sourcePath && named.title == "Escrow · Loan number")
        // Never an identity kind: an account number a page quotes as an SSN stays Other.
        var quoted = loan
        quoted.facts.category = .ssn
        #expect(VaultCopies.merged([other, quoted])?.facts.category == .other)
        // Nor when an identity kind is among them: a loan and an SSN are two kinds that disagree.
        #expect(VaultCopies.merged([other, loan, quoted])?.facts.category == .other)
        // A cover with no issuer read is titled by the kind's name alone, as its paper would be.
        var bare = other
        bare.facts.details = []
        bare.facts.dated = VaultReadingTests.day(2025, 4, 1)
        let titled = try #require(VaultCopies.merged([bare, loan]))
        #expect(titled.facts.spokenBy == path && titled.title == "Loan number")
        // Two kinds that disagree: the reading that speaks keeps its own. Dated, the cover speaks.
        var dated = other
        dated.facts.dated = VaultReadingTests.day(2025, 4, 1)
        var utility = loan
        utility.facts.category = .utilities
        #expect(VaultCopies.merged([dated, loan])?.facts.spokenBy == path)
        #expect(VaultCopies.merged([dated, loan])?.facts.category == .loans)
        #expect(VaultCopies.merged([dated, loan, utility])?.facts.category == .other)
    }

    @Test func aUtilityBillsAccountNumberIsFiledByItsFolder() throws {
        let bill = ["Your monthly statement", "Account Number: 1234 5678 9012", "Amount Due $86.20",
                    "Customer service (510) 555-0142"]
        let find = try #require(Self.read(bill, at: "Home/Utilities/LVMUD/2025/Mar.pdf").first)
        #expect(find.value == "1234 5678 9012")
        #expect(find.title == "LVMUD · Account number")
        #expect(find.category == .utilities)
        #expect(find.facts.form == "Account number")
        #expect(find.facts.dated == VaultReadingTests.day(2025, 1, 1))
        // The same page anywhere else is not an account: an account number on a petition is a bank's.
        #expect(Self.read(bill, at: "Immigration/H-1B/2025/Petition.pdf").isEmpty)
        #expect(Self.read(bill, at: "Finance/US/2025/Statement.pdf").isEmpty)
    }

    /// A label in a header row reads the value in its own column of the line under it, never the
    /// first one on that line (the second review: the pharmacy's BIN was read as the Member ID).
    @Test func aHeaderRowsLabelReadsItsOwnColumn() throws {
        let card = ["Larkfield Dental", "RxBIN    Member ID", "610014    XZB123456789"]
        let finds = Self.read(card, at: "Health/Dental/ID Cards/card.pdf")
        #expect(finds.map(\.value) == ["XZB123456789"])
        // A label at the line's start still reads the first value under it.
        let first = ["Larkfield Dental", "Member ID    RxBIN", "XZB123456789    610014"]
        #expect(Self.read(first, at: "Health/Dental/ID Cards/card.pdf").map(\.value) == ["XZB123456789"])
    }

    /// A label whose cell starts with another word ("Your Account Number") reads that cell's
    /// column, never one past it (the third review: the read crashed on the first page, and lost
    /// the number on the second).
    @Test func aHeaderRowsLabelAfterAWordOfItsOwnCellReadsThatCell() throws {
        let last = ["Pacific Water", "Statement Date    Your Account Number", "01/15/2026    1234-5678-90"]
        #expect(Self.read(last, at: "Home/Utilities/Pacific Water/2026/Bill.pdf").map(\.value) == ["1234-5678-90"])
        let first = ["Pacific Water", "Your Account Number    Bill Date    Amount Due", "1234-5678-90    01/15/2026    $45.00"]
        #expect(Self.read(first, at: "Home/Utilities/Pacific Water/2026/Bill.pdf").map(\.value) == ["1234-5678-90"])
        let line = "Statement Date    Your Account Number"
        #expect(PrintedPage.column(of: try #require(line.range(of: "Account")).lowerBound, in: line) == 1)
        #expect(PrintedPage.column(of: try #require(line.range(of: "Statement")).lowerBound, in: line) == 0)
    }

    @Test func aHealthCardsMemberIDHasItsGroupAndHolder() throws {
        let card = ["Larkfield Dental", "Member Name: ANNA ERIKSSON", "Member ID: XZB123456789", "Group Number: 0012345"]
        let finds = Self.read(card, at: "Health/Dental/ID Cards/card.pdf")
        let find = try #require(finds.first)
        #expect(finds.count == 1, "the plan's group number is a detail, never a number of its own")
        #expect(find.value == "XZB123456789")
        #expect(find.category == .health)
        #expect(find.holder == "Anna Eriksson")
        #expect(find.facts.details.first { $0.label == "Group number" }?.value == .number("0012345"))
        #expect(find.title == "Dental · Member ID")
        #expect(find.facts.primary?.role == "ID card")
    }

    @Test func aNumberPrintedAsTheSubscribersBesideAnotherNameIsMarked() throws {
        let at = "Health/Dental/ID Cards/card.pdf"
        let dependent = try #require(Self.read(["Subscriber Name: ANNA ERIKSSON", "Member Name: LIV ERIKSSON",
                                                "Subscriber ID: XZB123456789"], at: at).first)
        #expect(dependent.holder == "Liv Eriksson" && dependent.facts.printedForSubscriber == true)
        let subscriber = try #require(Self.read(["Subscriber Name: ANNA ERIKSSON", "Subscriber ID: XZB123456789"],
                                                at: at).first)
        #expect(subscriber.facts.printedForSubscriber == nil, "the name is the subscriber's own")
        let member = try #require(Self.read(["Member Name: LIV ERIKSSON", "Member ID: XZB123456789"], at: at).first)
        #expect(member.facts.printedForSubscriber == nil)
        // Both labels on one line: the Member ID's, which comes first.
        let both = try #require(Self.read(["Member Name: LIV ERIKSSON", "Subscriber / Member ID: XZB123456789"],
                                          at: at).first)
        #expect(both.facts.printedForSubscriber == nil)
    }

    /// A policy's term ends where its file's name says, else where its page prints it (VD4): the
    /// last day of the last month, so it is not taken for ended while still in force.
    @Test func aPolicysTermEndIsReadFromItsNameOrItsPage() throws {
        let named = try #require(Self.read(["Declarations", "Policy Number: 4412-55-21-07"],
                                           at: "Vehicles/Insurance/2026/Acme Declarations - Jul 2026-Jan 2027.pdf").first)
        #expect(named.category == .insurance)
        #expect(named.facts.validUntil == VaultReadingTests.day(2027, 1, 31))
        let printed = try #require(Self.read(["Declarations", "Policy Number: HO3-1234567-02",
                                              "Policy Period: 02/19/2023 to 02/19/2024"],
                                             at: "Home/Insurance/2023/Renewal.pdf").first)
        #expect(printed.facts.validUntil == VaultReadingTests.day(2024, 2, 29))
        // A policy that prints no term has none; a member ID's card is no policy.
        let bare = try #require(Self.read(["Policy Number: HO3-1234567-02"], at: "Home/Insurance/2023/Letter.pdf").first)
        #expect(bare.facts.validUntil == nil)
        let member = try #require(Self.read(["Member ID: 123456789"],
                                            at: "Health/Dental/2026/Acme Card - Jan 2026-Dec 2026.pdf").first)
        #expect(member.category == .health && member.facts.validUntil == nil)
    }

    @Test func aLoanAPolicyAndAStudentIDGoOnTheirCards() throws {
        let loan = try #require(Self.read(["Mortgage statement", "Loan Number: 0123456789"],
                                          at: "Home/Mortgage/Statements/2025/Apr.pdf").first)
        #expect(loan.category == .loans)
        #expect(loan.title == "Mortgage · Loan number")
        let policy = try #require(Self.read(["Declarations", "Policy Number: CA-123-4567-89"],
                                            at: "Vehicles/Subaru/Insurance/2025/Renewal.pdf").first)
        #expect(policy.category == .insurance)
        #expect(policy.value == "CA-123-4567-89")
        #expect(policy.title == "Subaru · Policy number")
        // Columns read as one line: the policy's number, then its effective date.
        let row = ["Policy Number: 12345-67-89 01-01-2022"]
        #expect(Self.read(row, at: "Home/Insurance/Coverage/2022/limits.pdf").first?.value == "12345-67-89")
        let student = try #require(Self.read(["Twin Willow Elementary", "Student ID: 2045871"],
                                             at: "School/US/Liv/Twin Willow/Report Card 2025.pdf").first)
        #expect(student.facts.form == "Student ID")
        #expect(student.title == "Twin Willow · Student ID")
    }

    /// VT91: an Indian school's or university's "Enrolment No" over fourteen or sixteen digits of
    /// its own is the student's number, never UIDAI's enrolment number: the page is no Aadhaar
    /// letter, so a twelve-digit number it prints elsewhere is no Aadhaar. Every number is made up.
    @Test func anIndianSchoolsEnrolmentNumberIsTheStudentsID() throws {
        let at = "School/IN/Lotus Vidyalaya/Anna/Enrolment 2024.pdf"
        // A twelve-digit roll number that passes Verhoeff, as one in ten does.
        let roll = "Roll " + VaultIDReadingTests.spaced(VaultIDReadingTests.aadhaar("23456789012"))
        let labelled = try #require(Self.read(["Lotus Vidyalaya", "Student ID: 31415926535897"], at: at).first)
        for (label, value) in [("Enrolment No.: ", "31415926535897"), ("Enrollment No: ", "31415926535897"),
                               ("Enrolment Number: ", "2718281828459045"), ("Enrollment Number - ", "2718281828459045"),
                               ("Enrolment No.: ", "2718 2818 2845 9045")] {
            let finds = Self.read(["Lotus Vidyalaya", "Name of Student: Anna Eriksson", label + value, roll], at: at)
            #expect(finds.map(\.value) == [value], "\(label)\(value.count)")
            #expect(finds.first?.facts.form == "Student ID", "\(label)\(value.count)")
            #expect(finds.first?.category == labelled.category, "\(label)\(value.count)")
            #expect(finds.first?.title == labelled.title, "\(label)\(value.count)")
        }
        // The label over its number, on the line below.
        let below = Self.read(["Lotus Vidyalaya", "Enrolment No.", "31415926535897", roll], at: at)
        #expect(below.map(\.value) == ["31415926535897"])
        // Outside School an enrollment number is a plan's, not a student's.
        #expect(Self.read(["Enrollment No: 31415926535897"], at: "Health/Corvane/Anna/ID Cards/card.pdf").isEmpty)
    }

    /// VT91's other side: a child's Aadhaar letter filed under School is still the letter, and its
    /// enrolment number, its slashes read or lost, is no student's.
    @Test func anAadhaarLetterFiledUnderSchoolIsStillTheLetter() throws {
        let at = "School/IN/Lotus Vidyalaya/Anna/Admission 2024.pdf"
        let number = VaultIDReadingTests.aadhaar("23456789012")
        for enrolment in ["Enrolment No.: 1234/12345/12345", "Enrolment No.: 12341234512345"] {
            let finds = Self.read(["Unique Identification Authority of India", enrolment, "To", "Anna Eriksson",
                                   VaultIDReadingTests.spaced(number)], at: at)
            #expect(finds.map(\.value) == [number], "\(enrolment.count)")
            #expect(finds.first?.facts.primary?.rank == VaultReading.IDRank.card, "\(enrolment.count)")
        }
    }

    @Test func aVINCountsOnlyWhenItsCheckDigitAgrees() throws {
        // The check-digit example every VIN decoder uses: a 2003 Subaru Accord.
        #expect(VaultReading.isVIN("1HGCM82633A004352"))
        #expect(!VaultReading.isVIN("1HGCM82633A004353"), "one character misread")
        #expect(!VaultReading.isVIN("1HGCM8263OA004352"), "an O is never in a VIN")
        let page = ["Registration Card", "Vehicle Identification Number: 1HGCM82633A004352"]
        let vin = try #require(Self.read(page, at: "Vehicles/Subaru/Accord/Registration/2025.pdf").first)
        #expect(vin.facts.form == "VIN")
        #expect(vin.title == "Accord · VIN")
        let misread = ["Vehicle Identification Number: 1HGCM82633A004353"]
        #expect(Self.read(misread, at: "Vehicles/Subaru/Accord/Registration/2025.pdf").isEmpty)
        // A registration's row runs on into the model year: the VIN is still read.
        let row = ["VIN 1HGCM82633A004352 2003 SUBARU"]
        #expect(Self.read(row, at: "Vehicles/Subaru/Accord/Registration/2025.pdf").first?.value == "1HGCM82633A004352")
    }

    @Test func whoIssuedItIsTheFolderNotAPaperOrAYear() {
        let root = "/Users/anna/Documents/"
        #expect(VaultReading.accountIssuer(root + "Home/Utilities/LVMUD/2024/a.pdf") == "LVMUD")
        #expect(VaultReading.accountIssuer(root + "Health/Medical/Insurance/ID Cards/a.pdf") == "Medical")
        #expect(VaultReading.accountIssuer(root + "Health/Medical/Visitor Insurance/2023 - Erik/a.pdf") == "Visitor Insurance")
        #expect(VaultReading.accountIssuer(root + "School/US/Liv/Twin Willow/TODO/a.pdf") == "Twin Willow")
        #expect(VaultReading.accountIssuer(root + "Home/Insurance/Policy/a.pdf") == "Insurance")
        #expect(VaultReading.accountIssuer(root + "Vehicles/a.pdf") == nil)
        // A person's folder says whose the card is, never who issued it.
        let people = [Person(id: "sigrid", displayName: "Sigrid"), Person(id: "liv", displayName: "Liv")]
        #expect(VaultReading.accountIssuer(root + "Health/Medical/Sigrid/ID Cards/a.pdf", people: people) == "Medical")
        #expect(VaultReading.accountIssuer(root + "School/US/Twin Willow/Liv/a.pdf", people: people) == "Twin Willow")
        #expect(VaultReading.accountIssuer(root + "Health/Sigrid/a.pdf", people: people) == nil)
    }

    @Test func whoIssuedItIsTheNameThePaperPrintsThenTheFolderThenACompanyLine() {
        let root = "/Users/anna/Documents/"
        let people = [Person(id: "sigrid", displayName: "Sigrid")]
        // The name the file leads with, when the paper prints it: not the underwriter on top (VD1).
        let declarations = PrintedPage(["CROWSNEST INSURANCE COMPANY", "Your Marten home policy", "Policy number: H12345678"])
        #expect(VaultReading.accountIssuer(root + "Home/Insurance/2024/Marten Declarations - Apr 2024-Apr 2025.pdf",
                                           page: declarations) == "Marten")
        // Of a name's parts, the one the paper prints: never a form's number nor a person.
        let form = PrintedPage(["Mortgage Interest Statement", "Ironleaf Trust Bank, N.A."])
        #expect(VaultReading.issuersNamed(in: "Form 1098 - Sigrid - Ironleaf - 2024",
                                          registry: PersonRegistry(people: people)) == ["Ironleaf"])
        #expect(VaultReading.accountIssuer(root + "Home/Mortgage/Tax/2024/Form 1098 - Sigrid - Ironleaf - 2024.pdf",
                                           page: form, people: people) == "Ironleaf")
        // A name the paper never prints is passed over, under a folder of the account's kind: the
        // company line speaks, or the kind's folder; a name is never read inside a longer word.
        let notice = PrintedPage(["Corvane Insurance Company", "Your policy renews soon"])
        #expect(VaultReading.accountIssuer(root + "Home/Insurance/2024/Acme Assurance - Notice.pdf", page: notice)
                == "Corvane Insurance Company")
        #expect(VaultReading.accountIssuer(root + "Health/Medical/2024/Quill Labs - May 2024.pdf",
                                           page: PrintedPage(["AQUILLX lab results"])) == "Medical")
        #expect(VaultReading.accountIssuer(root + "Health/Medical/2024/Quill Labs - May 2024.pdf",
                                           page: PrintedPage(["QUILL LABS results"])) == "Quill")
        // A folder named for its issuer holds papers named for what they are, which they print too,
        // and wins over the company on top.
        #expect(VaultReading.accountIssuer(root + "Vehicles/NORVO Documents - Mar 2024-Sep 2024/Rate Class.pdf",
                                           page: PrintedPage(["Corvane Insurance Company", "Rate Class", "Policy Number: 4012345678"]))
                == "NORVO")
        // A folder of the account's kind names nobody: a company's line near the top does.
        let eob = PrintedPage(["P.O. Box 1234", "Alderwood Foundation Health Plan, Inc.", "Member ID 12345678"])
        #expect(VaultReading.accountIssuer(root + "Health/Medical/Insurance/EOB - Sigrid - Jan 2025.pdf",
                                           page: eob, people: people) == "Alderwood Foundation Health Plan")
        #expect(VaultReading.accountIssuer(root + "Home/Mortgage/a.pdf",
                                           page: PrintedPage(["WRENFIELD HOME MORTGAGE CORP.", "5170 ALDER CIRCLE"])) == "Wrenfield Home Mortgage")
        #expect(VaultReading.companyLine(on: PrintedPage(["Administered by Larkfield Dental Insurance Company"])) == "Larkfield Dental Insurance Company")
        // With neither, the kind's folder, as before; and with no page, the folder alone.
        #expect(VaultReading.accountIssuer(root + "Home/Insurance/2025/a.pdf", page: PrintedPage(["Evidence of Insurance"])) == "Insurance")
        #expect(VaultReading.accountIssuer(root + "Home/Insurance/2024/Marten Declarations.pdf") == "Insurance")
        // The row's title says so.
        let find = Self.read(["Marten Insurance Services", "Policy number: MRT1234567"],
                             at: "Home/Insurance/2024/Marten Declarations - Apr 2024-Apr 2025.pdf").first
        #expect(find?.title == "Marten · Policy number")
    }

    @Test func anIssuerIsNoWordForAPaperNoSentenceAndNoOneInTheHousehold() {
        let root = "/Users/anna/Documents/"
        // A folder named for its issuer is kept whole; only its papers' dates and kind go.
        #expect(VaultReading.accountIssuer(root + "Home/Mortgage/Bank of Marlow/2024/a.pdf") == "Bank of Marlow")
        #expect(VaultReading.accountIssuer(root + "Vehicles/Voltara Model V/a.pdf") == "Voltara Model V")
        #expect(VaultReading.accountIssuer(root + "Home/Utilities/Pacific Bay Power and Light/a.pdf") == "Pacific Bay Power and Light")
        #expect(VaultReading.folderName("NORVO Documents - Mar 2024-Sep 2024") == "NORVO")
        #expect(VaultReading.folderName("Student Loans - Nelnet") == "Student Loans - Nelnet")
        // A file name that leads with what the paper is names nobody: the company line speaks.
        let statement = PrintedPage(["WRENFIELD HOME MORTGAGE CORP.", "Mortgage Statement"])
        #expect(VaultReading.accountIssuer(root + "Home/Mortgage/2024/Mortgage Statement - Jan 2024.pdf", page: statement)
                == "Wrenfield Home Mortgage")
        for name in ["Auto Policy 4567", "Annual Escrow Statement", "Proof of Insurance", "Home Insurance Declarations", "Monthly Statement"] {
            #expect(VaultReading.issuersNamed(in: name).isEmpty, "\(name)")
        }
        // Nor does a surname the household shares, which no single person answers to.
        let people = [Person(id: "sigrid", displayName: "Sigrid", fullNames: ["Sigrid Lindqvist"]),
                      Person(id: "liv", displayName: "Liv", fullNames: ["Liv Lindqvist"])]
        let renters = PrintedPage(["Insured: Sigrid Lindqvist", "Corvane Insurance Company"])
        #expect(VaultReading.accountIssuer(root + "Home/Insurance/2024/Lindqvist - Renters Policy - 2024.pdf",
                                           page: renters, people: people) == "Corvane Insurance Company")
        // A line that speaks to the reader, or asks for a name, is no company; of a line's
        // sentences, the last; a greeting's company is the one greeted from.
        for line in ["Your bank", "Name of insurance company", "Please make checks payable to Corvane Bank"] {
            #expect(VaultReading.companyLine(on: PrintedPage([line])) == nil, "\(line)")
        }
        #expect(VaultReading.companyLine(on: PrintedPage(["Member FDIC. Equal Housing Lender. Corvane Savings Bank"]))
                == "Corvane Savings Bank")
        #expect(VaultReading.companyLine(on: PrintedPage(["N.W. Bank"])) == "N.W. Bank", "an initial is no sentence")
        #expect(VaultReading.companyLine(on: PrintedPage(["Welcome to Corvane Permanente"])) == "Corvane Permanente")
        #expect(VaultReading.companyLine(on: PrintedPage(["Thank you for choosing Corvane Dental Insurance Company"]))
                == "Corvane Dental Insurance Company")
        // A name in capitals is set in title case, its "&" names kept; one in mixed case as printed.
        #expect(VaultReading.companyLine(on: PrintedPage(["QT&K MOBILITY LLC"])) == "QT&K Mobility")
        #expect(VaultReading.companyLine(on: PrintedPage(["PB&L Corporation"])) == "PB&L")
    }

    @Test func theHolderIsReadOnlyBesideALabelForAPerson() {
        let card = ["Corvane Health", "Plan Name: Corvane Health", "Member Services Toll Free", "Member ID: 12345678"]
        let find = Self.read(card, at: "Health/Medical/ID Cards/card.pdf").first
        #expect(find?.value == "12345678")
        #expect(find?.holder == nil, "a plan's name or a phone line's heading is nobody")
    }

    @Test func aLabelWithNoNumberDoesNotEndTheSearch() {
        let bill = ["Please write your account number on your check", "Account Number: 1234567890"]
        #expect(Self.read(bill, at: "Home/Utilities/LVMUD/2025/bill.pdf").map(\.value) == ["1234567890"])
        let card = ["Member ID Card", "Member ID: XZB123456789"]
        #expect(Self.read(card, at: "Health/Dental/ID Cards/card.pdf").map(\.value) == ["XZB123456789"])
        // A label beside something that looks like a number and is not: the search goes on.
        let opened = ["Account Number: 01-15-2025 opened", "Account Number: 1234567890"]
        #expect(Self.read(opened, at: "Home/Utilities/LVMUD/2025/bill.pdf").map(\.value) == ["1234567890"])
        // Words after a label are never part of a number.
        let sentence = ["Your account number is 987654"]
        #expect(Self.read(sentence, at: "Home/Utilities/LVMUD/2025/bill.pdf").allSatisfy { $0.value.first?.isNumber == true })
    }

    @Test func aBareNumberIsOnlyACandidateOnAStatement() {
        let header = ["Jan 15, 2026", "123456789", "1 of 3", "$84.20", "94566-1234", "(510) 555-0142"]
        #expect(VaultReading.bareAccountNumbers(on: PrintedPage(header), from: "/Users/anna/Documents/Home/Utilities/Q-Mobile/2026/Jan.pdf")
                == ["123456789"])
        #expect(VaultReading.bareAccountNumbers(on: PrintedPage(header), from: "/Users/anna/Documents/Vehicles/Subaru/Registration/2026.pdf")
                .isEmpty, "a registration repeats other numbers year to year")
    }

    @Test func aMaskedNumberADateOrAPhoneIsNotAnAccount() {
        let bill = "Home/Utilities/PV&E/2025/bill.pdf"
        // Each long enough, with digits enough, to reach the check it is here for.
        for masked in ["XXXXXX12345", "****12345", "Account No: ****12345"] {
            #expect(Self.read(["Account Number: " + masked], at: bill).isEmpty, "\(masked)")
        }
        for date in ["01-15-2025", "03-04-2025", "2025-01-02"] {
            #expect(Self.read(["Account Number: " + date], at: bill).isEmpty, "\(date)")
        }
        for phone in ["510-555-0142", "1-800-743-5000", "1 800 743 5000", "800 743 5000", "800.743.5000"] {
            #expect(Self.read(["Customer Number: " + phone], at: bill).isEmpty, "\(phone)")
        }
        #expect(VaultReading.accountNumber("94566 1234") == nil, "a ZIP+4")
        #expect(VaultReading.accountNumber("12-34-5678") == "12-34-5678", "no date has a 34th month or day")
        // A number runs to its last group with a digit, never into the next word.
        #expect(Self.read(["Account Number: 12345 Due 02/01/2025"], at: "Home/Utilities/PV&E/2025/bill.pdf").first?.value == "12345")
    }

    @Test func aNumberStopsBeforeWhatIsPrintedAfterIt() {
        // A word that holds a digit is the next thing on the line, not more of the number.
        #expect(Self.read(["Twin Willow Elementary", "Student ID: 123456 5th Grade"],
                          at: "School/US/Liv/Twin Willow/Report Card 2025.pdf").first?.value == "123456")
        // One or two digits before a word are a count of it: a loan's term, a policy's months.
        let after = ["0123456789 30 Year Fixed": "0123456789", "0123-456789 30 Year Fixed": "0123-456789",
                     "12345 30 Year Fixed": "12345", "4123-45-67-89 6 Month Policy": "4123-45-67-89",
                     // A date either way round, an amount, a phone number.
                     "12345-67-89 2022-01-01": "12345-67-89", "12345 1,234.56": "12345", "98765 510-555-0142": "98765"]
        for (printed, number) in after {
            #expect(Self.read(["Mortgage statement", "Loan Number: " + printed], at: "Home/Mortgage/Statements/2025/Apr.pdf")
                .first?.value == number, "\(printed.count)")
        }
        // The same, as papers more often print them: the count tied to its word by a dash, a
        // date with its month spelled or its slashes spaced, a toll-free number, a rate.
        let tied = ["0123456789 30-Year Fixed", "0123456789 15-yr ARM", "0123456789 2-year agreement",
                    "0123456789 05-Jan-2025", "0123456789 05/JAN/2025", "0123456789 01 / 02 / 2025",
                    "0123456789 1-800-555-0142", "0123456789 1 (800) 555-0142", "0123456789 (510) 555-0142",
                    "0123456789 800 555-0142", "0123456789 5% fixed"]
        for printed in tied {
            #expect(Self.read(["Mortgage statement", "Loan Number: " + printed], at: "Home/Mortgage/Statements/2025/Apr.pdf")
                .first?.value == "0123456789", "\(printed.dropFirst(11))")
        }
        #expect(Self.read(["Mortgage statement", "Loan Number  Loan Type", "0123456789 30-Year Fixed"],
                          at: "Home/Mortgage/Statements/2025/Apr.pdf").first?.value == "0123456789")
        #expect(Self.read(["Twin Willow Elementary", "Student ID: 123456 5-A"],
                          at: "School/US/Liv/Twin Willow/Report Card 2025.pdf").first?.value == "123456")
        // A number printed in groups, by spaces or dashes, is still read to its last group.
        for whole in ["1234 5678 9012", "XZB-45-1234", "CA-123-4567-89", "8155 60 012 3456789"] {
            #expect(Self.read(["Account Number: " + whole + " Due 02/01/2025"], at: "Home/Utilities/Cable/2025/bill.pdf")
                .first?.value == whole, "\(whole.count)")
        }
    }

    /// Where each number's card is, by its folders (VD4): a policy under Insurance on Insurance,
    /// a car's numbers under Vehicles on Vehicles, visitor insurance under Health on Health (SU).
    @Test func aPolicyAndACarsNumbersGoOnTheirOwnCards() {
        let roots = ["/D"]
        func card(_ path: String, _ kind: String = "Policy number") -> VaultCategory {
            VaultReading.accountCategory("/D/" + path, kind: kind, under: roots)
        }
        #expect(card("Home/Insurance/2026/Policy.pdf") == .insurance)
        #expect(card("Vehicles/Insurance/2025/ID Cards.pdf") == .insurance)
        #expect(card("Home/Insurance/Policy/Marten Policy.pdf") == .insurance)
        #expect(card("Finance/Auto Insurance/Declarations.pdf") == .insurance)
        #expect(card("Vehicles/Voltara/Insurance Policy.pdf") == .insurance)
        #expect(card("Health/Medical/Visitor Insurance/Trip.pdf") == .health)
        // A billing account an insurer prints is no policy, and a cover sheet's loan number a
        // loan (VT53).
        #expect(card("Home/Insurance/2026/Bill.pdf", "Account number") == .other)
        #expect(card("Home/Insurance/2026/Cover.pdf", "Loan number") == .loans)
        #expect(card("Home/Warranty/Plan.pdf") == .other)
        // An insurer's ID card prints the car's VIN: it is the car's.
        #expect(card("Vehicles/Insurance/2026/ID Card.pdf", "VIN") == .vehicles)
        #expect(card("Vehicles/Voltara/Lease/Statement.pdf", "Account number") == .vehicles)
        #expect(card("Vehicles/Kestrel/Loan.pdf", "Loan number") == .vehicles)
        #expect(card("Home/Mortgage/2025/Statement.pdf", "Loan number") == .loans)
        #expect(card("Finance/Loans/Statement.pdf", "Loan number") == .loans)
        #expect(card("Home/Utilities/PB&L/Bill.pdf", "Account number") == .utilities)
        #expect(card("Misc/Membership.pdf", "Member ID") == .other)
        // A word that only ends in "insurance" is no Insurance folder.
        #expect(card("Reinsurance/Notice.pdf") == .other)
    }

    /// VD7: numbers printed on the household's papers that are someone else's. An association's
    /// cover is the association's; a group plan's master policy is everyone's; a loan number on
    /// an insurance paper is the lender's, not the insurer's.
    @Test func anotherPartysNumbersAreNotTakenForOurs() {
        let root = "/Users/anna/Documents/"
        func finds(_ path: String, _ pages: [String]...) -> [VaultFind] {
            VaultReading.read(pages: pages, from: root + path).finds
        }
        // The association's master policy and its directors' cover, wherever under its folder.
        #expect(finds("Home/HOA/Coverage/Coverage Summary.pdf", ["Policy Number: 72345-61-08"]).isEmpty)
        #expect(finds("Home/HOA/Insurance/Certificate.pdf", ["DIRECTORS & OFFICERS - POLICY # ABCD1234567890"]).isEmpty)
        #expect(finds("Home/Bayview Association/2025/Notice.pdf", ["Policy number 72345-61-08"]).isEmpty)
        // However its folder is named (the VD7 review).
        #expect(finds("Home/Maple Glen Homeowners Association, Inc/Coverage/Limits.pdf", ["Policy Number: 72345-61-08"]).isEmpty)
        #expect(finds("Home/HOA - Maple Glen/Coverage/Limits.pdf", ["Policy Number: 72345-61-08"]).isEmpty)
        // The association's account with its insurer, on its cover's papers.
        let billed = ["PREMIUM WILL BE BILLED. ACCT # A123456789-012-34567."]
        #expect(finds("Home/HOA/Coverage/Policy Extension.pdf", billed).isEmpty)
        #expect(finds("Home/HOA/HOA Insurance/Policy Extension.pdf", billed).isEmpty, "an insurance folder of its own")
        #expect(finds("Home/Maple Glen HOA Insurance/Policy Extension.pdf", billed).isEmpty, "its folder is one")
        #expect(finds("Home/Insurance/Policy Extension.pdf", billed).count == 1, "the household's own is read")
        // The household's own insurance, with a folder for the association below it: only the
        // association's policy is left out, not every number.
        #expect(finds("Home/Insurance/Maple Glen HOA/Loss Assessment.pdf", billed).count == 1)
        // Its bills are the household's own account with it.
        #expect(finds("Home/HOA/Statements/2025/1. Jan 2025.pdf", ["Account Number 40217"]).map(\.value) == ["40217"])
        // The household's own policy beside a group plan's master policy: on lines of their own,
        // on one line, and in one header row's columns.
        let visit = "Health/Medical/Visitor Insurance/2025 - Trip/Certificate.pdf"
        #expect(finds(visit, ["Master Policy Number: G12345678", "Policy #: 418273645012"]).map(\.value) == ["418273645012"])
        #expect(finds(visit, ["Master Policy Number: G12345678  Policy #: 418273645012"]).map(\.value) == ["418273645012"])
        #expect(finds(visit, ["Master Policy Number    Certificate Policy Number", "G12345678    418273645012"])
            .map(\.value) == ["418273645012"])
        #expect(finds(visit, ["Master Policy No.: G12345678"]).isEmpty)
        // A loan number on the insurer's evidence of insurance: a loan, issued by no insurer.
        let loan = try? #require(finds("Home/Insurance/2025/Marten Evidence of Insurance.pdf",
                                       ["Marten Insurance Services", "Loan Number: 512345678"]).first { $0.facts.form == "Loan number" })
        #expect(loan?.category == .loans)
        #expect(loan?.title == "Loan number")
        // Also when its first page prints the number as an account's (VT53).
        let cover = finds("Home/Insurance/Marten/2025/Evidence of Insurance.pdf",
                          ["Marten Insurance Services", "Account Number: 512345678"], ["Loan Number: 512345678"])
        #expect(cover.map(\.title) == ["Loan number"])
        #expect(cover.first?.category == .loans)
        // The same number on the lender's own paper keeps the lender.
        let statement = finds("Home/Mortgage/2025/Wrenfield Home Mortgage - Apr 2025.pdf", ["WRENFIELD HOME MORTGAGE CORP.", "Loan Number: 512345678"])
        #expect(statement.first?.title.hasPrefix("Wrenfield Home Mortgage") == true)
    }

    /// The VD7 review: an association whose numbers are left out is a homeowners' one. An insurer
    /// or a plan that calls itself an association elsewhere is the household's own.
    @Test func onlyAnOwnersAssociationsNumbersAreLeftOut() {
        let root = "/Users/anna/Documents/"
        func finds(_ path: String, _ lines: [String]) -> [VaultFind] {
            VaultReading.read(pages: [lines], from: root + path).finds
        }
        func association(_ path: String) -> Bool { VaultReading.isAssociationPaper(root + path) }
        for path in ["Home/HOA/a.pdf", "Home/Maple Glen HOA/a.pdf", "Home/HOA - Maple Glen/a.pdf", "Home/Maple-Glen-HOA/a.pdf",
                     "Home/Maple Glen Association/a.pdf", "Home/Maple Glen Homeowners Association, Inc/a.pdf",
                     "Home/Maple Glen Condo Assn/a.pdf", "Home/Lakeview Condominium Association/a.pdf",
                     "Vehicles/Maple Glen Community Association/Parking/a.pdf"] {
            #expect(association(path), "\(path)")
        }
        for path in ["Vehicles/Insurance/USAA - United Services Automobile Association/a.pdf",
                     "Health/Insurance/Graduate Student Association Plan/a.pdf", "Home/Hoagland Plumbing/a.pdf",
                     "Home/Insurance/a.pdf", "School/Alumni Association/a.pdf",
                     // COA and POA are as often a change of address and a power of attorney.
                     "Home/COA/a.pdf", "Home/Legal/POA/a.pdf"] {
            #expect(!association(path), "\(path)")
        }
        // An insurer named for an association: the household's own policy, under Insurance or not.
        let policy = ["Policy Number: 01234 56 78U 7101"]
        #expect(finds("Vehicles/Insurance/USAA - United Services Automobile Association/2025/ID Card.pdf", policy).count == 1)
        #expect(finds("Vehicles/USAA - United Services Automobile Association/2025/Declarations.pdf", policy).count == 1)
        // A plan bought through a student association: the member's own ID.
        #expect(finds("Health/Insurance/Graduate Student Association Plan/2025/ID Card.pdf", ["Member ID: W123456789"])
            .map(\.value) == ["W123456789"])
    }

    @Test func aWordRunIntoANumberAndTheNextColumnAreNotTheNumbers() {
        // A footer that runs its next word into the number (VD2): the word is left off, in either
        // case, while a code in capitals that ends a number stays its own.
        for (printed, number) in ["4123-45-67-89New Business": "4123-45-67-89", "4123-45-67-89Renewal Page 3": "4123-45-67-89",
                                  "4123-45-67-89non-owned": "4123-45-67-89", "XZB-45-1234ABC": "XZB-45-1234ABC"] {
            #expect(Self.read(["Policy Number: " + printed], at: "Vehicles/NORVO/2025/Declarations.pdf").first?.value == number,
                    "\(printed.suffix(8))")
        }
        // Two letters are not yet a word: they stay, as the number's own.
        #expect(VaultAccountValue.leading("4123-45-67-89ab") == "4123-45-67-89ab")
        #expect(VaultAccountValue.leading("4123-45-67-89abc") == "4123-45-67-89")
        // A number a bill prints alone, and again in a table with the next column's digits after a
        // space: the number alone is the account's.
        let path = "/Users/anna/Documents/Home/Utilities/Airline/2024/bill.pdf"
        let read = VaultReading.read(pages: [["Account Number: 9-1234567890123"],
                                             ["Account Number", "9-1234567890123 4567890123 812.50"]], from: path).finds
        #expect(read.map(\.value) == ["9-1234567890123"])
        // A number printed only in groups is still read whole.
        #expect(VaultReading.read(pages: [["Account Number: 1234567 8901234"]], from: path).finds.map(\.value) == ["1234567 8901234"])
    }

    @Test func aNumberWithASpaceInItIsNotCutShort() {
        // However long its first group: a scan puts a space into a long run, and a plan prints a
        // member's suffix after one.
        for whole in ["123456 789012", "1234567 8901234", "XZB123 456789", "123456789 01"] {
            #expect(Self.read(["Account Number: " + whole], at: "Home/Utilities/Cable/2025/bill.pdf").first?.value == whole,
                    "\(whole.count)")
        }
        // A group in the middle may hold a letter, as an insurer's policy number does: cut at it,
        // the first two groups passed for the whole number. An ordinal is still the next word.
        #expect(Self.read(["Auto policy declarations", "Policy Number: 01234 56 78U 7101 2"],
                          at: "Vehicles/Insurance/2025/Declarations.pdf").first?.value == "01234 56 78U 7101 2")
        #expect(Self.read(["Twin Willow Elementary", "Student ID: 123456 5th 2025"],
                          at: "School/US/Liv/Twin Willow/Report Card 2025.pdf").first?.value == "123456")
        // Four digits and two pairs are a date only when they could be one.
        #expect(Self.read(["Auto policy declarations", "Policy Number: 12 3456-78-90"],
                          at: "Vehicles/Insurance/2025/Declarations.pdf").first?.value == "12 3456-78-90")
        // A VIN is checked by its own check digit, so a space anywhere in it costs nothing.
        for printed in ["1HGCM82633 A004352", "1HGCM 82633A 004352", "1HG CM82633A004352", "1HGCM-82633A-004352"] {
            #expect(Self.read(["VIN: " + printed], at: "Vehicles/Subaru/Accord/Registration/2025.pdf").first?.value
                    == "1HGCM82633A004352", "\(printed.count)")
        }
        #expect(Self.read(["Vehicle Identification Number", "1HGCM82633 A004352"],
                          at: "Vehicles/Subaru/Accord/Registration/2025.pdf").first?.value == "1HGCM82633A004352")
    }

    @Test func aNumberIsSevenGroupsAtMost() {
        // The eighth is left off; a seventh holding a letter is kept, the digits after it are not.
        #expect(VaultAccountValue.leading("1234 5678 9012 3456 7890 1234 5678 9012") == "1234 5678 9012 3456 7890 1234 5678")
        #expect(VaultAccountValue.leading("1 2 3 4 5 6 7A 8") == "1 2 3 4 5 6 7A")
        #expect(VaultAccountValue.leading("1 2 3 4 5 6 7A") == "1 2 3 4 5 6")
        // A last group holding a letter is left off: a plan's name, a rate, a term, a date.
        for (printed, number) in ["1234 5678 A1": "1234 5678", "1234 5678 5G Home": "1234 5678", "1234567890 E1": "1234567890",
                                  "0123456789 30Y": "0123456789", "1234567890 12JAN2025": "1234567890"] {
            #expect(VaultAccountValue.leading(printed) == number, "\(printed.count)")
        }
    }

    @Test func oneOrTwoDigitsBeforeAWordAreASuffixOrTheLastGroupOnlyWhenTheyCannotCountIt() {
        // A prefix of letters is no group, and a lettered group cannot vouch for the digits that
        // vouch for it: the next column's street number still ends these.
        #expect(VaultAccountValue.leading("CA-1234567 12 Main St") == "CA-1234567")
        #expect(VaultAccountValue.leading("1234567890 E1 12 Main St") == "1234567890")
        #expect(VaultAccountValue.leading("1234 56A 78 Due") == "1234")
        #expect(VaultAccountValue.leading("XZB-45-1234 90 Due") == "XZB-45-1234 90")
        // A member's suffix before a name, a last pair of a number already in groups: its own.
        #expect(Self.read(["Account Number: 1234 5678 90 Due 02/01/2025"], at: "Home/Utilities/Cable/2025/bill.pdf")
            .first?.value == "1234 5678 90")
        #expect(Self.read(["Member ID: 123456789 01 ANNA"], at: "Health/Larkfield Dental/2025/Card.pdf").first?.value
                == "123456789 01")
        // A count of what follows, spelled or short, a date's day before its month, a page count,
        // a time, and the next column's street number.
        for printed in ["0123456789 30 Year Fixed", "0123456789 15 yrs", "0123456789 6 MONTH POLICY",
                        "0123456789 12 mos", "0123456789 05 Jan 2025", "0123456789 5 september 2025",
                        "0123456789 30-Day Notice", "0123456789 5/A", "0123456789 1 of 3", "0123456789 01 of 03",
                        "0123456789 10 AM", "0123456789 2 Lines", "0123456789 30 kWh", "0123456789 12 Main St"] {
            #expect(Self.read(["Mortgage statement", "Loan Number: " + printed], at: "Home/Mortgage/Statements/2025/Apr.pdf")
                .first?.value == "0123456789", "\(printed.dropFirst(11))")
        }
    }

    @Test func groupsThatOnlyLookLikeAPhoneNumberAreAnAccount() {
        #expect(Self.read(["Account Number: 123456 7890"], at: "Home/Utilities/Cable/2025/bill.pdf").first?.value
                == "123456 7890")
        #expect(Self.read(["Account Number: 1234567 8901"], at: "Home/Utilities/Cable/2025/bill.pdf").first?.value
                == "1234567 8901")
        // A phone number with its area code set apart is still none.
        for phone in ["510-555-0142", "(510) 555-0142", "(510)555-0142", "510 555 0142", "1-800-555-0142",
                      "1 800 555 0142", "1.800.555.0142"] {
            #expect(VaultReading.accountNumber(phone) == nil, "\(phone)")
        }
    }

    @Test func anotherCharactersDashOrSpaceIsReadAsOne() {
        for (printed, number) in ["1234\u{2013}5678\u{2013}9012": "1234-5678-9012", "1234\u{2011}5678": "1234-5678",
                                  "1234\u{2212}5678": "1234-5678", "1234\u{00A0}5678\u{00A0}9012": "1234 5678 9012",
                                  "1234\u{202F}5678": "1234 5678", "1234\u{2009}5678": "1234 5678"] {
            #expect(Self.read(["Account Number: " + printed], at: "Home/Utilities/Cable/2025/bill.pdf").first?.value
                    == number, "\(printed.unicodeScalars.count)")
        }
        // An em dash parts words: the number ends before it.
        #expect(VaultAccountValue.leading("12345\u{2014}67") == "12345")
        // A no-break space between the label and the number is passed over like any other.
        for printed in ["Account Number:\u{00A0}12345678", "Account Number\u{00A0}: 12345678"] {
            #expect(Self.read([printed], at: "Home/Utilities/Cable/2025/bill.pdf").first?.value == "12345678")
        }
    }

    @Test func aRowsBirthDateIsTheDateAfterItsNumberThoughThatHasAnEnDash() {
        // The number reads with an ASCII dash; the date after it, not the one before, is the birth.
        let page = PrintedPage(["DOB 03/04/1992 Member ID 1234\u{2013}5678 DOB 01/02/1990"])
        let rows = page.values(["member id"], VaultAccountValue.leading)
        #expect(rows.first?.value == "1234-5678")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let born = rows.first.flatMap { VaultReading.birthDate(of: $0, on: page) }
        #expect(born.map { calendar.dateComponents([.year, .month, .day], from: $0) }
                == DateComponents(year: 1990, month: 1, day: 2))
    }

    @Test func aPhoneAloneOnALineIsNoBareNumberThoughAScanDroppedItsDash() {
        let header = ["Statement date 01/05/2026", "510555 0142", "Page 1 of 3"]
        #expect(VaultReading.bareAccountNumbers(on: PrintedPage(header),
                                                from: "/Users/anna/Documents/Home/Utilities/Q-Mobile/2026/Jan.pdf").isEmpty)
    }

    @Test func aPrefixOfLettersIsFourAtMostAndDashed() {
        #expect(VaultAccountValue.leading("ABCD-12") == "ABCD-12")
        #expect(VaultAccountValue.leading("ABCDE-12") == nil)
        #expect(VaultAccountValue.leading("Due 12345") == nil)
    }

    @Test func theReadersLettersAreTheCaseBlindPatternsOnes() {
        // ſ and K (Kelvin) count as letters, so a run holding one goes on; ſ folds to s, so "5ſt" is
        // an ordinal.
        #expect(VaultAccountValue.leading("12\u{17F}4 5678") == "12\u{17F}4 5678")
        #expect(VaultAccountValue.leading("12\u{212A}4 5678") == "12\u{212A}4 5678")
        #expect(VaultAccountValue.leading("123456 5\u{17F}t 2025") == "123456")
        #expect(VaultAccountValue.leading("12é4 5678") == "12")
    }

    /// GC7: a loan number an insurer's paper prints for a lienholder, a loss payee or a mortgagee
    /// is that party's, wherever the paper is filed: titled with the name printed beside the
    /// label, else with no issuer. A loan on the lender's own statement keeps its lender, and an
    /// Insurance folder's cover still names no one. Every name and number is made up.
    @Test func aLienholdersLoanNumberIsTheLienholders() throws {
        let root = "/Users/anna/Documents/"
        func loan(_ path: String, _ pages: [String]...) -> VaultFind? {
            VaultReading.read(pages: pages, from: root + path).finds.first { $0.facts.form == "Loan number" }
        }
        let dec = "Vehicles/NORVO/2025/Declarations.pdf"
        let named = try #require(loan(dec, ["NORVO", "Lienholder: Lakeside Credit Union", "Loan Number: 7712345678"]))
        #expect(named.title == "Lakeside Credit Union · Loan number")
        #expect(named.facts.details.contains { $0.label == "Issued by" && $0.value == .text("Lakeside Credit Union") })
        // Each label, the name on the number's own line, and what a policy adds after the name.
        for lines in [["NORVO", "Loss Payee: Lakeside Credit Union", "Loan Number: 7712345678"],
                      ["NORVO", "Mortgagee: Lakeside Credit Union ISAOA/ATIMA", "Loan #: 7712345678"],
                      ["NORVO", "Lien Holder Name: Lakeside Credit Union  Loan Number: 7712345678"],
                      ["NORVO", "Loan Number: 7712345678  Additional Interest: Lakeside Credit Union"]] {
            #expect(loan(dec, lines)?.title == "Lakeside Credit Union · Loan number", "\(lines)")
        }
        // The label with no name beside it: the loan is the lienholder's, named for no one.
        #expect(loan(dec, ["NORVO", "Lienholder", "Loan Number: 7712345678"])?.title == "Loan number")
        #expect(loan(dec, ["NORVO", "Lienholder Loan Number: 7712345678"])?.title == "Loan number")
        // A heading, or a field left empty, names no one.
        for lines in [["NORVO", "Lienholder Information", "Loan Number: 7712345678"],
                      ["NORVO", "Additional Interest Details", "Loan Number: 7712345678"],
                      ["NORVO", "Mortgagee: None", "Loan Number: 7712345678"],
                      ["NORVO", "Loss Payee: N/A", "Loan Number: 7712345678"]] {
            #expect(loan(dec, lines)?.title == "Loan number", "\(lines)")
        }
        // A lienholder's label further up the page says nothing of this number.
        #expect(loan(dec, ["NORVO", "Lienholder: Lakeside Credit Union", "Vehicle: 2021 Subaru Outback", "Garaging ZIP 95999",
                           "Loan Number: 7712345678"])?.title == "NORVO · Loan number")
        // Under an Insurance folder too.
        #expect(loan("Home/Insurance/2025/Marten Declarations.pdf", ["Marten Insurance Services",
                     "Mortgagee: Lakeside Credit Union", "Loan Number: 512345678"])?.title == "Lakeside Credit Union · Loan number")
        // The lender's own statement keeps its lender.
        let statement = try #require(loan("Home/Mortgage/2025/Wrenfield Home Mortgage - Apr 2025.pdf",
                                          ["WRENFIELD HOME MORTGAGE CORP.", "Loan Number: 512345678"]))
        #expect(statement.title.hasPrefix("Wrenfield Home Mortgage"))
        // The VT53 cover filed under Insurance: still no issuer; with the lienholder printed on its
        // page beside the loan number, the lienholder's.
        let cover = VaultReading.read(pages: [["Marten Insurance Services", "Account Number: 512345678"],
                                              ["Loan Number: 512345678"]],
                                      from: root + "Home/Insurance/Marten/2025/Evidence of Insurance.pdf").finds
        #expect(cover.map(\.title) == ["Loan number"])
        let lent = VaultReading.read(pages: [["Marten Insurance Services", "Account Number: 512345678"],
                                             ["Mortgagee: Lakeside Credit Union", "Loan Number: 512345678"]],
                                     from: root + "Home/Insurance/Marten/2025/Evidence of Insurance.pdf").finds
        #expect(lent.map(\.title) == ["Lakeside Credit Union · Loan number"])
        #expect(lent.first?.category == .loans)
    }
}

/// Read Documents carries on when the panel closes, and lets the numbers go when it ends.
@MainActor
@Suite struct VaultBackgroundReadTests {
    typealias Rig = VaultModelTests.Rig

    /// A read that closes the panel as it opens its first file, or as it walks the folders.
    struct ClosingDocuments: VaultDocumentReading {
        let pages: [String: [String]]
        let opened = VaultFakeDocuments.OpenedFiles()
        let onFirst: @MainActor @Sendable () async -> Void
        var onWalk: @MainActor @Sendable () async -> Void = {}
        func files() async -> [URL] {
            await onWalk()
            return pages.keys.sorted().map { URL(fileURLWithPath: $0) }
        }
        func pages(in file: URL) async -> [[String]] {
            if opened.all.isEmpty { await onFirst() }
            opened.add(file.path)
            return pages[file.path].map { [$0] } ?? []
        }
        func stamp(of file: URL) -> String? { "1" }
    }

    @Test func aReadGoesOnWithThePanelClosedAndItsNumbersGoWhenItEnds() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        try rig.seed([VaultModelTests.passport])
        let model = rig.model()
        await model.opened()
        let front = VaultFixtures.front(expiring: "05/16/2030")
        let other = ["California USA DRIVER LICENSE", "DL D7654321", "LN ERIKSSON", "FN ERIK", "EXP 01/02/2031"]
        let documents = ClosingDocuments(pages: ["/r/a.pdf": front, "/r/b.pdf": other], onFirst: { model.closed() })
        await model.readDocuments(with: documents)
        #expect(documents.opened.all == ["/r/a.pdf", "/r/b.pdf"], "closing the panel stopped the read")
        #expect(model.entries.isEmpty && model.finds.isEmpty, "a closed, locked Vault held its numbers after the read")
        // What it read was sealed: the next open has both waiting.
        await model.opened()
        #expect(Set(model.finds.map(\.value)) == ["D1234567", "D7654321"])
    }

    @Test func reopenedAndStillLockedTheReadEndsWithNothingHeldAndWhatItReadSealed() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        try rig.seed([VaultModelTests.passport])
        let model = rig.model()
        await model.opened()
        let documents = ClosingDocuments(pages: ["/r/a.pdf": VaultFixtures.front(expiring: "05/16/2030"),
                                                 "/r/b.pdf": VaultFixtures.licensePage],
                                         onFirst: { model.closed(); rig.auth.answer = .cancelled; await model.opened() })
        await model.readDocuments(with: documents)
        // Reopened, and the proof was cancelled: the panel shows only its lock, so the read ends
        // with nothing held, as it would have with the panel closed. What it read is sealed.
        #expect(model.isSealedShut)
        #expect(model.entries.isEmpty && model.finds.isEmpty, "a locked panel held its IDs after the read")
        rig.auth.answer = .allowed
        #expect(await model.unlock())
        #expect(!model.entries.isEmpty && !model.finds.isEmpty, "one proof later, the saved ID and what was read are there")
    }

    @Test func theMacLockingStopsTheRead() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        try rig.seed([VaultModelTests.passport])
        let model = rig.model()
        await model.opened()
        // Locked, then opened again before the read noticed: it still stops, reads nothing more,
        // and adds nothing from the page it had in hand.
        let documents = ClosingDocuments(pages: ["/r/a.pdf": VaultFixtures.front(expiring: "05/16/2030"),
                                                 "/r/b.pdf": VaultFixtures.licensePage],
                                         onFirst: { model.systemLocked(); await model.opened() })
        model.startReading(with: documents)
        let task = try #require(model.readingTask)
        await task.value
        #expect(documents.opened.all == ["/r/a.pdf"], "the read went on after the Mac locked")
        #expect(model.finds.isEmpty, "a stopped read added what it read after the lock")
    }

    @Test func aReadStoppedAsTheVaultClosesLetsTheNumbersGo() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        try rig.seed([VaultModelTests.passport])
        let model = rig.model()
        await model.opened()
        // The Mac locks; the Vault is opened again, not unlocked, and closed while the stopped
        // read is still winding down.
        let documents = ClosingDocuments(pages: ["/r/a.pdf": VaultFixtures.front(expiring: "05/16/2030")], onFirst: {
            model.systemLocked()
            rig.auth.answer = .cancelled
            await model.opened()
            model.closed()
        })
        model.startReading(with: documents)
        let task = try #require(model.readingTask)
        await task.value
        #expect(model.entries.isEmpty && model.finds.isEmpty, "a closed, locked Vault held its numbers")
    }

    @Test func aLockDuringTheWalkKeepsWhatWasReadBefore() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let model = rig.model()
        await model.opened()
        await model.readDocuments(with: ClosingDocuments(pages: ["/r/a.pdf": VaultFixtures.licensePage], onFirst: {}))
        #expect(model.finds.count == 1)
        // The next read: the Mac locks while it walks the folders, and the walk finds nothing.
        var walking = ClosingDocuments(pages: [:], onFirst: {})
        walking.onWalk = { model.systemLocked() }
        await model.readDocuments(with: walking)
        await model.opened()
        #expect(model.finds.count == 1, "the stopped read sealed an empty Vault over what was read")
    }

    @Test func aReadStoppedBeforeItBeganLoadsNothing() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        try rig.seed([VaultModelTests.passport])
        let model = rig.model()
        await model.opened()
        let documents = ClosingDocuments(pages: ["/r/a.pdf": VaultFixtures.licensePage], onFirst: {})
        model.startReading(with: documents)
        let task = try #require(model.readingTask)
        model.systemLocked()
        await task.value
        #expect(model.entries.isEmpty, "the stopped read loaded the numbers back")
        #expect(documents.opened.all.isEmpty)
    }
}

/// The lock counts idle time only: any use of the panel starts it again.
@MainActor
@Suite struct VaultIdleLockTests {
    typealias Rig = VaultModelTests.Rig

    @Test func usingThePanelKeepsItOpenAndLeavingItAloneLocksIt() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        try rig.seed([VaultModelTests.passport])
        let model = rig.model()
        await model.opened()
        #expect(model.isOpen)
        #expect(VaultLockSettings(defaults: rig.defaults).relock == .afterOneMinute, "one idle minute is the default")
        // Five minutes of use, a pointer moving or a click every 40 seconds.
        for _ in 0..<8 {
            rig.clock.advance(40)
            model.panelActivity()
            model.tick()
            #expect(model.isOpen, "it locked while in use")
        }
        rig.clock.advance(61)
        model.tick()
        #expect(!model.isOpen, "left alone a minute, it locks")
    }

    @Test func activityNeverKeepsAShownNumberUpUnderEveryNumber() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        rig.defaults.set(VaultLockSettings.Ask.everyNumber.rawValue, forKey: VaultLockSettings.askKey)
        try rig.seed([VaultModelTests.passport])
        let model = rig.model()
        await model.opened()
        #expect(await model.show(VaultModelTests.passport.id))
        rig.clock.advance(20); model.panelActivity()
        rig.clock.advance(15); model.tick()
        #expect(!model.canShow(VaultModelTests.passport), "a number's thirty seconds are its own")
    }
}

@MainActor
@Suite struct VaultAccountModelTests {
    typealias Rig = VaultModelTests.Rig

    /// Pages by path, as a planned read opens them.
    struct PlannedDocuments: VaultDocumentReading {
        let pages: [String: [String]]
        let opened = VaultFakeDocuments.OpenedFiles()
        func files() async -> [URL] { pages.keys.sorted().map { URL(fileURLWithPath: $0) } }
        func pages(in file: URL) async -> [[String]] {
            opened.add(file.path)
            return pages[file.path].map { [$0] } ?? []
        }
        func stamp(of file: URL) -> String? { "1" }
        func modified(of file: URL) -> Date? { nil }
        var followsReadPlan: Bool { true }
    }

    static let root = "/Users/anna/Documents"

    @Test func anAccountIsReadNoFurtherOnceTwoYearsAgree() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let model = rig.model()
        await model.opened()
        let bill = ["Account Number: 1234 5678 9012"]
        let lvmud = Self.root + "/Home/Utilities/LVMUD"
        let documents = PlannedDocuments(pages: [lvmud + "/2026/a.pdf": bill, lvmud + "/2025/a.pdf": bill,
                                                 lvmud + "/2024/a.pdf": bill, lvmud + "/2023/a.pdf": bill])
        await model.readDocuments(with: documents)
        #expect(documents.opened.all == [lvmud + "/2026/a.pdf", lvmud + "/2025/a.pdf"], "older years were opened")
        let row = try #require(model.rows.first)
        #expect(row.isHousehold, "a utility read with no person is the household's")
        // A number that changed: the older years are read until two agree again.
        let moved = PlannedDocuments(pages: [lvmud + "/2026/a.pdf": ["Account Number: 9999 8888 7777"],
                                             lvmud + "/2025/a.pdf": bill, lvmud + "/2024/a.pdf": bill,
                                             lvmud + "/2023/a.pdf": bill])
        await model.readDocuments(with: moved, again: true)
        #expect(moved.opened.all == [lvmud + "/2026/a.pdf", lvmud + "/2025/a.pdf", lvmud + "/2024/a.pdf"])
    }

    @Test func aNumberPrintedWithoutALabelCountsWhenTwoYearsPrintIt() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let model = rig.model()
        await model.opened()
        let phone = Self.root + "/Home/Utilities/Q-Mobile"
        // The header as a phone bill prints it: date, account number, page. The invoice number changes.
        func bill(_ invoice: String) -> [String] { ["Jan 15, 2026", "123456789", "1 of 3", "Invoice", invoice] }
        let documents = PlannedDocuments(pages: [phone + "/2026/Jan.pdf": bill("700000001"), phone + "/2025/Jan.pdf": bill("700000002"),
                                                 phone + "/2024/Jan.pdf": bill("700000003")])
        await model.readDocuments(with: documents)
        #expect(model.finds.map(\.value) == ["123456789"], "only the number both years print")
        #expect(model.finds.first?.facts.sources.count == 2)
        #expect(documents.opened.all.count == 2, "settled once two years agreed")
        #expect(model.lastReading?.newNumbers == 1, "counted in the read's summary")
    }

    @Test func twoUnlabelledNumbersBothYearsPrintAreNeitherTaken() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let model = rig.model()
        await model.opened()
        let phone = Self.root + "/Home/Utilities/Q-Mobile"
        let bill = ["Jan 15, 2026", "123456789", "1 of 3", "Fax", "5551234567890"]
        await model.readDocuments(with: PlannedDocuments(pages: [phone + "/2026/Jan.pdf": bill, phone + "/2025/Jan.pdf": bill]))
        #expect(model.finds.isEmpty, "two candidates: neither is guessed at")
    }

    @Test func areasAreTheFolderJustBelowTheReadFolder() {
        let root = Self.root
        #expect(VaultReadPlan.area(of: root + "/Home/Utilities/LVMUD/a.pdf", under: [root]) == .accounts)
        #expect(VaultReadPlan.area(of: root + "/Claude/Projects/Home/HOA/a.pdf", under: [root]) == .elsewhere)
        #expect(VaultReadPlan.area(of: root + "/Family/Home/a.pdf", under: [root]) == .elsewhere)
        #expect(VaultReadPlan.area(of: root + "/Immigration/Passport/a.pdf", under: [root]) == .identity)
    }

    @Test func aPaperWithNoNameIsWhoeversFolderItIsIn() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let model = rig.model()
        // "Anna" is also the Mac's home folder: never what makes a paper hers.
        model.people = [Person(id: "anna", displayName: "Anna"), Person(id: "liv", displayName: "Liv")]
        await model.opened()
        await model.readDocuments(with: PlannedDocuments(pages: [
            Self.root + "/School/US/Liv/Twin Willow/Student ID.pdf": ["Student ID: 2045871"],
            Self.root + "/Health/Vision/ID Cards/card.pdf": ["Member ID: VSP99887766"],
        ]))
        let rows = model.rows
        #expect(rows.first { $0.value == "2045871" }?.personID == "liv")
        #expect(rows.first { $0.value == "VSP99887766" }?.personID == nil, "no person's folder above it but the Mac's own")
    }

    /// A dependent's card that prints only the subscriber's number: a newer card under the saved
    /// number, but another person's, never speaks for it. It is listed as naming it.
    @Test func aDependentsCardPrintingTheSubscribersIDLeavesTheSavedIDAlone() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let model = rig.model()
        model.people = [Person(id: "anna", displayName: "Anna Eriksson"), Person(id: "liv", displayName: "Liv Eriksson")]
        await model.opened()
        let dental = Self.root + "/Health/Dental/ID Cards"
        let anna = dental + "/2024/Anna card.pdf", liv = dental + "/2025/Liv card.pdf"
        let annaCard = ["Larkfield Dental", "Member Name: ANNA ERIKSSON", "Member ID: XZB123456789"]
        let livCard = ["Larkfield Dental", "Member Name: LIV ERIKSSON", "Subscriber ID: XZB123456789"]
        await model.readDocuments(with: PlannedDocuments(pages: [anna: annaCard]))
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        let saved = try #require(model.confirm(find.id, as: model.prepared(VaultModel.Draft(find), for: find.id)))
        let before = try #require(model.rows.first { $0.id == saved })
        #expect(before.personID == "anna" && before.facts?.holder == "Anna Eriksson")

        await model.readDocuments(with: PlannedDocuments(pages: [anna: annaCard, liv: livCard]), again: true)
        let row = try #require(model.rows.first { $0.id == saved })
        #expect(row.facts?.holder == "Anna Eriksson" && row.personID == "anna", "Liv's card does not rename Anna's ID")
        #expect(row.facts?.dated == before.facts?.dated, "nor give it Liv's card's date")
        #expect(row.facts?.primary?.path == anna)
        #expect(row.facts?.sources.first { $0.path == liv }?.rank == VaultReading.Rank.mention,
                "Liv's card is listed as naming it, not as its source")
        #expect(model.finds.allSatisfy { $0.value != "XZB123456789" }, "nor offered again as a new ID")
    }

    static let dental = root + "/Health/Dental/ID Cards"
    static let annaCard = dental + "/2024/Anna card.pdf", livCard = dental + "/2025/Liv card.pdf"

    func family(_ rig: Rig) async -> VaultModel {
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let model = rig.model()
        model.people = [Person(id: "anna", displayName: "Anna Eriksson"), Person(id: "liv", displayName: "Liv Eriksson")]
        await model.opened()
        return model
    }

    /// Both cards read before either is confirmed: the card printing the number as its member's
    /// own says whose it is, and stays so once confirmed.
    @Test func aWaitingIDIsTheMemberIDCardsPersonsAndStaysSoOnceConfirmed() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let model = await family(rig)
        await model.readDocuments(with: PlannedDocuments(pages: [
            Self.annaCard: ["Larkfield Dental", "Member Name: ANNA ERIKSSON", "Member ID: XZB123456789"],
            Self.livCard: ["Larkfield Dental", "Member Name: LIV ERIKSSON", "Subscriber ID: XZB123456789"],
        ]))
        #expect(model.finds.filter { $0.value == "XZB123456789" }.count == 1)
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        #expect(find.holder == "Anna Eriksson" && find.facts.dated == VaultReadingTests.day(2024, 1, 1))
        #expect(find.facts.primary?.path == Self.annaCard)
        #expect(find.facts.sources.first { $0.path == Self.livCard }?.rank == VaultReading.Rank.mention)
        let waiting = try #require(model.rows.first { $0.id == find.id })
        #expect(waiting.personID == "anna")
        // Liv's card says whose it is; Anna's own says nothing more.
        #expect(model.otherHolder(of: Self.livCard, for: waiting) == "Liv Eriksson")
        #expect(model.otherHolder(of: Self.annaCard, for: waiting) == nil)

        let saved = try #require(model.confirm(find.id, as: model.prepared(VaultModel.Draft(find), for: find.id)))
        let row = try #require(model.rows.first { $0.id == saved })
        #expect(row.facts?.holder == "Anna Eriksson" && row.personID == "anna")
        #expect(row.facts?.primary?.path == Self.annaCard && row.facts?.dated == VaultReadingTests.day(2024, 1, 1),
                "Liv's newer card, a copy since before Confirm, does not speak for it after")
        #expect(model.otherHolder(of: Self.livCard, for: row) == "Liv Eriksson", "and says whose card it is")
    }

    /// The dependent added to People while the Vault is open: the waiting ID is worked out again at
    /// once, so the member's own card speaks for it, not the dependent's newer one (the 2026-11-23
    /// review). It waited for the next relock, and a confirm meanwhile kept the wrong person.
    @Test func aWaitingIDIsSplitAgainWhenPeopleChange() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let model = rig.model()
        model.people = [Person(id: "anna", displayName: "Anna Eriksson")]
        await model.opened()
        await model.readDocuments(with: PlannedDocuments(pages: [
            Self.annaCard: ["Larkfield Dental", "Member Name: ANNA ERIKSSON", "Member ID: XZB123456789"],
            Self.livCard: ["Larkfield Dental", "Member Name: LIV ERIKSSON", "Subscriber ID: XZB123456789"],
        ]))
        let before = try #require(model.finds.first { $0.value == "XZB123456789" })
        #expect(before.facts.primary?.path == Self.livCard, "with Liv not in People, her newer card spoke")
        model.people = [Person(id: "anna", displayName: "Anna Eriksson"), Person(id: "liv", displayName: "Liv Eriksson")]
        let after = try #require(model.finds.first { $0.id == before.id })
        #expect(after.holder == "Anna Eriksson" && after.facts.primary?.path == Self.annaCard)
        #expect(after.facts.sources.first { $0.path == Self.livCard }?.rank == VaultReading.Rank.mention)
        #expect(model.rows.first { $0.id == before.id }?.personID == "anna")
    }

    /// Confirmed as Liv's after Add to People re-split it under the editor: the saved ID is worked
    /// out for the person chosen, so its name, person and documents agree (the 2026-11-23 review).
    @Test func aConfirmForAPersonAddedMeanwhileSavesThatPersonsReading() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        VaultReadFolders.add(Self.root, in: rig.defaults)
        let model = rig.model()
        model.people = [Person(id: "anna", displayName: "Anna Eriksson")]
        await model.opened()
        await model.readDocuments(with: PlannedDocuments(pages: [
            Self.annaCard: ["Larkfield Dental", "Member Name: ANNA ERIKSSON", "Member ID: XZB123456789"],
            Self.livCard: ["Larkfield Dental", "Member Name: LIV ERIKSSON", "Subscriber ID: XZB123456789"],
        ]))
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        var draft = model.prepared(VaultModel.Draft(find, people: model.people), for: find.id)
        // The editor's Add to People, then its choice of her.
        model.people = [Person(id: "anna", displayName: "Anna Eriksson"), Person(id: "liv", displayName: "Liv Eriksson")]
        draft.personID = "liv"
        let saved = try #require(model.confirm(find.id, as: draft))
        let row = try #require(model.rows.first { $0.id == saved })
        #expect(row.personID == "liv")
        #expect(row.facts?.holder == "Liv Eriksson", "named for one person, assigned to another")
        #expect(row.facts?.primary?.path == Self.livCard)
        // As stored, not only as drawn: the row is worked out again from the copies.
        let entry = try #require(model.entries.first { $0.id == saved })
        #expect(entry.facts?.holder == "Liv Eriksson" && entry.facts?.primary?.path == Self.livCard)
    }

    /// Both cards print the number as the subscriber's: whose it is cannot be told, so it shows
    /// no one's name until the person is chosen, and then that person's card speaks.
    @Test func aWaitingIDWhoseCardsCannotTellShowsNoNameUntilChosen() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let model = await family(rig)
        await model.readDocuments(with: PlannedDocuments(pages: [
            Self.annaCard: ["Larkfield Dental", "Member Name: ANNA ERIKSSON", "Subscriber ID: XZB123456789"],
            Self.livCard: ["Larkfield Dental", "Member Name: LIV ERIKSSON", "Subscriber ID: XZB123456789"],
        ]))
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        #expect(find.holder == nil && find.note.isEmpty, "neither Anna's nor Liv's name")
        let unknown = try #require(model.rows.first { $0.id == find.id })
        #expect(unknown.personID == nil)
        #expect(model.otherHolder(of: Self.livCard, for: unknown) == nil, "nobody's card is another's until it is told whose")
        #expect(find.facts.sources.map(\.path).sorted() == [Self.annaCard, Self.livCard])

        model.assign(find.id, to: .person("anna"))
        let chosen = try #require(model.finds.first { $0.id == find.id })
        #expect(chosen.holder == "Anna Eriksson" && chosen.facts.primary?.path == Self.annaCard)
        #expect(chosen.facts.sources.first { $0.path == Self.livCard }?.rank == VaultReading.Rank.mention)
    }

    /// One person's two cards under one number: the newer still speaks, as a renewal does.
    @Test func onePersonsNewerCardStillSpeaks() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let model = await family(rig)
        await model.readDocuments(with: PlannedDocuments(pages: [
            Self.annaCard: ["Larkfield Dental", "Member Name: ANNA ERIKSSON", "Member ID: XZB123456789"],
            Self.dental + "/2025/Anna card.pdf": ["Larkfield Dental", "Member Name: ANNA ERIKSSON", "Subscriber ID: XZB123456789"],
        ]))
        let find = try #require(model.finds.first { $0.value == "XZB123456789" })
        #expect(find.facts.primary?.path == Self.dental + "/2025/Anna card.pdf" && find.holder == "Anna Eriksson")
    }
}
