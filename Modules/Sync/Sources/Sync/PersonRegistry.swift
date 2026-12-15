import Foundation

/// One member of the household the tree files for.
///
/// The tree already has a folder for each of them in every category; a record is what lets *Mom*
/// and *Granny* be one person, and "Mother I Maiden" on a PAN card resolve to the folder called
/// `Mother`.
public struct Person: Sendable, Equatable, Identifiable {
    /// Stable identity, never displayed; survives renames and added variants. A `let`, unlike the
    /// rest: `axes.person` and saved rules resolve through it, so a rename must not orphan them.
    public let id: String
    /// What the tree calls them: the folder name, usually a first name.
    public var displayName: String
    /// `me`, `wife`, `daughter`, …: orders the roster (``PeopleOrder``) and is otherwise for display.
    public var relationship: String?
    /// Every full form a document might print: "Mother Maiden", "Mother I Maiden", "Mother
    /// Father". Matching tries these before any single word.
    public var fullNames: [String]
    /// What the tree calls them when not using their name: "Mom", "Mother".
    public var aliases: [String]

    public init(id: String, displayName: String, relationship: String? = nil,
                fullNames: [String] = [], aliases: [String] = []) {
        self.id = id
        self.displayName = displayName
        self.relationship = relationship
        self.fullNames = fullNames
        self.aliases = aliases
    }

    /// Every name form this person answers to: display name, full names, aliases, in that order.
    ///
    /// One definition for "what does this person go by": the token index and phrase list are
    /// built from it, `displayForm(of:person:)`, `tokenBreakdown(for:)` and `othersSharing` read
    /// it, and ``FolderSurveyBuilder`` matches folder names against it. Separate copies would let a
    /// new form reach some and not others.
    ///
    /// Order is part of the contract: the display name leads, since the matched form is the one
    /// shown back to the user.
    public var nameForms: [String] { [displayName] + fullNames + aliases }

    /// An id derived from a display name: lowercased ASCII words joined by `-`, or `person` when
    /// the name yields nothing usable (a name only in a non-Latin script).
    ///
    /// Not a UUID: people read these ids in `people.json` and compare them with `axes.person` by
    /// eye. Uniqueness is ``PeopleStore``'s job, since only it knows the rest of the roster.
    public static func idCandidate(from displayName: String) -> String {
        let words = PersonRegistry.words(displayName)
        return words.isEmpty ? "person" : words.joined(separator: "-")
    }
}

extension Person: Codable {
    private enum Key: String, CodingKey, CaseIterable {
        case id, displayName, relationship, fullNames, aliases
    }

    /// The keys of a person record this build models: everything `init(from:)` reads and
    /// `encode(to:)` writes, deliberately the same set. Derived from `Key`, so a new field can't be
    /// missed here, which would make ``PeopleStore`` carry a key it writes and prefer the stale
    /// carried copy forever.
    static let modelledKeys: Set<String> = Set(Key.allCases.map(\.rawValue))
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? id
        relationship = try c.decodeIfPresent(String.self, forKey: .relationship)
        fullNames = try c.decodeIfPresent([String].self, forKey: .fullNames) ?? []
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
    }

    /// Written back in the shape the file already has, with empty collections omitted: the file
    /// is read and hand-edited, and `"aliases": []` on most people is noise.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(id, forKey: .id)
        try c.encode(displayName, forKey: .displayName)
        try c.encodeIfPresent(relationship, forKey: .relationship)
        if !fullNames.isEmpty { try c.encode(fullNames, forKey: .fullNames) }
        if !aliases.isEmpty { try c.encode(aliases, forKey: .aliases) }
    }
}

/// One person named by a piece of text, and what named them.
public struct PersonMatch: Sendable, Equatable {
    public let personId: String
    /// The name form that matched, spelled as the roster spells it: "Daughter Father", "Mom".
    public let form: String
    /// The words it consumed, in order.
    public let words: [String]
    /// Whether a multi-word form matched (which is what makes a shared surname safe), or a single
    /// distinctive word did.
    public let isPhrase: Bool

    public init(personId: String, form: String, words: [String], isPhrase: Bool) {
        self.personId = personId
        self.form = form
        self.words = words
        self.isPhrase = isPhrase
    }
}

/// A word that names somebody in the roster but was spent inside a longer name.
///
/// The most useful thing an explanation can say: "Father" in "Daughter Father" would have named
/// her father, and didn't, because the phrase claimed it first.
public struct AbsorbedWord: Sendable, Equatable {
    public let word: String
    /// The person it would have named on its own.
    public let wouldHaveNamed: String
    /// The longer form that claimed it.
    public let absorbedInto: String

