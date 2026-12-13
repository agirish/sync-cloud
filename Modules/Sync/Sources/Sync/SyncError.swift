import Foundation

/// A structured, presentation-agnostic description of a failed sync / file operation.
///
/// Pure data — how it is rendered (alert title, body, buttons) is the UI layer's job,
/// mirroring `OperationBanner`. The Sync module stays free of SwiftUI/AppKit; the app target
/// turns a `SyncError` into an alert.
public struct SyncError: Error, Equatable, Sendable {
    /// Short headline suitable for an alert title (e.g. "Copy Failed").
    public let title: String
    /// Human-readable explanation of what went wrong, without system jargon.
    public let message: String
    /// Absolute filesystem path of the item involved, when known. Drives "Reveal in Finder".
    public let path: String?
    /// The underlying system reason (typically `error.localizedDescription`), when known.
    public let reason: String?
    /// Whether re-attempting the same operation could plausibly succeed (a transient I/O
    /// failure), as opposed to a deterministic one (a name collision, a content mismatch).
    public let isRetryable: Bool

    public init(
        title: String,
        message: String,
        path: String? = nil,
        reason: String? = nil,
        isRetryable: Bool = false
    ) {
        self.title = title
        self.message = message
        self.path = path
        self.reason = reason
        self.isRetryable = isRetryable
    }

    /// One-line rendering for the Activity Log, folding every known field into a single string.
    public var logDescription: String {
        var parts = ["\(title): \(message)"]
        if let reason, !reason.isEmpty { parts.append("(\(reason))") }
        if let path { parts.append("[\(path)]") }
        return parts.joined(separator: " ")
    }
}

// MARK: - Ergonomic constructors

extension SyncError {
    /// A single file could not be copied or moved between the two panes.
    public static func syncFailed(
        item: String,
        path: String?,
        reason: String,
        isRetryable: Bool = true
    ) -> SyncError {
        SyncError(
            title: "Sync Failed",
            message: "Couldn’t sync “\(item)”.",
            path: path,
            reason: reason,
            isRetryable: isRetryable
        )
    }

    /// A file could not be filed (Organize ▸ To File). Its own alert, not ``syncFailed``'s: filing
    /// is a move within one provider, and "Couldn't sync" would point at the wrong feature. Never
    /// retryable: filing presents it with no retry to run.
    public static func filingFailed(
        item: String,
        path: String?,
        reason: String
    ) -> SyncError {
        SyncError(
            title: "Filing Failed",
            message: "Couldn’t file “\(item)”.",
            path: path,
            reason: reason
        )
    }

    /// A filing batch left several files where they were: named, up to five, then "and N more",
    /// so the alert isn't only the last one's (FR61 U7).
    public static func filingBatchFailed(names: [String], firstPath: String?, firstReason: String) -> SyncError {
        let shown = names.prefix(5).map { "“\($0)”" }.joined(separator: ", ")
        let more = names.count > 5 ? " and \(names.count - 5) more" : ""
        return SyncError(
            title: "Filing Failed",
            message: "Couldn’t file \(names.count) files: \(shown)\(more). They were left in place.",
            path: firstPath,
            reason: firstReason
        )
    }

    /// A bulk run finished with several failures. Presenting one `SyncError` per failure would
    /// overwrite `currentError` each time (last one wins, the rest become log-only), so callers
    /// log every failure individually and present this single summary. `verb` is the lowercase
    /// operation name ("sync", "copy", "move") and drives both the title and the message.
    ///
    /// The first failure supplies the alert's `path` and `reason` (the detail rows) but not its
    /// name: the message points at the Failed filter, which lists them all.
    public static func bulkFailed(
        verb: String,
        failureCount: Int,
        firstPath: String?,
        firstReason: String
    ) -> SyncError {
        SyncError(
            title: "\(verb.capitalized) Failed",
            // Names where the failed rows are, not only the log: working out from a text log which
            // 12 of 400 files to retry is no answer when the table can filter to them.
            message: "Couldn’t \(verb) \(failureCount) items. They are listed under the “Failed to transfer” filter; the reason for each is in Activity’s log (⌘L).",
            path: firstPath,
            reason: firstReason,
            isRetryable: false
        )
    }

    /// One or more items could not be copied to a destination folder.
    public static func copyFailed(
        items: String,
        path: String? = nil,
        reason: String,
        isRetryable: Bool = false
    ) -> SyncError {
        SyncError(
            title: "Copy Failed",
            message: "Couldn’t copy \(items).",
            path: path,
            reason: reason,
            isRetryable: isRetryable
        )
    }

    /// One or more items could not be moved to a destination folder.
    public static func moveFailed(
        items: String,
        path: String? = nil,
        reason: String,
        isRetryable: Bool = false
    ) -> SyncError {
        SyncError(
            title: "Move Failed",
            message: "Couldn’t move \(items).",
            path: path,
            reason: reason,
            isRetryable: isRetryable
        )
    }

