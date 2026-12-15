import Foundation

/// Account numbers from a household's papers under Health, Home, Vehicles and School: a plan's
/// member ID, a utility's account number, a loan, a policy, a student ID. One reader for all of
/// them, by the labels such papers print beside the number (``PrintedPage``). Who issued it comes
/// from a folder named for the issuer, else from the paper's file name when the paper prints that
/// name too, else from a company's line at the top of the paper, else from the folder of its kind
/// (``accountIssuer(_:page:under:people:issuers:)``).
///
/// Read only for a file in one of those areas (``VaultReadPlan/area(of:)``): elsewhere an
/// "Account Number" is a bank's on a petition, or an employer's on a tax form.
extension VaultReading {

    /// The cards account numbers go on: what ``VaultModel`` weighs when it stops reading an
    /// account whose years agree.
    static let accountCategories: Set<VaultCategory> = Set(VaultKinds.changeable)

    /// What a number is called, with the labels papers print for it, the most telling first.
    struct AccountKind {
        let name: String
        let labels: [String]
        /// Labels read only on a school's paper, after `labels`, and never on a page naming UIDAI:
        /// elsewhere "Enrollment No" is a plan's, and on an Aadhaar letter it is UIDAI's (VT91).
        var schoolLabels: [String] = []
    }

    static let accountKinds: [AccountKind] = [
        // A plan's number for its member: Larkfield Dental's enrollee, Corvane's health record number.
        AccountKind(name: "Member ID", labels: ["member id", "member number", "member no", "member #",
                                                "subscriber id", "subscriber number", "subscriber no", "enrollee id",
                                                "patient id", "health record number", "health record no",
                                                "medical record number", "medical record no", "mrn"]),
        AccountKind(name: "Policy number", labels: ["policy number", "policy no", "policy #"]),
        AccountKind(name: "Loan number", labels: ["loan number", "loan no", "loan #"]),
        // An Indian school's or university's "Enrolment No", fourteen or sixteen digits as often as not.
        AccountKind(name: "Student ID", labels: ["student id", "student number", "student no", "student #"],
                    schoolLabels: ["enrolment no", "enrolment number", "enrollment no", "enrollment number"]),
        AccountKind(name: "VIN", labels: ["vehicle identification number", "vehicle id number", "vin"]),
        AccountKind(name: "Account number", labels: ["account number", "account no", "account #", "acct no", "acct. no",
                                                     "acct #", "acct number", "a/c no", "customer number", "customer no",
                                                     "cust. no", "cust no", "cust #", "customer id", "service account",
                                                     "account id"]),
    ]