    public init(word: String, wouldHaveNamed: String, absorbedInto: String) {
        self.word = word
        self.wouldHaveNamed = wouldHaveNamed
        self.absorbedInto = absorbedInto
    }
}

/// The outcome of matching one piece of text: who it names, and what it nearly named.
public struct PersonMatchReport: Sendable, Equatable {
    public let matches: [PersonMatch]
    public let absorbed: [AbsorbedWord]

    public init(matches: [PersonMatch], absorbed: [AbsorbedWord]) {
        self.matches = matches
        self.absorbed = absorbed
    }

    public static let empty = PersonMatchReport(matches: [], absorbed: [])
    public var isEmpty: Bool { matches.isEmpty }
}

/// The household, compiled for matching.
///
/// A household's names overlap: "Father" is one person's first name and others' surname, so a
/// token intersection reads "Daughter Father" as two people. So matching is phrase-first, longest
/// wins, and a match consumes its span: the surname in "Daughter Father" is spent on Daughter.
/// What remains is attributed only where it can't mislead: a token unique to one person (`maiden`,
/// `granny`), or a shared token standing alone that is exactly one person's first name (`elder`
/// alone is Dad).
///
/// The strong/weak split is computed from the registry, never hand-maintained, so adding a person
/// or a variant re-derives it.
public struct PersonRegistry: Sendable {

    /// Where the roster came from, shown in Settings: "seeded from your folder names" and "from
    /// the file you wrote" are different claims about how much the app knows.
    public enum Source: String, Sendable, Equatable {
        /// Read from `people.json`.
        case file
        /// Derived from the profile's `axes.person` values and alias map: no full names, so phrase
        /// matching has only the folder labels.
        case profileAxis
    }

    public let people: [Person]
    public let source: Source
    /// Ids that arrived more than once and were collapsed to one record, sorted and unique.
    /// `people` is already repaired, so this is the only way `PeopleStore`'s load-time warning can
    /// see a repeated id. Usually empty.
    public let repeatedIds: [String]

    struct Phrase: Sendable {
        let tokens: [String]
        let id: String
        /// The form exactly as registered ("Mother I Maiden", not `mother i maiden`), so an
        /// explanation quotes what the user typed rather than the tokenizer's view of it.
        let display: String
    }

    /// Multi-word name forms, longest first.
    let phrases: [Phrase]
    /// Single token → the one person whose names contain it. Absent when shared.
    let strong: [String: String]
    /// Shared single token → the one person whose first name it is: the reading used when the
    /// token stands alone. Absent when two people share the first name too.
    let given: [String: String]
    /// Person → the words they go by (``named(by:)``): ``leadWords(of:)``, names and aliases both.
    let leads: [String: Set<String>]
    /// Person → the given names among ``leads``: the ones a paper shortens to an initial, or a
    /// scan misreads. What the tree calls them otherwise ("Mom") is never printed that way.
    let nameLeads: [String: Set<String>]
    /// Person → every whole word of every name of theirs, a title in front of one left out.
    let nameWords: [String: Set<String>]
    /// Every whole word of anyone's names.
    let everyWord: Set<String>
    /// Person → each name of theirs as its words, a title in front left out.
    let nameForms: [String: [[String]]]
    /// Person → the first letter of each word their papers print: of what the tree calls them and
    /// their full names, never of an alias ("Grandad").
    let paperInitials: [String: [String: Set<String>]]
    /// Person → the words their names end with that they do not go by: where a surname is.
    let surnames: [String: Set<String>]
    /// The words of somebody's names that they do not go by: surnames and middle names. One
    /// that someone else does go by is a father's given name under a patronymic.
    let familyWords: Set<String>
    /// A first name two people share → the one the tree calls by that word alone, and the
    /// others. Weaker than ``given``: it yields to any word on the line that is one of the
    /// others' and not theirs (``explain(in:)``).
    let givenAlone: [String: (id: String, sharers: [String])]

    public var isEmpty: Bool { people.isEmpty }

