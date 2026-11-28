import Foundation

/// One card for every statement going to the same account folder: "10 Brookes statements →
/// Traditional IRA 9312", filed with one click and undone with one ⌘Z (design §5.1). Files matched
/// to an account by the number their page prints group; so, as a second pass, do Claude's
/// suggestions sending files to the same folder for the same reason ("Fairmont statement · 6
/// files"), which carry no account. Everything else stays a card of its own, and so does a file
/// that is the only one for its folder.
public struct FilingCardGroup: Identifiable, Sendable, Equatable {
    /// The account root and the folder the members go to; for Claude's suggestions, the folder and
    /// the reason.
    public var id: String {
        guard let account else {
            return "ai\u{0}" + destination.path + "\u{0}" + destination.confidence.rawValue + "\u{0}"
                + FilingCardGrouping.reasonKey(destination)
        }
        return account.root + "\u{0}" + destination.path + "\u{0}" + destination.confidence.rawValue + "\u{0}" + account.ending
            + "\u{0}" + account.kind.rawValue
    }
    /// nil for a group of Claude's suggestions: what they share is the folder and the reason.
    public let account: FilingAccount?
    /// Claude's reason the members share ("Fairmont statement"), for a group without an account.
    public var reason: String? {
        account == nil ? destination.reasons.first?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }
    /// The shared home: the first member's best, which every member's best equals.
    public let destination: FilingDestination
    /// The files to move, in name order.
    public let members: [FilingSuggestion]
    /// Members whose document is already in the tree; not moved by File N.
    public var alreadyFiled: [FilingSuggestion] { members.filter(\.isAlreadyFiled) }
    /// Members that are another member's identical copy; not moved by File N.
    public var copies: [FilingSuggestion] { members.filter { $0.duplicateOf != nil } }
    /// What File N moves.
    public var toFile: [FilingSuggestion] { members.filter { !$0.isAlreadyFiled && $0.duplicateOf == nil } }

    /// Every other account File N copies into, across all the members, one per account.
    public var allCopies: [FilingCopy] {
        var seen = Set<String>()
        return toFile.flatMap { $0.best?.alsoCopiesTo ?? [] }.filter { seen.insert($0.account.root).inserted }
    }

    /// The statements' periods, earliest and latest, from their proposed names or file names.
    public var dateRange: (first: DocumentFacts.Period, last: DocumentFacts.Period)? {
        let periods = members.compactMap { s in
            StatementFamily.period(ofName: s.best?.proposedName ?? s.fileName, folder: "")
                ?? StatementFamily.period(ofName: s.fileName, folder: "")
        }
        guard let first = periods.min(), let last = periods.max() else { return nil }
        return (first, last)
    }
}

public enum FilingCardItem: Identifiable, Sendable, Equatable {
    case single(FilingSuggestion)
    case group(FilingCardGroup)

    public var id: String {
        switch self {
        case .single(let s): return s.id
        case .group(let g): return "group:" + g.id
        }
    }

    public var suggestions: [FilingSuggestion] {
        switch self {
        case .single(let s): return [s]
        case .group(let g): return g.members
        }
    }
}

public enum FilingCardGrouping {
    /// `suggestions` as cards, keeping their order: files matched to the same account and going to
    /// the same folder at the same confidence become one group card where the first of them stood.
    /// A second pass groups Claude's suggestions, which carry no account, by folder, confidence and
    /// reason: "AB&T bill" six times into one folder is one decision, not six. `pulledOut` are files
    /// the user took out of a group; they stay cards of their own.
    public static func items(_ suggestions: [FilingSuggestion], pulledOut: Set<String> = []) -> [FilingCardItem] {
        func key(_ s: FilingSuggestion) -> String? {
            guard !pulledOut.contains(s.id), let best = s.best, best.confidence >= .medium else { return nil }
            guard let account = best.account else {
                // Claude's only: the engine's own unmatched homes give reasons too general to title
                // a card ("Similar files are here"). The same reason, so a 1099 and a statement
                // Claude sent to one folder stay apart.
                let reason = reasonKey(best)
                guard best.fromAI, !reason.isEmpty else { return nil }
                return "ai\u{0}" + best.path + "\u{0}" + best.confidence.rawValue + "\u{0}" + reason
            }
            // The same own number too: a card says "account ••X on page 1 of all N".
            // And the same kind: a 1099 doesn't join "3 Brookes statements".
            return account.root + "\u{0}" + best.path + "\u{0}" + best.confidence.rawValue + "\u{0}" + account.ending
                + "\u{0}" + account.kind.rawValue
        }
        var members: [String: [FilingSuggestion]] = [:]
        for s in suggestions { if let k = key(s) { members[k, default: []].append(s) } }
        var emitted = Set<String>()
        var out: [FilingCardItem] = []
        for s in suggestions {
            guard let k = key(s), let group = members[k], group.count >= 2 else { out.append(.single(s)); continue }
            guard emitted.insert(k).inserted, let best = group[0].best else { continue }
            out.append(.group(FilingCardGroup(account: best.account, destination: best,
                                              members: group.sorted { $0.fileName < $1.fileName })))
        }
        return out
    }

    /// A Claude home's first reason, as grouping compares it: trimmed, case and width folded.
    static func reasonKey(_ destination: FilingDestination) -> String {
        (destination.reasons.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }
}
