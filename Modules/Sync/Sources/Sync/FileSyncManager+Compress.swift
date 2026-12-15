import Events
import Foundation

// MARK: - Compress and Expand (RD74)

extension FileSyncManager {
    /// Finder's name for the zip: the item's whole name and ".zip" ("Report.pdf.zip", "Taxes.zip")
    /// for one item, "Archive.zip" for several (SC). A name already taken gets Keep Both's " 2".
    public nonisolated static func compressBaseName(for items: [FileNode]) -> String {
        items.count == 1 ? "\(items[0].name).zip" : "Archive.zip"
    }

    /// Finder's title: Compress “Report.pdf”, Compress 3 Items.
    public nonisolated static func compressTitle(for items: [FileNode]) -> String {
        items.count == 1 ? "Compress “\(items[0].name)”" : "Compress \(items.count) Items"
    }

    /// Expand's folder for an archive: its name less ".zip" ("Archive.zip" → "Archive"). Keep
    /// Both's " 2" when that is taken.
    public nonisolated static func expandBaseName(for archiveName: String) -> String {
        let stem = (archiveName as NSString).deletingPathExtension
        return stem.isEmpty ? archiveName : stem
    }

    /// Whether a row is an archive Expand takes: a .zip file.
    public nonisolated static func isExpandableArchive(_ node: FileNode) -> Bool {
        !node.isDirectory && (node.name as NSString).pathExtension.lowercased() == "zip"
    }

    /// Compress: one .zip beside the items, made as Finder makes it (`ditto -c -k --sequesterRsrc`,
    /// plus `--keepParent` for a single folder, `man ditto`'s spelling of Finder's Compress). Several items are cloned into a
    /// hidden staging folder and zipped from there, since `ditto -c` takes one source. The zip is
    /// written under a hidden name and renamed into place, so a cancelled or failed one never
    /// appears. Items must share one folder. One ⌘Z trashes the zip unless it changed since.
    /// Each item goes into Sync History as a `.compress` record naming the zip, the run's id on
    /// `receipt`; `receipt.showedWarning` says the zip left something out and the warning saying
    /// so is up, which a success message must not replace.
    /// - Returns: The zip's path, or nil when none was made.
    @discardableResult
    public func compressItems(_ nodes: [FileNode], fileManager fm: FileManaging? = nil,
                              receipt: SyncRunReceipt? = nil) async -> String? {
        let fm = fm ?? fileManager
        let items = nodes.pruneNestedNodes()
        guard let parent = Self.newFolderWithSelectionParent(items) else { return nil }
        if refusedDuringVerifyAll("Wait for Verify All to finish before compressing items") { return nil }
        let title = Self.compressTitle(for: items)
        let baseName = Self.compressBaseName(for: items)
        let progress = Progress(totalUnitCount: 1,
                                title: "Compressing \(items.count == 1 ? "“\(items[0].name)”" : "\(items.count) items")",
                                waitingFor: "the compress")
        let sources = items.map { URL(fileURLWithPath: $0.id) }
        let outcome: Result<Made, Error> = await enqueueFileOperation { [weak self] in
            await MainActor.run { self?.activeProgress = progress }
            return await Self.runCompress(sources, into: URL(fileURLWithPath: parent), named: baseName,
                                    progress: progress, fileManager: fm)
        }
        if activeProgress === progress { activeProgress = nil }
        return finishArchive(outcome, action: .compress, sources: items.map(\.id), actionName: title,
                             failureTitle: "Couldn’t Compress", parent: parent, receipt: receipt, fileManager: fm)
    }

    /// Expand (SD, not Finder's): unzips a .zip into a folder of its name beside it, written under
    /// a hidden name and renamed into place. One ⌘Z trashes the folder unless it changed since.
    /// Recorded in Sync History as an `.expand` record, the run's id on `receipt`.
    /// - Returns: The folder's path, or nil when none was made.
    @discardableResult
    public func expandArchive(_ node: FileNode, fileManager fm: FileManaging? = nil,
                              receipt: SyncRunReceipt? = nil) async -> String? {
        let fm = fm ?? fileManager
        guard Self.isExpandableArchive(node) else { return nil }
        if refusedDuringVerifyAll("Wait for Verify All to finish before expanding an archive") { return nil }
        let parent = (node.id as NSString).deletingLastPathComponent
        let progress = Progress(totalUnitCount: 1, title: "Expanding “\(node.name)”", waitingFor: "the expand")
        let source = URL(fileURLWithPath: node.id)
        let outcome: Result<Made, Error> = await enqueueFileOperation { [weak self] in
            await MainActor.run { self?.activeProgress = progress }
            return await Self.runExpand(source, into: URL(fileURLWithPath: parent), orNamed: Self.expandBaseName(for: node.name),
                                  progress: progress, fileManager: fm)
        }
        if activeProgress === progress { activeProgress = nil }
        return finishArchive(outcome, action: .expand, sources: [node.id], actionName: "Expand “\(node.name)”",
                             failureTitle: "Couldn’t Expand", parent: parent, receipt: receipt, fileManager: fm)
    }

