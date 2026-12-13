import Events
import Foundation

/// Filing a group card, and the two checks that keep a group from filing what is already there.
extension FileSyncManager {

    /// Files a group card's members (``FilingCardGroup/toFile``) to their own homes, or every one of
    /// them into `folder` when the user chose one for the whole group, keeping their names then.
    /// One ⌘Z puts them all back. Members that fail (changed since the scan, gone) stay as cards,
    /// and the banner says how many.
    /// Returns how many moved; the members that couldn't be filed are in ``filingGroupFailures``,
    /// which the lens shows as cards of their own.
    ///
    /// `makesFolder`: `folder` is one the picker offered to make (its New Folder). Filing makes it,
    /// so it is in the same ⌘Z and is taken away again if the filing fails; without the flag a
    /// chosen folder must already exist, and one gone since the pick is refused, not recreated.
    @discardableResult
    public func applyFilingGroup(_ group: FilingCardGroup, into folder: String? = nil, makesFolder: Bool = false,
                                 typed: FilingDestination? = nil, teach: Bool = false,
                                 fileOnce: Bool = false, exceptCopiesTo: Set<String> = []) async -> Int {
        // A folder he chose is checked as a typed one is: never the source, an inbox, or outside
        // the tree.
        var newSegments: [String] = []
        if let folder, let first = group.toFile.first {
            switch filingDestination(typed: folder, for: first) {
            case .failure(let refusal):
                // Said as a choice, not something typed.
                if case .outsideTree(let root) = refusal {
                    banner = .refusal("Choose a folder inside “\((root as NSString).lastPathComponent)”", log: .info)
                } else {
                    banner = .refusal(refusal.sentence, log: .info)
                }
                return 0
            case .success(let checked):
                if makesFolder { newSegments = checked.newSegments }
            }
        }
        return await fileFilingGroup(group, into: folder, folderNewSegments: newSegments, typed: typed, teach: teach,
                                     fileOnce: fileOnce, exceptCopiesTo: exceptCopiesTo)
    }

    /// ``applyFilingGroup(_:into:typed:teach:fileOnce:)``, with an account folder moved out of its
    /// archive just before (`moveOutOfArchiveThenFile`) undone in the same step.
    func fileFilingGroup(_ group: FilingCardGroup, into folder: String? = nil, folderNewSegments: [String] = [],
                         typed: FilingDestination? = nil, teach: Bool = false, fileOnce: Bool = false,
                         exceptCopiesTo: Set<String> = [],
                         priorFolderMove: PriorFolderMove? = nil, holdsGuard: Bool = false) async -> Int {
        if refusedDuringVerifyAll("Wait for Verify All to finish before filing") { return 0 }
        // `holdsGuard`: the caller (moving an account out of its archive first) holds it already.
        if !holdsGuard {
            guard !isFilingBatchRunning else {
                banner = .refusal("Another filing is still running — try again when it finishes", log: .info)
                return 0
            }
            isFilingBatchRunning = true
        }
        defer { if !holdsGuard { isFilingBatchRunning = false } }

        // Page facts as they are now: a scan finishing while this runs replaces the manager's.
        let factsAtStart = filingDocumentFacts
        // Each member's home: the typed or chosen folder, else its own. The copies into the other
        // accounts it names stay with a chosen or typed home too, except one into where it now goes.
        let homes: [(FilingSuggestion, FilingDestination)] = group.toFile.compactMap { s in
            guard let own = s.best else { return nil }
            var dest = typed ?? folder.map {
                FilingDestination(path: $0, confidence: .high, reasons: ["You chose this folder"],
                                  newSegments: folderNewSegments)
            } ?? own
            if dest.path != own.path || typed != nil {
                dest.alsoCopiesTo = own.alsoCopiesTo.filter { !PathBoundary.contains(dest.path, under: $0.account.root) }
            }
            return (s, dest)
        }
        let positions = filingCardPositions(Set(homes.map(\.0.id)))
        let run = await fileHomes(homes, fileOnce: fileOnce, exceptCopiesTo: exceptCopiesTo)
        let moved = Set(run.moves.map(\.from.path))
        let (moves, copied, filed, failures, alreadyHome) = (run.moves, run.copied, run.filed, run.failures, run.alreadyHome)
        let folderName = ((typed?.path ?? folder ?? group.destination.path) as NSString).lastPathComponent
        guard !moves.isEmpty else {
            if failures > 0 {
                banner = .warning("Couldn’t file \(failures) file\(failures == 1 ? "" : "s") into \(folderName)\(Self.filingStoppedPhrase(run.stoppedBefore)).", log: .warn)
            } else if run.stoppedBefore > 0 {
                banner = .warning("Filing stopped before anything moved", log: .info)
            } else if alreadyHome > 0 {
                banner = .success("Already in \(folderName) — nothing to move.")
            }
            return 0
        }
        filingScorecard.append(run.scored)
        // What it teaches (decision 8): a group sent somewhere he chose, or a new account made.
        let chosen = typed?.path ?? folder
        // Filed into the new account it proposed (not a folder he chose instead).
        let makesAccount = (typed ?? (folder == nil ? group.destination : nil))?.createsAccountFolder ?? false
        var lesson: LessonUndo?
        // Only what the Remember box says (ticked by default on a group).
        if teach, let into = chosen ?? (makesAccount ? group.destination.account?.root : nil) {
            let batch: [LearnedAccount.Teaching] = moves.map { .init(source: $0.from.path, landed: $0.to.path) }
            if let t = teachingAccount(from: group.toFile, landed: batch, into: into,
                                       by: chosen == nil ? .newAccount : .groupRedirect,
                                       facts: factsAtStart) {
                lesson = LessonUndo(taught: t.taught, previous: t.previous, batch: batch)
            }
        }
        // Counted after the lesson is taught, so ⌘Z's "as it was" is before this filing.
        noteFiledIntoLearnedAccounts(folders: moves.map { $0.to.deletingLastPathComponent().path })
        registerFilingUndo(moves: run.undoMoves, copies: copied, actionName: "File \(CountedNoun.phrase(moves.count, "Item"))",
                           createdFolders: run.createdFolders,
                           priorFolderMove: priorFolderMove, lesson: lesson,
                           restoring: positions.filter { moved.contains($0.suggestion.filePath) })
        for line in FilingBatchLog.lines(operation: "Filing group", filed: filed,
                                         summary: FilingBatchLog.recommendedSummary(filed: filed, failures: failures,
                                                                                    alreadyHome: alreadyHome)) {
            Logger.shared.info(line)
        }
        let n = moves.count
        let home = alreadyHome == 0 ? "" : "; \(alreadyHome) \(alreadyHome == 1 ? "was" : "were") already there"
        let text = "Filed \(n) file\(n == 1 ? "" : "s") → \(folderName)" + home + Self.copiedPhrase(copied)
        let stopped = Self.filingStoppedPhrase(run.stoppedBefore)
        banner = failures > 0
            ? .warning("\(text); \(failures) couldn’t be filed and stay listed\(stopped)", undoable: true, log: .warn)
            : run.stoppedBefore > 0 ? .warning(text + stopped, undoable: true, log: .info)
            : .success(text, undoable: true)
        return n
    }

