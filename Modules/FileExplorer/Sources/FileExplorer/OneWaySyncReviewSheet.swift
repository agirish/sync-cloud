import Design
import SwiftUI
import Sync

/// What *Review…* lists and says, apart from the drawing so it is tested without a window.
struct OneWaySyncReviewList: Equatable {
    /// The files waiting, under the folder they are in, at most three folders down.
    struct Group: Equatable, Identifiable {
        var folder: String
        var items: [OneWaySyncPendingRemoval]
        var id: String { folder }

        /// "People", with "Work › Acme" beside it.
        var name: String { OneWaySyncPath.name(folder) }
        var above: String { folder.split(separator: "/").dropLast().joined(separator: " › ") }

        /// A file's path below the folder its group names.
        func shown(_ item: OneWaySyncPendingRemoval) -> String {
            folder.isEmpty ? item.iCloudPath : String(item.iCloudPath.dropFirst(folder.count + 1))
        }
    }

    static let groupDepth = 3

    private(set) var items: [OneWaySyncPendingRemoval] = []
    private(set) var groups: [Group] = []
    /// What he unticked, kept through the check that runs behind the list.
    private(set) var unticked: Set<UInt64> = []
    /// Listed from the last look or the record, before the one that runs behind it: not what waits
    /// for certain, so nothing can be answered yet.
    private(set) var isProvisional = true
    /// How many files that look added.
    private(set) var found = 0

    /// What the sheet opens with: the last look's list, without files the record has dropped
    /// since, or with no look yet (after a relaunch) the deletions the record knows are due.
    init(look: OneWaySyncLook?, record: OneWaySyncRecord?, folder: String?, now: Date) {
        guard let record else { return }
        if let look {
            let recorded = Set(record.files.map(\.key))
            set(OneWaySyncAnswers.pendingRemovals(in: look, folder: folder).filter { recorded.contains($0.record) })
        }
        if items.isEmpty {
            set(OneWaySyncAnswers.recordedRemovals(in: record, folder: folder, now: now))
        }
    }

    /// Takes in the look that ran behind the list, before anything can be answered: all that waits
    /// in it, new or not, and what was listed and would still go without waiting. That is what an
    /// answer starts, so nothing goes that wasn't listed, and nothing unticked is forgotten.
    ///
    /// `going` are the files (record keys) the look would remove or replace without asking.
    mutating func refresh(with fresh: [OneWaySyncPendingRemoval], going: Set<UInt64> = []) {
        let before = Set(items.map(\.record)), waiting = Set(fresh.map(\.record))
        let all = fresh + items.filter { going.contains($0.record) && !waiting.contains($0.record) }
        found = before.isEmpty ? 0 : waiting.subtracting(before).count
        set(all.sorted { $0.iCloudPath < $1.iCloudPath })
        isProvisional = false
        unticked.formIntersection(items.map(\.record))
    }

    private mutating func set(_ new: [OneWaySyncPendingRemoval]) {
        items = new
        groups = Dictionary(grouping: new) { item in
            item.iCloudPath.split(separator: "/").dropLast().prefix(Self.groupDepth).joined(separator: "/")
        }
        .map { Group(folder: $0.key, items: $0.value) }
        .sorted { $0.folder.localizedStandardCompare($1.folder) == .orderedAscending }
    }

    // MARK: Ticks

    var ticked: [OneWaySyncPendingRemoval] { items.filter { !unticked.contains($0.record) } }
    var kept: [OneWaySyncPendingRemoval] { items.filter { unticked.contains($0.record) } }

    func isTicked(_ item: OneWaySyncPendingRemoval) -> Bool { !unticked.contains(item.record) }
    func allTicked(_ group: Group) -> Bool { group.items.allSatisfy(isTicked) }
    func anyTicked(_ group: Group) -> Bool { group.items.contains(where: isTicked) }

    mutating func tick(_ items: [OneWaySyncPendingRemoval], _ on: Bool) {
        if on { unticked.subtract(items.map(\.record)) } else { unticked.formUnion(items.map(\.record)) }
    }

    // MARK: Words

    /// "Remove 2,060 files from Dropbox?", "Legal: replace 1 file in Dropbox?".
    func title(folder: String?) -> String {
        let prefix = folder.map { "\($0): " } ?? ""
        guard !items.isEmpty else { return prefix + "Review" }
        let files = Self.files(items.count)
        let asked: String
        switch Self.verb(items) {
        case .remove: asked = "remove \(files) from Dropbox?"
        case .replace: asked = "replace \(files) in Dropbox?"
        case .apply: asked = "remove or replace \(files) in Dropbox?"
        }
        return folder == nil ? asked.prefix(1).uppercased() + asked.dropFirst() : prefix + asked
    }