    public init(people: [Person], source: Source = .file) {
        // From here on an id names exactly one person. A hand-edited `people.json` can repeat an
        // id (the in-app paths can't), and each reader would then answer differently. Worse,
        // `givenClaims` publishes only a given name claimed by one id, so a duplicate would
        // disable that person's given-name matching. Last record wins, as `PeopleStore` warns at
        // load, at the first one's position, so the repair doesn't reorder the roster.
        let deduped = PersonRegistry.uniqueById(people)
        self.people = deduped
        self.source = source
        self.repeatedIds = PersonRegistry.repeatedIds(in: people)
        var phraseList: [Phrase] = []
        var tokensByPerson: [String: Set<String>] = [:]
        var givenClaims: [String: [String]] = [:]
        var leadWords: [String: Set<String>] = [:]
        var givenNames: [String: Set<String>] = [:]
        var said: [String: Set<String>] = [:]
        var forms: [String: [[String]]] = [:]
        var lastWords: [String: Set<String>] = [:]
        var initials: [String: [String: Set<String>]] = [:]
        var family = Set<String>()
        // A first name two people share is the one's the tree calls by that word and nothing
        // more: with "Anna" and "Anna Lindqvist" in People, "Anna" alone is the first.
        var exactClaims: [String: [String]] = [:]
        for p in deduped {
            var tokens = Set<String>()
            for name in p.nameForms {
                let words = PersonRegistry.words(name)
                // Initials ("Mother I Maiden") stay in the phrase but are never standalone keys.
                for w in words where w.count >= 2 { tokens.insert(w) }
                if words.count >= 2 {
                    phraseList.append(Phrase(tokens: words, id: p.id, display: name))
                }
            }
            let lead = PersonRegistry.leadWords(of: p)
            leadWords[p.id] = lead.names.union(lead.aliases)
            givenNames[p.id] = lead.names
            tokensByPerson[p.id] = tokens
            let called = PersonRegistry.untitled(PersonRegistry.words(p.displayName)).first
            let written = p.nameForms.map { PersonRegistry.untitled(PersonRegistry.words($0), keeping: called) }
                .filter { !$0.isEmpty }
            let goesBy = lead.names.union(lead.aliases)
            forms[p.id] = written
            // Initial → the words it stands for, so a word can be left out of its own initial.
            for word in written.prefix(1 + p.fullNames.count).joined() where word.count >= 2 {
                initials[p.id, default: [:]][String(word.prefix(1)), default: []].insert(word)
            }
            said[p.id] = Set(written.joined().filter { $0.count >= 2 })
            lastWords[p.id] = Set(written.compactMap { $0.count >= 2 ? $0.last : nil }).subtracting(goesBy)
            family.formUnion(said[p.id, default: []].subtracting(goesBy))
            let shown = PersonRegistry.words(p.displayName)
            if let first = shown.first, first.count >= 2 {
                givenClaims[first, default: []].append(p.id)
                if shown.count == 1 { exactClaims[first, default: []].append(p.id) }
            }
        }
        var owners: [String: Set<String>] = [:]
        for (id, tokens) in tokensByPerson {
            for t in tokens { owners[t, default: []].insert(id) }
        }
        var strongMap: [String: String] = [:]
        for (token, ids) in owners where ids.count == 1 { strongMap[token] = ids.first! }
        strong = strongMap
        var givenMap: [String: String] = [:]
        var alone: [String: (id: String, sharers: [String])] = [:]
        for (token, claims) in givenClaims where (owners[token]?.count ?? 0) > 1 {
            if claims.count == 1 {
                givenMap[token] = claims[0]
            } else if let exact = exactClaims[token], exact.count == 1 {
                alone[token] = (exact[0], claims.filter { $0 != exact[0] })
            }
        }
        given = givenMap
        givenAlone = alone
        leads = leadWords
        nameLeads = givenNames
        nameWords = said
        everyWord = said.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        nameForms = forms
        surnames = lastWords
        paperInitials = initials
        familyWords = family
        phrases = phraseList.sorted {
            $0.tokens.count != $1.tokens.count ? $0.tokens.count > $1.tokens.count
                                               : $0.tokens.lexicographicallyPrecedes($1.tokens)
        }
    }

    /// The ids that appear more than once in `people`, sorted and unique.
    ///
    /// Read off the raw list, before `uniqueById` collapses it and leaves nothing to count.
    static func repeatedIds(in people: [Person]) -> [String] {
        var seen = Set<String>()
        var repeated = Set<String>()
        for p in people where !seen.insert(p.id).inserted { repeated.insert(p.id) }
        return repeated.sorted()
    }

