import EventsTestSupport
import Foundation
import Testing
@testable import Sync

/// Where backups go: whether that folder is uploaded to iCloud Drive, the default the owner moved
/// (2026-11-24), and the backups that move with it. Every folder is a made-up or scratch one: no
/// case reads this Mac's own iCloud Drive or Documents.
@MainActor
@Suite struct VaultBackupFolderTests {
    typealias Rig = VaultModelTests.Rig

    // MARK: Whether it syncs

    /// A home no Mac has, so resolving links leaves its paths as they are.
    static let home = URL(fileURLWithPath: "/Users/vaultfolderfixture")
    static let documents = home.appendingPathComponent("Documents")
    static let cloudDocs = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
    /// Desktop & Documents on: iCloud Drive's container links to the real `~/Documents`.
    static let documentsLinked: PathBoundary.LinkedFolders = [cloudDocs.path: ["Documents": documents.path]]

    /// The disk as the case says it is: what exists, what macOS calls ubiquitous, and the links.
    static func probe(existing: Set<String>, ubiquitous: Set<String> = [],
                      links: PathBoundary.LinkedFolders = [:]) -> VaultFolderProbe {
        VaultFolderProbe(exists: { existing.contains($0) }, isUbiquitous: { ubiquitous.contains($0.path) },
                         linkedFolders: { links })
    }

    static func syncs(_ folder: URL, _ probe: VaultFolderProbe) -> Bool {
        VaultBackupFolder.syncsWithICloud(folder, home: home, probe: probe)
    }

    @Test func aFolderOutsideICloudDoesNotSync() {
        let folder = Self.home.appendingPathComponent("Backups/Vault")
        #expect(!Self.syncs(folder, Self.probe(existing: [folder.path], links: Self.documentsLinked)))
    }

    /// iCloud Drive's container and an app's own, both under Mobile Documents, sync whatever the
    /// flag says.
    @Test func aFolderInMobileDocumentsSyncs() {
        let folders = [Self.cloudDocs.appendingPathComponent("Security/Vault"),
                       Self.home.appendingPathComponent("Library/Mobile Documents/iCloud~md~obsidian/Documents/Vault")]
        for folder in folders {
            #expect(Self.syncs(folder, Self.probe(existing: [folder.path])), "\(folder.lastPathComponent)")
        }
        // A sibling that only shares the name's start is not inside it.
        let beside = Self.home.appendingPathComponent("Library/Mobile Documents Old/Vault")
        #expect(!Self.syncs(beside, Self.probe(existing: [beside.path])))
    }