    /// What Compress or Expand made, with its identity read where it was made, off the main actor.
    struct Made: Sendable {
        let url: URL
        let identity: ItemIdentity
        /// What ditto said while still finishing: a Compress that couldn't read part of the
        /// selection (an unreadable folder) exits 0 with a zip that lacks it.
        var skipped: String? = nil
    }

    private func finishArchive(_ outcome: Result<Made, Error>, action: SyncAction, sources: [String],
                               actionName: String, failureTitle: String, parent: String,
                               receipt: SyncRunReceipt?, fileManager fm: FileManaging) -> String? {
        switch outcome {
        case .success(let made):
            Logger.shared.info("\(actionName): made \(made.url.path)")
            noteOwnWrite(atPath: made.url.path)
            registerTrashCreatedItemUndo(made.url, identity: made.identity, actionName: actionName, fileManager: fm)
            // Unpaired: the item's own ⌘Z (above) reverses it, not Undo Last Run, which has no
            // way to reverse a zip or an expanded folder.
            let runId = UUID()
            let run = recordSyncHistory(sources.map {
                SyncHistoryRecord(runId: runId, action: action, sourcePath: $0, destPath: made.url.path)
            }, pairedWithUndo: false)
            receipt?.runId = run
            if let skipped = made.skipped {
                // After the undo's registration, which clears the banner.
                banner = .warning("“\(made.url.lastPathComponent)” leaves out what couldn’t be read: \(skipped)",
                                  undoable: true, log: .warn).reporting(run: run)
                receipt?.showedWarning = true
            }
            return made.url.path
        case .failure(let error) where CopyObserver.isCancellation(error):
            Logger.shared.info("\(actionName) stopped at Cancel; nothing was left behind")
            return nil
        case .failure(let error):
            present(SyncError(title: failureTitle, message: error.localizedDescription, path: parent))
            return nil
        }
    }

    // MARK: The work, off the main actor

    /// `name` is the zip's base name; Finder's " 2" is added here, in the queue, just before the
    /// move, so a Compress queued behind another of the same items takes the next free name.
    nonisolated static func runCompress(_ sources: [URL], into parent: URL, named name: String,
                                        progress: Progress, fileManager fm: FileManaging) async -> Result<Made, Error> {
        let staged = stagingURL(in: parent)
        var stagingFolder: URL?
        defer {
            // On success the staged zip was renamed into place, so only a leftover is removed. A
            // leftover that won't go is hidden debris beside the user's items: say where.
            for leftover in [staged, stagingFolder].compactMap({ $0 }) where fm.fileExists(atPath: leftover.path) {
                do { try fm.removeItem(at: leftover) } catch {
                    Logger.shared.warning("Compress: couldn't remove the hidden working item \(leftover.path) (\(LogError.describe(error)))")
                }
            }
        }
        do {
            let arguments: [String]
            if sources.count == 1 {
                // A folder keeps its name as the zip's top level, as Finder's does; `--keepParent`
                // on a file would store the folder it sits in instead.
                var isFolder: ObjCBool = false
                let folder = fm.fileExists(atPath: sources[0].path, isDirectory: &isFolder) && isFolder.boolValue
                arguments = ["-c", "-k", "--sequesterRsrc"] + (folder ? ["--keepParent"] : []) + [sources[0].path, staged.path]
            } else {
                let folder = stagingURL(in: parent)
                stagingFolder = folder
                try fm.createDirectory(at: folder, withIntermediateDirectories: false)
                // Clones on APFS: no extra space, and the originals are never touched.
                for source in sources {
                    try fm.copyItem(at: source, to: folder.appendingPathComponent(source.lastPathComponent))
                }
                arguments = ["-c", "-k", "--sequesterRsrc", folder.path, staged.path]
            }
            let said = try await runDitto(arguments, progress: progress)
            let target = generateUniqueURL(for: parent.appendingPathComponent(name), fileManager: fm)
            guard !fm.fileExists(atPath: target.path) else { throw archiveNameTaken(target.lastPathComponent) }
            try fm.moveItem(at: staged, to: target)
            return .success(Made(url: target, identity: ItemIdentity.deepSnapshot(at: target, fileManager: fm),
                                 skipped: said.isEmpty ? nil : dittoFailureMessage(said, status: 0)))
        } catch {
            return .failure(error)
        }
    }

