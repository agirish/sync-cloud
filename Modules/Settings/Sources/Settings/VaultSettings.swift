import AppKit
import Security
import Design
import SwiftUI
import Sync

/// Settings ▸ Vault, three pages: Read (the folders Discover More reads, and the IDs set aside),
/// Lock (when the Vault asks who is at the Mac, copying, the activity list) and Backup. The lock is
/// always on, and without Touch ID set up the Vault is not used (owner, 2026-11-24). The numbers
/// themselves are never here; the panel behind ⌘U owns them.
struct VaultSettingsTab: View {
    /// Which of the tab's pages to draw.
    var page: SettingsSubTab = .read
    /// The app's Vault: Set Aside counts and forgets through it (``VaultModel/setAsideCount``,
    /// ``VaultModel/forgetSetAside()``), wherever it keeps the numbers.
    var vault: VaultModel?
    @AppStorage(VaultLockSettings.askKey) private var ask: VaultLockSettings.Ask = .whenOpened
    @AppStorage(VaultLockSettings.relockKey) private var relock: VaultLockSettings.Relock = .afterOneMinute
    @AppStorage(VaultSharingSettings.clipboardSecondsKey) private var clipboardSeconds: Int = VaultSharingSettings.defaultClipboardSeconds
    @AppStorage(VaultSharingSettings.hidesFromCaptureKey) private var hidesFromCapture: Bool = true
    /// Whether Refresh runs by itself as the Vault opens (``VaultRefresh``).
    @AppStorage(VaultRefresh.automaticKey) private var refreshesByItself: Bool = true
    @AppStorage(VaultActivitySettings.keepsKey) private var keepsActivity: Bool = true
    /// The activity list, read after a proof and shown in a sheet; nil while it is not up.
    @State private var activityShown: [VaultActivityEvent]?
    @AppStorage(VaultBackup.weeklyKey) private var backsUpWeekly: Bool = true
    /// The backup section's state, read when the page appears and after each act.
    @State private var hasPassphrase = false
    @State private var backupFolder = ""
    /// Whether the backup folder syncs with iCloud Drive: checked as the page appears and after a
    /// folder is chosen, the only times it changes here.
    @State private var backupFolderSyncs = false
    @State private var lastBackup: Date?
    /// A backup or restore under way, and what the last one came to: shared by the three pages.
    @ObservedObject private var progress = VaultBackupProgress.shared
    @State private var settingPassphrase = false
    /// A backup file chosen to restore that the kept passphrase did not open: asked for here.
    @State private var askingPassphraseFor: BackupFile?
    /// A backup opened and waiting for the choice of how to put it back.
    @State private var restoreOffer: RestoreOffer?
    /// When Touch ID was given to open the backup being restored: Restore asks again only after
    /// ``VaultBackup/proofLasts`` (VT114).
    @State private var restoreProvedAt: Date?
    /// macOS's prompt is up. Show… waits for its answer rather than queue a second prompt.
    @State private var isAsking = false
    /// Why the Vault is not used on this Mac: Touch ID is not set up. Asked as the page appears
    /// and whenever the app comes back to the front.
    @State private var touchIDMissing: String?

    private func checkTouchID() {
        if case .notSetUp(let why) = VaultDeviceOwnerProof().touchID { touchIDMissing = why } else { touchIDMissing = nil }
    }
    /// Settings ▸ Vault ▸ Read's folders, read again when the page appears.
    @State private var readFolders: [String] = []
    /// How many numbers Read Documents keeps out, counted when the page appears; nil while the
    /// Vault that holds them is locked.
    @State private var setAsideCount: Int? = 0

