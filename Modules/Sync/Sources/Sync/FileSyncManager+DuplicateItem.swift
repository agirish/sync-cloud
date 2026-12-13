import Foundation

// MARK: - Duplicate (RD73)

extension FileSyncManager {
    /// Finder's undo name: Undo Duplicate of “Report.pdf”, Undo Duplicate of 3 Items.
    public nonisolated static func duplicateActionName(_ nodes: [FileNode]) -> String {
        let items = nodes.pruneNestedNodes()
        return items.count == 1 ? "Duplicate of “\(items[0].name)”" : "Duplicate of \(items.count) Items"
    }

    /// Finder's name for a copy beside `name`: “Report copy.pdf”, then “Report copy 2.pdf” and on
    /// while `isTaken`. A copy of a copy drops its own " copy N" and takes the lowest free number,
    /// as Finder does: "Report copy.pdf" duplicates as "Report copy 2.pdf", and "Report copy 5.pdf"
    /// as "Report copy 2.pdf" too when that name is free. A folder keeps its whole name ("v1.2 copy"); a file and a
    /// package keep their extension after the word.
    ///
    /// Not Keep Both's namer, which makes "Report 2.pdf": right for a collision, wrong for a copy.
    public nonisolated static func duplicateName(for name: String, keepsExtension: Bool,
                                                 isTaken: (String) -> Bool) -> String {
        let ext = keepsExtension ? (name as NSString).pathExtension : ""
        var stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        if let match = stem.firstMatch(of: #/ copy(?: \d+)?$/#), match.range.lowerBound > stem.startIndex {
            stem = String(stem[..<match.range.lowerBound])
        }
        func spelled(_ n: Int) -> String {
            let base = n == 1 ? "\(stem) copy" : "\(stem) copy \(n)"
            return ext.isEmpty ? base : "\(base).\(ext)"
        }
        var n = 1
        while isTaken(spelled(n)) { n += 1 }
        return spelled(n)
    }

    /// Finder's Duplicate: a copy of each item beside it, under ``duplicateName(for:keepsExtension:isTaken:)``,
    /// through the copy path every transfer uses, so progress, Cancel, Sync History and the copy's
    /// undo come with it. One ⌘Z, named ``duplicateActionName(_:)``, trashes the copies still as
    /// they were made. Nothing is asked: the name is already decided. The name is picked as each
    /// item's turn comes, so an earlier copy in the batch counts as taken.
    /// - Returns: The items that were copied.
    @discardableResult
    public func duplicateItems(_ nodes: [FileNode], fileManager fm: FileManaging? = nil,
                               receipt: SyncRunReceipt? = nil) async -> [FileNode] {
        let fm = fm ?? fileManager
        let items = nodes.pruneNestedNodes()
        guard !items.isEmpty else { return [] }
        // The folder every copy lands under, for the transfer's one up-front stat of its root.
        let parents = Set(items.map { ($0.id as NSString).deletingLastPathComponent })
        let root = parents.count == 1 ? parents.first!
            : "/" + RestructurePaths.commonAncestor(of: Array(parents)).trimmingCharacters(in: CharacterSet(charactersIn: "./"))
        return await transferItems(
            nodes: items,
            isMove: false,
            destinationDescription: "beside \(items.count == 1 ? "it" : "them") (Duplicate)",
            destinationRoot: root,
            targetURL: { node in
                let parent = URL(fileURLWithPath: node.id).deletingLastPathComponent()
                let name = Self.duplicateName(for: node.name, keepsExtension: !node.isDirectory || node.isPackage,
                                              isTaken: { fm.fileExists(atPath: parent.appendingPathComponent($0).path) })
                return parent.appendingPathComponent(name)
            },
            fileManager: fm,
            receipt: receipt,
            asks: false,
            copyActionName: Self.duplicateActionName(items))
    }
}
