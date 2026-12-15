import AppKit
import Events
import FileExplorer
import SwiftUI
import Sync

/// One-way sync's *Show in Browse* and *Show All in Browse* (OW10): the files a row's *Show
/// Them* lists, in Browse rather than Finder. Either side's files, iCloud's or Dropbox's: a
/// folder on another source than the pane's opens in a tab of its own, as Edit's follow does.
extension ContentView {

    /// Browse on the first file's folder with that folder's files selected; each further folder
    /// in a tab behind it, its files selected there, up to
    /// ``OneWaySyncNowRows/browseFolderLimit`` folders. The sheet that asked closes, since it
    /// covers Browse, and the main window comes forward from Activity's.
    func showOneWaySyncFilesInBrowse(_ paths: [String]) {
        let groups = Array(ExternalOpen.waitingFolders(paths).prefix(OneWaySyncNowRows.browseFolderLimit))
        guard let first = groups.first, let lead = first.files.first else { return }
        guard !isBootstrappingProviders else {
            Logger.shared.info("One-way sync: Show in Browse waits — the sources are still being set up")
            return
        }
        if OneWaySyncController.shared.sheetHost == .main { OneWaySyncController.shared.sheet = nil }
        NSApp.activate()
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(SyncCloudApp.mainWindowId) == true }?
            .makeKeyAndOrderFront(nil)
        let (active, others) = leftPaneTabsForFollow()
        switch EditorTabFollow.decide(folder: first.folder, active: active, others: others,
                                      relative: Self.followRelative, route: { sourceRoute(toFolder: $0) }) {
        case .inPlace:
            break
        case .switchTo(let id):
            Logger.shared.info("One-way sync: \(first.folder) is open in another tab — switching to it")
            selectTab(id: id, isLeft: true)
        case .open(let route):
            openTabAtRoute(route, isLeft: true, log: "One-way sync: opened a tab at \(first.folder)")
        case .nowhere:
            Logger.shared.info("One-way sync: \(first.folder) is in no source SyncCloud has — shown in Finder instead")
            NSWorkspace.shared.activateFileViewerSelecting(paths.prefix(200).map { URL(fileURLWithPath: $0) })
            return
        }
        // Switched first: a selection owed is owed to the workspace on screen.
        selectedWorkspace = .browse
        owePaneSelection(lead, with: Array(first.files.dropFirst()))
        let rest = groups.dropFirst().flatMap(\.files)
        if !rest.isEmpty {
            let unplaced = openWaitingTabs(for: rest)
            if !unplaced.isEmpty {
                Logger.shared.info("One-way sync: \(unplaced.count) file(s) are in no source SyncCloud has — not shown in Browse")
            }
        }
        let folders = ExternalOpen.waitingFolders(paths).count
        if folders > groups.count {
            Logger.shared.info("One-way sync: Show All in Browse opened \(groups.count) of \(folders) folders")
        }
    }
}