    var body: some View {
        SettingsPage {
            // Without Touch ID nothing here works, on any page: Backup's buttons wait for it too.
            if let touchIDMissing {
                Label(touchIDMissing, systemImage: "touchid")
                    .foregroundStyle(SemanticColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch page {
            case .lock: lockPage
            case .backup: backupPage
            default: readPage
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkTouchID()
        }
        .onAppear {
            checkTouchID()
            readFolders = VaultReadFolders.folders(in: .standard)
            setAsideCount = countSetAside()
            refreshBackupState()
            checkBackupFolder()
        }
        // What a proof opened here closes when the Mac sleeps or locks, as the Vault does: a sheet
        // left up would hand the activity list, or the passphrase, to whoever unlocks it next (the
        // second review).
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in closeWhatAProofOpened() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in closeWhatAProofOpened() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in closeWhatAProofOpened() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("com.apple.screenIsLocked"))) { _ in closeWhatAProofOpened() }
        .sheet(isPresented: Binding(get: { activityShown != nil }, set: { if !$0 { activityShown = nil; letGoOfKey() } })) {
            VaultActivitySheet(events: activityShown ?? []) {
                activityStore?.clear()
                SettingsWindowLog.log("vault.activity", "cleared")
                activityShown = []
            }
            .presentedNativeControlAccent()
        }
        .sheet(isPresented: $settingPassphrase) {
            VaultPassphraseSheet(title: hasPassphrase ? "Change the Backup Passphrase" : "Set a Backup Passphrase",
                                 note: "At least \(VaultBackupFile.leastPassphraseLength) characters. It is the only way to open a backup on another Mac, so keep it somewhere safe.",
                                 confirms: true, action: "Save", suggests: true, folderSyncs: backupFolderSyncs) { passphrase in
                guard let backup else { return "The Vault’s folder couldn’t be found." }
                do {
                    try backup.setPassphrase(passphrase)
                    SettingsWindowLog.log("vault.backupPassphrase", "set")
                    refreshBackupState()
                    return nil
                } catch {
                    return "The Keychain wouldn’t keep the passphrase."
                }
            }
            .presentedNativeControlAccent()
        }
        .sheet(item: $askingPassphraseFor, onDismiss: { if restoreOffer == nil { letGoOfKey() } }) { file in
            let url = file.url
            VaultPassphraseSheet(title: "Passphrase for This Backup",
                                 note: "“\(url.lastPathComponent)” was sealed with a different passphrase from the one kept here.",
                                 confirms: false, action: "Open") { passphrase in
                guard let backup else { return "The Vault’s folder couldn’t be found." }
                switch await backup.read(url, passphrase: passphrase) {
                case .success(let contents):
                    // Cancelled while the key was derived: the sheet is gone, and so is the offer.
                    guard !Task.isCancelled else { return nil }
                    offerRestore(contents)
                    return nil
                case .failure(let error):
                    return Self.message(for: error)
                }
            }
            .presentedNativeControlAccent()
        }
        .confirmationDialog(restoreOffer?.title ?? "", isPresented: Binding(get: { restoreOffer != nil }, set: { if !$0 { restoreOffer = nil; letGoOfKey() } }),
                            presenting: restoreOffer) { offer in
            if let missing = offer.missing, missing > 0 {
                Button(missing == 1 ? "Add the 1 ID Missing Here" : "Add the \(missing) IDs Missing Here") { restore(offer.contents, .addMissing) }
            }
            Button("Replace the Vault with This Backup", role: .destructive) { restore(offer.contents, .replace) }
            Button("Cancel", role: .cancel) {}
        } message: { offer in
            Text(offer.message)
        }
    }

    // MARK: Pages

    /// Read: the folders Discover More reads, and the IDs it has been told to leave out.
    @ViewBuilder
    private var readPage: some View {
        SettingsSection(
            "Folders to read",
            caption: "Discover More looks here for IDs when you ask, and adds nothing until you confirm."
        ) {
            SettingsRow("Folders") {
                // One column, right-aligned: each folder's Remove lines up under the last, and
                // Add… under them.
                VStack(alignment: .trailing, spacing: 6) {
                    if readFolders.isEmpty {
                        Text("None yet").foregroundStyle(.secondary)
                    }
                    ForEach(readFolders, id: \.self) { folder in
                        HStack(spacing: 8) {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text((folder as NSString).abbreviatingWithTildeInPath)
                                    .lineLimit(1).truncationMode(.middle)
                                if !FileManager.default.fileExists(atPath: folder) {
                                    Text("Not found. Renamed or moved?")
                                        .scaledFont(.caption)
                                        .foregroundStyle(SemanticColor.warning)
                                }
                            }
                            Button("Remove") {
                                VaultReadFolders.remove(folder, in: .standard)
                                SettingsWindowLog.log("vault.readFolders", "removed")
                                readFolders = VaultReadFolders.folders(in: .standard)
                            }
                            .controlSize(.small)
                            .frame(minWidth: 70, alignment: .trailing)
                            .accessibilityLabel("Stop reading \((folder as NSString).lastPathComponent)")
                        }
                    }
                    Button("Add…") {
                        if VaultReadFoldersPanel.add() {
                            SettingsWindowLog.log("vault.readFolders", "added")
                            readFolders = VaultReadFolders.folders(in: .standard)
                        }
                    }
                    .controlSize(.small)
                    .frame(minWidth: 70, alignment: .trailing)
                }
                .help("Looks for passports, visas and OCI cards, I-94 records and USCIS receipt numbers, driver’s licenses, Social Security cards, ITINs, PAN, Aadhaar and voter IDs; under Health, Home, Vehicles and School, for account numbers, one paper per account per year. Reads the first three pages of each scan or PDF on this Mac, skips files over 60 MB, and after the first time opens only new and changed files. Also set from the arrow beside Discover More.")
            }
            Toggle("Refresh by itself when the Vault opens", isOn: $refreshesByItself.loggingSettingsChange("vault.refreshesByItself"))
                .help("Reads again only the document each ID came from, when it has changed, and all of them after an update. It opens no other file. Off, Refresh waits in the arrow beside Discover More.")
        }
        SettingsSection(
            "Set aside",
            caption: "IDs marked Not an ID, or read from a document and removed. Discover More skips them until you forget them."
        ) {
            SettingsRow("IDs set aside") {
                HStack(spacing: 8) {
                    Text(Self.setAsideLabel(setAsideCount))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    // No question first: forgetting only lets the next read offer them again,
                    // and Not an ID sets each one aside once more.
                    Button("Forget") {
                        if forgetSetAside() {
                            SettingsWindowLog.log("vault.setAside", "forgotten")
                        }
                        setAsideCount = countSetAside()
                    }
                    .controlSize(.small)
                    .frame(minWidth: 70, alignment: .trailing)
                    .disabled((setAsideCount ?? 0) == 0)
                }
                .help(setAsideCount == nil ? "Open the Vault to count them or forget them: they are sealed with it."
                      : "Forget, and the next read opens every file and offers these IDs again.")
            }
        }
    }