    /// What ``fileHomes(_:fileOnce:exceptCopiesTo:)`` did: the moves and copies to register as one
    /// ⌘Z, the folders it made, and what the log and scorecard record.
    struct FilingHomesRun {
        /// One per file filed, from where it was to where it is now: a statement a later one in
        /// the run renumbered is where the renumbering put it.
        var moves: [MoveItemState] = []
        /// Every move the run made, the renumberings included, as ⌘Z takes them back
        /// (``FileSyncManager/undoOrder(_:)``).
        var undoMoves: [MoveItemState] = []
        var copied: [CopyItemState] = []
        /// The folders the moves and copies made, deepest first: ⌘Z removes them again.
        var createdFolders: [String] = []
        var filed: [FilingBatchLog.Filed] = []
        var scored: [FilingScorecard.Record] = []
        var failures = 0
        var alreadyHome = 0
        /// The files Stop left unfiled, the run ending between files (FR61 U7).
        var stoppedBefore = 0
    }

    /// One file a batch couldn't file, and why: said once, with the rest, when the batch ends.
    struct FilingFailure {
        let name: String
        let path: String
        let reason: String
    }

    /// A filing batch's progress, with Stop: the run lock and the capsule every long write shows.
    /// Stop is read between files. Published only when no other run holds the capsule: taking it
    /// would leave that run with no Stop (the filing still runs, as it did before it had one).
    func beginFilingProgress(_ count: Int) -> Progress {
        let progress = Progress(totalUnitCount: Int64(count),
                                title: "Filing \(CountedNoun.phrase(count, "file"))", waitingFor: "the filing")
        if activeProgress == nil { activeProgress = progress }
        return progress
    }

    func endFilingProgress(_ progress: Progress, stoppedBefore: Int) {
        if stoppedBefore > 0 {
            Logger.shared.info("Filing: stopped at Stop with \(CountedNoun.phrase(stoppedBefore, "file")) not yet filed")
        }
        if activeProgress === progress { activeProgress = nil }
    }

