import Events
import Foundation

/// Name Normalizer: the bulk counterpart to the per-file name check at transfer. The Filing pass
/// lists every risky file and folder name a provider forbids, and the selected ones are normalized
/// in one undoable pass, before they break a cloud sync: an apply routed through the serial
/// `enqueueFileOperation` queue with one grouped undo.
extension FileSyncManager {

    // MARK: Scan

    /// Flags provider-hostile names on a tree the caller has already walked. The Filing scan walks
    /// the whole provider anyway, so risky names come back on that pass with no second walk or
    /// button. Detached, to keep the main actor free.
    /// - Parameter isCancelled: the staleness check, injectable so a test can assert that a stale
    ///   scan publishes nothing. Real cancellation is a race no test can stage, and a bulk rename
    ///   must never act on results for the wrong ruleset.
    func detectRiskyNames(in tree: [FileNode], root: URL, provider: CloudProvider.ProviderType,
                          isCancelled: @Sendable () -> Bool = { Task.isCancelled }) async {
        // Never offer to rename an unreadable provider root.
        if Self.isUnreadableRootWalk(tree, at: root.path) {
            riskyNames = []
            completeScan(\.nameScanLifecycle, root: root)
            Logger.shared.warning("Filing scan: could not read \(root.lastPathComponent) — permission denied; no names checked")
            return
        }

        let risky = await Task.detached(priority: .userInitiated) {
            NameNormalizer.scan(nodes: tree, provider: provider)
        }.value
        // The caller cancels on a newer scan; this keeps a stale result from landing over it.
        if isCancelled() { return }

        riskyNames = reportable(risky)
        completeScan(\.nameScanLifecycle, root: root)
        Logger.shared.info("Filing scan flagged \(risky.count) risky name(s) under \(root.lastPathComponent) for \(provider.rawValue), \(riskyNames.count) reported")
    }

    /// Clears the current results, cancelling any in-flight scan so it can't republish stale
    /// results afterwards. Called by ``clearLensResultsForProviderSwitch()``, which is the one
    /// place a provider switch drops a lens's findings.
    public func clearNameScan() {
        nameScanTask?.cancel()
        riskyNames = []
        nameScanRoot = nil
        hasScannedNames = false
    }

    // MARK: Normalize (apply)

