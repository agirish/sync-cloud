import Foundation
import Sync

/// Which placeholder a pane with no rows should show. An empty folder is fine; a missing root or
/// disabled provider is a problem to fix in Settings, so the two never share a message.
public enum PaneEmptyState: Equatable, Sendable {
    /// The tree has rows; no placeholder.
    case none
    /// The tree is empty because a scan is in flight. Draws nothing in the centre (the busy
    /// indicator is the corner chip, `PaneBusyIndicator`), but keeps "Folder is empty" off a pane
    /// not yet read.
    case loading
    /// The pane's provider is disabled in Settings (transient: pane selection re-resolves
    /// away from disabled providers, but the tree can render before that lands).
    case providerDisabled
    /// The provider's root path is missing or not a directory.
    case invalidRoot
    /// The pane's folder couldn't be listed: unreadable, or (`missing`) no longer there. Never
    /// "Folder is empty", which would say a folder holds nothing when nobody could look (FR61 U2).
    case focusUnreadable(missing: Bool)
    /// The directory exists but has no visible entries. `hasOnlyHiddenEntries` is true when
    /// entries exist but the hidden-files filter removed all of them.
    case emptyFolder(hasOnlyHiddenEntries: Bool)
    /// The folder has visible entries, but the pane's type filter shows none of them.
    case filteredOut(PaneTypeFilter)

    /// "No PDFs in Downloads" for one whole kind, "No matching files in Downloads" for anything
    /// broader, and "Nothing is ticked" for a filter with nothing in it.
    public static func filteredOutTitle(_ filter: PaneTypeFilter, folder: String) -> String {
        if filter.isEmpty { return "Nothing is ticked" }
        if filter.extensions.isEmpty, filter.families.count == 1, let family = filter.families.first {
            return "No \(family.title) in \(folder)"
        }
        return "No matching files in \(folder)"
    }

    /// The title for a folder the pane couldn't list.
    public static func focusUnreadableTitle(missing: Bool) -> String {
        missing ? "This folder is no longer there" : "Can’t read this folder"
    }

    /// Classifies the placeholder from cheap state, no disk I/O. `rootIsValid` is SettingsManager's
    /// last check of the provider root, so a vanished focused subfolder still reads as empty.
    /// Order matters: loading wins (no pane is called empty while it's read), and a disabled
    /// provider outranks an invalid root because re-enabling is the actionable fix. A folder the
    /// walk couldn't list (`focusProblem`, the manager's last word on it) comes next: the provider
    /// is fine, but this folder can't be shown.
    public static func classify(
        treeIsEmpty: Bool,
        isLoading: Bool,
        providerIsEnabled: Bool,
        rootIsValid: Bool,
        hasOnlyHiddenEntries: Bool,
        typeFilterEmptied: PaneTypeFilter? = nil,
        focusProblem: PaneFocusProblem? = nil
    ) -> PaneEmptyState {
        guard treeIsEmpty else { return .none }
        if isLoading { return .loading }
        if !providerIsEnabled { return .providerDisabled }
        if !rootIsValid { return .invalidRoot }
        if let focusProblem { return .focusUnreadable(missing: focusProblem == .missing) }
        if let typeFilterEmptied { return .filteredOut(typeFilterEmptied) }
        return .emptyFolder(hasOnlyHiddenEntries: hasOnlyHiddenEntries)
    }
}