    /// What stands beside a VIN's label, spaces and all: ``vin(_:)`` keeps its first seventeen
    /// letters and digits only when their check digit agrees, so nothing here needs to be strict.
    /// Any other number beside its label is ``VaultAccountValue``'s.
    private static let vinPattern = try! NSRegularExpression(pattern: #"[A-Z0-9]+(?:[ -][A-Z0-9]+){0,6}"#,
                                                             options: [.caseInsensitive])
    /// What may stand between a label and its number: not `*`, so a mask's "****1234" is seen as
    /// masked and never read as "1234".
    private static let beforeNumber = PrintedPage.separators.subtracting(["*"])
    private static let groupLabels = ["group number", "group no", "group #", "group id"]
    /// Labels that name the person and nothing else: a bare "Member" or "Name" also heads "Member
    /// Services" and "Plan Name".
    private static let holderLabels = ["member name", "subscriber name", "student name", "patient name",
                                       "insured name", "name of insured", "account holder", "customer name"]
    private static let holderValue = try! NSRegularExpression(pattern: #"[A-Za-z][A-Za-z .'-]*[A-Za-z]"#)

    /// The account numbers a page prints, each once: the main one beside its kind's label, with a
    /// plan's group number as a detail. Not a number shown only by its ending ("XXXX-1234",
    /// "****1234"), nor a date or a phone number read beside a label. `roots` are the read folders
    /// (``VaultReadPlan/area(of:under:)``); `people` keeps a person's folder from being taken for
    /// who issued the account.
    static func accountNumbers(on page: PrintedPage, from path: String, under roots: [String] = [],
                               people: [Person] = [], issuers: VaultIssuers = VaultIssuers()) -> [VaultFind] {
        guard VaultReadPlan.area(of: path, under: roots) == .accounts else { return [] }
        // An association's own cover, filed under its Coverage or Insurance: every number on it,
        // its policy and its account with the insurer, is the association's (VD7). Its folder must
        // name an owners' association: "United Services Automobile Association" is an insurer.
        if isAssociationCover(path, under: roots) { return [] }
        let association = isAssociationPaper(path, under: roots)
        var out: [VaultFind] = []
        var seen = Set<String>()
        let facts = AccountPageFacts(page: page, path: path, roots: roots, people: people, issuers: issuers)
        let school = isSchoolPaper(path, under: roots) && !namesUIDAI(page)
        for kind in accountKinds {
            let isVINKind = kind.name == "VIN"
            // The first label with a number, and which label that was.
            let reader = isVINKind ? PrintedPage.reader(vinPattern) : VaultAccountValue.leading
            var rows: [PrintedPage.Hit] = []
            var label = ""
            // Not ours (VD7): a policy number on an association's paper is the association's own
            // cover (its master or D&O policy), and a "Master Policy Number" is the group plan's,
            // shared by everyone it covers.
            let isPolicy = kind.name == "Policy number"
            if isPolicy && association { continue }
            var notOurs: ((String, Range<String.Index>) -> Bool)?
            if isPolicy { notOurs = { line, label in afterMaster(line, label) } }
            for each in kind.labels + (school ? kind.schoolLabels : []) {
                // Each place the label is printed on its own: the member's "Policy #" after a
                // "Master Policy Number" on one line, or in the next column of one header row,
                // is still read (the VD7 review).
                rows = page.values([each], reader, skipping: beforeNumber,
                                   keeping: { isVINKind ? vin($0) : accountNumber($0) },
                                   excluding: notOurs)
                if !rows.isEmpty { label = each; break }
            }
            guard !rows.isEmpty else { continue }
            // A family's card prints a row for each person, each with its own birth date: every
            // row is read, and the date says whose it is (``VaultReadFacts/personKey``). Rows
            // without one are the same number printed again, or another's: only the first counts.
            let born = rows.map { birthDate(of: $0, on: page) }
            let read = rows.count > 1 && born.allSatisfy { $0 != nil } ? Array(zip(rows, born)) : [(rows[0], born[0])]
            for (row, born) in read where seen.insert(normalized(row.value)).inserted {
                out.append(accountFind(row.value, kind: kind.name, facts: facts, born: born,
                                       subscriberLabel: label.hasPrefix("subscriber"), row: row))
            }
        }
        // The group number is the plan's, shared by everyone on it: a detail of the member's, never
        // a number of its own.
        let group = facts.group.map(normalized)
        return out.filter { normalized($0.value) != group }
    }

    /// Whether the word just before a label is "Master": a group plan's "Master Policy Number".
    private static func afterMaster(_ line: String, _ label: Range<String.Index>) -> Bool {
        line[..<label.lowerBound].lowercased().split(whereSeparator: { !$0.isLetter }).last == "master"
    }

    private static func groupNumber(on page: PrintedPage) -> String? {
        page.value(preferring: groupLabels, VaultAccountValue.leading, skipping: beforeNumber, keeping: accountNumber)
    }

    /// A printed number, if it is one: four digits at least, not masked, not a date, a phone
    /// number or a ZIP code.
    static func accountNumber(_ printed: String) -> String? {
        let value = printed.trimmingCharacters(in: .whitespaces)
        let digits = value.filter(\.isNumber).count
        guard digits >= 4, (5...25).contains(normalized(value).count) else { return nil }
        let upper = value.uppercased()
        guard !upper.contains("XXX"), !upper.contains("*"), !upper.contains("•") else { return nil }
        // A shorter mask before the digits shown: "XX1234", "X-1234". A prefix of letters is not
        // one ("XZB-45-1234"), and a number shows six digits at most past its mask.
        guard upper.range(of: #"^X+[ .-]?[0-9]{1,6}$"#, options: .regularExpression) == nil else { return nil }
        // A date read beside the label ("Account opened 01-02-2020"), either way round.
        if [DateOrder.monthFirst, .dayFirst].contains(where: { PrintedPage.leadingDate(value, order: $0) != nil }) {
            return nil
        }
        // A phone number, toll-free or not, its area code set apart ("510-555-0142", "(510)
        // 555-0142", "1 800 555 0142"; never "123456 7890"); a ZIP+4.
        if value.range(of: #"^(?:1[ .-]?)?(?:\([0-9]{3}\) ?|[0-9]{3}[ .-])[0-9]{3}[ .-][0-9]{4}$"#,
                       options: .regularExpression) != nil
            || value.range(of: #"^[0-9]{5}[ -][0-9]{4}$"#, options: .regularExpression) != nil {
            return nil
        }
        return value
    }

    /// A VIN beside its label, even with more printed after it on the line ("1HGCM82633A004352
    /// 2019 SUBARU" on a registration): its first seventeen letters and digits, when they check.
    static func vin(_ printed: String) -> String? {
        let letters = normalized(printed)
        guard letters.count >= 17 else { return nil }
        let candidate = String(letters.prefix(17))
        return isVIN(candidate) ? candidate : nil
    }

    /// A vehicle identification number, as North America writes it: seventeen letters and digits,
    /// never I, O or Q, its ninth a check digit over the rest. A scan's misread letter fails it.
    static func isVIN(_ value: String) -> Bool {
        let vin = Array(normalized(value))
        guard vin.count == 17, !vin.contains(where: { "IOQ".contains($0) }) else { return false }
        let letters: [Character: Int] = ["A": 1, "B": 2, "C": 3, "D": 4, "E": 5, "F": 6, "G": 7, "H": 8, "J": 1,
                                         "K": 2, "L": 3, "M": 4, "N": 5, "P": 7, "R": 9, "S": 2, "T": 3, "U": 4,
                                         "V": 5, "W": 6, "X": 7, "Y": 8, "Z": 9]
        let weights = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2]
        var sum = 0
        for (index, character) in vin.enumerated() {
            guard let worth = character.wholeNumberValue ?? letters[character] else { return false }
            sum += worth * weights[index]
        }
        let check = sum % 11
        return vin[8] == (check == 10 ? "X" : Character(String(check)))
    }

    private static let bareLine = try! NSRegularExpression(pattern: #"^[A-Z0-9](?:[A-Z0-9]|[ -](?=[A-Z0-9])){4,22}$"#,
                                                           options: [.caseInsensitive])

    /// Numbers standing alone on a line of an account's paper, with no label beside them: a phone
    /// bill's account number in its header, between the date and the page count. Candidates only:
    /// ``VaultModel`` keeps one when two years of the same account print it, which an invoice
    /// number, changing every bill, never does. Six digits at least; never a date, a phone number,
    /// an amount or a ZIP code.
    ///
    /// Only for a utility's, a phone's or a loan's statements, which print an account number alone
    /// in their header; a registration or a policy repeats other numbers year to year.
    static func bareAccountNumbers(on page: PrintedPage, from path: String, under roots: [String] = []) -> Set<String> {
        guard VaultReadPlan.area(of: path, under: roots) == .accounts,
              [.utilities, .loans].contains(accountCategory(path, kind: "Account number", under: roots)) else { return [] }
        var out = Set<String>()
        for line in page.lines {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard bareLine.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil,
                  text.filter(\.isNumber).count >= 6,
                  let value = accountNumber(text),
                  // A service's phone printed alone each year, its dash dropped by a scan: "510555 0142".
                  text.range(of: #"^(?:1[ .-]?)?\(?[0-9]{3}\)?[ .-]?[0-9]{3}[ .-][0-9]{4}$"#,
                             options: .regularExpression) == nil else { continue }
            out.insert(normalized(value))
        }
        return out
    }

    /// An account's number read without its label, from the paper it was seen on.
    static func bareAccountFind(_ value: String, on page: PrintedPage, from path: String, under roots: [String] = [],
                                people: [Person] = [], issuers: VaultIssuers = VaultIssuers()) -> VaultFind {
        accountFind(value, kind: "Account number",
                    facts: AccountPageFacts(page: page, path: path, roots: roots, people: people, issuers: issuers))
    }

    /// What every number on one page shares, each worked out once and only when asked: the
    /// plan's group number, the holder and the subscriber its labels name, and who issued it.
    private final class AccountPageFacts {
        let page: PrintedPage
        let path: String
        let roots: [String]
        let people: [Person]
        let issuers: VaultIssuers
        init(page: PrintedPage, path: String, roots: [String], people: [Person], issuers: VaultIssuers) {
            (self.page, self.path, self.roots, self.people, self.issuers) = (page, path, roots, people, issuers)
        }
        lazy var group: String? = VaultReading.groupNumber(on: page)
        lazy var holder: String? = page.value(preferring: VaultReading.holderLabels, VaultReading.holderValue,
                                              keeping: VaultReading.nameOnly)
        lazy var subscriber: String? = page.value(preferring: ["subscriber name"], VaultReading.holderValue,
                                                  keeping: VaultReading.nameOnly)
        lazy var issuer: String? = VaultReading.accountIssuer(path, page: page, under: roots, people: people, issuers: issuers)
    }

    /// The birth date printed in a number's own row, when its label's row names one ("Medical
    /// Record No./ID  Date of Birth" over "11 0012345678  07/11/1988"). A US paper's order when the
    /// date reads both ways: accounts are read from Health, Home, Vehicles and School.
    static func birthDate(of row: PrintedPage.Hit, on page: PrintedPage) -> Date? {
        let label = page.lines[row.label].lowercased()
        guard label.contains("birth") || page.lines[row.label].range(of: #"(?<![A-Za-z])DOB(?![A-Za-z])"#,
                                                                    options: [.regularExpression, .caseInsensitive]) != nil
        else { return nil }
        // The number as read sets a page's other dashes and spaces as ASCII's: find it so, scalar
        // for scalar.
        let line = page.lines[row.line]
        let plain = VaultAccountValue.plain(line)
        let after = plain.range(of: row.value, options: .literal).map {
            String(String.UnicodeScalarView(line.unicodeScalars.dropFirst(plain.unicodeScalars[..<$0.upperBound].count)))
        } ?? line
        // The first date after the number: as read when it reads one way only, else month first.
        guard let at = PrintedPage.dates(in: after, order: nil).first?.at else { return nil }
        let either = PrintedPage.dates(in: after, order: nil).filter { $0.at == at }
        return either.count == 1 ? either[0].date
            : PrintedPage.dates(in: after, order: .monthFirst).first { $0.at == at }?.date
    }

    private static func accountFind(_ value: String, kind: String, facts pageFacts: AccountPageFacts, born: Date? = nil,
                                    subscriberLabel: Bool = false, row: PrintedPage.Hit? = nil) -> VaultFind {
        let (page, path) = (pageFacts.page, pageFacts.path)
        // A loan number printed for a lienholder, a loss payee or a mortgagee is that party's,
        // wherever the paper is filed: named for it when its name is printed beside the label,
        // else for no one (GC7). Else a loan number on an insurance paper is the lender's, printed
        // for the mortgagee: the insurer the paper names did not issue it (VD7).
        let lien = kind == "Loan number" ? row.flatMap { lienParty(of: $0, on: page) } : nil
        let issuer = lien.map { $0.map(pageFacts.issuers.canonical) }
            ?? (kind == "Loan number" && isInsurancePaper(path, under: pageFacts.roots) ? nil : pageFacts.issuer)
        let category = accountCategory(path, kind: kind, under: pageFacts.roots)
        // A row's birth date says whose the number is; the page's one name, on a family's card,
        // would make every row the first person's.
        let holder = born == nil ? pageFacts.holder : nil
        var details: [VaultDetail] = []
        if let issuer { details.append(VaultDetail("Issued by", .text(issuer))) }
        if let group = pageFacts.group {
            details.append(VaultDetail("Group number", .number(group)))
        }
        let card = page.says("id card") || path.lowercased().contains("id card")
        var facts = VaultReadFacts(category: category, holder: holder, born: born, form: kind,
                                   dated: fileDate(path) ?? yearOf(path),
                                   validUntil: category == .insurance ? termEnd(path, page: page) : nil,
                                   details: details,
                                   sources: [VaultSource(path: path, role: card ? "ID card" : "Account paper",
                                                         rank: card ? IDRank.card : IDRank.letter)])
        // A number printed as the subscriber's, beside a name that is not read as the
        // subscriber's ("Member Name: Liv", "Subscriber ID: …"): perhaps a dependent's card.
        if subscriberLabel, holder == nil || holder != pageFacts.subscriber {
            facts.printedForSubscriber = true
        }
        let title = issuer.map { "\($0) · \(kind)" } ?? kind
        return VaultFind(title: title, value: value, note: sentence([holder].compactMap { $0 }), facts: facts)
    }

    /// Who a loan is printed for on another party's paper: "Lienholder", "Lien Holder", "Loss
    /// Payee", "Mortgagee" or "Additional Interest", and what follows it. With what a form adds
    /// to the label before the name: "Lienholder/Loss Payee", "Mortgagee 1", "Mortgagee Clause",
    /// "Lienholder Name and Address".
    private static let lienParties = #"(?:lien\s*holder|loss\s*payee|mortgagee|additional\s*interest)s?"#
    private static let lienLabel = try! NSRegularExpression(
        // A label begins its line or its column: "Please list us as mortgagee" is a sentence.
        pattern: #"(?:^\s*|(?<=\s\s))"# + lienParties + #"(?:\s*(?:/|&|and|or)\s*"# + lienParties + #")*(?![A-Za-z])"#
            + #"(?:\s*#?\s*\d{1,2}(?![\dA-Za-z]))?(?:\s+(?:name|clause|information|info|details|type)(?![A-Za-z]))*"#
            + #"(?:\s*(?:and|&|/)\s*address(?![A-Za-z]))?\s*[:#\-–—]?\s*"#,
        options: [.caseInsensitive])
    /// The first words of what a heading or an empty field prints where a lienholder's name would
    /// be: "Lienholder Information", "Additional Interest Details", "Mortgagee: None", "N/A".
    private static let lienBlanks: Set<String> = ["information", "info", "details", "detail", "none", "n/a", "na",
                                                  "not", "same", "see", "clause", "type", "name"]
    /// What a policy's papers add after a lienholder's name: "ISAOA/ATIMA", "Its Successors
    /// and/or Assigns".
    private static let lienTail = try! NSRegularExpression(
        pattern: #"[\s,]+(?:isaoa|atima|its\s+successors|c/o\b).*$"#, options: [.caseInsensitive])

    /// The party a loan number is printed for (GC7), when the number's line, its label's, or the
    /// line just above its label prints a lienholder's label: `.some(name)` with the name printed
    /// beside that label ("Lienholder: Lakeside Credit Union"), `.some(nil)` with none. Nil when
    /// none of those lines prints one: the paper is the lender's own, or names no lender.
    static func lienParty(of row: PrintedPage.Hit, on page: PrintedPage) -> String?? {
        var near: [Int] = []
        for index in [row.line, row.label, row.label - 1] where page.lines.indices.contains(index) && !near.contains(index) {
            near.append(index)
        }
        for index in near {
            let line = page.lines[index]
            let ns = line as NSString
            guard let m = lienLabel.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            var name = ns.substring(from: m.range.upperBound)
            // The name runs to the next column, or to the next label on the line.
            if let gap = name.range(of: #"\s{2,}"#, options: .regularExpression) { name = String(name[..<gap.lowerBound]) }
            // A lender's own name may hold "Loan" ("Brightwater Loan Services"): only "Loan
            // Number", "Account #" and the like begin a label.
            if let next = name.range(of: #"(?i)(?<![A-Za-z])(?:(?:loan|account|acct|policy)\s*(?:number|num|no\.?|#|:|id)|address|phone)(?![A-Za-z])"#,
                                     options: .regularExpression) {
                name = String(name[..<next.lowerBound])
            }
            name = lienTail.stringByReplacingMatches(in: name, range: NSRange(location: 0, length: (name as NSString).length),
                                                     withTemplate: "")
            name = name.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":#,;.-–—")))
            let letters = name.filter(\.isLetter).count
            // A heading's word, or a form's blank, is no one's name: "Lienholder Information",
            // "N/A"; nor another party's label ("Additional Interest Type: Loss Payee").
            let first = name.lowercased().split(separator: " ").first
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ":#,;.-–—")) } ?? ""
            let nsName = name as NSString
            let blank = lienBlanks.contains(first)
                || lienLabel.firstMatch(in: name, options: .anchored, range: NSRange(location: 0, length: nsName.length)) != nil
            let isName = !blank && letters >= 3
                && (name.first?.isLetter == true || name.range(of: #"^\d+(?:st|nd|rd|th)\s"#, options: [.regularExpression, .caseInsensitive]) != nil)
                && name.filter(\.isNumber).count < letters
            return .some(isName ? name : nil)
        }
        return nil
    }

    /// When a policy's term ends, as its file's name says it ("NORVO ID Cards - Jul 2026-Jan
    /// 2027.pdf") or else its page prints it ("Policy Period 07/20/2026 to 01/20/2027"): the last
    /// day of its last month, so a policy in force is never taken for one that has ended.
    static func termEnd(_ path: String, page: PrintedPage) -> Date? {
        guard let term = PolicyTerms.namedPaper((path as NSString).lastPathComponent)?.term
                ?? PolicyTerms.printedTerm(onPage: page.text.lowercased()) else { return nil }
        let next = PolicyTerms.Month(index: term.end.index + 1)
        return VaultReading.calendarDate(year: next.year, month: next.month, day: 1)?.addingTimeInterval(-86_400)
    }

    // MARK: From the folder

    /// Folder names that say what a paper is, or group papers, not who issued them.
    private static let paperFolders: Set<String> = [
        "id cards", "id card", "id", "cards", "statements", "statement", "lease statements", "policy", "policies",
        "insurance", "plans & coverage", "coverage", "registration", "payments", "payment", "loan", "extension",
        "papers", "car papers", "account", "todo", "us", "in", "utilities", "documents", "delinquency", "financials",
        "tax", "records", "test results", "claims", "transfer", "lease", "subscriptions", "charging",
    ]

    /// Folders that name a kind of account rather than who issued it: "Insurance" in
    /// `Home/Insurance/2025`, "Dental" in `Health/Dental/2024` (VD1). Taken only when nothing
    /// better names the issuer.
    static let kindFolders: Set<String> = [
        "insurance", "medical", "dental", "vision", "mortgage", "hoa", "health", "home", "vehicles", "vehicle", "cars",
        "school",
        "utilities", "visitor insurance", "phone", "internet", "auto insurance", "car insurance", "home insurance",
        "homeowners insurance", "renters insurance", "health insurance", "dental insurance", "vision insurance",
        "life insurance", "umbrella insurance",
    ]

    /// Words a file's name may lead with that say what kind of paper it is, never who sent it:
    /// "Mortgage Statement", "Auto Policy", "Annual Escrow Statement", "Proof of Insurance".
    static let genericLeads: Set<String> = [
        "insurance", "medical", "dental", "vision", "mortgage", "hoa", "health", "home", "homeowners", "renters",
        "auto", "car", "vehicle", "life", "umbrella", "school", "utilities", "utility", "phone", "internet",
        "monthly", "annual", "yearly", "quarterly", "proof", "escrow", "personal", "new", "my", "our", "your",
        "tax", "account", "loan", "plan", "premium", "visitor", "travel", "auto-pay", "autopay", "rate",
    ]

    /// Whether `name` is a word for a kind of account or paper, one word long ("Car",
    /// "Mortgage"): never a saved issuer's name to look for on papers.
    static func namesAKindOfPaper(_ name: String) -> Bool {
        let words = name.lowercased().split { !$0.isLetter && $0 != "-" }.map(String.init)
        return words.count == 1 && (genericLeads.contains(words[0]) || nameWords.contains(words[0]))
            || kindFolders.contains(name.lowercased())
    }

    /// Trailing words a folder named for its issuer adds about its papers: "Documents" in "NORVO
    /// Documents".
    private static let folderTails: Set<String> = [
        "documents", "docs", "papers", "statements", "records", "files", "bills", "policies", "cards",
    ]

    /// Who issued the account (VD1, TA): the household's folder for it, when that folder names an
    /// issuer ("LVMUD" in `Home/Utilities/LVMUD/2024`, "NORVO" in `NORVO Documents - Mar 2024-Sep
    /// 2024`); under a folder of the account's kind ("Insurance", "Dental"), the issuer the file's
    /// name leads with when the paper prints it too ("Marten" in "Marten Declarations - Apr 2024-Apr
    /// 2025\", "Ironleaf" in "Form 1098 - Ironleaf - 2024"); else the company a line at the top of the paper
    /// names ("Wrenfield Home Mortgage Corp."); else the kind's folder. A folder named for its issuer
    /// holds papers named for what they are ("Rate Class", "Auto Pay"), which the paper prints too,
    /// so its name goes first; a name the paper does not print is passed over ("Billing").
    ///
    /// Each is given the name the user saved for it (``VaultIssuers``, TB); with no company line,
    /// a saved issuer the top of the paper prints; and the issuer the user named for this very
    /// paper (Who Issued This?) before everything.
    static func accountIssuer(_ path: String, page: PrintedPage? = nil, under roots: [String] = [],
                              people: [Person] = [], issuers: VaultIssuers = VaultIssuers()) -> String? {
        if let named = issuers.issuer(ofPaper: path) { return named.name }
        let registry = people.isEmpty ? nil : PersonRegistry(people: people)
        let household = householdWords(people)
        let folder = folderIssuer(path, under: roots, registry: registry)
        // A kind's folder names no issuer ("Insurance", "Medical Insurance"): the paper does. An
        // insurer's does ("Voltara Insurance").
        if let folder, !kindFolders.contains(folder.lowercased()), !isInsuranceKindFolder(folder) {
            return issuers.canonical(folder)
        }
        if let page {
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            if let named = issuersNamed(in: name, registry: registry, household: household)
                .first(where: { prints($0, on: page) }) {
                return issuers.canonical(named)
            }
            if let company = companyLine(on: page) { return issuers.canonical(company) }
            if let saved = issuers.printed(on: page) { return saved }
        }
        return folder
    }

    /// Who issued the account, as the household's folders name it: the last folder below the
    /// area that is neither a year (or a year's folder, "2023 - Lindqvist"), a kind of paper, nor one
    /// of the household's people ("LVMUD" in `Home/Utilities/LVMUD/2024`, "Twin Willow" in
    /// `School/US/Twin Willow/Liv`, "Medical" in `Health/Medical/Sigrid/ID Cards`). With none,
    /// the first folder below the area that is not a year ("Insurance" in `Home/Insurance/Policy`); nil when the paper
    /// sits in the area itself.
    private static func folderIssuer(_ path: String, under roots: [String], registry: PersonRegistry?) -> String? {
        let place = VaultReadPlan.place(of: path, under: roots)
        guard place.count > 1 else { return nil }
        let below = place.dropFirst()
        let notAPerson = below.filter { registry?.detect(in: $0).isEmpty ?? true }
        let named = notAPerson.filter { folder in
            !paperFolders.contains(folder.lowercased())
                && folder.range(of: VaultReadPlan.yearFolderPattern, options: .regularExpression) == nil
        }
        // A folder named for its issuer and its papers' dates: "NORVO Documents - Mar 2024-Sep 2024".
        return named.last.map(folderName)
            ?? notAPerson.first { $0.range(of: VaultReadPlan.yearFolderPattern, options: .regularExpression) == nil }
    }

    /// A folder named for its issuer, without what it adds about its papers: "NORVO" for "NORVO
    /// Documents - Mar 2024-Sep 2024"; "Bank of Marlow", "Voltara Model V" and "Student Loans -
    /// Nelnet" whole.
    static func folderName(_ folder: String) -> String {
        var name = folder
        if let dash = name.range(of: " - "),
           name[dash.upperBound...].range(of: #"(?<![0-9])(?:19|20)[0-9]{2}(?![0-9])"#, options: .regularExpression) != nil {
            name = String(name[..<dash.lowerBound])
        }
        var words = name.split(separator: " ").map(String.init)
        while words.count > 1, let last = words.last, folderTails.contains(last.lowercased()) { words.removeLast() }
        return words.isEmpty ? folder : words.joined(separator: " ")
    }

    /// Every word of three letters or more the household's names are made of, lowercased: a
    /// surname they share is no issuer ("Lindqvist - Renters Policy").
    static func householdWords(_ people: [Person]) -> Set<String> {
        var words = Set<String>()
        for person in people {
            for name in [person.displayName] + person.fullNames + person.aliases {
                for word in name.lowercased().split(whereSeparator: { !$0.isLetter }) where word.count >= 3 {
                    words.insert(String(word))
                }
            }
        }
        return words
    }

    /// Words a file's name uses for what a paper is, or when, never for who sent it: the issuer
    /// is the words before the first of these.
    static let nameWords: Set<String> = [
        "id", "ids", "card", "cards", "eob", "policy", "policies", "declarations", "declaration", "evidence", "of",
        "renewal", "offer", "claim", "claims", "invoice", "invoices", "statement", "statements", "welcome", "letter",
        "notice", "form", "summary", "bill", "bills", "billing", "receipt", "confirmation", "terms", "and",
        "conditions", "booklet", "quote", "service", "transfer", "health", "records", "record", "visit", "visits",
        "office", "results", "report", "registration", "lease", "payment", "payments", "transactions", "order",
        "agreement", "contract", "application", "disclosure", "certificate", "schedule", "history", "estimate",
        "explanation", "benefit", "benefits", "coverage", "member", "membership", "enrollment", "enrolment", "delinquency",
        "admission", "transcript", "tuition", "fee", "fees", "prescription", "lab", "labs", "referral", "test", "tests",
        "change", "document", "documents", "other", "signature", "page", "scan", "copy", "signed", "final", "front",
        "back", "the", "for", "to", "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "sept", "oct",
        "nov", "dec", "january", "february", "march", "april", "june", "july", "august", "september", "october",
        "november", "december",
    ]

    /// The issuers a file's name may lead with, in its order: each part between " - " gives the
    /// words before its first ``nameWords`` word, if it starts with a capital, leads with no word
    /// for a kind of paper ("Mortgage Statement") and is no form's number ("Form 1098") nor one
    /// of the household's people or the names they share (`household`).
    static func issuersNamed(in name: String, registry: PersonRegistry? = nil, household: Set<String> = []) -> [String] {
        let stem = name.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"^[0-9]+\.\s*"#, with: "", options: .regularExpression)
        var out: [String] = []
        for part in stem.components(separatedBy: " - ").flatMap({ $0.components(separatedBy: " – ") }) {
            let words = part.split(separator: " ").map(String.init)
            guard let first = words.first, first.first?.isUppercase == true,
                  !nameWords.contains(first.lowercased()), !genericLeads.contains(first.lowercased()) else { continue }
            let lead = words.prefix { word in
                !nameWords.contains(word.lowercased()) && word.rangeOfCharacter(from: .decimalDigits) == nil
            }.joined(separator: " ")
            guard lead.count >= 2, registry?.detect(in: lead).isEmpty ?? true, !out.contains(lead),
                  !lead.lowercased().split(separator: " ").contains(where: { household.contains(String($0)) })
            else { continue }
            out.append(lead)
        }
        return out
    }

    /// Whether the paper prints `name` as words of its own, case aside: "NORVO-Roofline" when it
    /// prints either half ("NORVO Insurance Agency"), never "TB" inside "ATBX".
    static func prints(_ name: String, on page: PrintedPage) -> Bool {
        let halves = name.contains("-") ? name.split(separator: "-").map(String.init).filter { $0.count >= 3 } : []
        return ([name] + halves).contains { each in
            let words = each.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
            let pattern = "(?<![A-Za-z0-9])" + words.joined(separator: #"[\s-]*"#) + "(?![A-Za-z0-9])"
            return page.text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    private static let companyPattern = try! NSRegularExpression(
        pattern: #"^([A-Z][A-Za-z0-9&'.\- ]{1,60}?(?: (?:Company|Bank|Association|Permanente)|,? (?:Inc\.?|LLC|L\.L\.C\.|Corp\.?|Corporation)))$"#,
        options: [.caseInsensitive])

    /// Small words a company's name may print in lower case: "Bank of the West".
    private static let nameConnectors: Set<String> = ["of", "and", "the", "for", "de", "&"]

    /// Words a line opens with when it speaks to the reader or asks for a name, never naming who
    /// sent the paper: "Your bank", "Name of insurance company", "Member FDIC".
    private static let notACompany: Set<String> = [
        "your", "our", "name", "member", "payable", "pay", "remit", "make", "please", "mail", "send", "to", "dear",
    ]

    /// The company a line near the top of the paper names: "Meridian Benefits" for \"Meridian
    /// Benefits, Inc.\", "Maple-Glen Neighborhood Association" as printed; nil when none of
    /// its first fifteen lines is one. Every word of it is capitalized, bar a few small ones; of
    /// several sentences, the last speaks ("Member FDIC. Equal Housing Lender. Ridgeway Bank").
    /// A line printed in capitals is set in title case, its names with "&" kept ("PB&L").
    static func companyLine(on page: PrintedPage) -> String? {
        for raw in page.lines.prefix(15) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            // A sentence's end, not an initial's: "N.W. Bank" stays whole.
            if let end = line.range(of: #"^.*(?<=[A-Za-z]{2})\. "#, options: .regularExpression) {
                line = String(line[end.upperBound...])
            }
            // "Administered by Larkfield Dental Insurance Company", "Welcome to Alderwood Health":
            // the company is what follows.
            line = line.replacingOccurrences(
                of: #"^(?:(?:administered|underwritten|issued|provided|serviced) by:?|welcome to|thanks? you for choosing|thanks for choosing)\s+"#,
                with: "", options: [.regularExpression, .caseInsensitive])
            let words = line.split(separator: " ").map(String.init)
            let range = NSRange(location: 0, length: (line as NSString).length)
            guard let first = words.first, first.first?.isUppercase == true,
                  !notACompany.contains(first.lowercased()),
                  words.allSatisfy({ $0.first?.isUppercase == true || $0.first?.isNumber == true
                                     || nameConnectors.contains($0.lowercased()) }),
                  companyPattern.firstMatch(in: line, range: range) != nil else { continue }
            let shouted = !line.contains(where: \.isLowercase)
            var name = line.replacingOccurrences(of: #",? (?:Inc\.?|LLC|L\.L\.C\.|Corp\.?|Corporation)$"#, with: "",
                                                 options: [.regularExpression, .caseInsensitive])
            if shouted {
                name = name.split(separator: " ").map { word in
                    word.contains("&") || word.contains(where: \.isNumber) ? String(word) : word.capitalized
                }.joined(separator: " ")
            }
            return name
        }
        return nil
    }

    /// Whether a paper is filed under a homeowners' association ("HOA", "Maple Glen Association"):
    /// the association's own papers, whose policies cover it, not the household.
    static func isAssociationPaper(_ path: String, under roots: [String] = []) -> Bool {
        associationFolder(path, under: roots) != nil
    }

    /// Where, among the folders a paper sits in (``VaultReadPlan/place(of:under:)``), the first
    /// that names a homeowners' association is: one called HOA as a word ("HOA - Maple
    /// Glen", "Maple Glen HOA"), or an Association (or Assn) that is an owners' one, by a word
    /// beside it ("Maple Glen Homeowners Association, Inc") or by being filed under Home ("Maple
    /// Glen Association"). An insurer or a plan that is an association elsewhere ("United Services
    /// Automobile Association" under Vehicles, a "Graduate Student Association" plan under Health)
    /// is not one (the VD7 review).
    static func associationFolder(_ path: String, under roots: [String] = []) -> Int? {
        let place = VaultReadPlan.place(of: path, under: roots)
        let home = place.first?.lowercased() == "home"
        return place.firstIndex { folder in
            let words = folder.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
            if words.contains(where: associationAcronyms.contains) { return true }
            guard words.contains(where: ["association", "assn"].contains) else { return false }
            return home || words.contains(where: ownersWords.contains)
        }
    }

    private static let associationAcronyms: Set<String> = ["hoa"]
    private static let ownersWords: Set<String> = ["homeowners", "homeowner", "condominium", "condo", "owners",
                                                   "community", "residents"]

    /// Whether a paper is filed under Insurance ("Insurance", "Visitor Insurance").
    static func isInsurancePaper(_ path: String, under roots: [String] = []) -> Bool {
        VaultReadPlan.place(of: path, under: roots).contains(where: isInsuranceFolder)
    }

    /// Whether a folder is named for a kind of insurance, not an insurer: "Medical Insurance",
    /// "Pet Insurance", never "Voltara Insurance".
    static func isInsuranceKindFolder(_ folder: String) -> Bool {
        let words = VaultReading.letterWords(folder)
        guard words.last == "insurance" else { return false }
        return Set(words.dropLast()).isSubset(of: insuranceKinds)
    }
    private static let insuranceKinds: Set<String> = [
        "medical", "health", "dental", "vision", "auto", "car", "vehicle", "home", "homeowners", "renters", "condo",
        "landlord", "life", "umbrella", "travel", "visitor", "pet", "flood", "earthquake", "motorcycle", "boat",
        "disability", "long", "term", "care", "supplemental", "accident", "hospital",
    ]

    /// Whether a folder's name says it holds insurance ("Insurance", "Visitor Insurance").
    static func isInsuranceFolder(_ folder: String) -> Bool {
        let name = folder.lowercased()
        return name == "insurance" || name.hasSuffix(" insurance")
    }

    /// Whether a paper is an association's own cover: filed under its folder, in a Coverage or an
    /// insurance folder below it ("HOA/Coverage", "Maple Glen HOA/Insurance"), or in an association's
    /// folder that is itself one ("HOA Insurance"). Not the household's own insurance with an
    /// association folder below it.
    static func isAssociationCover(_ path: String, under roots: [String] = []) -> Bool {
        guard let at = associationFolder(path, under: roots) else { return false }
        return VaultReadPlan.place(of: path, under: roots)[at...].contains {
            isInsuranceFolder($0) || $0.lowercased() == "coverage"
        }
    }

    /// The card a number goes on: a loan's or a mortgage's on Loans & Mortgage, though a cover
    /// sheet filed under Insurance prints it (VT53), and a car's loan on Vehicles; under Health,
    /// Health & Medical, visitor insurance too (SU); a policy number filed under Insurance or
    /// Vehicles on Insurance, and any other number under Insurance, a billing account say, on
    /// Other; under Vehicles, a car's VIN, plate or lease on Vehicles; a utility's or a phone's on
    /// Utilities & Phone; the rest on Other. A VIN is a car's wherever it is filed: an insurer's
    /// ID card prints the car's.
    static func accountCategory(_ path: String, kind: String, under roots: [String] = []) -> VaultCategory {
        if kind == "VIN" { return .vehicles }
        let folders = Set(VaultReadPlan.place(of: path, under: roots).map { $0.lowercased() })
        let vehicles = folders.contains("vehicles") || folders.contains("vehicle") || folders.contains("cars")
        let insurance = isInsurancePaper(path, under: roots)
        if folders.contains("mortgage") || (kind == "Loan number" && !vehicles) { return .loans }
        if folders.contains("health") { return .health }
        if kind == "Policy number" && (insurance || vehicles) { return .insurance }
        if insurance { return .other }
        if vehicles { return .vehicles }
        if folders.contains("utilities") || folders.contains("phone") || folders.contains("internet") { return .utilities }
        return .other
    }

    /// The year folder a file is filed under, as that year's first day.
    private static func yearOf(_ path: String) -> Date? {
        (path as NSString).deletingLastPathComponent.split(separator: "/").reversed()
            .compactMap { Int($0) }.first { (1990...2100).contains($0) }
            .flatMap { calendarDate(year: $0, month: 1, day: 1) }
    }
}