    /// Why they wait and where Dropbox's copies go, in one line.
    var why: String {
        let kept = "Dropbox’s copies go to SyncCloud Removed."
        switch Self.verb(items) {
        case .remove: return (items.allSatisfy { $0.kind == .deleted } ? "Gone from iCloud. " : "Gone from the synced folders in iCloud. ") + kept
        case .replace: return "Edited in iCloud. " + kept
        case .apply: return "Gone or edited in iCloud. " + kept
        }
    }

    /// Said when the list grew under him; nil otherwise.
    var foundLine: String? { found == 0 ? nil : "\(found.formatted()) more found while checking." }

    /// What happens to the unticked; nil while everything is ticked.
    var keptLine: String? {
        let kept = self.kept
        guard !kept.isEmpty else { return nil }
        let stays = "\(Self.files(kept.count)) unticked: " + (kept.count == 1 ? "stays" : "stay") + " in Dropbox"
        return kept.contains { $0.kind == .replaced } ? stays + ", and edited ones stop syncing." : stays + "."
    }

    /// "Remove 2,048": the ticked files only.
    var button: String {
        let ticked = self.ticked
        switch Self.verb(ticked.isEmpty ? items : ticked) {
        case .remove: return "Remove \(ticked.count.formatted())"
        case .replace: return "Replace \(ticked.count.formatted())"
        case .apply: return "Apply \(ticked.count.formatted())"
        }
    }

    private enum Verb { case remove, replace, apply }

    private static func verb(_ items: [OneWaySyncPendingRemoval]) -> Verb {
        let replaced = items.filter { $0.kind == .replaced }.count
        return replaced == 0 ? .remove : replaced == items.count ? .replace : .apply
    }

    static func files(_ count: Int) -> String { count == 1 ? "1 file" : "\(count.formatted()) files" }
}

/// *Review…* for the removal limit: the removals and replacements waiting, by folder, ticked to go
/// ahead. It opens on what is already known; a look at both sides runs behind it.
struct OneWaySyncReviewSheet: View {
    @ObservedObject var controller: OneWaySyncController
    let folder: String?
    @Environment(\.dismiss) private var dismiss
    /// Made once: the sheet is rebuilt at each thing the controller publishes, and listing thousands
    /// of files each time would stutter.
    @StateObject private var model: Model

    @MainActor final class Model: ObservableObject {
        @Published var list: OneWaySyncReviewList
        /// What the answers are judged against: nil until the look behind the list is in.
        @Published var look: OneWaySyncLook?
        @Published var isChecking = true
        /// The new look couldn't read everything: what is gone from iCloud can't go ahead and has
        /// left the list. Files edited there can still be answered.
        @Published var isUnreadable = false
        @Published var expanded: Set<String>
        @Published var problem: String?

        init(controller: OneWaySyncController, folder: String?) {
            let list = OneWaySyncReviewList(look: controller.lastLook, record: controller.record, folder: folder, now: Date())
            self.list = list
            expanded = expansion(list)
        }

        /// The list as `fresh` has it: `pending` is what waits in it.
        func take(_ fresh: OneWaySyncLook, pending: [OneWaySyncPendingRemoval]) {
            isUnreadable = !fresh.plan.notFullyListed.isEmpty
            let opened = list.items.isEmpty
            list.refresh(with: pending, going: Set(fresh.plan.steps.compactMap { step in
                switch step.action {
                case .moveToRemoved, .replace: return step.record
                default: return nil
                }
            }))
            look = fresh
            if opened { expanded.formUnion(expansion(list)) }
        }
    }

    /// Up to this many files, every folder opens with its files showing.
    nonisolated static let opensExpanded = 12

    init(controller: OneWaySyncController, folder: String?) {
        self.controller = controller
        self.folder = folder
        _model = StateObject(wrappedValue: Model(controller: controller, folder: folder))
    }

    nonisolated private static func expansion(_ list: OneWaySyncReviewList) -> Set<String> {
        list.items.count <= opensExpanded ? Set(list.groups.map(\.id)) : []
    }

    private var parent: String { controller.record.map(OneWaySyncRows.parentName) ?? "Documents" }