    /// An item could not be renamed (disk error). Name collisions build a `SyncError` directly
    /// with a specific message, since they are deterministic rather than a system failure.
    public static func renameFailed(reason: String, path: String? = nil) -> SyncError {
        SyncError(
            title: "Rename Failed",
            message: "Couldn’t rename the item.",
            path: path,
            reason: reason
        )
    }

    /// A new folder could not be created.
    public static func createFolderFailed(reason: String, path: String? = nil) -> SyncError {
        SyncError(
            title: "Couldn’t Create Folder",
            message: "The folder couldn’t be created.",
            path: path,
            reason: reason
        )
    }

    /// One or more items could not be deleted.
    public static func deleteFailed(reason: String, path: String? = nil) -> SyncError {
        SyncError(
            title: "Delete Failed",
            message: "Some items couldn’t be deleted.",
            path: path,
            reason: reason
        )
    }

    /// macOS refused to move an item to the Trash because this app is not permitted to.
    ///
    /// Its own case: Foundation's "you don't have permission" names a symptom, not a fault in the
    /// file, and leaves the reader with a file they own that the app says it may not touch. For a
    /// file in iCloud Drive the Trash is `~/Library/Mobile Documents/.Trash`, outside the usual
    /// folder grants, so an app that reads the file can still be refused the move.
    ///
    /// **The message must not name a cause.** Full Disk Access doesn't fix it, and this is raised
    /// for every permission refusal (a root-owned folder, a deny-delete ACL, a read-only mount), so
    /// any single cause is false for some readers and talks them out of the right check. It says
    /// what the app tried: all three attempts (in-process, the system's Trash service, and the retry
    /// after re-registering in place, `trashAfterReregistering`) were refused, and nothing was
    /// removed. The cause is the log's job.
    ///
    /// The refusal has been seen to clear on its own after about an hour, so "try again later" is
    /// real advice; an immediate retry is not, so `isRetryable` stays false and no Retry is offered.
    ///
    /// `midTransfer`: the item was refused while its provider was still transferring it, and the
    /// third attempt was not made (renaming it mid-sync invites a delete-and-create), so the "every
    /// way" sentence would be false. Then it says so, and a retry once the transfer ends is real
    /// advice (FR61 U12).
    public static func trashNotPermitted(path: String, reason: String, midTransfer: Bool = false) -> SyncError {
        if midTransfer {
            return SyncError(
                title: "Not Allowed to Move to the Trash",
                message: "macOS refused to move this item to the Trash while it is still being transferred "
                    + "by its provider. Nothing was removed and the file is untouched; try again once the "
                    + "transfer finishes. The exact refusal is in ~/sync-cloud.log.",
                path: path,
                reason: reason,
                isRetryable: true
            )
        }
        return SyncError(
            title: "Not Allowed to Move to the Trash",
            message: "macOS refused to move this item to the Trash every way SyncCloud can ask "
                + "— directly, through the system’s own Trash service, and again after moving the "
                + "item in place to re-register it. Nothing was removed and the file is "
                + "untouched.\n\n"
                + "This refusal has been seen to clear on its own, so trying again in a while may "
                + "simply work; moving the item to the Trash in Finder is worth a try meanwhile. "
                + "The exact refusal, with its error codes, is in ~/sync-cloud.log.",
            path: path,
            reason: reason,
            isRetryable: false
        )
    }

    /// The item was parked under a hidden sibling name to re-register it with the Trash, and could
    /// not be moved back. Nothing was deleted; it is simply not where the user left it.
    ///
    /// Its own case because ``trashNotPermitted(path:reason:)`` says the file is untouched at its
    /// path, which is no longer true: it sits under a dotted name Finder hides. The path carried is
    /// the parked one, so Reveal in Finder lands on the item. Not retryable: what's needed is a
    /// rename the user can see.
    public static func trashParkedAndNotRestored(originalPath: String,
                                                 parkedPath: String) -> SyncError {
        let parkedName = (parkedPath as NSString).lastPathComponent
        let originalName = (originalPath as NSString).lastPathComponent
        return SyncError(
            title: "Renamed, Not Deleted",
            message: "To get past a Trash refusal, SyncCloud briefly renamed this item inside its "
                + "own folder — and could not rename it back. Nothing was deleted and no content "
                + "changed.\n\n"
                + "It is still in the same folder, now named “\(parkedName)”. That name starts "
                + "with a dot, so Finder hides it until you show hidden files. Renaming it back to "
                + "“\(originalName)” restores it exactly. The details are in ~/sync-cloud.log.",
            path: parkedPath,
            reason: "was “\(originalName)”",
            isRetryable: false
        )
    }
}

