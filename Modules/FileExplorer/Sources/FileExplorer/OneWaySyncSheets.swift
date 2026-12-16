import AppKit
import Design
import QuickLook
import SwiftUI
import Sync

/// Presents one-way sync's sheets over the window that asked for them (`OneWaySyncSheetHost`).
public struct OneWaySyncSheets: ViewModifier {
    @ObservedObject var controller: OneWaySyncController
    let host: OneWaySyncSheetHost

    public init(controller: OneWaySyncController = .shared, host: OneWaySyncSheetHost) {
        self.controller = controller
        self.host = host
    }

    public func body(content: Content) -> some View {
        content.sheet(item: Binding(
            get: { controller.sheetHost == host ? controller.sheet : nil },
            set: { if $0 == nil, controller.sheetHost == host { controller.sheet = nil } }
        )) { sheet in
            OneWaySyncSheetView(sheet: sheet, controller: controller)
                .presentedNativeControlAccent()
        }
    }
}

public extension View {
    func oneWaySyncSheets(host: OneWaySyncSheetHost, controller: OneWaySyncController = .shared) -> some View {
        modifier(OneWaySyncSheets(controller: controller, host: host))
    }
}

struct OneWaySyncSheetView: View {
    let sheet: OneWaySyncSheet
    @ObservedObject var controller: OneWaySyncController

    var body: some View {
        switch sheet {
        case .setup(let replacing): OneWaySyncSetupSheet(controller: controller, replacing: replacing, choosingFolders: false)
        case .chooseFolders: OneWaySyncSetupSheet(controller: controller, replacing: false, choosingFolders: true)
        case .overview: OneWaySyncOverviewSheet(controller: controller)
        case .review(let folder): OneWaySyncReviewSheet(controller: controller, folder: folder)
        case .chooseVersion(let subject): OneWaySyncVersionSheet(controller: controller, subject: subject)
        case .renameICloud(let subject): OneWaySyncRenameSheet(controller: controller, subject: subject)
        case .reverse(let id): OneWaySyncReverseSheet(controller: controller, entryID: id)
        case .chooseItemsToEmpty: OneWaySyncEmptySheet(controller: controller)
        case .stoppedFiles: OneWaySyncStoppedFilesSheet(controller: controller)
        case .group(let folder): OneWaySyncGroupSheet(controller: controller, folder: folder)
        case .reviewDropboxOnly: OneWaySyncTakeoverSheet(controller: controller)
        }
    }
}

/// A sheet's frame: its title, its body, its buttons along the bottom, and any links at the
/// bottom's leading end.
struct OneWaySyncSheetFrame<Content: View, Leading: View, Actions: View>: View {
    let title: String
    let width: CGFloat
    @ViewBuilder let content: () -> Content
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).scaledFont(.headline)
            content()
            HStack(spacing: 8) {
                leading()
                Spacer()
                actions()
            }
        }
        .padding(18)
        .frame(width: width)
    }
}

extension OneWaySyncSheetFrame where Leading == EmptyView {
    init(title: String, width: CGFloat, @ViewBuilder content: @escaping () -> Content,
         @ViewBuilder actions: @escaping () -> Actions) {
        self.init(title: title, width: width, content: content, leading: { EmptyView() }, actions: actions)
    }
}

/// A side's chip: iCloud the source, Dropbox the copy.
struct OneWaySyncSideChip: View {
    let side: OneWaySyncSide
    var label: String?

    var body: some View {
        let color = side == .iCloud ? OneWaySyncPalette.source : OneWaySyncPalette.copy
        HStack(spacing: 4) {
            Image(systemName: side == .iCloud ? "pencil" : "lock.fill").imageScale(.small).foregroundStyle(color)
            Text(label ?? (side == .iCloud ? "Changes made here" : "Kept as a copy"))
        }
        .scaledFont(.system(size: 11, weight: .semibold))
        // The words in ink, the colour in the wash and the glyph.
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.14)))
        .fixedSize()
    }
}

// MARK: - Setup

/// Set Up One-Way Sync in three steps, and *Review First Run…*: which folders, what to do when a
/// Dropbox copy is changed, then what the first sync will do and Start. It opens on the folders
/// Compare shows when one is in iCloud and the other in Dropbox. *Choose Folders…* is its first
/// step alone.
struct OneWaySyncSetupSheet: View {
    @ObservedObject var controller: OneWaySyncController
    let replacing: Bool
    let choosingFolders: Bool
    @Environment(\.dismiss) private var dismiss

    enum Step: Int, CaseIterable {
        case folders, dropboxEdits, check

        var title: String {
            switch self {
            case .folders: return "Folders"
            case .dropboxEdits: return "Dropbox edits"
            case .check: return "Check & start"
            }
        }
    }

    @State private var step = Step.folders
    @State private var iCloudParent = OneWaySyncSetup.defaultICloudParent()
    @State private var dropboxParent = OneWaySyncSetup.dropboxAccountFolder().map(OneWaySyncSetup.defaultDropboxParent(account:))
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage/Dropbox/Documents")
    @State private var draft: OneWaySyncSetupDraft?
    @State private var ticked: Set<String> = []
    /// The files directly in the parents: ticked for a new pair; in Choose Folders, as they sync,
    /// or ticked when opened from their row's *Add to Sync…*.
    @State private var looseTicked = true
    /// The iCloud and Dropbox folders the ticks were set for; another pair starts all ticked again.
    @State private var tickedPair: [String]?
    @State private var whenDeleted: OneWaySyncSettings.WhenDeletedRenamedOrMoved = .matchICloud
    @State private var whenEdited: OneWaySyncSettings.WhenEdited = .askMe
    @State private var notify = true
    @State private var notShared = false
    @State private var showing: String?
    @State private var problem: String?
    @State private var starting = false
    @State private var gateTick = 0
    /// This Mac's free space, read off the main thread with each preview.
    @State private var freeSpace: Int64?
    /// Opened on Compare's two folders.
    @State private var fromPanes = false

    var title: String {
        choosingFolders ? "Choose Folders" : replacing ? "Review First Run" : "Set Up One-Way Sync"
    }