    var body: some View {
        OneWaySyncSheetFrame(title: model.list.title(folder: folder.map { $0 == OneWaySyncLister.looseFilesName ? "Files directly in \(parent)" : OneWaySyncPath.name($0) }),
                             width: 520) {
            VStack(alignment: .leading, spacing: 10) {
                if model.list.items.isEmpty {
                    if model.isChecking {
                        checking
                    } else if !model.isUnreadable {
                        Text("Nothing waits for you now.").foregroundStyle(.secondary)
                    }
                } else {
                    Text(model.list.why).foregroundStyle(.secondary)
                    files
                    if let found = model.list.foundLine { Text(found).foregroundStyle(.secondary).monospacedDigit() }
                    if let kept = model.list.keptLine { Text(kept).foregroundStyle(.secondary).monospacedDigit() }
                }
                if model.isUnreadable {
                    Text("iCloud or Dropbox couldn’t be read fully, so files gone from iCloud can’t be removed yet. Try again in a moment.")
                        .foregroundStyle(OneWaySyncPalette.hold)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let problem = model.problem {
                    Text(problem).foregroundStyle(OneWaySyncPalette.hold).fixedSize(horizontal: false, vertical: true)
                }
            }
        } leading: {
            if model.isChecking, !model.list.items.isEmpty { checking }
        } actions: {
            Button("Later") { dismiss() }.keyboardShortcut(.cancelAction)
            if !model.list.items.isEmpty {
                Button("Keep All in Dropbox") { apply(go: [], keep: model.list.items) }
                    .disabled(!canAnswer)
                    .help(controller.answerRefusal(for: .review) ?? "")
                Button(model.list.button) { apply(go: model.list.ticked, keep: model.list.kept) }
                    .keyboardShortcut(.defaultAction)
                    .accentedProminent()
                    .monospacedDigit()
                    .disabled(!canAnswer || model.list.ticked.isEmpty)
                    .help(controller.answerRefusal(for: .review) ?? "")
            }
        }
        .task { await check() }
    }

    private var checking: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text("Checking iCloud…").foregroundStyle(.secondary)
        }
    }

    private var files: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.list.groups) { group in
                    row(group)
                    if model.expanded.contains(group.id) {
                        ForEach(group.items) { row($0, in: group) }
                    }
                }
            }
            .padding(.vertical, 4)
        }
        // By what it could show, not what is open, so the sheet doesn't resize as folders open.
        .frame(height: min(300, CGFloat(model.list.groups.count + model.list.items.count) * 26 + 8))
        .background(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.primary.opacity(0.12)))
    }

    private func row(_ group: OneWaySyncReviewList.Group) -> some View {
        let isOpen = model.expanded.contains(group.id)
        let name = group.folder.isEmpty ? "Files directly in \(parent)" : group.name
        // Both on: ticked. Only the second: some are, which the checkbox draws as a dash.
        let ticks = [Binding(get: { model.list.allTicked(group) }, set: { model.list.tick(group.items, $0) }),
                     Binding(get: { model.list.anyTicked(group) }, set: { model.list.tick(group.items, $0) })]
        return HStack(spacing: 6) {
            Toggle(sources: ticks, isOn: \.self) { Text(name) }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel(name)
            Button {
                if isOpen { model.expanded.remove(group.id) } else { model.expanded.insert(group.id) }
            } label: {
                HStack(spacing: 6) {
                    Text(name).lineLimit(1)
                    Text(group.above).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(group.items.count.formatted()).foregroundStyle(.secondary).monospacedDigit()
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(isOpen ? "Hide" : "Show") \(OneWaySyncReviewList.files(group.items.count)) in \(name)")
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 26)
    }

    private func row(_ item: OneWaySyncPendingRemoval, in group: OneWaySyncReviewList.Group) -> some View {
        HStack(spacing: 6) {
            Toggle(isOn: Binding(get: { model.list.isTicked(item) }, set: { model.list.tick([item], $0) })) {
                Text(group.shown(item)).lineLimit(1).truncationMode(.middle)
            }
            .toggleStyle(.checkbox)
            .help(item.iCloudPath)
            Spacer(minLength: 8)
            if let note = note(item.kind) { Text(note).foregroundStyle(.secondary).lineLimit(1) }
        }
        .padding(.leading, 30)
        .padding(.trailing, 10)
        .frame(minHeight: 26)
    }

    /// Said only of what isn't a plain deletion, which the sheet's line already says.
    private func note(_ kind: OneWaySyncPendingRemoval.Kind) -> String? {
        switch kind {
        case .deleted: return nil
        // Up to the parent itself: name the parent, not the file.
        case .movedOut(let to): return "moved to \(OneWaySyncPath.isLoose(to) ? parent : OneWaySyncPath.top(to))"
        case .replaced: return "edited"
        }
    }

    private var canAnswer: Bool {
        !model.list.isProvisional && model.look != nil
            && !controller.isRunning && !controller.isAnswering && controller.answerRefusal(for: .review) == nil
    }

    /// Looks at both sides again behind the list, and takes in what changed.
    private func check() async {
        let fresh = await controller.freshLook()
        guard !Task.isCancelled else { return }
        guard let fresh else { model.isChecking = false; return }
        let folder = self.folder
        let pending = await Task.detached(priority: .userInitiated) {
            OneWaySyncAnswers.pendingRemovals(in: fresh, folder: folder)
        }.value
        guard !Task.isCancelled else { return }
        model.take(fresh, pending: pending)
        model.isChecking = false
    }

    /// Closes on an answer that went through; one that didn't stays open saying why.
    private func apply(go: [OneWaySyncPendingRemoval], keep: [OneWaySyncPendingRemoval]) {
        guard let look = model.look else { return dismiss() }
        if let failure = controller.applyReview(go: go, keep: keep, look: look) { model.problem = failure } else { dismiss() }
    }
}