extension SyncError {
    /// A move reached its destination, but its original could not be put in the Trash: it was
    /// parked under a hidden sibling name to re-register it with the Trash, and could not be moved
    /// back. Nothing was deleted; the original is now a hidden second copy beside where it was.
    ///
    /// The move counterpart of ``trashParkedAndNotRestored(originalPath:parkedPath:)``, so a hidden
    /// full-size duplicate never goes unmentioned. The path carried is the parked one, for Reveal
    /// in Finder. `additional` counts further strands in the same operation, which the log names.
    public static func movedButOriginalParked(originalPath: String, parkedPath: String,
                                              additional: Int = 0) -> SyncError {
        let parkedName = (parkedPath as NSString).lastPathComponent
        let originalName = (originalPath as NSString).lastPathComponent
        let more = additional > 0
            ? " \(CountedNoun.phrase(additional, "other moved item")) \(additional == 1 ? "was" : "were") left behind the same way."
            : ""
        return SyncError(
            title: "Moved, Original Left Behind",
            message: "“\(originalName)” reached its destination, but its original could not be put "
                + "in the Trash. To get past a Trash refusal, SyncCloud briefly renamed the original "
                + "inside its own folder — and could not rename it back. Nothing was deleted.\n\n"
                + "The original is still in that folder, now named “\(parkedName)”. That name starts "
                + "with a dot, so Finder hides it until you show hidden files. It is a second copy of "
                + "what was moved: put it in the Trash, or rename it back to “\(originalName)”."
                + more + " The details are in ~/sync-cloud.log.",
            path: parkedPath,
            reason: "was “\(originalName)”",
            isRetryable: false
        )
    }
}

extension SyncError {
    /// ``movedButOriginalParked(originalPath:parkedPath:additional:)`` for a move-undo: the undo
    /// moved the item back, and what it couldn't trash is the copy it moved back from, at the
    /// destination. Its own wording, since an undo doesn't "reach its destination".
    public static func undoneButMovedItemParked(originalPath: String, parkedPath: String,
                                                additional: Int = 0) -> SyncError {
        let parkedName = (parkedPath as NSString).lastPathComponent
        let originalName = (originalPath as NSString).lastPathComponent
        let more = additional > 0
            ? " \(CountedNoun.phrase(additional, "other item")) \(additional == 1 ? "was" : "were") left behind the same way."
            : ""
        return SyncError(
            title: "Moved Back, Copy Left Behind",
            message: "Undo moved “\(originalName)” back, but the item it moved back from could not be "
                + "put in the Trash. To get past a Trash refusal, SyncCloud briefly renamed it inside "
                + "its own folder — and could not rename it back. Nothing was deleted.\n\n"
                + "It is still in that folder, now named “\(parkedName)”. That name starts with a dot, "
                + "so Finder hides it until you show hidden files. It is a second copy of what was "
                + "moved back, and the item itself is where it came from: once you have checked it "
                + "there, put this copy in the Trash."
                + more + " The details are in ~/sync-cloud.log.",
            path: parkedPath,
            reason: "was “\(originalName)”",
            isRetryable: false
        )
    }

    /// Whether this is the leftover alert: a move, or its undo, that left a hidden copy behind.
    public var isParkedOriginalLeftover: Bool {
        title == "Moved, Original Left Behind" || title == "Moved Back, Copy Left Behind"
    }

    /// This failure, also telling the user about `leftover`, so a later failure in the same
    /// operation doesn't replace the only word of a hidden copy. Reveal in Finder lands on the
    /// leftover, the one item that needs the user's hand.
    public func mentioning(_ leftover: SyncError) -> SyncError {
        SyncError(title: title,
                  message: message + "\n\n" + leftover.message,
                  path: leftover.path ?? path,
                  reason: reason,
                  isRetryable: isRetryable)
    }
}

// MARK: - Which alert actions apply (pure decision, UI renders it)

/// An abstract action an error alert can offer. Presentation (button label, role, side effect)
/// is the UI layer's job; this only names *which* actions apply to a given error.
public enum SyncErrorAction: String, CaseIterable, Hashable, Sendable {
    case revealInFinder
    case retry
    case dismiss
}

extension SyncError {
    /// The actions an alert for this error should offer, in display order.
    ///
    /// **When `.retry` is present it must stay first.** The app pins `.defaultAction` on Retry, and
    /// SwiftUI auto-promotes the first non-cancel button, so reordering would render two
    /// default-looking buttons or split the highlight from the Return key.
    ///
    /// - Retry first (the primary recovery), only when the error is retryable *and* the caller
    ///   actually wired a re-invocation (`hasRetryHandler`) — a retryable error with nothing to
    ///   perform the retry offers none.
    /// - Reveal in Finder whenever a `path` is known.
    /// - Dismiss always.
    public func alertActions(hasRetryHandler: Bool) -> [SyncErrorAction] {
        var actions: [SyncErrorAction] = []
        if isRetryable && hasRetryHandler { actions.append(.retry) }
        if path != nil { actions.append(.revealInFinder) }
        actions.append(.dismiss)
        return actions
    }
}