    var body: some View {
        OneWaySyncSheetFrame(title: title, width: 600) {
            VStack(alignment: .leading, spacing: 14) {
                if !choosingFolders { stepper }
                switch choosingFolders ? .folders : step {
                case .folders: foldersStep
                case .dropboxEdits: dropboxEditsStep
                case .check: checkStep
                }
                if !choosingFolders, step != .check, let check, check.isReading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.mini)
                        Text("Reading \(readingWhat) in the background · "
                             + (check.progress.map(OneWaySyncWords.looking) ?? "Listing both folders…"))
                            .scaledFont(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                if let problem {
                    Text(problem).foregroundStyle(OneWaySyncPalette.hold).scaledFont(.system(size: 12))
                }
            }
        } actions: {
            if choosingFolders {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { saveFolders() }
                    .keyboardShortcut(.defaultAction)
                    .accentedProminent()
                    .disabled(draft == nil || controller.isRunning || controller.isAnswering
                              || draft?.problem != nil || Self.saveRefusal(added: added, notShared: notShared) != nil)
            } else {
                if step == .folders {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("Back") {
                        step = Step(rawValue: step.rawValue - 1) ?? .folders
                    }
                        .keyboardShortcut(.cancelAction)
                }
                if step == .check, preview == nil, check?.isReading != false, controller.setupCanCheckInBackground, !replacing {
                    Button("Check in Background") { checkInBackground() }
                        .help("Close this; SyncCloud keeps checking and says when it’s ready to review")
                }
                if step == .check, controller.dropboxChangedSinceSetupOpened {
                    Button("Check Again") { checkAgain() }
                        .keyboardShortcut(.defaultAction)
                        .accentedProminent()
                        .help("Reads both sides again from now; files already read aren’t read again")
                } else if step == .check {
                    Button(starting ? "Starting…" : "Start Syncing") { start() }
                        .keyboardShortcut(.defaultAction)
                        .accentedProminent()
                        .disabled(startRefusal != nil)
                        .help(startRefusal ?? "Checks both sides again, then runs the first sync")
                } else {
                    Button("Next") {
                        step = Step(rawValue: step.rawValue + 1) ?? .check
                        if step == .check { askCheck() }
                    }
                    .keyboardShortcut(.defaultAction)
                    .accentedProminent()
                    .disabled(step == .folders && ((ticked.isEmpty && !looseTicked) || draft?.problem != nil))
                }
            }
        }
        .task { await load() }
        // Reopened from the background, setup keeps the watch it started with.
        .onAppear { if !choosingFolders, controller.setupAway == nil { controller.setupOpened(dropboxParent: dropboxParent) } }
        .onDisappear {
            controller.setupPrefill = nil
            controller.chooseFoldersForLooseFiles = false
            // *Check in Background* leaves the check and the Dropbox watch running.
            if !choosingFolders, controller.setupAway == nil {
                controller.dropSetupCheck()
                controller.setupClosed()
            }
        }
        .onChange(of: settings) { askCheck(after: .seconds(1)) }
        .task(id: check?.checkedAt) {
            guard preview != nil else { return }
            freeSpace = await Task.detached(priority: .utility) {
                try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                    .volumeAvailableCapacityForImportantUsage
            }.value ?? nil
        }
        .task {
            // The gate's words change as Dropbox catches up.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                gateTick += 1
            }
        }
    }

    var stepper: some View {
        HStack(spacing: 6) {
            ForEach(Step.allCases, id: \.self) { item in
                Text("\(item.rawValue + 1) \(item.title)")
                    .scaledFont(.system(size: 11, weight: item == step ? .semibold : .regular))
                    .foregroundStyle(item == step ? .primary : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(item == step ? OneWaySyncPalette.source.opacity(0.14) : Color.primary.opacity(0.05)))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(step.rawValue + 1) of 3, \(step.title)")
    }

    var startRefusal: String? {
        _ = gateTick
        if starting { return "Starting" }
        if controller.isRunning || controller.isAnswering { return "A sync is running" }
        if draft?.problem != nil { return draft?.problem }
        if ticked.isEmpty && !looseTicked { return "Tick a folder, or the files directly in \(parentName)" }
        if preview == nil { return "Working out what the first sync will do" }
        if !notShared { return notSharedRefusal }
        return controller.firstRunGate
    }

    var settings: OneWaySyncSettings {
        OneWaySyncSettings(whenDeletedRenamedOrMoved: whenDeleted, whenEdited: whenEdited)
    }

    /// What the check is asked for now: these folders, ticked as they are, with these settings.
    var ask: OneWaySyncSetupAsk? {
        draft.map { OneWaySyncSetupAsk(iCloudParent: $0.iCloudParent.path, dropboxParent: $0.dropboxParent.path,
                                       folders: ticked, looseFiles: looseTicked, settings: settings) }
    }

    /// The controller's check, when it is of what the sheet asks now.
    var check: OneWaySyncSetupCheck? {
        guard let ask, let check = controller.setupCheck, check.ask == ask else { return nil }
        return check
    }

    /// What the first sync will do, once the check has read it.
    var preview: OneWaySyncLook? { check?.look }

    /// The pair you picked is what you asked to sync, so every folder it offers starts ticked, for
    /// you to untick. *Review First Run* and *Choose Folders* start from the folders already synced,
    /// panes showing one folder to sync tick that folder, and a folder made in Dropbox here is ticked.
    func load() async {
        if draft == nil, !choosingFolders, !replacing, let away = controller.setupResumed() {
            resume(away)
            return
        }
        if draft == nil {
            if let prefill = controller.setupPrefill, !choosingFolders {
                iCloudParent = prefill.iCloud
                dropboxParent = prefill.dropbox
                fromPanes = true
                controller.setupOpened(dropboxParent: dropboxParent)
            } else if let record = controller.record {
                // The sync as set up: Review First Run and Choose Folders start from its pair.
                iCloudParent = URL(fileURLWithPath: record.iCloudParent.path)
                dropboxParent = URL(fileURLWithPath: record.dropboxParent.path)
            }
        }
        if let state = controller.state {
            whenDeleted = state.settings.whenDeletedRenamedOrMoved
            whenEdited = state.settings.whenEdited
        }
        var draft = await controller.draft(iCloudParent: iCloudParent, dropboxParent: dropboxParent)
        var lookingAt: String?
        // The panes showing a folder that is itself one to sync (Columns open on SyncCloud Test ▸
        // Family): the pair is the folders that hold it.
        if fromPanes, self.draft == nil, !draft.choices.contains(where: \.canTick),
           iCloudParent.lastPathComponent == dropboxParent.lastPathComponent {
            let up = await controller.draft(iCloudParent: iCloudParent.deletingLastPathComponent(),
                                            dropboxParent: dropboxParent.deletingLastPathComponent())
            if up.problem == nil, up.choices.contains(where: { $0.canTick && $0.name == iCloudParent.lastPathComponent }) {
                iCloudParent = up.iCloudParent
                dropboxParent = up.dropboxParent
                controller.setupOpened(dropboxParent: dropboxParent)
                lookingAt = iCloudParent.lastPathComponent
                draft = up
            }
        }
        let pair = [iCloudParent.path, dropboxParent.path]
        let freshPair = tickedPair != pair
        self.draft = draft
        ticked = Self.ticks(offered: Set(draft.choices.filter(\.canTick).map(\.name)),
                            synced: controller.record.map { Set($0.syncedFolders.map(\.iCloudPath)) },
                            startsFromSynced: choosingFolders || (replacing && ticked.isEmpty && !fromPanes), current: ticked,
                            freshPair: freshPair, lookingAt: lookingAt)
        // Set once per pair, so a reload (Add to Dropbox) keeps your untick.
        if freshPair {
            looseTicked = Self.looseTicks(choosingFolders: choosingFolders, recorded: controller.record != nil,
                                          syncing: controller.syncsLooseFiles, fromTheirRow: controller.chooseFoldersForLooseFiles)
        }
        tickedPair = pair
        askCheck(after: .seconds(1))
    }

    /// Setup as *Check in Background* left it, on step 3. A finished check is read once more, so
    /// what it shows is as of now; files already read aren't read again.
    func resume(_ away: OneWaySyncSetupAway) {
        controller.setupPrefill = nil
        draft = away.draft
        iCloudParent = away.draft.iCloudParent
        dropboxParent = away.draft.dropboxParent
        tickedPair = [iCloudParent.path, dropboxParent.path]
        ticked = away.ticked
        looseTicked = away.looseTicked
        whenDeleted = away.whenDeleted
        whenEdited = away.whenEdited
        notify = away.notify
        notShared = away.notShared
        step = .check
        askCheck(again: controller.setupCheck?.isReading == false)
    }

    /// The sheet closes; the check goes on, and the pill reopens setup here.
    func checkInBackground() {
        guard let draft else { return }
        controller.checkInBackground(OneWaySyncSetupAway(draft: draft, ticked: ticked, looseTicked: looseTicked, whenDeleted: whenDeleted,
                                                         whenEdited: whenEdited, notify: notify, notShared: notShared))
        dismiss()
    }

    /// Dropbox changed something after the check: watch it from now, and check again.
    func checkAgain() {
        controller.setupOpened(dropboxParent: dropboxParent)
        askCheck(again: true)
    }

    /// What is ticked once the folders are read: the synced folders, for *Choose Folders* and
    /// *Review First Run*; for a pair read for the first time, every folder offered, or only the
    /// one the panes were showing; otherwise what was ticked that is still offered, so your
    /// unticks hold when the folders are read again.
    nonisolated static func ticks(offered: Set<String>, synced: Set<String>?, startsFromSynced: Bool,
                                  current: Set<String>, freshPair: Bool = false, lookingAt: String? = nil) -> Set<String> {
        if startsFromSynced, let synced { return synced.intersection(offered) }
        if freshPair {
            if let lookingAt, offered.contains(lookingAt) { return [lookingAt] }
            return offered
        }
        return current.intersection(offered)
    }

    /// Whether the loose files start ticked for a pair read for the first time: always for a new
    /// first run with no record to go by (a new setup, or one after a reset, a mismatch or a
    /// takeover); in Choose Folders, and Review First Run over a record, as they sync, or ticked
    /// when Choose Folders opened from their row's *Add to Sync…*.
    nonisolated static func looseTicks(choosingFolders: Bool, recorded: Bool, syncing: Bool, fromTheirRow: Bool) -> Bool {
        if choosingFolders { return syncing || fromTheirRow }
        return recorded ? syncing : true
    }

    /// Asks the controller to check what the first sync would do for the folders ticked now,
    /// after `delay` while ticks and settings may still change. Nothing ticked, or folders that
    /// can't be used, stop any check.
    func askCheck(after delay: Duration = .zero, again: Bool = false) {
        guard !choosingFolders else { return }
        guard let draft, draft.problem == nil, !ticked.isEmpty || looseTicked, let ask else {
            controller.dropSetupCheck()
            return
        }
        controller.checkSetup(draft, ask: ask, after: delay, again: again)
    }

    // MARK: Step 1

    @ViewBuilder var foldersStep: some View {
        if !choosingFolders {
            HStack(alignment: .center, spacing: 10) {
                end(.iCloud, url: iCloudParent) { iCloudParent = $0 }
                Image(systemName: "arrow.right").scaledFont(.system(size: 18, weight: .semibold)).foregroundStyle(OneWaySyncPalette.source)
                end(.dropbox, url: dropboxParent) { dropboxParent = $0 }
            }
        }
        Text("What should Dropbox keep a copy of?")
            .scaledFont(.system(size: 13, weight: .semibold))
        folderList
        // The "not shared" confirmation holds for a folder ticked later too: its first run sends
        // changes into whatever shares it on Dropbox, which SyncCloud can't see. The parent's own
        // files ask none: they go into Dropbox's parent, which holds the synced folders already.
        if choosingFolders, !added.isEmpty {
            Toggle(added.count == 1 ? "\(added.sorted()[0]) isn’t shared with anyone on Dropbox"
                                    : "These \(added.count) folders aren’t shared with anyone on Dropbox", isOn: $notShared)
            Text("Each folder ticked now starts with a first run of its own.")
                .scaledFont(.system(size: 11)).foregroundStyle(.secondary)
        }
        // What stops Next, said where Next is: a folder outside Dropbox, one inside the other.
        if let why = draft?.problem {
            Text(why).foregroundStyle(OneWaySyncPalette.hold).scaledFont(.system(size: 12))
        }
        Text("Folders with the same name in both are offered. Folders macOS reports as shared, and the ones Dropbox looks after (\(OneWaySyncLister.dropboxManagedNames.filter { $0 != OneWaySyncRemovedStore.folderName }.sorted().joined(separator: ", "))), aren’t; you confirm none is shared on Dropbox before starting.")
            .scaledFont(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    func end(_ side: OneWaySyncSide, url: URL, set: @escaping (URL) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            OneWaySyncSideChip(side: side)
            Text(Self.displayName(url, side: side))
                .fontWeight(.semibold)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(url.path)
            Button("Choose Another…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.directoryURL = url
                panel.message = side == .iCloud ? "Choose the iCloud folder whose changes go to Dropbox"
                                                : "Choose the Dropbox folder to keep as a copy"
                guard panel.runModal() == .OK, let chosen = panel.url else { return }
                set(chosen)
                // Quiet since the sheet opened means quiet where it now points.
                if side == .dropbox { controller.setupOpened(dropboxParent: chosen) }
                Task { await load() }
            }
            .buttonStyle(.link)
            .scaledFont(.system(size: 11))
        }
        .scaledFont(.system(size: 12))
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.primary.opacity(0.12)))
    }

    /// "iCloud Drive ▸ Documents", "Dropbox ▸ Documents ▸ SyncCloud Test".
    static func displayName(_ url: URL, side: OneWaySyncSide) -> String {
        let path = url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let iCloudRoot = home + "/Library/Mobile Documents/com~apple~CloudDocs"
        if path == iCloudRoot { return "iCloud Drive" }
        if path.hasPrefix(iCloudRoot + "/") {
            return "iCloud Drive ▸ " + path.dropFirst(iCloudRoot.count + 1).split(separator: "/").joined(separator: " ▸ ")
        }
        // iCloud's Documents reached through the Mac's own: say it the way the panes do.
        let documents = OneWaySyncDisk.canonicalPath(OneWaySyncSetup.defaultICloudParent())
        let canonical = OneWaySyncDisk.canonicalPath(url)
        if side == .iCloud, canonical == documents || canonical.hasPrefix(documents + "/") {
            return "iCloud Drive ▸ Documents" + canonical.dropFirst(documents.count).split(separator: "/").map { " ▸ " + $0 }.joined()
        }
        if let account = OneWaySyncSetup.accountFolder(containing: url) {
            let rest = canonical.dropFirst(account.path.count).split(separator: "/")
            return ([account.lastPathComponent] + rest.map(String.init)).joined(separator: " ▸ ")
        }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    var folderList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let draft {
                looseRow(draft)
                Divider()
                if draft.choices.isEmpty {
                    Text("Neither folder has folders in it yet.").foregroundStyle(.secondary).padding(8)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(draft.choices.filter(\.isListed)) { choice in
                            folderRow(choice)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 200)
            } else {
                ProgressView().controlSize(.small).padding(8)
            }
        }
        .background(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.primary.opacity(0.12)))
    }

    /// The files directly in the parents, above the folders: one level only, each folder below
    /// keeping its own tick.
    func looseRow(_ draft: OneWaySyncSetupDraft) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Toggle(isOn: Binding(get: { looseTicked }, set: { looseTicked = $0; askCheck(after: .seconds(1)) })) {
                    Text("Files directly in \(parentName)")
                }
                .accessibilityValue(Self.looseCount(draft.looseFiles.count))
                if looseIsNew {
                    Text("New")
                        .scaledFont(.system(size: 10, weight: .semibold))
                        .foregroundStyle(OneWaySyncPalette.source)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().strokeBorder(OneWaySyncPalette.source.opacity(0.6)))
                        .help("These files don’t sync yet")
                        .accessibilityLabel("Not synced yet")
                }
                Spacer()
                Text(Self.looseCount(draft.looseFiles.count))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityHidden(true)
            }
            Text("Only the files at this level; each folder below has its own tick.")
                .scaledFont(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.leading, 20)
        }
        .scaledFont(.system(size: 12))
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    /// Choose Folders on a sync whose parents' own files don't sync yet.
    var looseIsNew: Bool { choosingFolders && !controller.syncsLooseFiles }

    /// "none yet", "1 file", "1,204 files".
    static func looseCount(_ count: Int) -> String {
        count == 0 ? "none yet" : count == 1 ? "1 file" : "\(count.formatted()) files"
    }

    /// iCloud's parent as the sheet names it: "Documents", or "iCloud Drive" for its root.
    var parentName: String {
        Self.displayName(draft?.iCloudParent ?? iCloudParent, side: .iCloud).components(separatedBy: " ▸ ").last ?? "the folder"
    }

    /// What the background read covers, for step 1's line.
    var readingWhat: String {
        let folders = "the \(ticked.count) ticked folder\(ticked.count == 1 ? "" : "s")"
        switch (ticked.isEmpty, looseTicked) {
        case (true, _): return "the files directly in \(parentName)"
        case (false, true): return folders + " and the files directly in \(parentName)"
        case (false, false): return folders
        }
    }

    @ViewBuilder func folderRow(_ choice: OneWaySyncFolderChoice) -> some View {
        HStack {
            Toggle(isOn: Binding(
                get: { ticked.contains(choice.name) },
                set: { on in
                    if on { ticked.insert(choice.name) } else { ticked.remove(choice.name) }
                    askCheck(after: .seconds(1))
                }
            )) {
                Text(choice.name)
            }
            .disabled(!choice.canTick)
            Spacer()
            if choice.canAddToDropbox {
                Text("only in iCloud ·").foregroundStyle(.secondary)
                Button("Add to Dropbox") { createInDropbox(choice.name) }
                    .buttonStyle(.link)
            }
        }
        .scaledFont(.system(size: 12))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    func createInDropbox(_ name: String) {
        let places = OneWaySyncPlaces(iCloudParent: iCloudParent, dropboxParent: dropboxParent,
                                      dropboxAccountFolder: draft?.dropboxAccount ?? dropboxParent, staging: OneWaySyncPlaces.defaultStaging())
        do { try OneWaySyncAnswers.createInDropbox(name, places: places) } catch {
            problem = "\(name) couldn’t be made in Dropbox: \(OneWaySyncRun.describe(error))"
            return
        }
        ticked.insert(name)
        // SyncCloud's own folder, and Dropbox's answer to it, aren't Dropbox bringing changes in.
        controller.setupOpened(dropboxParent: dropboxParent)
        Task { await load() }
    }

    // MARK: Step 2

    @ViewBuilder var dropboxEditsStep: some View {
        Text("If someone edits a copy in Dropbox, on the web or a phone")
            .scaledFont(.system(size: 13, weight: .semibold))
        choice("Ask me which to keep", "The file waits, and you choose in Activity. Everything else keeps syncing.",
               on: whenEdited == .askMe) { whenEdited = .askMe }
        choice("Put iCloud’s back", "Dropbox’s edit is kept in Dropbox ▸ SyncCloud Removed.",
               on: whenEdited == .useICloud) {
            if controller.confirmUseICloudsOnEdit() { whenEdited = .useICloud }
        }
        Text("If someone renames, moves or deletes a copy in Dropbox")
            .scaledFont(.system(size: 13, weight: .semibold))
            .padding(.top, 4)
        choice("Put it back as it is in iCloud", "A second time in a day, it asks you.",
               on: whenDeleted == .matchICloud) { whenDeleted = .matchICloud }
        choice("Ask me", "The file waits, and you choose in Activity.", on: whenDeleted == .askMe) { whenDeleted = .askMe }
        Toggle("Tell me with a notification when something needs me", isOn: $notify)
            .padding(.top, 4)
    }

    func choice(_ title: String, _ detail: String, on: Bool, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(on ? OneWaySyncPalette.source : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    Text(detail).scaledFont(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.control)
                .strokeBorder(on ? OneWaySyncPalette.source : Color.primary.opacity(0.12), lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaledFont(.system(size: 12))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Step 3

    @ViewBuilder var checkStep: some View {
        Text("The first sync will")
            .scaledFont(.system(size: 13, weight: .semibold))
        if let preview {
            let summary = preview.summary
            let waits = preview.plan.waits.filter { $0.reason.needsYou }
            HStack(spacing: 8) {
                number(summary.copies, "copy to Dropbox")
                number(summary.replaces, "replace with iCloud’s newer version", show: "replace")
                number(waits.count, waits.count == 1 ? "waits for you to choose" : "wait for you to choose", show: "waits", waits: true)
            }
            if summary.moves + summary.same + summary.dropboxOnly > 0 {
                Text([summary.moves > 0 ? "rename \(summary.moves.formatted()) in Dropbox to match" : nil,
                      summary.same > 0 ? "\(summary.same.formatted()) already the same" : nil,
                      summary.dropboxOnly > 0 ? "\(summary.dropboxOnly.formatted()) only in Dropbox, left alone" : nil]
                        .compactMap { $0 }.joined(separator: " · ").capitalizedFirst)
                    .scaledFont(.system(size: 12))
            }
            if showing == "replace" {
                pathList(preview.plan.steps.compactMap { step in
                    if case .replace(let path, _, _, _) = step.action { return path }
                    return nil
                })
            }
            if showing == "waits" { pathList(waits.map { OneWaySyncWords.subject($0.subject) }) }
            Text(costLine(preview))
                .scaledFont(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if check?.isAgain == true {
                Text("Checked again just now; files already read weren’t read again.")
                    .scaledFont(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        } else if check?.isReading == false {
            Text("These folders couldn’t be checked.").foregroundStyle(OneWaySyncPalette.hold)
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(check?.progress.map(OneWaySyncWords.looking) ?? "Reading both folders…")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if controller.setupCanCheckInBackground, !replacing {
                Text("You can close this with Check in Background: SyncCloud keeps checking, and says when it’s ready to review.")
                    .scaledFont(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if controller.dropboxChangedSinceSetupOpened {
            Text("Dropbox changed something after the check. Check again so the first sync starts from what’s there now; files already read aren’t read again.")
                .scaledFont(.system(size: 11))
                .foregroundStyle(OneWaySyncPalette.hold)
                .fixedSize(horizontal: false, vertical: true)
        }
        if looseTicked, let draft {
            Text(draft.looseFiles.isEmpty ? "Includes the files directly in \(parentName), none yet"
                 : "Includes \(Self.looseCount(draft.looseFiles.count)) directly in \(parentName)")
                .scaledFont(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        Toggle(Self.notSharedAtStart(folders: ticked.count, loose: looseTicked,
                                     dropboxParent: Self.displayName(dropboxParent, side: .dropbox)), isOn: $notShared)
            .padding(.top, 4)
        Text("SyncCloud can’t see Dropbox’s sharing; a shared folder would send your changes to everyone in it.")
            .scaledFont(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if preview != nil, let gate = startRefusal, gate != notSharedRefusal,
           !controller.dropboxChangedSinceSetupOpened {
            Text(gate).scaledFont(.system(size: 11)).foregroundStyle(OneWaySyncPalette.hold)
        }
    }

    /// Why Start waits for the confirmation, in its words: what is ticked.
    var notSharedRefusal: String {
        ticked.isEmpty && looseTicked ? "Confirm \(Self.displayName(dropboxParent, side: .dropbox)) isn’t shared on Dropbox"
            : "Confirm these folders aren’t shared on Dropbox"
    }

    /// Step 3's confirmation: the folders, and Dropbox's parent itself when its own files sync.
    static func notSharedAtStart(folders: Int, loose: Bool, dropboxParent: String) -> String {
        switch (folders, loose) {
        case (0, true): return "\(dropboxParent) isn’t shared with anyone on Dropbox"
        case (_, true): return "\(dropboxParent) and these folders aren’t shared with anyone on Dropbox"
        default: return "These folders aren’t shared with anyone on Dropbox"
        }
    }

    func number(_ value: Int, _ label: String, show: String? = nil, waits: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").scaledFont(.system(size: 20, weight: .semibold)).monospacedDigit()
            Text(label).scaledFont(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let show, value > 0 {
                Button(showing == show ? "Hide" : "Show") { showing = showing == show ? nil : show }
                    .buttonStyle(.link)
                    .scaledFont(.system(size: 11))
                    .accessibilityLabel("\(showing == show ? "Hide" : "Show") the files that \(label)")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Radius.control)
            .fill(waits && value > 0 ? OneWaySyncPalette.hold.opacity(0.12) : Color.primary.opacity(0.04)))
    }

    func pathList(_ paths: [String]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(paths, id: \.self) { Text($0).scaledFont(.system(size: 11, design: .monospaced)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 90)
    }

    func costLine(_ look: OneWaySyncLook) -> String {
        let summary = look.summary
        var parts: [String] = []
        parts.append(summary.downloadBytes > 0
                     ? "Downloads \(OneWaySyncWords.bytes(summary.downloadBytes)) from iCloud to copy and compare"
                     : "Nothing to download from iCloud")
        parts.append("Dropbox keeps a full copy on this Mac: \(OneWaySyncWords.bytes(summary.syncedBytes))")
        if let free = freeSpace {
            parts.append("\(OneWaySyncWords.bytes(max(0, free - summary.copyBytes - summary.replaceBytes - summary.downloadBytes))) free after")
        }
        if summary.replaces > 0 {
            parts.append("Dropbox’s \(summary.replaces) replaced version\(summary.replaces == 1 ? "" : "s") kept in SyncCloud Removed")
        }
        return parts.joined(separator: " · ")
    }

    func start() {
        guard let draft else { return }
        starting = true
        problem = nil
        Task {
            if let failure = await controller.startFirstRun(draft, folders: Array(ticked), looseFiles: looseTicked, settings: settings,
                                                            notify: notify) {
                problem = failure
                starting = false
            } else {
                dismiss()
            }
        }
    }

    /// Folders ticked in Choose Folders that don't sync yet.
    var added: Set<String> { Self.added(ticked: ticked, synced: (controller.record?.syncedFolders ?? []).map(\.iCloudPath)) }

    /// The ticked folders that don't sync yet, by Dropbox's names (case folded): each needs the
    /// "not shared on Dropbox" confirmation before Save.
    static func added(ticked: Set<String>, synced: [String]) -> Set<String> {
        let key = OneWaySyncSide.dropbox.nameKey
        let syncedKeys = Set(synced.map(key))
        return Set(ticked.filter { !syncedKeys.contains(key($0)) })
    }

    /// Why Save in Choose Folders waits, or nil.
    static func saveRefusal(added: Set<String>, notShared: Bool) -> String? {
        added.isEmpty || notShared ? nil : "Confirm the folders ticked now aren’t shared on Dropbox"
    }

    func saveFolders() {
        guard let draft else { return }
        if let failure = controller.chooseFolders(Array(ticked), looseFiles: looseTicked, draft: draft) {
            problem = failure
        } else {
            dismiss()
            controller.syncNow()
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - The sync at a glance

/// The sync's overview: its pair, how it stands, what needs you, and its controls. Opened from
/// the differences bar's pill and Compare's sidebar.
struct OneWaySyncOverviewSheet: View {
    @ObservedObject var controller: OneWaySyncController
    @ObservedObject var center: ActivityCenter = .shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        OneWaySyncSheetFrame(title: "One-Way Sync", width: 560) {
            VStack(alignment: .leading, spacing: 12) {
                if let record = controller.record {
                    HStack(alignment: .top, spacing: 10) {
                        side(.iCloud, record.iCloudParent.path)
                        Image(systemName: "arrow.right").foregroundStyle(OneWaySyncPalette.source)
                        side(.dropbox, record.dropboxParent.path)
                    }
                    // OW9: the folders as a count, named in its tooltip, with Choose… beside it.
                    let names = record.syncedFolders.map(\.iCloudPath).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                    HStack(spacing: 6) {
                        let loose = record.looseFiles.map { _ in "the files directly in \(OneWaySyncRows.parentName(record))" }
                        let all = names + (loose.map { [$0] } ?? [])
                        Text(Self.foldersLine(names, looseIn: record.looseFiles == nil ? nil : OneWaySyncRows.parentName(record)))
                            .foregroundStyle(.secondary)
                            .help(all.joined(separator: ", "))
                            .accessibilityLabel("Synced: \(all.joined(separator: ", "))")
                        Button("Choose…") { controller.open(.chooseFolders, from: .main) }
                            .buttonStyle(.link)
                            .disabled(controller.isRunning || !controller.isSetUp)
                            .help("Choose which folders sync")
                            .accessibilityLabel("Choose Folders")
                    }
                }
                statusCard
                if !center.oneWaySync.rows.isEmpty {
                    ScrollView { OneWaySyncNowRows(center: center, controller: controller, host: .main) }
                        .frame(maxHeight: 280)
                        .background(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.primary.opacity(0.12)))
                } else if controller.isSetUp {
                    Text("Nothing needs you.").foregroundStyle(.secondary)
                }
            }
            .scaledFont(.system(size: 12))
        } leading: {
            // OW9: the ways out of the sheet as links, so its buttons are only what acts on the sync.
            HStack(spacing: 14) {
                Button("History") { dismiss(); controller.onOpenHistory() }
                    .help("This sync in Activity’s Events, with Reverse in iCloud…")
                Button("Activity") { dismiss(); controller.onOpenActivity() }
                    .help("Open Activity on Events")
                Button("Settings") { dismiss(); controller.onOpenSettings() }
                    .help("One-way sync’s settings")
            }
            .buttonStyle(.link)
        } actions: {
            if controller.isSetUp, !controller.isPaused {
                Button("Pause Syncing") { controller.pause() }
                    .help("Sync Now and the answers to its rows wait until you resume; nothing else changes")
            }
            // One prominent button: Sync Now's, while changes wait.
            if Self.changesWait(controller.ladder), !controller.isRunning, !controller.isPaused {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .accentedProminent()
            }
        }
    }

    /// How the sync stands, its one action, and how syncs run; while a pass runs, how far it is,
    /// with a bar (OW9).
    var statusCard: some View {
        let progress = controller.isRunning ? controller.passProgress.flatMap(Self.progressWords) : nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if controller.activity != nil, progress == nil { ProgressView().controlSize(.small) }
                // The ladder's first rung, as the pill says it; what a running sync does beside it.
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(progress?.title ?? controller.ladder?.title() ?? "Not set up").fontWeight(.semibold)
                        if controller.isSetUp { manualTag }
                    }
                    if progress == nil, let activity = controller.activity, controller.ladder != .syncing(activity) {
                        Text(activity).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if controller.isRunning {
                    Button("Stop") { controller.cancel() }
                } else if controller.isPaused {
                    Button("Resume…") { Task { await controller.confirmResume() } }
                } else if Self.changesWait(controller.ladder) {
                    Button("Sync Now") { controller.syncNow() }
                        .accentedProminent()
                        .disabled(controller.syncNowRefusal != nil)
                        .help(controller.syncNowRefusal ?? Self.syncNowHelp)
                } else {
                    syncNow
                }
            }
            if let progress {
                ProgressView(value: progress.fraction)
                    .progressViewStyle(.linear)
                    .accessibilityLabel(progress.title)
                if let detail = progress.detail {
                    Text(detail).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if controller.isSetUp {
                Text(Self.howSyncsRun(controller.ladder, paused: controller.isPaused))
                    .scaledFont(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.primary.opacity(0.12)))
    }

    /// The synced folders as the header says them: up to three by name, more as a count; then
    /// the parent's own files when they sync too.
    static func foldersLine(_ names: [String], looseIn parent: String? = nil) -> String {
        let folders: String
        switch names.count {
        case 0: return parent.map { "The files directly in \($0)" } ?? "No folders"
        case 1...3: folders = names.joined(separator: ", ")
        default: folders = "\(names.count.formatted()) folders"
        }
        // "Legal and the files…", "4 folders and the files…"; "Legal, Work, and the files…".
        let joiner = (2...3).contains(names.count) ? ", and" : " and"
        return parent.map { folders + joiner + " the files directly in \($0)" } ?? folders
    }

    /// A running pass in the status card's words: "Comparing contents: 4,200 of 15,300 files" over
    /// its bar and "1.2 GB of 9.1 GB read", then "Syncing 12 of 40 changes". Nil until there is a
    /// count to show: listing the folders has none. The look counts only the files whose contents
    /// it reads (nearly all on a first run, a handful on most), so the title says contents: a bare
    /// "3 of 3 files" would read as the whole sync.
    static func progressWords(_ progress: OneWaySyncPassProgress) -> (title: String, fraction: Double, detail: String?)? {
        switch progress {
        case .comparing(let look):
            guard look.phase == .comparing, look.files > 0 else { return nil }
            let detail = look.bytes > 0 ? "\(OneWaySyncWords.bytes(look.bytesDone)) of \(OneWaySyncWords.bytes(look.bytes)) read" : nil
            return ("Comparing contents: \(look.filesDone.formatted()) of \(look.files.formatted()) \(look.files == 1 ? "file" : "files")",
                    min(1, Double(look.filesDone) / Double(look.files)), detail)
        case .syncing(let done, let of):
            guard of > 0 else { return nil }
            return ("Syncing \(done.formatted()) of \(of.formatted()) \(of == 1 ? "change" : "changes")",
                    min(1, Double(done) / Double(of)), nil)
        }
    }

    var syncNow: some View {
        Button("Sync Now") { controller.syncNow() }
            .disabled(controller.syncNowRefusal != nil)
            .help(controller.syncNowRefusal ?? Self.syncNowHelp)
    }

    static let syncNowHelp = "Copy what changed in iCloud to Dropbox now"

    /// Syncs run only on Sync Now, said where the sync's state is.
    var manualTag: some View {
        Text("Manual")
            .scaledFont(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
            .help("Syncs run only when you press Sync Now")
            .accessibilityLabel("Syncs run only when you press Sync Now")
    }

    /// Changes are known to wait, or may: Sync Now is the thing to press.
    static func changesWait(_ ladder: OneWaySyncLadder?) -> Bool {
        switch ladder {
        case .changes?, .changesMayBeWaiting?, .notYetSynced?: return true
        default: return false
        }
    }

    /// How syncs run, under the state: nothing runs on its own.
    static func howSyncsRun(_ ladder: OneWaySyncLadder?, paused: Bool) -> String {
        if paused { return "Paused: Sync Now waits until you resume. Nothing syncs on its own either way." }
        if changesWait(ladder) { return "They go to Dropbox when you press Sync Now; nothing syncs on its own." }
        return "Syncs run when you press Sync Now. Until then SyncCloud watches iCloud and shows what’s waiting here, and in Compare beside its Dropbox copy."
    }

    func side(_ side: OneWaySyncSide, _ path: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            OneWaySyncSideChip(side: side)
            Text(OneWaySyncSetupSheet.displayName(URL(fileURLWithPath: path), side: side))
                .lineLimit(2).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Review removals

/// *Review…* for the removal limit: each removal and replacement waiting, ticked to go ahead.
struct OneWaySyncReviewSheet: View {
    @ObservedObject var controller: OneWaySyncController
    let folder: String?
    @Environment(\.dismiss) private var dismiss
    @State private var look: OneWaySyncLook?
    @State private var pending: [OneWaySyncPendingRemoval] = []
    @State private var ticked: Set<UInt64> = []
    @State private var problem: String?

    /// "Legal: 31 removals", "Legal: 1 replacement", "Legal: 3 removals and replacements".
    static func title(folder: String?, pending: [OneWaySyncPendingRemoval], loaded: Bool) -> String {
        let prefix = folder.map { "\($0): " } ?? ""
        guard loaded else { return prefix + "Review" }
        let replacements = pending.filter { $0.kind == .replaced }.count
        let what = replacements == 0 ? (pending.count == 1 ? "removal" : "removals")
            : replacements == pending.count ? (pending.count == 1 ? "replacement" : "replacements") : "removals and replacements"
        return prefix + "\(pending.count.formatted()) \(what)"
    }

    var body: some View {
        OneWaySyncSheetFrame(title: Self.title(folder: folder.map { $0 == OneWaySyncLister.looseFilesName
                                                                     ? "Files directly in \(controller.record.map(OneWaySyncRows.parentName) ?? "Documents")" : $0 },
                                               pending: pending, loaded: look != nil), width: 560) {
            VStack(alignment: .leading, spacing: 10) {
                if look == nil {
                    ProgressView().controlSize(.small)
                } else if pending.isEmpty {
                    Text("Nothing waits on the removal limit now.").foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(pending) { item in
                                HStack {
                                    Toggle(isOn: Binding(get: { ticked.contains(item.record) },
                                                         set: { if $0 { ticked.insert(item.record) } else { ticked.remove(item.record) } })) {
                                        Text(item.iCloudPath).scaledFont(.system(size: 11, design: .monospaced))
                                            .lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(describe(item.kind)).foregroundStyle(.secondary).scaledFont(.system(size: 11))
                                }
                                .padding(.vertical, 3)
                                Divider()
                            }
                        }
                    }
                    .frame(maxHeight: 280)
                }
                Text("Ticked files go ahead; Dropbox’s copies go to SyncCloud Removed. Unticked removals stay in Dropbox as Dropbox-only files; unticked replacements keep Dropbox’s version and are listed as files you stopped syncing. What you confirm here doesn’t count toward the limit.")
                    .scaledFont(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem { Text(problem).foregroundStyle(OneWaySyncPalette.hold).scaledFont(.system(size: 12)) }
            }
        } actions: {
            Button("Later") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Keep All in Dropbox") {
                guard let look else { return dismiss() }
                apply(controller.applyReview(go: [], keep: pending, look: look))
            }
            .disabled(pending.isEmpty || controller.isRunning || controller.isAnswering || controller.answerRefusal(for: .review) != nil)
            .help(controller.answerRefusal(for: .review) ?? "")
            Button("Apply \(ticked.count)") {
                guard let look else { return dismiss() }
                apply(controller.applyReview(go: pending.filter { ticked.contains($0.record) },
                                             keep: pending.filter { !ticked.contains($0.record) }, look: look))
            }
            .keyboardShortcut(.defaultAction)
                .accentedProminent()
            .disabled(pending.isEmpty || controller.isRunning || controller.isAnswering || controller.answerRefusal(for: .review) != nil)
            .help(controller.answerRefusal(for: .review) ?? "")
        }
        .task {
            look = await controller.freshLook()
            if let look { pending = OneWaySyncAnswers.pendingRemovals(in: look, folder: folder) }
            ticked = Set(pending.map(\.record))
        }
    }

    /// Closes on an answer that went through; one that didn't stays open saying why.
    func apply(_ failure: String?) {
        if let failure { problem = failure } else { dismiss() }
    }

    func describe(_ kind: OneWaySyncPendingRemoval.Kind) -> String {
        switch kind {
        case .deleted: return "deleted"
        case .movedOut(let to):
            // Up to the parent itself: name the parent, not the file.
            return "moved to \(OneWaySyncPath.isLoose(to) ? controller.record.map(OneWaySyncRows.parentName) ?? "Documents" : OneWaySyncPath.top(to))"
        case .replaced: return "edited · replace"
        }
    }
}

// MARK: - Choose a Version

/// *Choose a Version…*: iCloud's and Dropbox's, side by side, and which to keep.
struct OneWaySyncVersionSheet: View {
    @ObservedObject var controller: OneWaySyncController
    let subject: OneWaySyncWait.Subject
    @Environment(\.dismiss) private var dismiss
    @State private var versions: OneWaySyncVersions?
    @State private var loaded = false
    @State private var working = false
    @State private var problem: String?
    @State private var previewing: URL?

    var body: some View {
        OneWaySyncSheetFrame(title: OneWaySyncPath.name(OneWaySyncWords.subject(subject)), width: 520) {
            VStack(alignment: .leading, spacing: 10) {
                if let versions {
                    version(.iCloud, versions.iCloud)
                    version(.dropbox, versions.dropbox)
                } else if loaded {
                    Text("This file no longer waits.").foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text("Use iCloud’s moves Dropbox’s edit to SyncCloud Removed. Copy Dropbox’s into iCloud keeps iCloud’s current version in SyncCloud Removed; it is offered only when iCloud’s file is downloaded and current.")
                    .scaledFont(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem { Text(problem).foregroundStyle(OneWaySyncPalette.hold).scaledFont(.system(size: 12)) }
            }
        } actions: {
            Button("Later") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Quick Look Both") { previewing = urls.first }
                .disabled(urls.isEmpty)
            Button("Copy Dropbox’s into iCloud") { act { await controller.copyDropboxsIntoICloud($0) } }
                .disabled(versions?.canCopyDropboxsIntoICloud != true || working || controller.isRunning || controller.isAnswering
                          || controller.answerRefusal(for: .chooseAVersion) != nil)
                .help(controller.answerRefusal(for: .chooseAVersion) ?? "")
            Button("Use iCloud’s") { act { await controller.useICloudsVersion($0) } }
                .keyboardShortcut(.defaultAction)
                .accentedProminent()
                .disabled(versions?.dropbox == nil || working || controller.isRunning || controller.isAnswering
                          || controller.answerRefusal(for: .chooseAVersion) != nil)
                .help(controller.answerRefusal(for: .chooseAVersion) ?? "")
        }
        .quickLookPreview($previewing, in: urls)
        .task {
            if let look = await controller.freshLook() { versions = OneWaySyncAnswers.versions(for: subject, in: look) }
            loaded = true
        }
    }

    var urls: [URL] {
        guard let versions, let record = controller.record else { return [] }
        let places = controller.places(for: record)
        var urls: [URL] = []
        if let i = versions.iCloud, i.isDownloaded { urls.append(places.iCloudParent.appendingPathComponent(i.path)) }
        if let d = versions.dropbox { urls.append(places.dropboxParent.appendingPathComponent(d.path)) }
        return urls
    }

    func act(_ work: @escaping (OneWaySyncVersions) async -> String?) {
        guard let versions else { return }
        working = true
        Task {
            if let failure = await work(versions) {
                problem = failure
                working = false
            } else {
                dismiss()
            }
        }
    }

    func version(_ side: OneWaySyncSide, _ item: OneWaySyncItem?) -> some View {
        HStack(spacing: 10) {
            OneWaySyncSideChip(side: side, label: side == .iCloud ? "iCloud" : "Dropbox")
            if let item {
                Text("Modified \(OneWaySyncWords.when(item.modified, now: Date(), saysToday: true))")
                Spacer()
                Text(OneWaySyncWords.bytes(item.size)).foregroundStyle(.secondary).monospacedDigit()
                if !item.isDownloaded { Text("not downloaded").foregroundStyle(.secondary) }
            } else {
                Text(side == .iCloud ? "Deleted in iCloud" : "Not in Dropbox").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .scaledFont(.system(size: 12))
        .padding(8)
        .background(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.primary.opacity(0.12)))
    }
}

// MARK: - Rename iCloud's

struct OneWaySyncRenameSheet: View {
    @ObservedObject var controller: OneWaySyncController
    let subject: OneWaySyncWait.Subject
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var versions: OneWaySyncVersions?
    @State private var problem: String?

    var body: some View {
        OneWaySyncSheetFrame(title: "Rename iCloud’s \(OneWaySyncPath.name(OneWaySyncWords.subject(subject)))", width: 440) {
            VStack(alignment: .leading, spacing: 8) {
                Text("A file only in Dropbox has this name with other contents. Give iCloud’s file another name and the sync copies it under that one; the Dropbox file is left alone.")
                    .scaledFont(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                TextField("New name", text: $name)
                if let problem { Text(problem).foregroundStyle(OneWaySyncPalette.hold).scaledFont(.system(size: 12)) }
            }
        } actions: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Rename") {
                guard let versions else { return }
                Task {
                    if let failure = await controller.renameICloud(versions, to: name) { problem = failure } else { dismiss() }
                }
            }
            .keyboardShortcut(.defaultAction)
                .accentedProminent()
            .disabled(versions == nil || name.isEmpty || name == OneWaySyncPath.name(versions?.iCloudPath ?? "")
                      || controller.isRunning || controller.isAnswering || controller.answerRefusal(for: .renameIClouds) != nil)
            .help(controller.answerRefusal(for: .renameIClouds) ?? "")
        }
        .task {
            if let look = await controller.freshLook() { versions = OneWaySyncAnswers.versions(for: subject, in: look) }
            name = OneWaySyncPath.name(versions?.iCloudPath ?? "")
        }
    }
}

// MARK: - Reverse in iCloud

/// *Reverse in iCloud · sync of 10:14*: the changes of one sync that can be undone in iCloud,
/// using Dropbox's copies.
struct OneWaySyncReverseSheet: View {
    @ObservedObject var controller: OneWaySyncController
    let entryID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var entry: OneWaySyncHistoryEntry?
    @State private var reversals: [OneWaySyncReversal] = []
    @State private var ticked: Set<Int> = []
    @State private var loaded = false
    @State private var failures: [String] = []

    var title: String {
        guard let entry else { return "Reverse in iCloud" }
        return "Reverse in iCloud · sync of " + OneWaySyncWords.when(Date(timeIntervalSince1970: TimeInterval(entry.startedAt)), now: Date())
    }

    var body: some View {
        OneWaySyncSheetFrame(title: title, width: 560) {
            VStack(alignment: .leading, spacing: 10) {
                if !loaded {
                    ProgressView().controlSize(.small)
                } else {
                    if !reversals.contains(where: { $0.unavailable == nil }) {
                        Text(reversals.isEmpty ? "Nothing in this sync can be reversed now: each item has to be unchanged on both sides since, and downloaded in iCloud."
                                               : "Nothing in this sync can be reversed now; each item says why.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !reversals.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(reversals) { reversal in
                                    row(reversal)
                                        .padding(.vertical, 3)
                                    Divider()
                                }
                            }
                        }
                        .frame(maxHeight: 260)
                    }
                }
                Text("Changes are reversed in iCloud using Dropbox’s copies: deleted files come back, renames and moves are undone, a file moved in goes back to the folder it came from (the sync then moves Dropbox’s copy to SyncCloud Removed), an edit returns to the version this sync replaced while SyncCloud Removed still holds it. iCloud’s current version is kept there first for items whose contents change. A name now taken keeps both. The sync then carries on as usual.")
                    .scaledFont(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(failures, id: \.self) { Text($0).foregroundStyle(OneWaySyncPalette.hold).scaledFont(.system(size: 11)) }
            }
        } actions: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Reverse \(ticked.count) in iCloud") {
                let chosen = reversals.filter { ticked.contains($0.step) && $0.unavailable == nil }
                Task {
                    failures = await controller.reverse(chosen)
                    if failures.isEmpty { dismiss() }
                }
            }
            .keyboardShortcut(.defaultAction)
                .accentedProminent()
            .disabled(ticked.isEmpty || controller.isRunning || controller.isAnswering)
        }
        .task {
            entry = controller.store?.history.entry(entryID)
            if let entry, controller.reversible(entry), let look = await controller.freshLook() {
                let removed = await controller.removedItems()
                reversals = OneWaySyncAnswers.reversals(of: entry, look: look, removed: removed)
            }
            loaded = true
        }
    }

    /// One change: its tick and what reversing does, or, when it can't be now (a file moved in
    /// whose folder is gone, say), no tick and why.
    @ViewBuilder func row(_ reversal: OneWaySyncReversal) -> some View {
        HStack {
            if let why = reversal.unavailable {
                Text(reversal.item).scaledFont(.system(size: 11, design: .monospaced)).lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                Text("\(reversal.summary): can’t, \(why)").foregroundStyle(.secondary).scaledFont(.system(size: 11))
                    .lineLimit(2).multilineTextAlignment(.trailing)
            } else {
                Toggle(isOn: Binding(get: { ticked.contains(reversal.step) },
                                     set: { if $0 { ticked.insert(reversal.step) } else { ticked.remove(reversal.step) } })) {
                    Text(reversal.item).scaledFont(.system(size: 11, design: .monospaced)).lineLimit(1)
                }
                Spacer()
                Text(reversal.summary).foregroundStyle(.secondary).scaledFont(.system(size: 11))
            }
        }
    }
}

// MARK: - Choose Items to Empty

/// *Choose Items to Empty…*: SyncCloud Removed by age or size; the chosen go to Dropbox's own
/// deleted files.
struct OneWaySyncEmptySheet: View {
    @ObservedObject var controller: OneWaySyncController
    @Environment(\.dismiss) private var dismiss
    @State private var items: [OneWaySyncRemovedItem] = []
    @State private var ticked: Set<String> = []
    @State private var bySize = false
    @State private var loaded = false
    /// What the last Empty or Restore couldn't do, said here rather than only in the log.
    @State private var problem: String?

    static func title(count: Int, bytes: Int64, loaded: Bool) -> String {
        guard loaded else { return "SyncCloud Removed" }
        return "SyncCloud Removed · " + (count == 1 ? "1 item" : "\(count.formatted()) items") + " · " + OneWaySyncWords.bytes(bytes)
    }

    var body: some View {
        OneWaySyncSheetFrame(title: Self.title(count: items.count, bytes: items.reduce(0) { $0 + $1.size }, loaded: loaded), width: 640) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Order", selection: $bySize) {
                    Text("Oldest first").tag(false)
                    Text("Largest first").tag(true)
                }
                .fixedSize()
                if !loaded { ProgressView().controlSize(.small) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(OneWaySyncRemovedStore.ordered(items, bySize ? .largestFirst : .oldestFirst), id: \.path) { item in
                            HStack {
                                Toggle(isOn: Binding(get: { ticked.contains(item.path) },
                                                     set: { if $0 { ticked.insert(item.path) } else { ticked.remove(item.path) } })) {
                                    Text(item.origin.dropboxPath)
                                        .scaledFont(.system(size: 11, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Text(Date(timeIntervalSince1970: TimeInterval(item.origin.removedAt)).formatted(date: .abbreviated, time: .omitted))
                                    .foregroundStyle(.secondary)
                                Text(OneWaySyncWords.bytes(item.size)).foregroundStyle(.secondary).monospacedDigit().frame(width: 70, alignment: .trailing)
                                if item.origin.iCloudPath != nil {
                                    Button("Restore to iCloud") { Task { await restore(item) } }
                                        .controlSize(.small)
                                        .disabled(controller.isRunning || controller.isAnswering)
                                        .help("Copies it back into iCloud where it came from, keeping both if the name is taken; the sync then carries it to Dropbox")
                                }
                            }
                            .scaledFont(.system(size: 11))
                            .padding(.vertical, 2)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 300)
                if let problem {
                    Text(problem).scaledFont(.system(size: 11)).foregroundStyle(OneWaySyncPalette.hold)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Emptied items go to Dropbox’s own deleted files, which keeps them for as long as your Dropbox plan does. Nothing goes to this Mac’s Trash.")
                    .scaledFont(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Empty \(ticked.count)") {
                let chosen = items.filter { ticked.contains($0.path) }
                Task {
                    let left = await controller.empty(chosen)
                    guard left > 0 else { return dismiss() }
                    // Some had changed since the list was read: they stay, and the list reads again.
                    problem = left == 1 ? "1 item had changed since this list was read, so it was left."
                                        : "\(left) items had changed since this list was read, so they were left."
                    ticked = []
                    items = await controller.removedItems()
                }
            }
            .disabled(ticked.isEmpty || controller.isRunning || controller.isAnswering)
        }
        .task {
            items = await controller.removedItems()
            loaded = true
        }
    }

    func restore(_ item: OneWaySyncRemovedItem) async {
        if let failure = await controller.restoreToICloud(item) {
            problem = "\(OneWaySyncPath.name(item.origin.dropboxPath)) couldn’t be restored: \(failure)"
        } else {
            problem = nil
        }
    }
}

// MARK: - After a takeover

/// Files only in Dropbox after taking the sync over: removals that may have waited on the other
/// Mac, each ticked to go to SyncCloud Removed or kept in Dropbox.
struct OneWaySyncTakeoverSheet: View {
    @ObservedObject var controller: OneWaySyncController
    @Environment(\.dismiss) private var dismiss
    @State private var look: OneWaySyncLook?
    @State private var ticked: Set<String> = []
    @State private var problem: String?

    var body: some View {
        let paths = look?.plan.dropboxOnly ?? []
        OneWaySyncSheetFrame(title: look == nil ? "Only in Dropbox" : "\(paths.count.formatted()) only in Dropbox", width: 600) {
            VStack(alignment: .leading, spacing: 10) {
                if look == nil {
                    ProgressView().controlSize(.small)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(paths, id: \.self) { path in
                                Toggle(isOn: Binding(get: { ticked.contains(path) },
                                                     set: { if $0 { ticked.insert(path) } else { ticked.remove(path) } })) {
                                    Text(path).scaledFont(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                }
                                .padding(.vertical, 2)
                                Divider()
                            }
                        }
                    }
                    .frame(maxHeight: 300)
                }
                Text("This Mac took the sync over, and can’t see what waited on the other Mac. Ticked files go to Dropbox ▸ SyncCloud Removed, "
                     + "as files deleted in iCloud. Unticked ones stay in Dropbox as files only there, left alone.")
                    .scaledFont(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let problem {
                    Text(problem).scaledFont(.system(size: 11)).foregroundStyle(OneWaySyncPalette.hold).fixedSize(horizontal: false, vertical: true)
                }
            }
        } actions: {
            Button("Later") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Keep All in Dropbox") { answer([]) }
                .disabled(look == nil || controller.isRunning || controller.isAnswering)
            // Nothing ticked to start with, and no default button: files kept only in Dropbox on
            // purpose are in this list too, and moving them is an answer, never a default.
            Button("Move \(ticked.count) to SyncCloud Removed") { answer(Array(ticked).sorted()) }
                .disabled(ticked.isEmpty || look == nil || controller.isRunning || controller.isAnswering)
        }
        .task {
            look = await controller.freshLook()
        }
    }

    func answer(_ remove: [String]) {
        guard let look else { return }
        Task {
            if let failure = await controller.answerTakeover(remove: remove, look: look) { problem = failure } else { dismiss() }
        }
    }
}

// MARK: - Files you stopped syncing

struct OneWaySyncStoppedFilesSheet: View {
    @ObservedObject var controller: OneWaySyncController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        OneWaySyncSheetFrame(title: "Files You Stopped Syncing", width: 520) {
            VStack(alignment: .leading, spacing: 0) {
                if controller.exclusions.files.isEmpty {
                    Text("None.").foregroundStyle(.secondary)
                }
                // Scrolls past a few hundred points: Keep All in Dropbox on a long Review can add dozens.
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(controller.exclusions.files, id: \.self) { exclusion in
                            HStack {
                                Text(exclusion.iCloudPath).scaledFont(.system(size: 11, design: .monospaced))
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("Show") { controller.reveal(exclusion) }
                                    .accessibilityLabel("Show \(OneWaySyncPath.name(exclusion.iCloudPath)) in iCloud and Dropbox")
                                Button("Sync Again…") { controller.syncAgain(exclusion) }
                                    .disabled(controller.syncNowRefusal != nil)
                            }
                            .controlSize(.small)
                            .padding(.vertical, 3)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 320)
                Text("Each stays as it is in Dropbox. Sync Again compares the two: the same contents are recorded as synced; others wait for you.")
                    .scaledFont(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 8).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                .accentedProminent()
        }
    }
}

// MARK: - A folder's file rows, folded

struct OneWaySyncGroupSheet: View {
    @ObservedObject var controller: OneWaySyncController
    @ObservedObject var center: ActivityCenter = .shared
    let folder: String
    @Environment(\.dismiss) private var dismiss

    var group: OneWaySyncNoticeRow? { center.oneWaySync.needsYou.first { $0.id == "group:" + folder } }
    var members: [OneWaySyncNotice] { group?.members ?? [] }

    var body: some View {
        // The group's own title says where: "Legal: 4 files…", "Directly in Documents: 4 files…".
        OneWaySyncSheetFrame(title: group?.title ?? "\(folder): \(members.count) files wait for you", width: 600) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(members) { notice in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(notice.title).scaledFont(.system(size: 12, weight: .semibold))
                            HStack(spacing: 6) {
                                ForEach(notice.buttons, id: \.self) { button in
                                    Button(button.title) {
                                        // The answer's own sheet takes this one's place; one that
                                        // opens none leaves this open for the next file.
                                        controller.perform(button, row: OneWaySyncNoticeRow(notice), from: controller.sheetHost)
                                    }
                                    .disabled(controller.answerRefusal(for: button) != nil)
                                    .help(controller.answerRefusal(for: button) ?? "")
                                }
                            }
                            .controlSize(.small)
                        }
                        .padding(.vertical, 5)
                        Divider()
                    }
                }
            }
            .frame(maxHeight: 360)
        } actions: {
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                .accentedProminent()
        }
    }
}
