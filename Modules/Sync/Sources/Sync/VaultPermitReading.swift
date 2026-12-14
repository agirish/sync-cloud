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
    /// The zone's second line: birth date and check, sex, expiry and check, nationality, then the
    /// overall check.
    private static let permitDatesLine = try! NSRegularExpression(
        pattern: #"^([0-9]{6})([0-9])([MFX<])([0-9]{6})([0-9])([A-Z<]{3})(<{11})([0-9])$"#)
    /// A card number as printed on the front.
    private static let printedCardNumber = try! NSRegularExpression(
        pattern: #"(?<![A-Z0-9])(?-i:(\#(receiptCenters.joined(separator: "|"))))([0-9]{10})(?![A-Z0-9])"#)
    /// The USCIS # as printed on the front: "123-456-789".
    private static let printedAlienNumber = try! NSRegularExpression(pattern: #"(?<![0-9])([0-9]{3})-([0-9]{3})-([0-9]{3})(?![0-9])"#)
    /// An eligibility category as the front prints it: "C26", "C03C", "A17".
    private static let category = try! NSRegularExpression(pattern: #"^[ABC][0-9]{2}[A-Z]?$"#)

    /// An EAD card on `page`, front or back or both, by its card number: from the zone on its
    /// back when its checks pass, which also give the USCIS #, the birth date that says whose it
    /// is, and the expiry; else from beside "Card#" on a front that says it is the card. Nil for
    /// any other page.
    static func workPermit(on page: PrintedPage, from path: String) -> VaultFind? {
        let zone = permitZone(in: page.lines)
        let isFront = page.saysAny(["employment authorization card"])
            || (page.squeezed.contains("card#") && page.squeezed.contains("uscis#"))
        guard zone != nil || isFront else { return nil }
        // The front's row under "Category Card#", or "USCIS# Category Card#": its tokens.
        let headerRow = page.lines.firstIndex { $0.lowercased().replacingOccurrences(of: " ", with: "").contains("card#") }
        let row = headerRow.flatMap { $0 + 1 < page.lines.count ? page.lines[$0 + 1] : nil } ?? ""
        let tokens = row.split(separator: " ").map(String.init)
        let printedCard = tokens.lazy.compactMap { token -> String? in
            let ns = token as NSString
            guard let match = printedCardNumber.firstMatch(in: token, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return ns.substring(with: match.range)
        }.first
        guard let card = zone?.card ?? printedCard else { return nil }
        let alien = zone?.alien ?? page.lines.lazy.compactMap { line -> String? in
            let ns = line as NSString
            guard let match = printedAlienNumber.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return (1...3).map { ns.substring(with: match.range(at: $0)) }.joined()
        }.first
        let printedCategory = tokens.first { category.firstMatch(in: $0, range: NSRange(location: 0, length: ($0 as NSString).length)) != nil }

        var details: [VaultDetail] = []
        if let alien { details.append(VaultDetail("USCIS #", .number(alien))) }
        if let printedCategory { details.append(VaultDetail("Category", .text(printedCategory))) }
        if let expires = zone?.expires { details.append(VaultDetail("Valid until", .date(expires))) }
        let role = zone != nil ? "EAD card" : "EAD card front"
        let facts = VaultReadFacts(category: .ead, born: zone?.born, issuer: "USA", form: printedCategory,
                                   dated: fileDate(path), validUntil: zone?.expires, details: details,
                                   sources: [VaultSource(path: path, role: role,
                                                         rank: zone != nil ? Rank.passportPage : Rank.cardFront)])
        var note = ["Work permit"]
        if let printedCategory { note.append("category \(printedCategory)") }
        if let expires = zone?.expires { note.append("valid to \(spelled(expires))") }
        return VaultFind(title: "Work permit (EAD)", value: card, note: sentence(note), facts: facts)
    }

    /// The card's zone, when both of its lines were read and every check passes: the USCIS #'s,
    /// the birth date's, the expiry's, and the overall check, which also covers the card number.
    static func permitZone(in lines: [String]) -> (card: String, alien: String, born: Date, expires: Date)? {
        let cleaned = lines.map(MachineZone.clean)
        for (index, first) in cleaned.enumerated() where first.hasPrefix("IAUSA") {
            let ns = first as NSString
            guard let one = permitNumberLine.firstMatch(in: first, range: NSRange(location: 0, length: ns.length)),
                  let line1 = padded(first, to: 30) else { continue }
            let alien = ns.substring(with: one.range(at: 1))
            guard MachineZone.checkDigit(alien) == Int(ns.substring(with: one.range(at: 2))) else { continue }
            let card = ns.substring(with: one.range(at: 3))
            for second in cleaned[(index + 1)...].prefix(2) {
                let sn = second as NSString
                guard let two = permitDatesLine.firstMatch(in: second, range: NSRange(location: 0, length: sn.length)) else { continue }
                let born = sn.substring(with: two.range(at: 1)), expiry = sn.substring(with: two.range(at: 4))
                guard MachineZone.checkDigit(born) == Int(sn.substring(with: two.range(at: 2))),
                      MachineZone.checkDigit(expiry) == Int(sn.substring(with: two.range(at: 5))) else { continue }
                // Line 1 from the number on, then line 2's birth, expiry and optional fields.
                let l2 = Array(second)
                let covered = String(Array(line1)[5..<30]) + String(l2[0..<7]) + String(l2[8..<15]) + String(l2[18..<29])
                guard MachineZone.checkDigit(covered) == Int(String(l2[29])),
                      let bornDate = yymmdd(born, future: false), let expires = yymmdd(expiry, future: true) else { continue }
                return (card, alien, bornDate, expires)
            }
        }
        return nil
    }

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

    /// "Your Global Entry membership number is 123456789", "Membership #123456789", "Known
    /// Traveler Number (KTN): 123456789", "PASSID 123456789": nine digits, which CBP calls a
    /// PASSID and TSA a Known Traveler Number.
    private static let travelerNumber = try! NSRegularExpression(
        pattern: #"(?:membership\s*(?:number\s*(?:is|:)?|#|no\.?)|known\s*traveler\s*number\s*(?:\(ktn\))?\s*(?:is|:)?|passid\s*:?)\s*\{?\s*([0-9]{9})(?![0-9])"#,
        options: [.caseInsensitive])

    /// The Known Traveler Number a trusted traveler program's letter gives: an approval's, or a
    /// conditional approval's, which is the same number. Only on a page that names Global Entry
    /// or a trusted traveler program, so a club's "membership number" is never one.
    static func knownTravelerNumbers(on page: PrintedPage, from path: String) -> [VaultFind] {
        guard page.saysAny(["global entry", "trusted traveler", "known traveler"]) else { return [] }
        let text = page.text
        let ns = text as NSString
        let lower = text.lowercased()
        // A conditional approval gives the number before the interview: "Once your account is
        // approved, this will become your Known Traveler Number".
        let conditional = lower.contains("conditional") || lower.contains("once your account is approved")
            || (path as NSString).lastPathComponent.lowercased().contains("conditional")
        let program = lower.contains("global entry") ? "Global Entry" : "Trusted traveler"
        var seen = Set<String>()
        return travelerNumber.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            let value = ns.substring(with: match.range(at: 1))
            guard seen.insert(value).inserted else { return nil }
            let facts = VaultReadFacts(category: .knownTraveler, issuer: "USA", form: program, dated: fileDate(path),
                                       details: [VaultDetail("Program", .text(program))],
                                       sources: [VaultSource(path: path, role: conditional ? "Conditional approval" : "Approval",
                                                             rank: conditional ? Rank.receiptNotice : Rank.approval)])
            return VaultFind(title: program, value: value, note: sentence(["\(program) Known Traveler Number"]), facts: facts)
        }
    }
}