    /// One record per id: the last one listed, at the first one's position.
    ///
    /// `internal` so tests can check what it keeps: a whole record, not a merge. A union of two
    /// records' name forms is a person neither entry describes, and would contradict the load-time
    /// warning that says which one wins.
    static func uniqueById(_ people: [Person]) -> [Person] {
        var positions: [String: Int] = [:]
        var kept: [Person] = []
        for p in people {
            if let at = positions[p.id] {
                kept[at] = p            // later record wins, earlier slot keeps the order
            } else {
                positions[p.id] = kept.count
                kept.append(p)
            }
        }
        return kept
    }

    /// The people this text names, as registry ids.
    ///
    /// Runs its own tokenizer over the raw string rather than taking tokens: `nameTokens` and
    /// `FilingRouter.tokenize` disagree (camelCase), and phrase matching needs word order, which a
    /// set of tokens has lost.
    public func detect(in text: String) -> Set<String> {
        Set(explain(in: text).matches.map(\.personId))
    }

    /// The words a person goes by, read off how their names are written rather than declared:
    /// - `names`: the first word of what the tree calls them, and the word each full name starts
    ///   with, unless that full name may be written surname first: the name the tree calls them
    ///   comes later in it ("Lindqvist Sigrid", "Eriksson Anna Maria"), or it starts with a word
    ///   another name of theirs ends with. Someone the tree calls by a middle name ("Majken", of
    ///   "Ingrid Majken Holm") looks the same, so their first name is not gone by either: the
    ///   name as written is still theirs (``named(by:)``), and a relative's never is.
    /// - `aliases`: the first word of each alias ("Mom").
    ///
    /// Never a middle name, a surname, a title or an initial.
    static func leadWords(of person: Person) -> (names: Set<String>, aliases: Set<String>) {
        let shown = untitled(words(person.displayName)).first
        let forms = person.nameForms.map { untitled(words($0), keeping: shown) }
        let lasts = Set(forms.compactMap { $0.count >= 2 ? $0.last : nil })
        var names = Set<String>()
        if let shown { names.insert(shown) }
        for name in person.fullNames {
            let all = untitled(words(name), keeping: shown)
            guard let first = all.first, first != shown else { continue }
            if let shown, all.dropFirst().contains(shown) { continue }
            if lasts.contains(first) { continue }
            names.insert(first)
        }
        let aliases = Set(person.aliases.compactMap { untitled(words($0)).first })
        return (names.filter { $0.count >= 2 }, aliases.filter { $0.count >= 2 })
    }

    /// Words a name line prints that are no part of the name. One that is a word of somebody's
    /// name in People stays a name.
    static let titles: Set<String> = ["mr", "mrs", "ms", "miss", "mx", "dr", "shri", "smt", "sri"]

    /// What follows a name behind a comma and is no given name: "Holm, Jr."
    static let suffixes: Set<String> = ["jr", "sr", "ii", "iii", "iv"]

    /// A name's words with the titles in front of it dropped ("Dr. Anna Eriksson"), unless the
    /// title is all there is, or is what the tree calls them (`shown`).
    static func untitled(_ words: [String], keeping shown: String? = nil) -> [String] {
        var words = words[...]
        while words.count > 1, let first = words.first, titles.contains(first), first != shown {
            words = words.dropFirst()
        }
        return Array(words)
    }

    /// One holder's name off a name line.
    struct PrintedName: Equatable {
        /// Its words as a name is said, given names first: what follows a comma leads.
        var words: [String]
        /// Its words as printed, when a comma put the surname first; nil when it was read
        /// straight off, and nothing says which order it is in.
        var surnameFirst: [String]?
    }

