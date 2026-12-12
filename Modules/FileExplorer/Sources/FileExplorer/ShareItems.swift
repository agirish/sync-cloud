import SwiftUI
import Sync

// MARK: - Share… (RD75)

/// Whether a selection is offered Share…: one rule for the row menu and File ▸ Share… (SE).
/// Offered in Compare too (SH), since it writes nothing, and never locked during a run.
public enum ShareOffer {
    /// Finder's word. One item opening the Mac's share sheet, not a submenu (R73.8).
    public static let title = "Share…"
    public static let glyph = "square.and.arrow.up"

    @MainActor
    public static func offers(_ nodes: [FileNode], delegate: FileActionDelegate) -> Bool {
        delegate.canShare && !nodes.isEmpty
    }

    /// The files handed to the sheet: each selected row once, a folder whole.
    public static func urls(_ nodes: [FileNode]) -> [URL] {
        nodes.pruneNestedNodes().map { URL(fileURLWithPath: $0.id) }
    }

    /// Greyed, as Compress is, for a file the row badges as cloud-only: a service handed a
    /// placeholder sends nothing useful.
    @MainActor
    public static func waitsForDownload(_ nodes: [FileNode]) -> Bool { ArchiveOffer.waitsForDownload(nodes) }

    static func help(count: Int) -> String {
        count == 1 ? "Sends it with AirDrop, Mail, Messages and the rest of the Mac’s share sheet."
                   : "Sends them with AirDrop, Mail, Messages and the rest of the Mac’s share sheet."
    }
}

/// Share… for a selection: SwiftUI's `ShareLink`, which draws as one item in a menu and opens the
/// share sheet. Public so File ▸ Share… draws the same item.
public struct ShareMenuItem: View {
    let nodes: [FileNode]
    let enabled: Bool

    public init(nodes: [FileNode], enabled: Bool) {
        self.nodes = nodes
        self.enabled = enabled
    }

    public var body: some View {
        ShareLink(items: ShareOffer.urls(nodes)) {
            Label(ShareOffer.title, systemImage: ShareOffer.glyph)
        }
        .disabled(!enabled)
        .help(enabled ? ShareOffer.help(count: nodes.count) : ArchiveOffer.downloadFirst)
    }
}