    /// Under Desktop & Documents, `~/Documents` stays where it is and iCloud Drive links to it, so
    /// its path never shows the container. The link says it syncs.
    @Test func documentsSyncsWhenDesktopAndDocumentsLinksIt() {
        let folder = Self.documents.appendingPathComponent("Security/Vault")
        #expect(Self.syncs(folder, Self.probe(existing: [folder.path], links: Self.documentsLinked)))
        #expect(!Self.syncs(folder, Self.probe(existing: [folder.path])),
                "with nothing linked and no flag, Documents is a folder like any other")
        let desktopOnly: PathBoundary.LinkedFolders = [Self.cloudDocs.path: ["Desktop": Self.home.appendingPathComponent("Desktop").path]]
        #expect(!Self.syncs(folder, Self.probe(existing: [folder.path], links: desktopOnly)))
    }

    /// The flag alone is enough: macOS knows what iCloud Drive holds when no path or link shows it.
    @Test func macOSCallingItUbiquitousSaysItSyncs() {
        let folder = Self.documents.appendingPathComponent("Security/Vault")
        #expect(Self.syncs(folder, Self.probe(existing: [folder.path], ubiquitous: [folder.path])))
    }

    /// The default is made by the first backup. Until then the nearest folder above it that exists
    /// answers, as what is made in it will be.
    @Test func aFolderNotMadeYetIsCheckedByTheNearestOneThatIs() {
        let folder = Self.documents.appendingPathComponent("Security/Vault")
        #expect(Self.syncs(folder, Self.probe(existing: [Self.documents.path], ubiquitous: [Self.documents.path])))
        #expect(Self.syncs(folder, Self.probe(existing: [Self.documents.path], links: Self.documentsLinked)))
        #expect(!Self.syncs(folder, Self.probe(existing: [Self.documents.path], ubiquitous: [folder.path])),
                "a folder that is not there is never asked")
        #expect(!Self.syncs(folder, Self.probe(existing: [])), "nothing there at all: the walk ends, and it does not sync")
    }

    /// A link elsewhere that leads into iCloud Drive is in iCloud Drive: links are resolved, on a
    /// real scratch folder, before the path is looked at. The flag says no throughout.
    @Test func aLinkIntoICloudDriveIsFollowed() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("vault-folder-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let home = base.appendingPathComponent("home")
        let inICloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Real")
        let elsewhere = home.appendingPathComponent("Elsewhere")
        try FileManager.default.createDirectory(at: inICloud, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: elsewhere.appendingPathComponent("Plain"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: elsewhere.appendingPathComponent("Link"), withDestinationURL: inICloud)
        let disk = VaultFolderProbe(exists: { FileManager.default.fileExists(atPath: $0) }, isUbiquitous: { _ in false },
                                    linkedFolders: { [:] })

        #expect(VaultBackupFolder.syncsWithICloud(elsewhere.appendingPathComponent("Link/Vault"), home: home, probe: disk))
        #expect(VaultBackupFolder.syncsWithICloud(elsewhere.appendingPathComponent("Link"), home: home, probe: disk))
        #expect(!VaultBackupFolder.syncsWithICloud(elsewhere.appendingPathComponent("Plain/Vault"), home: home, probe: disk))
    }

    // MARK: The folder a backup uses

    static func scratchHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("vault-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Documents"), withIntermediateDirectories: true)
        return home
    }

    static func backup(_ rig: Rig, home: URL) -> VaultBackup {
        let clock = rig.clock
        return VaultBackup(store: rig.store, keychain: rig.keychain, authenticator: rig.auth, defaults: rig.defaults,
                           fileManager: ScratchHome(home), clock: { clock.now }, rounds: VaultBackupTests.rounds)
    }

    static func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    static func put(_ text: String, _ name: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    static func text(_ url: URL) -> String? {
        FileManager.default.contents(atPath: url.path).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func theDefaultIsSecurityVaultInDocumentsAndAChosenFolderWins() throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let home = try Self.scratchHome(); defer { try? FileManager.default.removeItem(at: home) }
        let backup = Self.backup(rig, home: home)
        #expect(backup.folder.path == home.appendingPathComponent("Documents/Security/Vault").path)
        rig.defaults.set("/Volumes/Spare/Vault Backups", forKey: VaultBackup.folderKey)
        #expect(backup.folder.path == "/Volumes/Spare/Vault Backups")
    }

    /// The check's log line says synced or not, and nothing of where the folder is.
    @Test func checkingTheFolderLogsWhetherItSyncsAndNothingOfWhereItIs() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let token = "qorvessa\(UUID().uuidString.prefix(8))"
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(token)
        let backup = Self.backup(rig, home: home)
        let log = LogCapture()
        let synced = VaultFolderProbe(exists: { _ in true }, isUbiquitous: { _ in true }, linkedFolders: { [:] })
        let notSynced = VaultFolderProbe(exists: { _ in true }, isUbiquitous: { _ in false }, linkedFolders: { [:] })

        #expect(await backup.folderSyncsWithICloud(probe: synced))
        #expect(await !backup.folderSyncsWithICloud(probe: notSynced))
        #expect(await log.holds(.info, containing: "Vault: the backup folder syncs with iCloud Drive"))
        #expect(await log.holds(.info, containing: "Vault: the backup folder does not sync with iCloud Drive"))
        #expect(await !log.holds(containing: token), "the folder's path is never logged")
    }

    // MARK: Moving the old default's backups

    /// Every backup in the old default moves, by its own name; what is not a backup stays, and so
    /// does the folder holding it.
    @Test func theOldDefaultsBackupsMoveAndNothingElseDoes() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let home = try Self.scratchHome(); defer { try? FileManager.default.removeItem(at: home) }
        let backup = Self.backup(rig, home: home)
        let old = backup.formerDefaultFolder
        try Self.put("first", "Vault Backup 2026-11-02.scvault", in: old)
        try Self.put("second", "Vault Backup 2026-11-02 2.scvault", in: old)
        try Self.put("third", "Vault Backup 2026-11-09.scvault", in: old)
        try Self.put("mine", "notes.txt", in: old)
        let log = LogCapture()

        #expect(backup.moveFromFormerDefault() == 3)
        let new = backup.folder
        #expect(Self.names(in: new) == ["Vault Backup 2026-11-02 2.scvault", "Vault Backup 2026-11-02.scvault",
                                        "Vault Backup 2026-11-09.scvault"])
        #expect(Self.text(new.appendingPathComponent("Vault Backup 2026-11-02.scvault")) == "first")
        #expect(Self.text(new.appendingPathComponent("Vault Backup 2026-11-02 2.scvault")) == "second")
        #expect(Self.names(in: old) == ["notes.txt"])
        #expect(await log.holds(.info, containing: "Vault: moved 3 backup(s) to the new backup folder"))
        #expect(await !log.holds(containing: home.lastPathComponent), "no folder or file name in the log")
        #expect(backup.moveFromFormerDefault() == 0, "a second look finds nothing to move")
    }

    /// A name the new folder has already is never written over: the moved one goes beside it. The
    /// emptied old folder goes, Finder's leftovers with it, and so does an empty `Backups`.
    @Test func aNameTheNewFolderHasMovesBesideItAndTheEmptiedFoldersGo() throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let home = try Self.scratchHome(); defer { try? FileManager.default.removeItem(at: home) }
        let backup = Self.backup(rig, home: home)
        let old = backup.formerDefaultFolder, new = backup.folder
        try Self.put("old", "Vault Backup 2026-11-16.scvault", in: old)
        try Self.put("", ".DS_Store", in: old)
        try Self.put("new", "Vault Backup 2026-11-16.scvault", in: new)

        #expect(backup.moveFromFormerDefault() == 1)
        #expect(Self.text(new.appendingPathComponent("Vault Backup 2026-11-16.scvault")) == "new")
        #expect(Self.text(new.appendingPathComponent("Vault Backup 2026-11-16 2.scvault")) == "old")
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(!FileManager.default.fileExists(atPath: old.deletingLastPathComponent().path))
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("Documents").path))
    }

    /// `Backups` holding something else of the owner's stays.
    @Test func aBackupsFolderHoldingAnythingElseStays() throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let home = try Self.scratchHome(); defer { try? FileManager.default.removeItem(at: home) }
        let backup = Self.backup(rig, home: home)
        let old = backup.formerDefaultFolder
        try Self.put("old", "Vault Backup 2026-11-16.scvault", in: old)
        try Self.put("photos", "Photos.zip", in: old.deletingLastPathComponent())

        #expect(backup.moveFromFormerDefault() == 1)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(Self.names(in: old.deletingLastPathComponent()) == ["Photos.zip"])
    }

    /// A folder chosen is the owner's: the old default's backups stay where they are.
    @Test func aChosenFolderLeavesTheOldDefaultAlone() throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        let home = try Self.scratchHome(); defer { try? FileManager.default.removeItem(at: home) }
        let backup = Self.backup(rig, home: home)
        let old = backup.formerDefaultFolder
        try Self.put("old", "Vault Backup 2026-11-16.scvault", in: old)
        rig.defaults.set(home.appendingPathComponent("Chosen").path, forKey: VaultBackup.folderKey)

        #expect(backup.moveFromFormerDefault() == 0)
        #expect(Self.names(in: old) == ["Vault Backup 2026-11-16.scvault"])
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("Documents/Security").path))
    }

    /// The weekly backup moves them first, so today's moved backup keeps its name and the new one
    /// goes beside it.
    @Test func aBackupMovesTheOldDefaultsBackupsFirst() async throws {
        let rig = try Rig(); defer { rig.cleanUp() }
        try rig.seed([VaultBackupTests.mortgage])
        let home = try Self.scratchHome(); defer { try? FileManager.default.removeItem(at: home) }
        let backup = Self.backup(rig, home: home)
        try backup.setPassphrase(VaultBackupTests.phrase)
        let today = VaultBackup.fileName(rig.clock.now)
        try Self.put("today's, moved", today, in: backup.formerDefaultFolder)

        let url = try await backup.write([VaultBackupTests.mortgage])
        #expect(url.deletingLastPathComponent().path == backup.folder.path)
        #expect(url.lastPathComponent == (today as NSString).deletingPathExtension + " 2.scvault")
        #expect(Self.text(backup.folder.appendingPathComponent(today)) == "today's, moved")
        #expect(!FileManager.default.fileExists(atPath: backup.formerDefaultFolder.path))
        #expect(try await backup.read(url).get().entries == [VaultBackupTests.mortgage])
    }
}

/// A file manager whose home is a scratch folder, so a backup's default folder and the old default
/// are a case's own. At file scope, outside the suite's main actor, as `FileManager` is not.
private final class ScratchHome: FileManager, @unchecked Sendable {
    let home: URL
    init(_ home: URL) {
        self.home = home
        super.init()
    }
    override var homeDirectoryForCurrentUser: URL { home }
}
