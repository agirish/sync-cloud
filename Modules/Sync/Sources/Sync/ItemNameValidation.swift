import Foundation

// MARK: - File/folder name validation (pure, shared by the engine and the UI prompts)

extension FileSyncManager {
    /// Checks whether `name` is usable as a single file or folder name: a reason for an alert, or
    /// `nil` when acceptable. `renameItem` and `createFolder` append the name to a directory URL, so
    /// "/" would address another location and "." or ".." would leave the folder (`moveItem`
    /// resolves ".." in destinations). ":" is refused as in Finder, which maps it to "/". A leading
    /// dot is fine.
    public nonisolated static func validateItemName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "A name is required."
        }
        if trimmed == "." || trimmed == ".." {
            return "“\(trimmed)” can’t be used as a name."
        }
        if trimmed.contains("/") {
            return "Names can’t contain “/”."
        }
        if trimmed.contains(":") {
            return "Names can’t contain “:”."
        }
        if trimmed.contains("\0") {
            return "Names can’t contain that character."
        }
        // The disk's limit, counted as the disk counts it: 255 UTF-16 units of the decomposed form
        // a path sends (é is two). Otherwise a long name fails only at the write, as "invalid".
        if name.decomposedStringWithCanonicalMapping.utf16.count > 255 {
            return "Names can’t be longer than 255 characters."
        }
        return nil
    }

    /// Whether something already has `name` in `parent`: a folder, a file or a link, a dangling
    /// one included (read without following it), as the volume compares names. Every New Folder
    /// and rename prompt asks this, so a name one calls free the other doesn't call taken.
    public nonisolated static func itemNameIsTaken(_ name: String, in parent: String,
                                                   fileManager fm: FileManaging) -> Bool {
        entryExists(atPath: (parent as NSString).appendingPathComponent(name), fileManager: fm)
    }

    /// Whether anything sits at `path`, a dangling link included: what "keep both" asks before it
    /// numbers a name. `fileExists` alone follows the link, says free, and the move then fails on it.
    nonisolated static func entryExists(atPath path: String, fileManager fm: FileManaging) -> Bool {
        fm.fileExists(atPath: path) || (try? fm.attributesOfItem(atPath: path)) != nil
    }
}