    /// The holders a name line prints: joint holders apart ("… and …", "… or …", "&", ";"), and
    /// each one's words in the order a name is said, so "ERIKSSON, ANNA MARIA" is Anna Maria
    /// Eriksson. A comma before a suffix ("Holm, Jr.") turns nothing round.
    static func holders(in line: String) -> [PrintedName] {
        let spaced = line.replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: ";", with: " and ")
        let chunks = spaced.split(whereSeparator: \.isWhitespace).map(String.init)
        var groups: [[String]] = [[]]
        for (index, chunk) in chunks.enumerated() {
            let joins = ["and", "or"].contains(chunk.lowercased())
            // "Or Holm" is a name, and so is a line's last word: a joint line has a holder each side.
            if joins, groups[groups.count - 1].contains(where: { !words($0).isEmpty }),
               chunks[(index + 1)...].contains(where: { !["and", "or"].contains($0.lowercased()) && !words($0).isEmpty }) {
                groups.append([])
            } else {
                groups[groups.count - 1].append(chunk)
            }
        }
        return groups.compactMap { group in
            let text = group.joined(separator: " ")
            let halves = text.split(separator: ",", omittingEmptySubsequences: false).map { words(String($0)) }
            if halves.count == 2, !halves[0].isEmpty, !halves[1].isEmpty,
               !halves[1].allSatisfy(suffixes.contains) {
                return PrintedName(words: halves[1] + halves[0], surnameFirst: halves[0] + halves[1])
            }
            let all = words(text)
            return all.isEmpty ? nil : PrintedName(words: all, surnameFirst: nil)
        }
    }

    /// Who a printed personal name is: a line known to be one person's name, as the holder on an
    /// ID is. Stricter than ``detect(in:)``, which reads any text. In a file's name a surname only
    /// one person has says the paper is theirs; on a name line it says only that the holder is of
    /// their family: "Greta Lindqvist" is not Sigrid, the one Lindqvist in People, and under a
    /// patronymic neither is "Henrik Lindqvist", her father, though both words are in her name.
    ///
    /// The line names a person in one of four ways, and no other:
    /// - **A name of theirs as written**, word for word, each whole or cut to its initial:
    ///   "Sigrid H. Lindqvist" and "S. H. Lindqvist" for Sigrid Henrik Lindqvist.
    /// - **A name they go by** (``leads``) with nothing before it but their own names: "Sigrid
    ///   Lindqvist", "LINDQVIST, SIGRID", "Sigrid Holm". "Henrik Sigrid" is a Henrik. When the
    ///   name is also a surname or middle name of someone else in People, as a father's given
    ///   name is under a patronymic, it takes more: another word of theirs beside it, or nothing
    ///   else on the line, and no initial before it that is not their own. So "Henrik Lindqvist"
    ///   is Henrik, and "HENRIK OLOF" and "O. Henrik" are not: an Olof Henrik is as likely.
    /// - **The initial of a given name**, where a given name is printed, when every whole word
    ///   on the line is theirs: "S. Lindqvist", "LINDQVIST S". Not "G. Lindqvist", "S. Greta
    ///   Lindqvist" or "Henrik S. Lindqvist".
    /// - **A given name a scan misread** (``misread(_:as:)``), four letters or more, the word
    ///   nobody's name in People, and every other word theirs: "Sigrld Lindqvist".
    ///
    /// A comma puts the surname first, so what follows it is read as the given names. When the
    /// line fits two people, it is the one more of whose names it prints ("Anna Lindqvist" with
    /// two Annas in People); a tie names both, and the caller has no one. Joint holders are each
    /// read alone (``holders(in:)``).
    public func named(by printedName: String) -> Set<String> {
        var named = Set<String>()
        for holder in PersonRegistry.holders(in: printedName) {
            named.formUnion(goingBy(holder))
        }
        return named
    }

    /// ``named(by:)`` for one holder.
    private func goingBy(_ holder: PrintedName) -> Set<String> {
        func untitled(_ line: [String]) -> [String] {
            line.filter { !PersonRegistry.titles.contains($0) || everyWord.contains($0) }
        }
        let name = PrintedName(words: untitled(holder.words), surnameFirst: holder.surnameFirst.map(untitled))
        guard name.words.contains(where: { $0.count >= 2 }) else { return [] }
        var most = 0
        var winners = Set<String>()
        for person in people {
            guard let printed = namesPrinted(of: person.id, in: name) else { continue }
            if printed > most {
                most = printed
                winners = [person.id]
            } else if printed == most {
                winners.insert(person.id)
            }
        }
        return winners
    }

    /// How many of the name's whole words are this person's names, or nil when it is not their
    /// name (``named(by:)``).
    private func namesPrinted(of id: String, in name: PrintedName) -> Int? {
        guard let theirs = nameWords[id], let leads = leads[id], let given = nameLeads[id],
              let forms = nameForms[id] else { return nil }
        let words = name.words
        let whole = words.filter { $0.count >= 2 }
        let covered = whole.count(where: theirs.contains)

        // A name of theirs as written.
        if forms.contains(where: { form in
            PersonRegistry.prints(form, as: words) || name.surnameFirst.map { PersonRegistry.prints(form, as: $0) } == true
        }) { return covered }

        // A name they go by.
        if let at = words.firstIndex(where: leads.contains) {
            let before = words[..<at]
            guard before.allSatisfy({ $0.count < 2 || theirs.contains($0) }) else { return nil }
            if familyWords.contains(words[at]) {
                // An initial before it stands for another word of theirs, as a father's name does
                // in front of a given one ("H. Sigrid"); any other is somebody else's given name.
                let lead = words[at]
                let initials = paperInitials[id] ?? [:]
                guard before.allSatisfy({ $0.count >= 2 || initials[$0]?.contains(where: { $0 != lead }) == true }),
                      covered >= 2 || whole.count == 1 else { return nil }
            }
            return covered
        }

        // The initial of a given name, where a given name is printed.
        let others = whole.filter { !theirs.contains($0) }
        if others.isEmpty {
            func isGiven(_ word: String) -> Bool { word.count == 1 && given.contains { $0.hasPrefix(word) } }
            if let first = words.first, isGiven(first) { return covered }
            // Surname first with no comma: "LINDQVIST S".
            let surname = words.prefix { $0.count >= 2 }
            if name.surnameFirst == nil, !surname.isEmpty, surname.count < words.count,
               surname.allSatisfy({ surnames[id]?.contains($0) == true }), isGiven(words[surname.count]) {
                return covered
            }
            return nil
        }

        // A given name a scan misread.
        guard others.count == 1, whole.count >= 2, let read = others.first, read.count >= 4,
              !everyWord.contains(read),
              given.contains(where: { $0.count >= 4 && PersonRegistry.misread($0, as: read) }) else { return nil }
        return covered + 1
    }

    /// Whether `printed` is the name `form`, word for word, each one whole or cut to its initial,
    /// and one at least whole.
    static func prints(_ form: [String], as printed: [String]) -> Bool {
        guard form.count == printed.count else { return false }
        var whole = false
        for (word, said) in zip(form, printed) {
            if word == said {
                whole = whole || word.count >= 2
            } else if said.count != 1 || !word.hasPrefix(said) {
                return false
            }
        }
        return whole
    }

    /// Letters and digits a scan takes for one another.
    static let lookAlikes: [Set<Character>] = [["i", "l", "1"], ["o", "0"], ["u", "v"], ["s", "5"],
                                               ["b", "8"], ["z", "2"], ["g", "6", "9"]]

    /// Whether a scan could have read `name` as `read`: one letter taken for its look-alike
    /// ("Sigrld", "S1grid"), or "rn" for "m" ("Bemard"). Not any one letter off: Erika is not
    /// Erik, and Anne is not Anna.
    static func misread(_ name: String, as read: String) -> Bool {
        guard name != read else { return false }
        let (a, b) = (Array(name), Array(read))
        if a.count == b.count {
            let differing = zip(a, b).filter { $0 != $1 }
            guard differing.count == 1, let (was, seen) = differing.first else { return false }
            return lookAlikes.contains { $0.contains(was) && $0.contains(seen) }
        }
        return abs(a.count - b.count) == 1
            && name.replacingOccurrences(of: "rn", with: "m") == read.replacingOccurrences(of: "rn", with: "m")
    }

    /// Who a folder's name says its papers are: a whole name of theirs, or a name of theirs with
    /// a name they go by somewhere in it. Never a surname alone, which is a family's folder
    /// ("Lindqvist"), or a relative's ("Greta Lindqvist", when Sigrid is the one Lindqvist in
    /// People). A folder's name is not known to be a name, so its order says nothing: "Olof
    /// Henrik" is still Henrik's.
    public func named(inFolder name: String) -> Set<String> {
        let present = Set(PersonRegistry.words(name))
        return Set(explain(in: name).matches.filter { match in
            match.isPhrase || leads[match.personId]?.isDisjoint(with: present) == false
        }.map(\.personId))
    }

    /// The same matching, with its reasoning kept.
    ///
    /// `detect` is defined in terms of this, so the explanation shown to the user ("who would
    /// this file be attributed to, and why") can never disagree with the engine. There is one
    /// matcher; `detect` throws the reasons away.
    public func explain(in text: String) -> PersonMatchReport {
        guard !people.isEmpty else { return .empty }
        let tokens = PersonRegistry.words(text)
        guard !tokens.isEmpty else { return .empty }

        var consumedBy = [Phrase?](repeating: nil, count: tokens.count)
        var matches: [PersonMatch] = []
        for phrase in phrases where phrase.tokens.count <= tokens.count {
            var i = 0
            while i + phrase.tokens.count <= tokens.count {
                var isMatch = true
                for j in 0..<phrase.tokens.count
                where consumedBy[i + j] != nil || tokens[i + j] != phrase.tokens[j] {
                    isMatch = false
                    break
                }
                if isMatch {
                    for j in 0..<phrase.tokens.count { consumedBy[i + j] = phrase }
                    matches.append(PersonMatch(personId: phrase.id, form: phrase.display,
                                               words: phrase.tokens, isPhrase: true))
                    i += phrase.tokens.count
                } else {
                    i += 1
                }
            }
        }

        // Words a longer name spent, and who they would have named: `father` inside "Daughter
        // Father" would otherwise name her father too. This is the core of the explanation.
        var absorbed: [AbsorbedWord] = []
        for (i, token) in tokens.enumerated() {
            guard let phrase = consumedBy[i] else { continue }
            guard let wouldName = strong[token] ?? given[token], wouldName != phrase.id else { continue }
            if absorbed.contains(where: { $0.word == token && $0.absorbedInto == phrase.display }) { continue }
            absorbed.append(AbsorbedWord(word: token, wouldHaveNamed: wouldName,
                                         absorbedInto: phrase.display))
        }

        for (i, t) in tokens.enumerated() where consumedBy[i] == nil && t.count >= 2 {
            guard let id = strong[t] ?? given[t] ?? calledAlone(t, among: tokens) else { continue }
            // Compared on `words`, not `form`: `form` is the roster's spelling (`Mom`) and `t` is
            // lowercased, so comparing `form` would list `Mom - Mom passport.pdf`'s match twice.
            if matches.contains(where: { $0.personId == id && !$0.isPhrase && $0.words == [t] }) { continue }
            matches.append(PersonMatch(personId: id, form: displayForm(of: t, person: id),
                                       words: [t], isPhrase: false))
        }
        return PersonMatchReport(matches: matches, absorbed: absorbed)
    }

    /// Who a first name two people share means when it is not inside a whole name: the one the
    /// tree calls by that word alone, unless the text carries a word of the other's that is not
    /// theirs: in "Lindqvist, Anna" the surname has said which Anna.
    private func calledAlone(_ token: String, among tokens: [String]) -> String? {
        guard let alone = givenAlone[token] else { return nil }
        let own = nameWords[alone.id] ?? []
        for other in alone.sharers {
            guard let theirs = nameWords[other] else { continue }
            if tokens.contains(where: { theirs.contains($0) && !own.contains($0) }) { return nil }
        }
        return alone.id
    }

    /// A single matched word, spelled the way the roster spells it: `Mom`, not `mom`.
    private func displayForm(of token: String, person id: String) -> String {
        guard let p = people.first(where: { $0.id == id }) else { return token }
        for name in p.nameForms
        where PersonRegistry.words(name) == [token] {
            return name
        }
        return token
    }

    /// Who a document is about, from its name and — only when its name says nothing — its text.
    ///
    /// One precedence rule, in one place. The filename is the user's own label; a page-1 mention
    /// is testimony (an application prints its sponsor, an affidavit a witness). So a name that
    /// declares a person decides alone, and the page is read only when the name names nobody,
    /// which is what gives `Scan 2026-08-02.pdf` any attribution. The cross-person veto and the
    /// `personIs` rule condition both come here.
    public func attribute(fileName: String, pageSample: String?,
                          identity: PersonIdentityIndex? = nil) -> Set<String> {
        attribution(fileName: fileName, pageSample: pageSample, identity: identity).people
    }

    /// Which tier of ``attribution(fileName:pageSample:identity:)`` produced the answer.
    ///
    /// The tiers are not equally believable, so surfaces must say which one spoke: "named in the
    /// file" and "page 1 reads" are different claims for a review row to put to the user.
    public enum AttributionTier: String, Sendable, Equatable {
        /// Nobody was named by anything.
        case none
        /// The file's own name: the user's own label, and the only tier that can claim a document
        /// on its own.
        case fileName
        /// Page 1 named them. Testimony, not a label: a joint bank form names a nominee, an invoice
        /// the payer. Worth reviewing, never assuming (``PersonFiles``).
        case pageText
        /// An identifier the person's folders have received. Never above a name anybody wrote.
        case identifier
    }

    /// Who a document is about, and which tier said so.
    ///
    /// ``attribute(fileName:pageSample:identity:)`` is this with the tier thrown away, so there is
    /// one implementation of the precedence rule, shared by the cross-person veto, the `personIs`
    /// rule condition and the person gather.
    public func attribution(fileName: String, pageSample: String?,
                            identity: PersonIdentityIndex? = nil)
        -> (people: Set<String>, tier: AttributionTier) {
        let named = detect(in: (fileName as NSString).deletingPathExtension)
        if !named.isEmpty { return (named, .fileName) }
        guard let pageSample else { return ([], .none) }
        let byName = detect(in: pageSample)
        if !byName.isEmpty { return (byName, .pageText) }
        // Last, and only when nothing was named: an account number is strong evidence in an image
        // scan but the most surprising to be attributed by, so it never overrides a written name.
        let byId = identity?.people(in: pageSample) ?? []
        return byId.isEmpty ? ([], .none) : (byId, .identifier)
    }

    /// The person a profile's `axes.person` value names, or nil when the registry can't say,
    /// including when it names two, which must not resolve arbitrarily.
    public func person(forAxisValue value: String) -> String? {
        let ids = detect(in: value)
        return ids.count == 1 ? ids.first : nil
    }

    /// A registry from a profile with no `people.json`: one person per canonical axis value, with
    /// aliases attached to the person they resolve to. More than a fallback: without the alias map,
    /// `Mom - passport.pdf` would be vetoed from the folder whose axis says `granny`.
    public static func seeded(from profile: FolderProfile) -> PersonRegistry {
        var aliasesByCanonical: [String: [String]] = [:]
        for (alias, canonical) in profile.personAliases {
            aliasesByCanonical[canonical, default: []].append(alias)
        }
        var ids = profile.personTokens
        ids.subtract(profile.personAliases.keys)
        ids.formUnion(aliasesByCanonical.keys)
        let people = ids.sorted().map { id in
            Person(id: id, displayName: id, aliases: aliasesByCanonical[id]?.sorted() ?? [])
        }
        return PersonRegistry(people: people, source: .profileAxis)
    }

    /// Every word this person is known by, split into those that identify them on their own and
    /// those another household member also answers to. Derived, never stored, since adding a
    /// person can demote a token to shared. Settings shows this.
    public func tokenBreakdown(for id: String) -> (unique: [String], shared: [String]) {
        guard let p = people.first(where: { $0.id == id }) else { return ([], []) }
        var tokens = Set<String>()
        for name in p.nameForms {
            for w in PersonRegistry.words(name) where w.count >= 2 { tokens.insert(w) }
        }
        var unique: [String] = []
        var shared: [String] = []
        for t in tokens.sorted() {
            if strong[t] == id { unique.append(t) } else { shared.append(t) }
        }
        return (unique, shared)
    }

    /// How many other people in the roster also answer to `token`.
    public func othersSharing(_ token: String, with id: String) -> Int {
        people.filter { p in
            p.id != id && p.nameForms.contains { name in
                PersonRegistry.words(name).contains(token)
            }
        }.count
    }

    /// Lowercased ASCII-alphanumeric runs, in order, 1-character runs kept: the initial in "Mother
    /// I Maiden" is part of the phrase though it never stands alone.
    ///
    /// Public because anything derived from a name elsewhere (Settings takes initials with it)
    /// must use the matcher's own split, or it disagrees on exactly the hard names.
    public static func words(_ s: String) -> [String] {
        split(s.lowercased())
    }

    /// The same runs, in the string's own spelling, for a caller that shows what the tree wrote
    /// rather than what the matcher compares.
    ///
    /// Over the same `split` as `words`, so keys built from either agree: with a non-ASCII name
    /// (`José García`) a separate Unicode split would never match the matcher's keys. The helper
    /// follows the matcher, not the other way round, because `words` builds the `strong` and
    /// `given` maps every roster is matched through.
    public static func spelledWords(_ s: String) -> [String] {
        split(s)
    }

    /// Where a name breaks into words. One rule, so `words` and `spelledWords` cannot drift.
    private static func split(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        for ch in s.unicodeScalars {
            if CharacterSet.alphanumerics.contains(ch), ch.isASCII {
                current.unicodeScalars.append(ch)
            } else if !current.isEmpty {
                out.append(current)
                current = ""
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

extension PersonRegistry: Equatable {
    /// The compiled maps are a pure function of `people`, so identity is the roster and where it
    /// came from.
    public static func == (a: PersonRegistry, b: PersonRegistry) -> Bool {
        a.people == b.people && a.source == b.source
    }
}
