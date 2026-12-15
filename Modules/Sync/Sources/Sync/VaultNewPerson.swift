import Foundation

/// A name on its way into People from the Vault: typed into New Person…, or read off a document
/// nobody in People goes by. Worked out before anything is saved, so the same name always ends
/// the same way, and a test can see how.
public enum VaultNewPerson {

    public enum Plan: Equatable, Sendable {
        /// Someone in People has exactly this name already: no second person of it.
        case existing(String)
        /// What the tree will call them, and the name as their documents print it when that says
        /// more than the first does.
        case add(displayName: String, fullNames: [String])
    }

    /// What adding `typed` to `people` does, or nil when it holds no one name: nothing with two
    /// letters to it beyond a title ("Mr.", "G.", "?"), or two holders ("… and …").
    ///
    /// Someone in People who has this name already, or a longer one it is short for ("Anna
    /// Eriksson", of Anna Maria Eriksson), is not added again. Anyone else is called by the name's
    /// first word, as everyone People lists is, with the whole name kept as their papers print
    /// it. Only a comma says a surname comes first ("Eriksson, Greta"): a first word that is a
    /// surname in People is as often a father's given name. When someone in People goes by that
    /// first word already, or it is an initial, the newcomer is called by their whole name, so
    /// neither takes the other's papers.
    public static func plan(for typed: String, among people: [Person]) -> Plan? {
        guard PersonRegistry.holders(in: typed).count <= 1 else { return nil }
        let name = written(typed)
        let words = name.split(separator: " ").map(String.init)
        guard words.contains(where: { letters(in: $0) >= 2 && !PersonRegistry.titles.contains($0.lowercased()) })
        else { return nil }
        let keys = PersonRegistry.words(name)
        if let existing = people.first(where: { person in
            person.nameForms.contains { same($0, name) || (!keys.isEmpty && PersonRegistry.words($0) == keys) }
        }) {
            return .existing(existing.id)
        }
        let registry = PersonRegistry(people: people)
        let named = registry.named(by: name)
        if named.count == 1, let id = named.first, let theirs = registry.nameWords[id],
           keys.allSatisfy({ $0.count < 2 || theirs.contains($0) }) {
            return .existing(id)
        }
        var shown = words[0]
        let taken = PersonRegistry.words(shown).first.map { key in
            registry.leads.values.contains { $0.contains(key) }
        } ?? false
        if taken || letters(in: shown) < 2 { shown = name }
        return .add(displayName: shown, fullNames: shown == name ? [] : [name])
    }

    /// Whether `typed` holds one person's name, whoever is in People: what ``plan(for:among:)``
    /// needs to answer at all.
    public static func isOneName(_ typed: String) -> Bool { plan(for: typed, among: []) != nil }

    /// The name as People keeps it: one line, single spaces, given name first, no title, and in
    /// ordinary capitals when it came in one case throughout ("ERIKSSON, GRETA" off a passport).
    static func written(_ typed: String) -> String {
        var name = VaultPersonText.tidied(typed)
        let halves = name.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if halves.count == 2, !halves[0].isEmpty, !halves[1].isEmpty {
            // "Holm, Jr." is no surname first.
            let suffix = PersonRegistry.words(halves[1]).allSatisfy(PersonRegistry.suffixes.contains)
            name = suffix ? halves[0] + " " + halves[1] : halves[1] + " " + halves[0]
        }
        var words = name.split(separator: " ").map { word -> String in
            let bare = word.trimmingCharacters(in: CharacterSet(charactersIn: ",;:"))
            // A full stop ends an initial ("G."), not a word ("Jr.", "Holm.").
            return letters(in: bare) >= 2 ? bare.trimmingCharacters(in: CharacterSet(charactersIn: ".")) : bare
        }.filter { !$0.isEmpty }
        while words.count > 1, let first = words.first, PersonRegistry.titles.contains(first.lowercased()) {
            words.removeFirst()
        }
        name = words.joined(separator: " ")
        guard name.contains(where: \.isLetter), name == name.uppercased() || name == name.lowercased() else { return name }
        return words.map { ["ii", "iii", "iv"].contains($0.lowercased()) ? $0.uppercased() : capitalized($0) }
            .joined(separator: " ")
    }

    /// A capital wherever a name starts one: at its start, and after a hyphen or an apostrophe
    /// ("Anne-Marie", "D'Arcy").
    private static func capitalized(_ word: String) -> String {
        var starts = true
        return word.reduce(into: "") { name, letter in
            name += starts ? letter.uppercased() : letter.lowercased()
            starts = !letter.isLetter
        }
    }

    private static func letters(in word: String) -> Int { word.count(where: \.isLetter) }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
