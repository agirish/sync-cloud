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

    /// What adding `typed` to `people` does, or nil when it holds no name.
    ///
    /// They are called by their given name, as everyone People lists is: the first word, or the
    /// second when the first is a surname, which a comma says ("Eriksson, Greta") or People does
    /// (a word of somebody's name that nobody goes by). When someone in People is called that
    /// already, the newcomer is called by their whole name, so neither takes the other's papers.
    public static func plan(for typed: String, among people: [Person]) -> Plan? {
        let name = written(typed)
        guard !name.isEmpty else { return nil }
        if let existing = people.first(where: { person in person.nameForms.contains { same($0, name) } }) {
            return .existing(existing.id)
        }
        let words = name.split(separator: " ").map(String.init)
        let registry = PersonRegistry(people: people)
        func isSurname(_ word: String) -> Bool {
            guard let key = PersonRegistry.words(word).first, registry.everyWord.contains(key) else { return false }
            return !registry.leads.values.contains { $0.contains(key) }
        }
        var shown = words[0]
        if words.count >= 2, isSurname(words[0]), !isSurname(words[1]) { shown = words[1] }
        let taken = people.contains { person in
            person.displayName.split(separator: " ").first.map { same(String($0), shown) } ?? false
        }
        // An initial is nobody's name to be called by, and a name already taken is the other's.
        if taken || PersonRegistry.words(shown).first.map({ $0.count < 2 }) ?? true { shown = name }
        return .add(displayName: shown, fullNames: shown == name ? [] : [name])
    }

    /// The name as People keeps it: one line, single spaces, given name first, no title, and in
    /// ordinary capitals when it came in one case throughout ("ERIKSSON, GRETA" off a passport).
    static func written(_ typed: String) -> String {
        var name = VaultPersonText.tidied(typed)
        let halves = name.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if halves.count == 2, !halves[0].isEmpty, !halves[1].isEmpty { name = halves[1] + " " + halves[0] }
        var words = name.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",;:")) }
            .filter { !$0.isEmpty }
        while words.count > 1, let first = words.first,
              PersonRegistry.titles.contains(first.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))) {
            words.removeFirst()
        }
        name = words.joined(separator: " ")
        let hasLetters = name.contains(where: \.isLetter)
        return hasLetters && (name == name.uppercased() || name == name.lowercased()) ? name.capitalized : name
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