    /// "; stopped before 3 files", or "" when the batch ran to its end.
    static func filingStoppedPhrase(_ stoppedBefore: Int) -> String {
        stoppedBefore == 0 ? "" : "; stopped before \(CountedNoun.phrase(stoppedBefore, "file"))"
    }

    /// A batch's failures, said once: one file's own alert, or one alert naming them all (up to
    /// five, then "and N more"). Each was logged as it failed.
    func presentFilingFailures(_ failures: [FilingFailure]) {
        guard let first = failures.first else { return }
        if failures.count == 1 {
            present(.filingFailed(item: first.name, path: first.path, reason: first.reason), logged: false)
            return
        }
        present(SyncError.filingBatchFailed(names: failures.map(\.name), firstPath: first.path,
                                            firstReason: first.reason), logged: false)
    }

    /// Moves each file to its home and makes its copies, registering nothing: the caller registers
    /// one ⌘Z for all of it. A file that fails stays listed as a card of its own
    /// (``filingGroupFailures``).
    func fileHomes(_ homes: [(FilingSuggestion, FilingDestination)], fileOnce: Bool = false,
                   exceptCopiesTo: Set<String> = []) async -> FilingHomesRun {
        // The folders filing these makes, the copies' included.
        let wouldCreate = missingFolders(for: homes.map(\.1.path) + (fileOnce ? [] : homes.flatMap { copiesToMake($0.1).map(\.path) }))
        var run = FilingHomesRun()
        var steps: [FilingStep] = []
        var filedHere: [(suggestion: FilingSuggestion, destination: FilingDestination, move: MoveItemState)] = []
        var failed: [FilingFailure] = []
        let progress = beginFilingProgress(homes.count)
        for (index, (s, dest)) in homes.enumerated() {
            // Stop ends the run between files; what moved stays moved, under the caller's one ⌘Z.
            if progress.isCancelled { run.stoppedBefore = homes.count - index; break }
            defer { progress.completedUnitCount = Int64(index + 1) }
            switch await performFiling(s, to: dest, presents: false) {
            case .moved(let move, let renumbered):
                steps += renumbered.map(FilingStep.move) + [.move(move)]
                filedHere.append((s, dest, move))
                if !fileOnce {
                    steps += await performFilingCopies(of: move.to, copies: copiesToMake(dest).filter { !exceptCopiesTo.contains($0.account.root) },
                                                       providerRoot: s.providerRoot)
                }
                filingScorecard.settle([s.filePath])
            case .noMoveNeeded: run.alreadyHome += 1
            case .failed(let reason):
                run.failures += 1
                filingGroupFailures.insert(s.id)
                failed.append(FilingFailure(name: s.fileName, path: s.filePath, reason: reason))
            }
        }
        endFilingProgress(progress, stoppedBefore: run.stoppedBefore)
        presentFilingFailures(failed)
        // Where each file is once the whole run is done: a later statement can renumber an
        // earlier one, or a copy of it, and the scorecard, the lesson and the log name the file
        // where it is.
        let done = Self.settled(steps)
        run.undoMoves = done.moves
        run.copied = done.copies
        keepCopySetsApart(run.copied)
        let now = Dictionary(run.undoMoves.map { ($0.from.path, $0.to) }, uniquingKeysWith: { a, _ in a })
        for (s, dest, move) in filedHere {
            let landed = (from: move.from, to: now[move.from.path] ?? move.to, overwritten: move.overwritten)
            run.moves.append(landed)
            if let offer = s.firstOffer {
                run.scored.append(FilingScorecard.record(offer, landedFile: landed.to.path,
                                                         renamedOffer: Self.isRenamedOffer(dest, of: s)))
            }
            run.filed.append(FilingBatchLog.Filed(fileName: s.fileName, landedAs: landed.to.lastPathComponent,
                                                  folder: landed.to.deletingLastPathComponent().path,
                                                  source: FilingBatchLog.source(of: dest)))
        }
        run.createdFolders = wouldCreate.filter { fileManager.fileExists(atPath: $0) }
        return run
    }