    /// Expands as Archive Utility does: an archive holding one item at its top gives back that
    /// item under its own name ("Taxes.zip" → "Taxes", "Report.pdf.zip" → "Report.pdf"), never
    /// "Taxes/Taxes"; one holding several gives a folder named for the archive (`fallbackName`).
    /// A name already taken gets Finder's " 2", read here, in the queue, just before the move.
    nonisolated static func runExpand(_ archive: URL, into parent: URL, orNamed fallbackName: String,
                                      progress: Progress, fileManager fm: FileManaging) async -> Result<Made, Error> {
        let staged = stagingURL(in: parent)
        defer { try? fm.removeItem(at: staged) }
        do {
            try await runDitto(["-x", "-k", archive.path, staged.path], progress: progress)
            let top = (try? FileManager.default.contentsOfDirectory(atPath: staged.path))?.filter { $0 != "__MACOSX" } ?? []
            let source = top.count == 1 ? staged.appendingPathComponent(top[0]) : staged
            let name = top.count == 1 ? top[0] : fallbackName
            let target = generateUniqueURL(for: parent.appendingPathComponent(name), fileManager: fm,
                                           keepsExtension: numberingKeepsExtension(of: source, fileManager: fm))
            guard !fm.fileExists(atPath: target.path) else { throw archiveNameTaken(target.lastPathComponent) }
            try fm.moveItem(at: source, to: target)
            return .success(Made(url: target, identity: ItemIdentity.deepSnapshot(at: target, fileManager: fm)))
        } catch {
            return .failure(error)
        }
    }

    /// A working name beside the result: `.tmp_` and a UUID, nothing after it, so a run cut short
    /// by a crash or force-quit leaves what the orphan sweep (`OrphanSweeper`) takes to the Trash.
    /// A ".zip" on the end would hide it from the sweep for good.
    nonisolated static func stagingURL(in parent: URL) -> URL {
        parent.appendingPathComponent(OrphanSweeper.newTempName())
    }

    private nonisolated static func archiveNameTaken(_ name: String) -> Error {
        NSError(domain: NSCocoaErrorDomain, code: NSFileWriteFileExistsError,
                userInfo: [NSLocalizedDescriptionKey: "An item named “\(name)” appeared while it was being made."])
    }

