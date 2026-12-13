import Foundation

/// The issuers the user has named (TB, 2026-12-13): each a name and the names it also goes by
/// ("GEICO-Homesite", "Homesite", "Geico General Insurance Company"). The reader gives an account
/// the saved name of any of them it reads (``VaultReading/accountIssuer(_:page:under:people:issuers:)``),
/// and looks for them on a paper whose folder and name say nothing, so a correction made once holds
/// on every row and at every later read.
///
/// Kept in the preferences beside the Vault's colors and groups: who issued an account is no
/// secret (the Vault guards the ID field only, owner, 2026-11-24).
public struct VaultIssuers: Codable, Equatable, Sendable {
    public struct Issuer: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        public var alsoKnownAs: [String]
        /// Papers the user said this issuer issued (Who Issued This?, on a row whose issuer was
        /// only its kind's folder), by path: every number they carry is this issuer's.
        public var papers: [String]

        public init(id: UUID = UUID(), name: String, alsoKnownAs: [String] = [], papers: [String] = []) {
            (self.id, self.name, self.alsoKnownAs, self.papers) = (id, name, alsoKnownAs, papers)
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            alsoKnownAs = try c.decodeIfPresent([String].self, forKey: .alsoKnownAs) ?? []
            papers = try c.decodeIfPresent([String].self, forKey: .papers) ?? []
        }

        public var names: [String] { [name] + alsoKnownAs }
    }

    public private(set) var list: [Issuer]

    public init(_ list: [Issuer] = []) { self.list = list }

    public static let key = "vault.issuers"

    public static func load(from defaults: UserDefaults) -> VaultIssuers {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([Issuer].self, from: data) else { return VaultIssuers() }
        return VaultIssuers(list)
    }

    public func save(to defaults: UserDefaults) {
        if list.isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: Self.key)
        }
    }

    /// Two spellings of one name: "GEICO-Homesite" and "Geico Homesite" are one.
    static func matchKey(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// Whether `name` is only a kind's folder ("Insurance", "Dental"): a name for no one, so never
    /// a saved issuer's, or every row of that kind would take it.
    public static func namesAKind(_ name: String) -> Bool {
        VaultReading.kindFolders.contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// The saved issuer `name` is one of the names of.
    public func issuer(named name: String) -> Issuer? {
        let key = Self.matchKey(name)
        guard !key.isEmpty, !Self.namesAKind(name) else { return nil }
        return list.first { $0.names.contains { Self.matchKey($0) == key } }
    }

    /// The issuer the user said issued the paper at `path`.
    public func issuer(ofPaper path: String) -> Issuer? {
        list.first { $0.papers.contains(path) }
    }

    /// The saved name for an issuer as read, or the name as read when none is saved.
    public func canonical(_ name: String) -> String { issuer(named: name)?.name ?? name }

    /// Who issued a number read as issued by `read` from the papers at `paths`: the issuer the
    /// user named for one of those papers, else the saved name for `read`.
    public func name(_ read: String, papers paths: [String]) -> String {
        paths.lazy.compactMap { issuer(ofPaper: $0)?.name }.first ?? canonical(read)
    }

    /// The first saved issuer whose name, or a name it goes by, the top of the page prints as
    /// words of their own: where the sender's name sits, not an escrow section naming another.
    /// A name of three letters or fewer, or a word for a kind of paper ("Car"), is never looked for.
    func printed(on page: PrintedPage) -> String? {
        let top = PrintedPage(Array(page.lines.prefix(15)))
        return list.first { issuer in
            issuer.names.contains { name in
                name.count > 3 && !VaultReading.namesAKindOfPaper(name) && VaultReading.prints(name, on: top)
            }
        }?.name
    }

    /// Rename Issuer…: `old` is called `new` from now on, and `old` is kept as a name it also goes
    /// by. A `new` that is already a saved issuer's name merges the two.
    public mutating func rename(_ old: String, to new: String) {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Self.matchKey(new).isEmpty, new != old, !Self.namesAKind(new) else { return }
        let source = issuer(named: old)
        if let target = issuer(named: new), target.id != source?.id {
            guard let at = list.firstIndex(where: { $0.id == target.id }) else { return }
            var merged = list[at]
            for name in (source?.names ?? [old]) + [merged.name] where Self.matchKey(name) != Self.matchKey(new) {
                merged.alsoKnownAs.append(name)
            }
            merged.name = new
            merged.alsoKnownAs = Self.unique(merged.alsoKnownAs, besides: new)
            merged.papers = Self.uniquePaths(merged.papers + (source?.papers ?? []))
            list[at] = merged
            if let source { list.removeAll { $0.id == source.id } }
        } else if let source, let at = list.firstIndex(where: { $0.id == source.id }) {
            list[at].alsoKnownAs = Self.unique(list[at].names, besides: new)
            list[at].name = new
        } else {
            list.append(Issuer(name: new, alsoKnownAs: Self.unique([old], besides: new)))
        }
    }

    /// Merge: `id`'s names become `target`'s other names.
    public mutating func merge(_ id: UUID, into target: UUID) {
        guard id != target, let from = list.first(where: { $0.id == id }),
              let at = list.firstIndex(where: { $0.id == target }) else { return }
        list[at].alsoKnownAs = Self.unique(list[at].alsoKnownAs + from.names, besides: list[at].name)
        list[at].papers = Self.uniquePaths(list[at].papers + from.papers)
        list.removeAll { $0.id == id }
    }

    /// Add Issuer…: a name to look for on papers, with no other names yet. Nothing if saved already.
    public mutating func add(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Self.matchKey(name).isEmpty, !Self.namesAKind(name), issuer(named: name) == nil else { return }
        list.append(Issuer(name: name))
    }

    /// Who Issued This?: the papers at `paths` are `name`'s, and no other issuer's; `name` is
    /// saved, or found among the saved names.
    public mutating func name(_ name: String, issued paths: [String]) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Self.matchKey(name).isEmpty, !Self.namesAKind(name), !paths.isEmpty else { return }
        add(name)
        for index in list.indices { list[index].papers.removeAll { paths.contains($0) } }
        guard let at = list.firstIndex(where: { $0.id == issuer(named: name)?.id }) else { return }
        list[at].papers = Self.uniquePaths(list[at].papers + paths)
    }

    /// Settings' edit of one issuer: its name and the names it also goes by, one per line.
    public mutating func set(_ id: UUID, name: String, alsoKnownAs: [String]) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Self.matchKey(name).isEmpty, !Self.namesAKind(name), let at = list.firstIndex(where: { $0.id == id }) else { return }
        // A name another saved issuer goes by stays that issuer's: Merge joins two.
        let others = Set(list.filter { $0.id != id }.flatMap(\.names).map(Self.matchKey))
        guard !others.contains(Self.matchKey(name)) else { return }
        list[at].name = name
        list[at].alsoKnownAs = Self.unique(alsoKnownAs.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !others.contains(Self.matchKey($0)) }, besides: name)
    }

    public mutating func remove(_ id: UUID) { list.removeAll { $0.id == id } }

    /// `names` without blanks, repeats or `name` itself, spelled as first given.
    private static func unique(_ names: [String], besides name: String) -> [String] {
        var seen: Set<String> = [matchKey(name)]
        return names.filter { !matchKey($0).isEmpty && !namesAKind($0) && seen.insert(matchKey($0)).inserted }
    }

    private static func uniquePaths(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }
}
