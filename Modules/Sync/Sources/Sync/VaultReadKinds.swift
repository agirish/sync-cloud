import Foundation

/// The kind a saved ID's documents are read as, kept beside the user's (GC1), and the one move an
/// older reader's choice owes.
///
/// Before ``VaultEntry/readCategory`` was kept, a saved ID's ``VaultEntry/category`` could be
/// either: what the reader said when it was saved, or the user's own move made in an older
/// editor, which wrote it there. Today's reader puts some numbers on kinds the older ones lacked,
/// so an ID saved then sits on the older one's default. The owner's call (2026-12-14, "Migrate,
/// spare my moves"): such an ID moves, once, to today's reading's kind when nothing says the user
/// put it where it is; every other ID stays as saved.
enum VaultReadKinds {
    /// The kind an older reader put a number on, by the kind today's reader reads it as: a
    /// policy's number or a VIN went on Other before Insurance and Vehicles (VD4), and a work
    /// permit's card number on USCIS Cases before Work Permits (VD8).
    static let olderReaders: [VaultCategory: VaultCategory] = [.insurance: .other, .vehicles: .other, .ead: .uscisCase]

    /// The kind today's reading of `entry`'s own document says: the copy read from the document its
    /// reading speaks from (else first, else the one it was saved from), else the copies that are
    /// the same document (``VaultCopies/sameDocument(_:_:)``) when they agree. Nil for a number
    /// typed in, and while none of its document was read under today's rules.
    static func todaysReading(of entry: VaultEntry, copies: [String: VaultFind]?) -> VaultCategory? {
        guard let facts = entry.facts, let copies, !copies.isEmpty else { return nil }
        for path in [facts.spokenBy, facts.primary?.path, entry.savedFrom].compactMap({ $0 }) {
            if let copy = copies[path] { return copy.facts.category }
        }
        let same = Set(copies.values.filter { VaultCopies.sameDocument(facts, $0.facts) }.map(\.facts.category))
        return same.count == 1 ? same.first : nil
    }

    /// `entries`, each saved before its reading's kind was kept settled by today's reading of its
    /// document, which it then keeps (``VaultEntry/readCategory``), so it is settled once. It moves
    /// to that reading's kind only when all hold: no card the user chose; it is on the older
    /// reader's default for that reading (``olderReaders``). `copies`: what each document said
    /// about each number, by the number and then by the document. `moved`: how many moved.
    static func settled(_ entries: [VaultEntry], copies: [String: [String: VaultFind]]) -> (entries: [VaultEntry], moved: Int) {
        var moved = 0
        let settled = entries.map { entry -> VaultEntry in
            guard entry.readCategory == nil,
                  let today = todaysReading(of: entry, copies: copies[VaultReading.normalized(entry.value)]) else { return entry }
            var entry = entry
            if entry.card == nil, olderReaders[today] == entry.category {
                entry.category = today
                moved += 1
            }
            entry.readCategory = today
            return entry
        }
        return (settled, moved)
    }
}
