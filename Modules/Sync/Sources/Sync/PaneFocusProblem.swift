import Foundation

/// Why a pane's folder shows no rows when its walk couldn't list it (FR61 U2). Separate from an
/// empty folder, which was listed and holds nothing.
public enum PaneFocusProblem: Equatable, Sendable {
    /// The folder is there, but it couldn't be listed (no permission, or an unreadable volume).
    case unreadable
    /// The folder is no longer there: moved, renamed or deleted since the pane went to it.
    case missing
}