    /// Renames every selected risky name to its cloud-safe form in one undoable pass. Never
    /// overwrites: a name collision keeps both by uniquifying (" 2", " 3", …). All renames land as a
    /// single grouped Undo, so one ⌘Z reverts the whole pass.
    public func normalizeNames(_ selected: [RiskyName]) async {
        // Verify All's write exclusion, as in syncFile and Filing: a rename moves an item Verify
        // All may be hashing.
        if refusedDuringVerifyAll("Wait for Verify All to finish before normalizing names") { return }
        guard !selected.isEmpty, !isNormalizingNames else { return }
        // A rename, so refused where Rename is: a copy one-way sync keeps is renamed in iCloud,
        // and renamed here it would read as Dropbox's own change (FR61-B12).
        if let refusal = oneWaySyncRefusal?(selected.map(\.id)) {
            banner = .refusal(refusal, log: .info)
            return
        }
        isNormalizingNames = true
        defer { isNormalizingNames = false }

        let fm = fileManager
        // Deepest paths first, so renaming a parent never invalidates a child's stored path before
        // the child is renamed.
        let ordered = selected.sorted { pathDepth($0.id) > pathDepth($1.id) }
        let elapsed = Elapsed()

        let result: (moves: [MoveItemState], doneIDs: [String], failures: [ItemError]) = await enqueueFileOperation {
            var moves: [MoveItemState] = []
            var doneIDs: [String] = []
            var failures: [ItemError] = []
            for item in ordered {
                let src = URL(fileURLWithPath: item.id)
                // Vanished since the scan (deleted, or already renamed via a parent) — skip, don't fail.
                guard fm.fileExists(atPath: src.path) else { continue }
                var dst = src.deletingLastPathComponent().appendingPathComponent(item.sanitizedName)
                // NEVER overwrite: if a file already occupies the safe name, keep both by uniquifying.
                if FileSyncManager.entryExists(atPath: dst.path, fileManager: fm) {
                    dst = FileSyncManager.generateUniqueURL(for: dst, fileManager: fm)
                }
                // Defensive: the scan already skips sanitized == current, but a uniquify could in
                // theory land back on the source — never rename a thing onto itself.
                if src.standardizedFileURL.path == dst.standardizedFileURL.path { continue }
                do {
                    try FileSyncManager.ensureParentDirectoryExists(for: dst, fileManager: fm)
                    let overwritten = try FileSyncManager.safeMoveItem(at: src, to: dst, fileManager: fm)
                    moves.append((from: src, to: dst, overwritten: overwritten))
                    doneIDs.append(item.id)
                } catch {
                    // Kept for the grouped lines below: the banner only reports a count.
                    failures.append(ItemError(src, error))
                }
            }
            return (moves, doneIDs, failures)
        }
        let failed = result.failures.count
        // The pass's record: what was renamed, old → new, every name; every failure grouped by
        // kind; one summary line, WARN when some failed (a command partly done).
        for line in LogNames.lines("Name normalizer: renamed", result.moves.map { "\($0.from.path) → \($0.to.lastPathComponent)" }) {
            Logger.shared.info(line)
        }
        for line in GroupedFailureLog.lines("Name normalizer", result.failures) { Logger.shared.error(line) }
        let summary = "Name normalizer: normalized \(result.moves.count) name(s)"
            + (failed > 0 ? ", \(failed) failed" : "") + " (\(elapsed.text))"
        if failed > 0 { Logger.shared.warning(summary) } else { Logger.shared.info(summary) }

        guard !result.moves.isEmpty else {
            if failed > 0 {
                banner = .warning("Couldn’t normalize \(failed) name\(failed == 1 ? "" : "s").", log: .loggedAtSite)
            }
            return
        }

        // One grouped undo for the whole pass, registered shallowest-first (the reverse of the
        // apply order) so ⌘Z restores a parent before the children renamed inside it.
        let undoItems = result.moves.sorted { pathDepth($0.from.path) < pathDepth($1.from.path) }
        let n = result.moves.count
        registerMoveUndo(items: undoItems, actionName: "Normalize \(CountedNoun.phrase(n, "Name"))", fileManager: fm)
        // In History as the moves they are, as Rename's is, in the registration's own turn (FR61-B12).
        let runId = UUID()
        recordSyncHistory(result.moves.map {
            SyncHistoryRecord(runId: runId, action: .move, sourcePath: $0.from.path, destPath: $0.to.path,
                              backupPath: $0.overwritten?.path)
        })

        // Drop the fixed rows; anything that failed stays listed for a retry.
        let doneSet = Set(result.doneIDs)
        riskyNames.removeAll { doneSet.contains($0.id) }

        // `undoable: true` on both branches: `invalidateUndoableBanner` reads the flag to retire
        // the ⌘Z offer once the undo stack moves on, or the banner would offer to undo a later
        // operation. The partial branch is a warning and still undoable; the undo above is always
        // registered on this path.
        banner = failed > 0
            ? .warning("Normalized \(n) name\(n == 1 ? "" : "s"); \(failed) couldn’t be fixed",
                       undoable: true, log: .info)
            : .success("Normalized \(n) name\(n == 1 ? "" : "s")", undoable: true)
    }

    // MARK: Helpers

    /// Number of path components — the sort key for deepest/shallowest-first ordering.
    private func pathDepth(_ path: String) -> Int {
        URL(fileURLWithPath: path).pathComponents.count
    }

    /// Flattens a walked tree into `(relativePath, absolutePath, name, isDirectory)` for every
    /// node, folders included (``flattenFiles(_:)`` and
    /// ``flattenFilesWithRelativePaths(_:prefix:)`` emit only leaves), so a risky folder name is
    /// flagged alongside the files inside it.
    nonisolated static func flattenNodesWithRelativePaths(
        _ nodes: [FileNode], prefix: String = ""
    ) -> [(rel: String, id: String, name: String, isDirectory: Bool)] {
        var out: [(rel: String, id: String, name: String, isDirectory: Bool)] = []
        for n in nodes {
            let rel = prefix.isEmpty ? n.name : prefix + "/" + n.name
            out.append((rel: rel, id: n.id, name: n.name, isDirectory: n.isDirectory))
            if n.isDirectory {
                out.append(contentsOf: flattenNodesWithRelativePaths(n.children ?? [], prefix: rel))
            }
        }
        return out
    }
}