    /// Marks, among cards matched to an account, the ones whose document the account already holds
    /// (by page-text fingerprint, so a copy saved under the bank's own name still counts) and the
    /// ones that are an identical copy of another loose file. Reads only the account's own files
    /// from the statement's year and the folder it would land in, never the tree.
    func markingFiledInAccounts(_ suggestions: [FilingSuggestion], scannedFolder: String? = nil) async -> [FilingSuggestion] {
        let matched = suggestions.filter { $0.best?.account != nil && ($0.fileName as NSString).pathExtension.lowercased() == "pdf" }
        guard !matched.isEmpty, filingReadsContents else { return suggestions }
        // The account's files worth comparing: those in the landing folder and in any folder of the
        // same year, bounded per account.
        // Never a loose file itself, nor anything in the folder being filed from: a statement is
        // not "already filed" as itself (an inbox inside an account folder, say).
        let loose = Set(suggestions.map(\.filePath))
        // Every landing folder and year among an account's cards, not the first one's only: a
        // backfilled 2023 statement beside 2026 ones is compared with the account's 2023 files.
        var wanted: [String: (landings: Set<String>, years: Set<Int>)] = [:]
        for s in matched {
            guard let best = s.best, let account = best.account else { continue }
            wanted[account.root, default: ([], [])].landings.insert(best.path)
            if let y = StatementFamily.period(ofName: best.proposedName ?? s.fileName, folder: "")?.year {
                wanted[account.root, default: ([], [])].years.insert(y)
            }
        }
        let filedByAccount = await Task.detached(priority: .userInitiated) { () -> [String: [String]] in
            var out: [String: [String]] = [:]
            for (root, want) in wanted {
                out[root] = Self.comparableFiles(in: root, near: Array(want.landings), years: want.years,
                                                 fileManager: FileManager.default)
                    .filter { path in
                        !loose.contains(path) && !(scannedFolder.map { PathBoundary.contains(path, under: $0) } ?? false)
                    }
            }
            return out
        }.value
        let all = Set(matched.map(\.filePath)).union(filedByAccount.values.joined())
        let fm = fileManager
        let digests = await Self.fingerprintDocuments(Array(all), fileManager: fm, cache: .sharedFingerprints,
                                                      textless: .sharedTextless, extract: PDFTextExtractor.fingerprintReading)
        await ContentHashCache.sharedFingerprints.save()
        await ContentHashCache.sharedTextless.save()
        guard !digests.isEmpty else { return suggestions }
        var firstLoose: [String: String] = [:]
        for s in matched.sorted(by: { $0.filePath < $1.filePath }) {
            if let d = digests[s.filePath], firstLoose[d] == nil { firstLoose[d] = s.filePath }
        }
        var twins: [String: [String]] = [:]
        let marked = suggestions.map { s -> FilingSuggestion in
            guard let best = s.best, let account = best.account, let d = digests[s.filePath] else { return s }
            var out = s
            let holding = (filedByAccount[account.root] ?? []).filter { digests[$0] == d }
            if !holding.isEmpty {
                let folders = Array(Set(holding.map { (($0 as NSString).deletingLastPathComponent) })).sorted()
                    .compactMap { Self.relativePath($0, under: s.providerRoot ?? "") ?? $0 }
                out = out.alreadyFiled(at: folders)
                twins[s.filePath] = holding
            } else if let first = firstLoose[d], first != s.filePath {
                out.duplicateOf = first
                twins[s.filePath] = [first]
            }
            return out
        }
        // Matched by page text: removable only where the bytes agree too.
        let proven = await provenByBytes(twins)
        return marked.map { s in
            guard proven.contains(s.filePath) else { return s }
            var out = s
            out.removalProven = true
            return out
        }
    }

    /// PDFs in `accountRoot` worth comparing a statement against: the landing folder's, and those of
    /// sibling year folders' namesakes, at most `limit`, newest first.
    nonisolated static func comparableFiles(in accountRoot: String, near landings: [String], years: Set<Int> = [],
                                            fileManager fm: FileManaging, limit: Int = 60) -> [String] {
        var out: [(String, Date)] = []
        func list(_ folder: String, depth: Int) {
            guard depth >= 0, let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
            for n in names where !n.hasPrefix(".") {
                let p = folder + "/" + n
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir) else { continue }
                if isDir.boolValue { list(p, depth: depth - 1); continue }
                guard (n as NSString).pathExtension.lowercased() == "pdf", FilingSurvey.isAvailable(p) else { continue }
                let m = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date ?? .distantPast
                out.append((p, m))
            }
        }
        for landing in landings { list(landing, depth: 0) }
        let inLanding = out.map(\.0)
        out = []
        list(accountRoot, depth: 3)
        // The landing folders' files always, then the statements' years', then the account's newest.
        let sameYear = years.isEmpty ? [] : out.filter {
            StatementFamily.period(ofName: ($0.0 as NSString).lastPathComponent,
                                   folder: ($0.0 as NSString).deletingLastPathComponent).map { years.contains($0.year) } ?? false
        }
        var seen = Set<String>()
        // Each landing and year is always compared; only the account's newest beyond them is capped.
        let sure = (inLanding + sameYear.map(\.0)).filter { seen.insert($0).inserted }
        return sure + out.sorted { $0.1 > $1.1 }.map(\.0).filter { seen.insert($0).inserted }.prefix(max(0, limit - sure.count))
    }
}