    /// Lock: when Touch ID is asked for, how far a shown or copied ID travels, and the activity list.
    @ViewBuilder
    private var lockPage: some View {
        SettingsSection(
            "Lock",
            caption: "Touch ID before any ID is shown or copied. IDs stay sealed here and never go to Claude."
        ) {
            // The installed copy's Apple profile, which lets the key be kept behind Touch ID (VT31):
            // a free team's lasts a week, and SyncCloud does not open once it has run out.
            if let ends = VaultProfile.installed {
                let soon = ends.timeIntervalSinceNow < 2 * 86_400
                Label("The Vault’s key is kept behind Touch ID. This copy of SyncCloud can open until "
                      + ends.formatted(date: .abbreviated, time: .shortened)
                      + ": install it again before then.", systemImage: soon ? "exclamationmark.triangle" : "key")
                    .foregroundStyle(soon ? AnyShapeStyle(SemanticColor.warning) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingsRow("When to ask") {
                Picker("When to ask", selection: $ask.loggingSettingsChange("vault.ask")) {
                    ForEach(VaultLockSettings.Ask.allCases, id: \.self) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help("Once as the Vault opens, or again for each ID you show or copy.")
            }
            SettingsRow("Lock again") {
                Picker("Lock again", selection: $relock.loggingSettingsChange("vault.relock")) {
                    ForEach(VaultLockSettings.Relock.allCases, id: \.self) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help("When an unlocked Vault locks itself. 1, 2 and 5 minutes idle also lock it when it closes; 10 minutes lasts across closing. It always locks when the Mac sleeps or its screen locks.")
            }
            // Asking for every ID leaves nothing unlocked to time out.
            .disabled(ask == .everyNumber)
        }
        SettingsSection(
            "Copying and sharing",
            caption: "Copied IDs skip clipboard-history apps, stay on this Mac, and clear on their own."
        ) {
            SettingsRow("Clear the clipboard after") {
                Picker("Clear the clipboard after", selection: guarded($clipboardSeconds.loggingSettingsChange("vault.clipboardSeconds"),
                                                                       "keep copied IDs on the clipboard longer", loosens: { $1 > $0 })) {
                    ForEach(VaultSharingSettings.clipboardChoices, id: \.self) { seconds in
                        Text(VaultSharingSettings.label(seconds: seconds)).tag(seconds)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help("How long an ID copied from the Vault stays on the clipboard.")
            }
            Toggle("Hide from screen sharing while an ID is shown",
                   isOn: guarded($hidesFromCapture.loggingSettingsChange("vault.hidesFromScreenSharing"),
                                 "show IDs to screen sharing", loosens: { $0 && !$1 }))
                .help("Keeps SyncCloud’s window out of screen sharing, recordings and your own screenshots while the Vault shows an ID in full. Off, a shared screen shows it.")
        }
        SettingsSection(
            "Activity",
            caption: "Lists each ID by its name, never its number. Sealed with the Vault, never sent to Claude."
        ) {
            // The switch and the list it keeps on one row: the section's title already says what
            // the row is about.
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Toggle("Keep an activity list",
                       isOn: guarded($keepsActivity.loggingSettingsChange("vault.keepsActivity"),
                                     "stop keeping the Vault’s activity", loosens: { $0 && !$1 }))
                    .help("Lists what was unlocked, shown, copied and changed in the Vault, and each Touch ID check that was refused. Not the app’s log. Off, nothing more is listed; what was listed stays until you clear it.")
                Spacer(minLength: 12)
                Button("Show…") { showActivity() }
                    .controlSize(.small)
                    .disabled(isAsking || touchIDMissing != nil)
                    .help("Shows the list after Touch ID.")
                    .accessibilityLabel("Show Vault activity")
            }
        }
    }

    /// Backup: making backups, and putting one back.
    @ViewBuilder
    private var backupPage: some View {
        SettingsSection(
            "Backup",
            caption: "Sealed with your passphrase, so it opens on another Mac. Keep the passphrase somewhere safe."
        ) {
            SettingsRow("Passphrase") {
                HStack(spacing: 8) {
                    Text(hasPassphrase ? "Set" : "Not set").foregroundStyle(.secondary)
                    Button(hasPassphrase ? "Change…" : "Set…") {
                        Task { @MainActor in
                            if await proved(hasPassphrase ? "change the Vault’s backup passphrase" : "set the Vault’s backup passphrase") {
                                settingPassphrase = true
                            }
                            letGoOfKey()
                        }
                    }
                    .controlSize(.small)
                    .disabled(isAsking || touchIDMissing != nil)
                }
                .help("Asks for Touch ID. Kept in your Keychain so a backup can be made without asking for it. Backups already made open with the passphrase they were made with. Without it, a backup cannot be opened.")
            }
            SettingsRow("Folder") {
                VStack(alignment: .trailing, spacing: 1) {
                    HStack(spacing: 8) {
                        Text((backupFolder as NSString).abbreviatingWithTildeInPath)
                            .foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                        Button("Choose…") {
                            Task { @MainActor in
                                if await proved("choose where the Vault’s backups go") { chooseBackupFolder() }
                                letGoOfKey()
                            }
                        }
                        .controlSize(.small)
                        .disabled(isAsking || touchIDMissing != nil)
                    }
                    if backupFolderSyncs {
                        Text("Syncs with iCloud Drive")
                            .scaledFont(.caption)
                            .foregroundStyle(SemanticColor.warning)
                    }
                }
                .help("Asks for Touch ID. Where backups are written. In a folder iCloud Drive syncs, each backup is uploaded to iCloud.")
            }
            if backupFolderSyncs {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Each backup in this folder is uploaded to iCloud Drive. Anyone who gets into your iCloud account, or Apple if Advanced Data Protection is off, could copy one and try passphrases on it; a strong passphrase keeps it closed. A folder that doesn’t sync keeps backups on this Mac only, so a lost Mac takes them with it.")
                        .scaledFont(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    // The same proof as Choose… (VT114): it redirects every later backup.
                    Button("Choose a Folder That Doesn’t Sync…") {
                        Task { @MainActor in
                            if await proved("choose where the Vault’s backups go") { chooseBackupFolder(awayFromICloud: true) }
                            letGoOfKey()
                        }
                    }
                    .controlSize(.small)
                    .disabled(isAsking || touchIDMissing != nil)
                }
            }
            Toggle("Back up every week", isOn: $backsUpWeekly.loggingSettingsChange("vault.backupWeekly"))
                .help("Makes a backup when the Vault is opened and the last one is a week old. It needs a passphrase set.")
                .disabled(!hasPassphrase)
            SettingsRow("Last backup") {
                HStack(spacing: 8) {
                    Text(lastBackup.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Never")
                        .foregroundStyle(.secondary)
                    Button("Back Up Now") { backUpNow() }
                        .controlSize(.small)
                        .disabled(!hasPassphrase || progress.isBackingUp || touchIDMissing != nil)
                }
                .help(touchIDMissing == nil ? "Asks for Touch ID, then writes a backup of every saved ID."
                      : "Set up Touch ID to back up the Vault.")
            }
            if progress.message != nil, !progress.isRestore { backupMessageText }
        }
        SettingsSection(
            "Restore",
            caption: "Add what this Vault is missing, or replace it. Nothing is deleted."
        ) {
            SettingsRow("From a backup") {
                Button("Choose…") { chooseBackupToRestore() }
                    .controlSize(.small)
                    .disabled(progress.isBackingUp || touchIDMissing != nil)
                    .help("Asks for Touch ID, then opens a backup file. You choose whether to add what this Vault is missing or to replace it; Replace sets the Vault that was here aside.")
            }
            if progress.message != nil, progress.isRestore { backupMessageText }
        }
    }

    /// What the last backup or restore came to, under the section that did it.
    @ViewBuilder
    private var backupMessageText: some View {
        if let message = progress.message {
            Text(message)
                .scaledFont(.callout)
                .foregroundStyle(progress.failed ? AnyShapeStyle(SemanticColor.warning) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Set Aside

    /// How many numbers are set aside: the Vault's own count (its document's from 7.2), or nil
    /// while it holds them sealed. With no Vault given, UserDefaults', as before 7.2.
    private func countSetAside() -> Int? {
        guard let vault else { return VaultSetAside.fingerprints().count }
        return vault.setAsideCount
    }

    /// Forget, wherever the numbers are kept. False when nothing was forgotten (the Vault's
    /// document is not open, or could not be written).
    private func forgetSetAside() -> Bool {
        guard let vault else {
            VaultSetAside.forget()
            return true
        }
        return vault.forgetSetAside()
    }

    static func setAsideLabel(_ count: Int?) -> String {
        guard let count else { return "Open the Vault to count" }
        return count == 1 ? "1 ID" : "\(count) IDs"
    }

    // MARK: Activity

    private var activityStore: VaultActivityStore? {
        VaultStore.live().map { VaultActivityStore.beside($0) }
    }

    /// The list says which IDs were used and when: it is shown to the Mac's owner only.
    private func showActivity() {
        Task { @MainActor in
            guard await proved("show the Vault’s activity") else { return }
            // Lines written while the key waited for a touch are sealed first, so the list shows them.
            activityStore?.sealWaiting(now: Date())
            activityShown = activityStore?.load(now: Date()) ?? []
        }
    }

    // MARK: Backup

    /// A backup opened and read, and what restoring it would do.
    struct RestoreOffer {
        let contents: VaultBackupContents
        /// How many of its IDs this Vault lacks; nil when this Vault cannot be read.
        let missing: Int?

        var title: String {
            let count = contents.entries.count
            return "Restore \(count == 1 ? "1 ID" : "\(count) IDs") backed up \(contents.madeAt.formatted(date: .abbreviated, time: .omitted))?"
        }

        var message: String {
            switch missing {
            case nil: return "The Vault on this Mac can’t be opened, so the backup can only replace it. It is set aside first, never deleted."
            case 0?: return "This Vault already holds every ID in the backup. Replacing sets the Vault that is here aside first; it is never deleted."
            case let missing?: return "This Vault is missing \(missing) of them. Adding changes nothing it already holds. Replacing sets the Vault that is here aside first; it is never deleted."
            }
        }
    }

    private var backup: VaultBackup? {
        VaultStore.live().map { VaultBackup(store: $0, keychain: VaultKeyHolder.shared,
                                            authenticator: VaultDeviceOwnerProof(keyHolder: .shared)) }
    }

    private func refreshBackupState() {
        // Only inside SyncCloud: a package test drawing this page must never read the owner's
        // backup passphrase from the Keychain (the third review).
        guard Bundle.main.bundleIdentifier == "com.abhishekgirish.SyncCloud", let backup else { return }
        hasPassphrase = backup.hasPassphrase
        backupFolder = backup.folder.path
        lastBackup = backup.lastBackup
    }

    /// Closes every sheet and offer a proof opened: the activity list, the passphrase sheets, a
    /// restore offered.
    private func closeWhatAProofOpened() {
        activityShown = nil
        settingPassphrase = false
        askingPassphraseFor = nil
        restoreOffer = nil
        restoreProvedAt = nil
        letGoOfKey()
    }

    /// Settings' own use of the key is done: it goes, unless the Vault holds it (the third review:
    /// a touch here left the key in memory, and a later "For every ID" open asked none).
    private func letGoOfKey() { VaultKeyHolder.shared.releaseUnlessPinned() }

    /// Touch ID before a change to the backup or a restore (VT114, owner, 2026-11-26): someone at
    /// the unlocked Mac must not send the next backup, every ID in it, somewhere of theirs.
    /// A refusal is listed in the Vault's activity, as the panel lists its own (the second review).
    private func proved(_ reason: String) async -> Bool {
        guard !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        let proof = await VaultDeviceOwnerProof(keyHolder: .shared).prove(reason: reason)
        if case .allowed = proof { return true }
        // A wrong finger or a lockout is listed as a dismissal is (the third review).
        let refused: Bool
        switch proof {
        case .cancelled, .failed: refused = true
        default: refused = false
        }
        if refused, VaultActivitySettings.keeps(in: .standard) {
            let now = Date()
            activityStore?.append([VaultActivityEvent(at: now, kind: .proofRefused, what: reason)], now: now)
        }
        return false
    }

    /// `binding`, asking Touch ID first for a change that loosens the Vault (the owner, 2026-11-26):
    /// turning screen-sharing hiding or the activity list off, a longer clipboard time. A change
    /// back asks nothing.
    private func guarded<Value: Equatable>(_ binding: Binding<Value>, _ reason: String,
                                           loosens: @escaping (Value, Value) -> Bool) -> Binding<Value> {
        Binding(get: { binding.wrappedValue }, set: { new in
            let old = binding.wrappedValue
            guard old != new, loosens(old, new) else { binding.wrappedValue = new; return }
            Task { @MainActor in
                // Applied only if nothing else was chosen while Touch ID was up (the third review).
                if await proved(reason), binding.wrappedValue == old { binding.wrappedValue = new }
                letGoOfKey()
            }
        })
    }

    /// Moves what the old default holds into the new one (``VaultBackup/moveFromFormerDefault()``),
    /// then asks whether the folder syncs. An answer for a folder no longer shown is dropped. Only
    /// inside SyncCloud, as ``refreshBackupState()``: a package test drawing this page must never
    /// move the owner's backups.
    private func checkBackupFolder() {
        guard Bundle.main.bundleIdentifier == "com.abhishekgirish.SyncCloud", let backup else { return }
        backup.moveFromFormerDefault()
        let path = backup.folder.path
        Task { @MainActor in
            let syncs = await backup.folderSyncsWithICloud()
            if backupFolder == path { backupFolderSyncs = syncs }
        }
    }

    /// Called after Touch ID (VT114). `awayFromICloud`: opened at the home folder, which every Mac
    /// has outside Desktop, Documents and iCloud Drive, saying what to pick. A folder that syncs is
    /// still taken: the row says so.
    private func chooseBackupFolder(awayFromICloud: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Back Up Here"
        if awayFromICloud {
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            panel.message = "Choose a folder iCloud Drive doesn’t sync: one outside Desktop, Documents and iCloud Drive, or on another disk."
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: VaultBackup.folderKey)
        SettingsWindowLog.log("vault.backupFolder", "chosen")
        refreshBackupState()
        checkBackupFolder()
    }

    private func backUpNow() {
        guard let backup else { return }
        progress.isBackingUp = true
        Task { @MainActor in
            let result = await backup.backUpNow()
            progress.isBackingUp = false
            switch result {
            case .success(let url):
                progress.failed = false
                progress.isRestore = false
                progress.message = "Backed up to “\(url.lastPathComponent)”."
                SettingsWindowLog.log("vault.backUpNow", "backed up")
            case .failure(.notProved):
                break
            case .failure(let error):
                progress.failed = true
                progress.isRestore = false
                progress.message = Self.message(for: error)
            }
            refreshBackupState()
            letGoOfKey()
        }
    }

    private func chooseBackupToRestore() {
        guard let backup else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = backup.folder
        panel.prompt = "Open Backup"
        panel.message = "Choose a Vault backup (.\(VaultBackupFile.fileExtension))."
        guard !progress.openingBackup, panel.runModal() == .OK, let url = panel.url else { return }
        // Opened off the main actor (VT58): the key derivation takes most of a second, and a
        // second choice meanwhile waits for this one rather than offering two restores.
        progress.openingBackup = true
        Task { @MainActor in
            defer { progress.openingBackup = false }
            // Touch ID before the backup is opened and this Vault's IDs counted against it (VT114).
            guard await proved("open a backup of your Vault") else { return }
            restoreProvedAt = Date()
            switch await backup.read(url) {
            case .success(let contents):
                offerRestore(contents)
            case .failure(.wrongPassphrase), .failure(.noPassphrase):
                askingPassphraseFor = BackupFile(url: url)
            case .failure(let error):
                progress.failed = true
                progress.isRestore = true
                progress.message = Self.message(for: error)
                letGoOfKey()
            }
        }
    }

    private func offerRestore(_ contents: VaultBackupContents) {
        restoreOffer = RestoreOffer(contents: contents, missing: backup?.missing(from: contents))
    }

    private func restore(_ contents: VaultBackupContents, _ mode: VaultRestoreMode) {
        guard let backup else { return }
        progress.isBackingUp = true
        Task { @MainActor in
            let result = await backup.restore(contents, mode: mode, provedAt: restoreProvedAt)
            restoreProvedAt = nil
            letGoOfKey()
            progress.isBackingUp = false
            switch result {
            case .success(let count):
                progress.failed = false
                progress.isRestore = true
                progress.message = "Restored. The Vault now holds \(count == 1 ? "1 ID" : "\(count) IDs")."
                SettingsWindowLog.log("vault.restore", mode == .replace ? "replaced" : "added")
            case .failure(.notProved):
                break
            case .failure(let error):
                progress.failed = true
                progress.isRestore = true
                progress.message = Self.message(for: error)
            }
        }
    }

    /// What Settings says for each way a backup can fail.
    static func message(for error: VaultBackupError) -> String {
        switch error {
        case .noPassphrase: return "Set a backup passphrase first."
        case .passphraseTooShort: return "The passphrase needs at least \(VaultBackupFile.leastPassphraseLength) characters."
        case .notABackup: return "That file isn’t a Vault backup this version of SyncCloud can read."
        // The sealed part's check cannot tell a wrong passphrase from a file cut short.
        case .wrongPassphrase: return "That passphrase doesn’t open this backup, or the file is damaged or incomplete."
        case .vaultUnreadable: return "The Vault on this Mac couldn’t be read."
        case .notWritten: return "The file couldn’t be written, so nothing was changed."
        case .notProved: return "macOS couldn’t confirm it was you."
        case .newerFormat: return "A newer version of SyncCloud made this. Update SyncCloud to use it."
        }
    }
}

/// The Vault's backup or restore under way, and what the last one came to. Shared, not a page's
/// own state: each of Vault's pages is its own view, so a backup still running when you looked at
/// Lock would read as finished on Backup, and Back Up Now would start a second.
@MainActor
final class VaultBackupProgress: ObservableObject {
    static let shared = VaultBackupProgress()

    @Published var isBackingUp = false
    /// A backup chosen to restore is being opened (its key derived): another choice waits.
    @Published var openingBackup = false
    /// What the last backup or restore came to, in words; cleared when Settings closes.
    @Published var message: String?
    @Published var failed = false
    /// Whether ``message`` came from a restore, so it shows under Restore rather than Backup.
    @Published var isRestore = false

    /// Settings closed: the next visit starts without an old result.
    func forgetMessage() {
        message = nil
        failed = false
    }
}

/// A backup file a sheet is about, by its address (VT79): what `.sheet(item:)` needs, without
/// making every `URL` in the app `Identifiable`.
struct BackupFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// A passphrase asked for in a sheet: to set the backup passphrase (typed twice), or to open one
/// backup made with another.
struct VaultPassphraseSheet: View {
    let title: String
    let note: String
    /// Typed twice, as a new passphrase is.
    let confirms: Bool
    let action: String
    /// Offers a strong passphrase made here, to keep in Passwords rather than remember (the owner,
    /// 2026-11-24): Set… and Change….
    var suggests = false
    /// The backup folder syncs with iCloud Drive: the sheet says why the passphrase matters there.
    var folderSyncs = false
    /// Does it; nil when it worked, else what to say. Awaited, so opening a backup's key is
    /// derived off the main actor (VT58).
    let submit: @MainActor (String) async -> String?

    @State private var passphrase = ""
    @State private var again = ""
    @State private var problem: String?
    /// The passphrase made here, shown in place of the fields until Type My Own.
    @State private var made: String?
    /// Copied since it was made: Save waits for that, so it is on its way to Passwords before
    /// it guards a backup.
    @State private var copiedMade = false
    /// A submit running: a second press waits for it rather than deriving twice, and Cancel
    /// stops it, so nothing it opens appears after the sheet is gone.
    @State private var submitting: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    private var isReady: Bool {
        passphrase.count >= VaultBackupFile.leastPassphraseLength && (!confirms || passphrase == again)
            && (made == nil || copiedMade)
    }

    /// macOS's Passwords app, to keep the passphrase in; nil on a Mac without it.
    private static var passwordsApp: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Passwords")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).scaledFont(.headline)
            Text(note)
                .scaledFont(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if folderSyncs {
                Text("Your backup folder syncs with iCloud Drive, so this passphrase is all that keeps a backup there closed. A made-up one can be guessed; a strong one can’t.")
                    .scaledFont(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let made {
                Text(made)
                    .scaledFont(ScaledFont.system(.title3, design: .monospaced))
                    .textSelection(.enabled)
                Text("Copy it into Passwords now, as “SyncCloud Vault backup”. SyncCloud keeps it on this Mac, but on another Mac it is the only way to open a backup.")
                    .scaledFont(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Copy") { copyMade(made) }
                    if let passwords = Self.passwordsApp {
                        Button("Open Passwords") {
                            NSWorkspace.shared.openApplication(at: passwords, configuration: NSWorkspace.OpenConfiguration())
                        }
                    }
                    Spacer()
                    Button("Type My Own") {
                        self.made = nil
                        copiedMade = false
                        passphrase = ""
                        again = ""
                    }
                }
                .controlSize(.small)
            } else {
                SecureField("Passphrase", text: $passphrase)
                if confirms {
                    SecureField("Passphrase again", text: $again)
                    if !again.isEmpty, again != passphrase {
                        Text("The two don’t match yet.").scaledFont(.caption).foregroundStyle(SemanticColor.warning)
                    }
                }
                if suggests {
                    Button("Make a Strong Passphrase") { makePassphrase() }
                        .controlSize(.small)
                        .help("Makes a passphrase of 24 random letters and digits to keep in Passwords. No one can guess it, and you don’t need to remember it.")
                }
            }
            if let problem {
                Text(problem).scaledFont(.callout).foregroundStyle(SemanticColor.warning).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    submitting?.cancel()
                    dismiss()
                }
                    .keyboardShortcut(.cancelAction)
                Button(action) {
                    guard submitting == nil else { return }
                    submitting = Task { @MainActor in
                        let answer = await submit(passphrase)
                        submitting = nil
                        guard !Task.isCancelled else { return }
                        problem = answer
                        if problem == nil { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .accentedProminent()
                .disabled(!isReady)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 400)
        // Gone some other way (Settings closed): what it was doing opens nothing after it.
        .onDisappear { submitting?.cancel() }
    }

    private func makePassphrase() {
        guard let new = VaultBackupFile.suggestedPassphrase() else {
            problem = "macOS couldn’t make a passphrase. Type one instead."
            return
        }
        made = new
        copiedMade = false
        passphrase = new
        again = new
        problem = nil
    }

    /// Copies the passphrase as the Vault copies an ID (`VaultPasteboard` in the app): marked
    /// concealed and transient so clipboard-history apps skip it, kept off Universal Clipboard,
    /// and cleared after the Vault's clipboard time unless something else was copied meanwhile.
    private func copyMade(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        // The markers before the string: a manager watching `changeCount` reads the types as soon
        // as it sees a change.
        pasteboard.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        pasteboard.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        pasteboard.setString(value, forType: .string)
        copiedMade = true
        let stamp = pasteboard.changeCount
        let delay = Duration.seconds(VaultSharingSettings.clipboardSeconds(in: .standard))
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard pasteboard.changeCount == stamp else { return }
            pasteboard.clearContents()
        }
    }
}

/// The Vault's activity, newest first, shown after a proof.
struct VaultActivitySheet: View {
    let events: [VaultActivityEvent]
    let clear: () -> Void
    @Environment(\.dismiss) private var dismiss
    /// Clear… asks first: the list cannot be brought back.
    @State private var confirmingClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Vault Activity").scaledFont(.headline)
            if events.isEmpty {
                Text("Nothing has been listed yet.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                List(events) { event in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(event.at.formatted(date: .abbreviated, time: .shortened))
                            .scaledFont(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 150, alignment: .leading)
                        Text(event.line)
                            .scaledFont(.callout)
                            .foregroundStyle(event.kind == .proofRefused ? AnyShapeStyle(SemanticColor.warning) : AnyShapeStyle(.primary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(minHeight: 280)
            }
            HStack {
                Button("Clear…", role: .destructive) { confirmingClear = true }
                    .disabled(events.isEmpty)
                    .help("Removes the list for good.")
                    .confirmationDialog("Clear the Vault’s activity list?", isPresented: $confirmingClear) {
                        Button("Clear List", role: .destructive, action: clear)
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("What it lists can’t be brought back.")
                    }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .accentedProminent()
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

/// Adding folders to read for IDs, from Settings ▸ Vault ▸ Read or the Vault's own Add
/// Folder…: one panel for both.
@MainActor
public enum VaultReadFoldersPanel {
    /// Asks for folders, with `message` over the panel, and adds those chosen to the list to read
    /// as ``VaultReadFolders/add(_:in:)`` does. False when cancelled.
    public static func add(message: String? = nil) -> Bool {
        guard let chosen = choose(message: message) else { return false }
        for path in chosen { VaultReadFolders.add(path, in: .standard) }
        return true
    }

    /// Asks for folders, with `message` over the panel, and answers their paths: nil when
    /// cancelled. The Vault adds them to its own settings (VT74).
    public static func choose(message: String? = nil) -> [String]? {
        let panel = panel(message: message)
        guard panel.runModal() == .OK else { return nil }
        return panel.urls.map(\.path)
    }

    /// The panel, built and not run: folders only, several at once.
    static func panel(message: String?) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Read for IDs"
        if let message { panel.message = message }
        return panel
    }
}

/// The installed copy's provisioning profile (VT31): when it runs out, read from the bundle
/// without the network. Nil for a build with none (every build but the installed one).
enum VaultProfile {
    /// The app's, read once: the bundle's profile does not change while it runs, and Settings
    /// draws often (the third review).
    static let installed: Date? = expiry()

    static func expiry(in bundle: Bundle = .main) -> Date? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "provisionprofile"),
              let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        var made: CMSDecoder?
        guard CMSDecoderCreate(&made) == errSecSuccess, let decoder = made else { return nil }
        let updated = data.withUnsafeBytes { bytes in
            CMSDecoderUpdateMessage(decoder, bytes.baseAddress!, bytes.count)
        }
        guard updated == errSecSuccess, CMSDecoderFinalizeMessage(decoder) == errSecSuccess else { return nil }
        var content: CFData?
        guard CMSDecoderCopyContent(decoder, &content) == errSecSuccess, let plain = content as Data?,
              let profile = try? PropertyListSerialization.propertyList(from: plain, format: nil) as? [String: Any] else {
            return nil
        }
        return profile["ExpirationDate"] as? Date
    }
}