    /// Runs `/usr/bin/ditto`, ended by the progress capsule's Cancel.
    ///
    /// Its stderr goes to a file, read once ditto has exited, never to a pipe: ditto writes a line
    /// per file it can't read, and a pipe holds 64 KB, so a folder of a few hundred unreadable
    /// files would leave ditto waiting to write. A pipe's end-of-file also waits on every process
    /// that inherited its write end, and another part of the app may spawn one meanwhile. The exit
    /// is awaited through `terminationHandler`, so no thread of the shared pool is held while ditto
    /// runs; holding them is what stalled a three-core machine.
    /// - Returns: What ditto wrote to stderr, empty when nothing: it exits 0 after skipping a
    ///   folder it couldn't read, so a caller that cares reads this too.
    @discardableResult
    nonisolated static func runDitto(_ arguments: [String], progress: Progress) async throws -> String {
        let errorsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SyncCloud-ditto-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: errorsURL.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: errorsURL.path])
        }
        defer { try? FileManager.default.removeItem(at: errorsURL) }
        let errors = try FileHandle(forWritingTo: errorsURL)
        defer { try? errors.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        let launch = DittoLaunch()
        await withCheckedContinuation { (exited: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in exited.resume() }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                launch.error = error
                exited.resume()
                return
            }
            progress.cancellationHandler = { [weak process] in process?.terminate() }
            if progress.isCancelled { process.terminate() }
        }
        progress.cancellationHandler = nil
        if let error = launch.error { throw error }
        if progress.isCancelled { throw CocoaError(.userCancelled) }
        let said = String(decoding: (try? Data(contentsOf: errorsURL)) ?? Data(), as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                          userInfo: [NSLocalizedDescriptionKey: dittoFailureMessage(said, status: process.terminationStatus)])
        }
        progress.completedUnitCount = progress.totalUnitCount
        return said.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What the failure alert says: ditto's first line, and how many more it wrote, never all of
    /// them (one per unreadable file can run to hundreds of kilobytes).
    nonisolated static func dittoFailureMessage(_ said: String, status: Int32) -> String {
        let lines = said.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return "ditto stopped with status \(status)." }
        return lines.count == 1 ? first : "\(first) (and \(lines.count - 1) more like it)"
    }

    /// Why ditto never started, set inside the launch and read after it.
    private final class DittoLaunch: @unchecked Sendable {
        var error: Error?
    }

    // MARK: Undo: the made item goes to the Trash, and Redo brings it back

    enum CreatedItemUndo: Sendable {
        case trashed(URL)
        case changed
        /// Part of it couldn't be read, so it can't be shown unchanged: it stays.
        case unreadable
        case noTrash
        /// The Trash refused for a reason other than having none (busy, a permission refusal): it
        /// stays, for a retry, and no permanent delete is offered (`isNoTrashFailure`).
        case trashRefused(Error)
        case failed(String)
    }

    /// Undo moves `item` to the Trash if it is still as it was made (`identity`, read where it was
    /// made); one changed since stays, and the banner says why. Only on a volume with no Trash
    /// (`isNoTrashFailure`) does it offer a permanent delete, and asks first; any other Trash
    /// refusal leaves the item for a retry, as every other undo does. Redo puts it back from the Trash where it was. The reads and moves run in the
    /// file-operation queue, never on the main actor, since an expanded folder is walked deep; the
    /// redo is registered at once with what the undo resolves, so it lands on the redo stack. `fm`
    /// is the disk it was made on, as for the copy undo.
    func registerTrashCreatedItemUndo(_ item: URL, identity: ItemIdentity, actionName: String, fileManager fm: FileManaging) {
        invalidateUndoableBanner()
        undoManager?.registerUndo(withTarget: self) { target in
            guard !target.undoReplayBlockedByLanding(actionName) else { return }
            Logger.shared.info("User triggered Undo: \(actionName)")
            let trashedAt = AsyncValueResolver<URL?>()
            target.registerPutBackCreatedItem(item, from: trashedAt, actionName: actionName, fileManager: fm)
            let slot = target.claimFileOperationSlot()
            Task {
                let outcome: CreatedItemUndo = await target.enqueueFileOperation(slot: slot) {
                    // `drift`, never `==`: two `.indeterminate` reads are equal and prove nothing.
                    switch identity.drift(at: item, fileManager: fm) {
                    case .unchanged: break
                    case .changed: return .changed
                    case .indeterminate: return .unreadable
                    }
                    let trashed: URL?
                    do {
                        trashed = try FileSyncManager.trashRetryingRefusal(item, fileManager: fm)
                    } catch {
                        return FileSyncManager.isNoTrashFailure(error) ? .noTrash : .trashRefused(error)
                    }
                    return trashed.map { .trashed($0) } ?? .failed("The Trash didn’t say where it put it.")
                }
                switch outcome {
                case .trashed(let url):
                    await trashedAt.resolve(url)
                    Logger.shared.info("Undo (\(actionName)): moved \(item.path) to the Trash")
                case .changed:
                    await trashedAt.resolve(nil)
                    // WARN: the undo refused because the item changed (`docs/logging.md`).
                    Logger.shared.warning("Undo (\(actionName)): left \(item.path) in place — it changed since it was made")
                    target.banner = .warning("“\(item.lastPathComponent)” was changed since, so it stays where it is.", log: .loggedAtSite)
                case .unreadable:
                    await trashedAt.resolve(nil)
                    Logger.shared.warning("Undo (\(actionName)): left \(item.path) in place — part of it couldn’t be read, so it can’t be shown unchanged")
                    target.banner = .warning("Part of “\(item.lastPathComponent)” couldn’t be read, so it can’t be shown unchanged and stays where it is.", log: .loggedAtSite)
                case .trashRefused(let error):
                    await trashedAt.resolve(nil)
                    let run = UndoRunLog("Undo", actionName)
                    await FileSyncManager.reportUndoTransientTrashFailure(of: item, actionName: actionName, error: error,
                                                                         run: run, on: target)
                    run.close(Logger.shared)
                case .noTrash:
                    await trashedAt.resolve(nil)
                    // The full path: the dialog must tell two same-named items apart.
                    guard target.permanentDeleteConfirmer([item.path]) else {
                        Logger.shared.info("Undo (\(actionName)): \(item.path) could not be moved to the Trash and the user declined to delete it permanently — it is still on disk")
                        return
                    }
                    let slot = target.claimFileOperationSlot()
                    // (what the alert says, what the log says); nil when deleted.
                    let error: (alert: String, log: String)? = await target.enqueueFileOperation(slot: slot) {
                        // Read again: the prompt may have been up a while, and only what this
                        // action made, unchanged, is the undo's to destroy.
                        switch identity.drift(at: item, fileManager: fm) {
                        case .unchanged: break
                        case .indeterminate:
                            let why = "It couldn’t be read again, so it stays where it is."
                            return (why, why)
                        case .changed:
                            let why = "It changed while you were deciding, so it stays where it is."
                            return (why, why)
                        }
                        do { try fm.removeItem(at: item); return nil } catch {
                            return (error.localizedDescription, LogError.describe(error))
                        }
                    }
                    if let error {
                        // The undo the user confirmed didn't happen (and a failed removal may have
                        // taken part of a folder): ERROR, as the copy undo's failed delete is.
                        Logger.shared.error("Undo (\(actionName)): \(item.path) not deleted — \(error.log)")
                        target.present(SyncError(title: "Couldn’t Undo", message: error.alert, path: item.path), logged: false)
                    } else {
                        Logger.shared.info("Undo (\(actionName)): permanently deleted \(item.path) — it could not be moved to the Trash")
                    }
                case .failed(let why):
                    await trashedAt.resolve(nil)
                    target.present(SyncError(title: "Couldn’t Undo", message: why, path: item.path))
                }
            }
        }
        undoManager?.setActionName(actionName)
    }

    /// The redo of ``registerTrashCreatedItemUndo(_:identity:actionName:)``: back from the Trash
    /// to where it was made, then that undo again. Does nothing when the undo put nothing in the
    /// Trash, or the name is taken by now.
    private func registerPutBackCreatedItem(_ item: URL, from trashedAt: AsyncValueResolver<URL?>, actionName: String,
                                            fileManager fm: FileManaging) {
        undoManager?.registerUndo(withTarget: self) { target in
            guard !target.undoReplayBlockedByLanding(actionName) else { return }
            Logger.shared.info("User triggered Redo: \(actionName)")
            // Registered now, so it lands on the undo stack; a put-back that fails leaves it to
            // find the item missing, which it reports as changed.
            let slot = target.claimFileOperationSlot()
            Task {
                guard let inTrash = await trashedAt.get() else { return }
                let putBack: Result<ItemIdentity, Error>? = await target.enqueueFileOperation(slot: slot) {
                    guard !fm.fileExists(atPath: item.path), fm.fileExists(atPath: inTrash.path) else { return nil }
                    do { try fm.moveItem(at: inTrash, to: item) } catch { return .failure(error) }
                    return .success(ItemIdentity.deepSnapshot(at: item, fileManager: fm))
                }
                guard case .success(let identity) = putBack else {
                    let why: String
                    if case .failure(let error) = putBack { why = LogError.describe(error) } else { why = "it is no longer in the Trash, or its name is taken" }
                    Logger.shared.warning("Redo (\(actionName)): could not put \(inTrash.path) back at \(item.path): \(why)")
                    target.banner = .warning("“\(item.lastPathComponent)” couldn’t be put back: it is no longer in the Trash, or its name is taken.", log: .loggedAtSite)
                    return
                }
                Logger.shared.info("Redo (\(actionName)): put \(item.path) back from the Trash")
                target.noteOwnWrite(atPath: item.path)
                target.registerTrashCreatedItemUndo(item, identity: identity, actionName: actionName, fileManager: fm)
            }
        }
        undoManager?.setActionName(actionName)
    }
}
