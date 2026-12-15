import Foundation

/// Two US IDs no other reader keeps (VD8): a work permit, an Employment Authorization Document
/// (Form I-766), by its card number; and a Known Traveler Number, by the Global Entry letter that
/// gives it.
extension VaultReading {

    // MARK: Work permits

    /// The zone on an EAD card's back, as Vision reads it: `IAUSA`, the holder's USCIS # (A-number)
    /// and its check digit, then the card number. The card number is the receipt number of the
    /// application the card was made for, three letters and ten digits.
    private static let permitNumberLine = try! NSRegularExpression(
        pattern: #"^IAUSA([0-9]{9})([0-9])([A-Z]{3}[0-9]{10})<*$"#)
    /// The zone's second line: birth date and check, sex, expiry and check, nationality, the
    /// optional field's eleven fillers (one more or fewer, as Vision reads a run of them), then
    /// the overall check.
    private static let permitDatesLine = try! NSRegularExpression(
        pattern: #"^([0-9]{6})([0-9])([MFX<])([0-9]{6})([0-9])([A-Z<]{3})(<{10,12})([0-9])$"#)
    /// A card number as printed on the front.
    private static let printedCardNumber = try! NSRegularExpression(
        pattern: #"(?<![A-Z0-9])(?-i:(\#(receiptCenters.joined(separator: "|"))))([0-9]{10})(?![A-Z0-9])"#)
    /// The USCIS # as printed on the front: "123-456-789".
    private static let printedAlienNumber = try! NSRegularExpression(pattern: #"(?<![0-9])([0-9]{3})-([0-9]{3})-([0-9]{3})(?![0-9])"#)
    /// An eligibility category as the front prints it: "C26", "C03C", "A17".
    private static let category = try! NSRegularExpression(pattern: #"^[ABC][0-9]{2}[A-Z]?$"#)
    /// A date the front prints with a two-digit year: "06/30/27".
    private static let shortYearDate = try! NSRegularExpression(
        pattern: #"(?<![0-9/])([0-9]{1,2})/([0-9]{1,2})/([0-9]{2})(?![0-9/])"#)

    /// One card's zone, read whole with every check passing.
    struct PermitZone: Equatable {
        let card: String, alien: String, born: Date, expires: Date
    }

    /// The EAD cards on `page`, front or back or both, each by its card number. A back gives its
    /// zone when its checks pass: the USCIS #, the birth date that says whose it is, and the
    /// expiry. A front, a page that says it is the card, gives every card number it prints, with
    /// the USCIS #, category, dates and birth date printed beside it. A card whose front and back
    /// are both on the page is one card. Empty for any other page.
    static func workPermits(on page: PrintedPage, from path: String) -> [VaultFind] {
        let zones = permitZones(in: page.lines)
        let isFront = page.saysAny(["employment authorization card"])
            || (page.squeezed.contains("card#") && page.squeezed.contains("uscis#"))
        let fronts = isFront ? permitFronts(on: page) : []
        guard !zones.isEmpty || !fronts.isEmpty else { return [] }
        var cards = zones.map(\.card)
        for front in fronts where !cards.contains(front.card) { cards.append(front.card) }
        return cards.map { card in
            let zone = zones.first { $0.card == card }
            let front = fronts.first { $0.card == card }
            let alien = zone?.alien ?? front?.alien
            let expires = zone?.expires ?? front?.expires
            var details: [VaultDetail] = []
            if let alien { details.append(VaultDetail("USCIS #", .number(alien))) }
            if let category = front?.category { details.append(VaultDetail("Category", .text(category))) }
            if let from = front?.validFrom { details.append(VaultDetail("Valid from", .date(from))) }
            if let expires { details.append(VaultDetail("Valid until", .date(expires))) }
            let role = zone != nil ? "EAD card" : "EAD card front"
            let facts = VaultReadFacts(category: .ead, born: zone?.born ?? front?.born, issuer: "USA", form: front?.category,
                                       dated: front?.validFrom ?? fileDate(path), validUntil: expires, details: details,
                                       sources: [VaultSource(path: path, role: role,
                                                             rank: zone != nil ? Rank.passportPage : Rank.cardFront)])
            var note = ["Work permit"]
            if let category = front?.category { note.append("category \(category)") }
            if let expires { note.append("valid to \(spelled(expires))") }
            return VaultFind(title: "Work permit (EAD)", value: card, note: sentence(note), facts: facts)
        }
    }

    /// What a card's front prints beside its card number.
    struct PermitFront: Equatable {
        let card: String
        var alien: String?
        var category: String?
        var validFrom: Date?
        var expires: Date?
        var born: Date?
    }

    /// Every card number a front prints, wherever Vision put it: under a "Card#" header, beside
    /// its label, or on a line of its own. A page holding several cards' fronts, each under the
    /// card's title, is read card by card; a card's details are read from its own part of the
    /// page, and where one part holds several card numbers, only what can be paired with each.
    static func permitFronts(on page: PrintedPage) -> [PermitFront] {
        let titles = page.lines.indices.filter { PrintedPage.squeeze(page.lines[$0]).contains("employmentauthorizationcard") }
        let starts = titles.count > 1 ? [0] + titles.dropFirst() : [0]
        let parts = starts.indices.map { i in
            Array(page.lines[starts[i]..<(i + 1 < starts.count ? starts[i + 1] : page.lines.count)])
        }
        return parts.flatMap { lines -> [PermitFront] in
            func all(_ regex: NSRegularExpression, on kept: [String] = lines,
                     _ read: (NSTextCheckingResult, NSString) -> String) -> [String] {
                var out: [String] = []
                for line in kept {
                    let ns = line as NSString
                    for m in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                        let value = read(m, ns)
                        if !out.contains(value) { out.append(value) }
                    }
                }
                return out
            }
            // A number the page calls a receipt number is a notice's, scanned with the card: on
            // its label's line, or on the line under it ("Receipt Number" over "IOE0912345670").
            let receipt = lines.map { PrintedPage.squeeze($0).contains("receipt") }
            let kept = lines.indices.filter { !receipt[$0] && !($0 > 0 && receipt[$0 - 1]) }.map { lines[$0] }
            let cards = all(printedCardNumber, on: kept) { m, ns in
                ns.substring(with: m.range)
            }
            guard !cards.isEmpty else { return [] }
            let aliens = all(printedAlienNumber) { m, ns in (1...3).map { ns.substring(with: m.range(at: $0)) }.joined() }
            let categories = lines.flatMap { $0.split(separator: " ").map(String.init) }
                .filter { category.firstMatch(in: $0, range: NSRange(location: 0, length: ($0 as NSString).length)) != nil }
            // Dates as the card prints them, a two-digit year made whole: a card's dates are this
            // century's, a birth date the last one's when this one's would be in the future.
            let dated = PrintedPage(lines.map { wholeYears($0, born: false) })
            let born = PrintedPage(lines.map { wholeYears($0, born: true) })
            let one = cards.count == 1
            return cards.enumerated().map { index, card in
                var front = PermitFront(card: card)
                front.alien = aliens.count == cards.count ? aliens[index] : nil
                front.category = categories.count == cards.count ? categories[index] : nil
                if one {
                    front.alien = aliens.first
                    front.category = categories.first
                    front.validFrom = dated.date(["valid from"], order: .monthFirst)
                    front.expires = dated.date(preferring: ["card expires", "expires"], order: .monthFirst)
                    front.born = born.date(["date of birth"], order: .monthFirst)
                }
                return front
            }
        }
    }

    /// `line` with each "MM/DD/YY" written "MM/DD/YYYY".
    private static func wholeYears(_ line: String, born: Bool) -> String {
        let ns = line as NSString
        var out = line
        for m in shortYearDate.matches(in: line, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard let yy = Int(ns.substring(with: m.range(at: 3))) else { continue }
            let thisYear = Calendar(identifier: .gregorian).component(.year, from: Date()) % 100
            let year = !born || yy <= thisYear ? 2000 + yy : 1900 + yy
            let whole = "\(ns.substring(with: m.range(at: 1)))/\(ns.substring(with: m.range(at: 2)))/\(year)"
            out = (out as NSString).replacingCharacters(in: m.range, with: whole)
        }
        return out
    }

    /// Every card's zone on a page, read whole with every check passing: the USCIS #'s, the
    /// birth date's, the expiry's, and the overall check, which also covers the card number.
    static func permitZones(in lines: [String]) -> [PermitZone] {
        let cleaned = lines.map(MachineZone.clean)
        var out: [PermitZone] = []
        var taken: Set<Int> = []
        for (index, first) in cleaned.enumerated() where first.hasPrefix("IAUSA") {
            // Vision drops the fillers ending the line, or reads one too many.
            let line1 = String(first.reversed().drop { $0 == "<" }.reversed())
            let ns = line1 as NSString
            guard let one = permitNumberLine.firstMatch(in: line1, range: NSRange(location: 0, length: ns.length)),
                  let padded1 = padded(line1, to: 30) else { continue }
            let alien = ns.substring(with: one.range(at: 1))
            guard MachineZone.checkDigit(alien) == Int(ns.substring(with: one.range(at: 2))) else { continue }
            let card = ns.substring(with: one.range(at: 3))
            // Two backs side by side read row by row (A1, B1, A2, B2): a line 2 one card's zone
            // took is not the next card's, whose overall check passes on it one time in ten.
            for (at, second) in zip((index + 1)..., cleaned[(index + 1)...].prefix(2)) where !taken.contains(at) {
                let sn = second as NSString
                guard let two = permitDatesLine.firstMatch(in: second, range: NSRange(location: 0, length: sn.length)) else { continue }
                let born = sn.substring(with: two.range(at: 1)), expiry = sn.substring(with: two.range(at: 4))
                guard MachineZone.checkDigit(born) == Int(sn.substring(with: two.range(at: 2))),
                      MachineZone.checkDigit(expiry) == Int(sn.substring(with: two.range(at: 5))) else { continue }
                // The line as printed: its eleven fillers, however many were read.
                let l2 = Array(String(second.prefix(18)) + String(repeating: "<", count: 11) + String(second.suffix(1)))
                // Line 1 from the number on, then line 2's birth, expiry and optional fields.
                let covered = String(Array(padded1)[5..<30]) + String(l2[0..<7]) + String(l2[8..<15]) + String(l2[18..<29])
                guard MachineZone.checkDigit(covered) == Int(String(l2[29])),
                      let bornDate = yymmdd(born, future: false), let expires = yymmdd(expiry, future: true) else { continue }
                if !out.contains(where: { $0.card == card }) {
                    out.append(PermitZone(card: card, alien: alien, born: bornDate, expires: expires))
                }
                taken.insert(at)
                break
            }
        }
        return out
    }

    /// The first card's zone on a page (``permitZones(in:)``).
    static func permitZone(in lines: [String]) -> PermitZone? { permitZones(in: lines).first }
    /// `line` made 30 characters long with the fillers Vision dropped from its end; nil when it
    /// is longer.
    private static func padded(_ line: String, to length: Int) -> String? {
        line.count <= length ? line + String(repeating: "<", count: length - line.count) : nil
    }

    /// `YYMMDD` as a calendar day: a birth date is 19YY when 20YY would be in the future; an
    /// expiry is 20YY.
    private static func yymmdd(_ field: String, future: Bool) -> Date? {
        guard field.count == 6, let yy = Int(field.prefix(2)), let mm = Int(field.dropFirst(2).prefix(2)),
              let dd = Int(field.suffix(2)) else { return nil }
        let thisYear = Calendar(identifier: .gregorian).component(.year, from: Date()) % 100
        let year = future || yy <= thisYear ? 2000 + yy : 1900 + yy
        return calendarDate(year: year, month: mm, day: dd)
    }


    // MARK: Known Traveler Numbers

    /// What may stand before a Known Traveler Number: "Known Traveler Number (KTN): ", "KTN is ".
    private static let travelerLabel = #"known\s*traveler\s*number\s*(?:\(ktn\))?\s*(?:is|:|#)?|(?<![a-z])ktn\s*(?:is|:|#|no\.?)?"#

    /// "Your Global Entry membership number is 123456789", "Membership #123456789", "Known
    /// Traveler Number (KTN): 123456789", "KTN: 123456789", "PASSID 123456789": nine digits,
    /// which CBP calls a PASSID and TSA a Known Traveler Number.
    private static let travelerNumber = try! NSRegularExpression(
        pattern: #"(?:membership\s*(?:number\s*(?:is|:)?|#|no\.?)|"# + travelerLabel
            + #"|pass\s?id\s*(?:is|:|#)?)\s*\{?\s*([0-9]{9})(?![0-9])"#,
        options: [.caseInsensitive])

    /// A TSA PreCheck Known Traveler Number with letters (GC6): "TT" and seven digits, an O read
    /// for a zero among the digits, beside a Known Traveler Number's label alone.
    private static let preCheckNumber = try! NSRegularExpression(
        pattern: #"(?:"# + travelerLabel + #")\s*(?-i:(TT[0-9O]{7}))(?![A-Za-z0-9])"#, options: [.caseInsensitive])

    /// What a page says to be TSA PreCheck's.
    private static let preCheckCues = ["tsa precheck", "tsa pre✓", "pre-check"]

    /// The Known Traveler Numbers a page gives. A trusted traveler program's letter that grants
    /// one, an approval or a conditional approval (the same number, before the interview), gives
    /// it as that letter; any other page that quotes one, such as an airline's itinerary, only
    /// mentions it. Only on a page that names Global Entry or a trusted traveler program, so a
    /// club's "membership number" is never one.
    ///
    /// TSA PreCheck's numbers with letters ("TT1234567") only on a page that says TSA PreCheck,
    /// beside a Known Traveler Number's label: its letter granting one, saying it is approved, the
    /// holder enrolled or their membership, gives it as an approval; any other page mentions it.
    ///
    /// Whose it is (GC5): the person whose folder the page is filed in (`Global Entry/Anna/…`,
    /// under `roots`), as the rows tell it for any paper printing no name; else one of the
    /// household's `people` the letter greets ("Dear ANNA ERIKSSON,"), read as its holder
    /// (``travelerHolder(on:from:under:people:)``). A greeting naming no one in People gives no one.
    static func knownTravelerNumbers(on page: PrintedPage, from path: String, under roots: [String] = [],
                                     people: [Person] = []) -> [VaultFind] {
        let preCheck = page.saysAny(preCheckCues)
        let program = page.saysAny(["global entry", "trusted traveler", "known traveler"])
        guard program || preCheck else { return [] }
        let text = page.text
        let ns = text as NSString
        let whole = NSRange(location: 0, length: ns.length)
        let name = (path as NSString).lastPathComponent.lowercased()
        let holder = travelerHolder(on: page, from: path, under: roots, people: people)
        var seen = Set<String>()
        var out: [VaultFind] = []
        func find(_ value: String, program: String, source: VaultSource) -> VaultFind {
            let facts = VaultReadFacts(category: .knownTraveler, holder: holder, issuer: "USA", form: program,
                                       dated: fileDate(path), details: [VaultDetail("Program", .text(program))],
                                       sources: [source])
            return VaultFind(title: program, value: value,
                             note: sentence(["\(program) Known Traveler Number"] + [holder].compactMap { $0 }), facts: facts)
        }
        if program {
            // A program's letter names the program and says what it granted.
            let isLetter = page.saysAny(["global entry", "trusted traveler program", "nexus", "sentri"])
                && page.saysAny(["approved", "approval", "membership number is", "membership #"])
            // A conditional approval gives the number before the interview: "Once your account is
            // approved, this will become your Known Traveler Number". A letter saying the application
            // has been approved is the approval, whatever it says of the conditional one before it.
            let approved = page.saysAny(["has been approved", "is now approved", "are now approved"])
            let conditional = !approved && (page.saysAny(["conditionally approved", "conditional approval",
                                                          "once your account is approved"]) || name.contains("conditional"))
            let program = page.says("global entry") ? "Global Entry" : "Trusted traveler"
            let source = !isLetter ? VaultSource(path: path, role: "Mentioned", rank: Rank.mention)
                : conditional ? VaultSource(path: path, role: "Conditional approval", rank: Rank.receiptNotice)
                : VaultSource(path: path, role: "Approval", rank: Rank.approval)
            for match in travelerNumber.matches(in: text, range: whole) {
                let value = ns.substring(with: match.range(at: 1))
                guard seen.insert(value).inserted else { continue }
                out.append(find(value, program: program, source: source))
            }
        }
        if preCheck {
            // Not "membership" alone: an itinerary that quotes the number prints an airline's.
            let isLetter = page.saysAny(["approved", "enrolled", "your membership", "membership expires",
                                         "membership is"])
            let source = isLetter ? VaultSource(path: path, role: "Approval", rank: Rank.approval)
                : VaultSource(path: path, role: "Mentioned", rank: Rank.mention)
            for match in preCheckNumber.matches(in: text, range: whole) {
                let value = "TT" + ns.substring(with: match.range(at: 1)).dropFirst(2).replacingOccurrences(of: "O", with: "0")
                guard seen.insert(value).inserted else { continue }
                out.append(find(value, program: "TSA PreCheck", source: source))
            }
        }
        return out
    }

    /// "Dear ANNA ERIKSSON,", "Hello Anna Eriksson:", "Dear Ms. Anna Eriksson,": the name a letter
    /// greets, on a line of its own.
    private static let greeting = try! NSRegularExpression(
        pattern: #"^\s*(?:dear|hello|hi)\s+(?:(?:mr|mrs|ms|miss|mx|dr)\.?\s+)?(\p{L}[\p{L} .'’-]*\p{L})\s*[,:]"#,
        options: [.caseInsensitive])

    /// Whose a Known Traveler Number is (GC5), as its letter prints it: the name it greets, when
    /// that is one of the household's `people`. A letter filed in a person's folder is theirs as
    /// any paper printing no name is (``VaultRowSource``): its greeting gives no name when it
    /// greets someone else, so the folder speaks first. Nil when the page greets no one in People.
    static func travelerHolder(on page: PrintedPage, from path: String, under roots: [String], people: [Person]) -> String? {
        guard !people.isEmpty else { return nil }
        let registry = PersonRegistry(people: people)
        guard let greeted = page.lines.lazy.compactMap({ line -> String? in
            let ns = line as NSString
            guard let m = greeting.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        }).first, let id = VaultModel.person(named: greeted, in: registry) else { return nil }
        if let filed = VaultModel.person(inPath: path, under: roots, in: registry), filed != id { return nil }
        return greeted
    }
}
