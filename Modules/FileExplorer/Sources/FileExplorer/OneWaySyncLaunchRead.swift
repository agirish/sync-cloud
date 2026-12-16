//
//  OneWaySyncLaunchRead.swift
//  SyncCloud
//

import Foundation
import Sync

/// What ``OneWaySyncController/reload()`` reads from disk: the record with its state, the files
/// you stopped syncing, and, for a record that is ready, which Mac its marker in Dropbox names.
struct OneWaySyncSavedRead: Sendable {
    var saved: OneWaySyncSavedRecord
    var exclusions: OneWaySyncExclusions?
    var marker: OneWaySyncMarkerCheck?

    /// Reads it on any thread, checking the record against this Mac with `account` as its Dropbox
    /// account folder.
    static func read(_ store: OneWaySyncStore, account: String) -> OneWaySyncSavedRead {
        let saved = store.loadRecord(on: .current(dropboxAccountFolder: account))
        var marker: OneWaySyncMarkerCheck?
        if case .ready(let record, _, _) = saved {
            marker = OneWaySyncController.marker(for: record).check(hardwareID: OneWaySyncBinding.platformUUID() ?? "")
        }
        return OneWaySyncSavedRead(saved: saved, exclusions: store.loadExclusions().value, marker: marker)
    }
}

/// The launch's read of what one-way sync saved: begun off the main thread as the app starts
/// (`App.init`), and taken by ``OneWaySyncController/start()`` about a second later. The record of
/// 16 folders is 7 MB of JSON, and reading it on the main thread at launch took 90 ms of a quiet
/// Mac's time and several times that under load: with the rest of the launch, a stall.
final class OneWaySyncLaunchRead: @unchecked Sendable {
    static let shared = OneWaySyncLaunchRead()

    private let lock = NSLock()
    private var begun = false
    private var pending: (store: OneWaySyncStore, work: DispatchWorkItem)?
    private var result: OneWaySyncSavedRead?

    /// Starts reading `store`, once: SwiftUI may run `App.init` again. `read` is a test's way in.
    func begin(_ store: OneWaySyncStore, read: @escaping @Sendable (OneWaySyncStore) -> OneWaySyncSavedRead = {
        OneWaySyncSavedRead.read($0, account: OneWaySyncSetup.dropboxAccountFolder()?.path ?? "")
    }) {
        lock.lock(); defer { lock.unlock() }
        guard !begun else { return }
        begun = true
        let work = DispatchWorkItem(qos: .userInitiated) { [self] in
            let done = read(store)
            lock.withLock { result = done }
        }
        pending = (store, work)
        DispatchQueue.global(qos: .userInitiated).async(execute: work)
    }

    /// The read begun for `store`, waited for while it still runs (the wait lends it the caller's
    /// priority); nil when none was begun for that store, or it was taken already.
    func take(for store: OneWaySyncStore) -> OneWaySyncSavedRead? {
        lock.lock()
        guard let pending, pending.store.directory == store.directory else {
            lock.unlock()
            return nil
        }
        self.pending = nil
        lock.unlock()
        pending.work.wait()
        return lock.withLock {
            defer { result = nil }
            return result
        }
    }
}
