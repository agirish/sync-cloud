import Foundation
import Testing
@testable import Sync

/// The contract of the thread-blocking parks, and of the budget that stops them taking the whole
/// cooperative pool at once — see `docs/flaky-tests.md`, "Every gate parks at once, on the pool
/// their releases need".
///
/// A gate that never engages and one that engages and is released look the same from outside, and
/// quietly disengaging the gates would turn every suite green. The three tests under "The park's
/// two halves" pin both directions and the detector that tells them apart.
@Suite struct ParkBudgetTests {

    /// Polls off the main actor. `waitUntil` is `@MainActor` and these tests are not: what they
    /// wait for is a plain thread finishing its bookkeeping, not a main-actor turn.
    private func waitForCondition(_ what: Comment, timeout: TimeInterval = 5,
                                  sourceLocation: SourceLocation = #_sourceLocation,
                                  _ condition: @Sendable () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        #expect(condition(), what, sourceLocation: sourceLocation)
    }

    // MARK: - The park's two halves

    /// The park engages, is released, and records no timeout. Driven from a serial queue of its own,
    /// not the cooperative pool, so it takes no thread from the pool it protects and needs no
    /// `.parksAThread`. Nor `DispatchQueue.global()`: that pool does not overcommit, and a package
    /// run can keep it from starting the park for seconds (`docs/flaky-tests.md`, "A file presenter
    /// whose answer waited for a GCD thread past the writer's deadline"), past `awaitSignal`'s 5 s,
    /// which starts at once on a queue of its own.
    @Test func aParkThatIsReleasedRecordsNoTimeout() async {
        let gate = ParkGate()
        DispatchQueue(label: "ParkBudgetTests.park").async { gate.park(timeout: 5) }
        await awaitSignal(gate.entered, timeout: 5, "the park never engaged")
        #expect(gate.didPark, "a park that engaged must say so")
        gate.release.signal()
        await waitForCondition("the parked call returns") { !gate.isParked }
        #expect(!gate.releasedByTimeout, "a park that was released must not record a timeout")
    }

    /// The bound expires, and that is recorded too. Fails if the assignment behind
    /// `releasedByTimeout` is deleted, which every consumer's `#require` would miss. The expiry
    /// hook runs too, once, naming this test, before the park lets go; replaced here so a
    /// deliberate expiry costs no `sample` (``GateExpiryEvidence``).
    @Test func aParkThatIsNeverReleasedRecordsItsTimeout() async {
        let expiries = LockedBox<[(test: String?, stillParked: Bool)]>([])
        let parked = LockedBox<ParkGate?>(nil)
        let gate = ParkGate { test, _ in
            expiries.withLock { $0.append((test, parked.withLock { $0 }?.isParked ?? false)) }
        }
        parked.withLock { $0 = gate }
        DispatchQueue(label: "ParkBudgetTests.park").async { gate.park(timeout: 0.2, turns: 0) }
        await awaitSignal(gate.entered, timeout: 5, "the park never engaged")
        // Deliberately never signalled.
        await waitForCondition("the parked call gives up") { !gate.isParked }
        #expect(gate.releasedByTimeout, "a park that reached its bound must record the expiry")
        #expect(gate.didPark)
        let seen = expiries.withLock { $0 }
        #expect(seen.count == 1, "the expiry hook ran \(seen.count) times")
        #expect(seen.first?.stillParked == true, "the evidence must be taken before the park lets go")
        #expect(seen.first?.test?.contains("aParkThatIsNeverReleasedRecordsItsTimeout") == true,
                "the hook must name the test that built the gate, not \(String(describing: seen.first?.test))")
    }

    /// A park its test left behind runs out after the test has ended, in a run that may be green,
    /// and must not spend the process's one capture (`GateExpiryEvidence`). The trait records the
    /// running test, and a gate's expiry after its test has ended returns at once: a capture would
    /// take at least `sample`'s 2 s.
    @Test(.parksAThread) func aParkLeftBehindByAnEndedTestTakesNoEvidence() {
        #expect(GateExpiryEvidence.isRunning(GateExpiryEvidence.currentTest),
                "`.parksAThread` did not record this test as running")
        #expect(!GateExpiryEvidence.hasEnded(GateExpiryEvidence.currentTest))
        #expect(!GateExpiryEvidence.hasEnded("never-seen-\(UUID())"), "an unknown test counted as ended")

        let ended = "ended-\(UUID())"
        GateExpiryEvidence.testBegan(ended)
        GateExpiryEvidence.testEnded(ended)
        #expect(GateExpiryEvidence.hasEnded(ended))
        let start = ContinuousClock.now
        GateExpiryEvidence.capture("ParkBudgetTests' left-behind park", test: ended)
        #expect(ContinuousClock.now - start < .seconds(1), "a left-behind park's expiry took evidence")
    }

    /// A gate that never parks never signals `entered`, which is what makes a disengaged gate
    /// detectable: `releasedByTimeout` is false then too, so the consumer's `awaitSignal` on
    /// `entered` is the assertion that fails.
    @Test func aGateThatNeverParksNeverSignalsEntered() {
        let gate = ParkGate()
        #expect(gate.entered.wait(timeout: .now()) == .timedOut,
                "an unparked gate signalled `entered`, so nothing tells it from a held one")
        #expect(!gate.didPark)
        #expect(!gate.releasedByTimeout)
    }

    // MARK: - The budget

    @Test func theBudgetAdmitsNoMoreThanItsWidthAtOnce() async {
        let budget = ParkThreadBudget()
        for _ in 0..<parkThreadBudget { await budget.reserve(1) }
        #expect(await budget.inFlight == parkThreadBudget)

        // One more does not fit; it suspends until something is handed back.
        let extra = Task { await budget.reserve(1) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(await budget.inFlight == parkThreadBudget, "the budget admitted more than its width")

        await budget.relinquish(1)
        await extra.value
        #expect(await budget.inFlight == parkThreadBudget)
        #expect(await budget.highWaterMark == parkThreadBudget)
    }

    /// A reservation wider than the whole budget is admitted alone rather than deadlocking. Two
    /// real tests need this on a ten-core machine, where the budget is 2: the six-wide hash window
    /// in `FileSyncManagerDuplicatesTests` and the four-worker rendezvous in
    /// `BulkSyncCancellationAndReservationTests`.
    @Test func aReservationWiderThanTheBudgetIsAdmittedAlone() async {
        let budget = ParkThreadBudget()
        await budget.reserve(parkThreadBudget + 4)
        #expect(await budget.inFlight == parkThreadBudget + 4)
        await budget.relinquish(parkThreadBudget + 4)
        #expect(await budget.inFlight == 0)
    }

    /// FIFO, so a wide reservation is not starved by narrow ones queueing behind it. Without the
    /// ticket, `held == 0` never comes under a steady stream of one-thread tests, and the widest
    /// test reaches its bound.
    @Test func aWideReservationIsNotOvertakenByNarrowOnesBehindIt() async {
        let budget = ParkThreadBudget()
        await budget.reserve(1)                              // something is already in flight
        let order = LockedBox<[String]>([])

        let wide = Task { await budget.reserve(99); order.withLock { $0.append("wide") } }
        try? await Task.sleep(nanoseconds: 50_000_000)       // let `wide` take the earlier ticket
        let narrow = Task { await budget.reserve(1); order.withLock { $0.append("narrow") } }
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(order.withLock { $0 }.isEmpty, "neither may enter while the first reservation is held")

        // Bounded waits, not `await wide.value`: without FIFO the wide reservation waits for a
        // `held` that never comes, and joining it would hang the package run instead of failing.
        await budget.relinquish(1)
        await waitForCondition("the wide reservation is admitted first") {
            order.withLock { $0 }.first == "wide"
        }
        #expect(order.withLock { $0 } == ["wide"], "the narrow reservation overtook the wide one")
        await budget.relinquish(99)
        await waitForCondition("and the narrow one follows it in") { order.withLock { $0 }.count == 2 }
        #expect(order.withLock { $0 } == ["wide", "narrow"])
        _ = (wide, narrow)
    }

    /// The bound is bounded, and says so: a reservation that can never be served goes ahead rather
    /// than hanging the package run, and reports why, so a limiter that stopped limiting doesn't
    /// look like one that works. The time limit is because without the give-up check this test
    /// would hang rather than fail.
    @Test(.timeLimit(.minutes(1))) func aReservationThatCanNeverBeServedGivesUpAndSaysSo() async {
        let said = LockedBox<[String]>([])
        let budget = ParkThreadBudget(giveUpAfter: .milliseconds(200), giveUpTurns: 10,
                                      report: { m in said.withLock { $0.append(m) } })
        await budget.reserve(parkThreadBudget)      // fills it, and nothing gives it back
        await budget.reserve(parkThreadBudget)
        #expect(await budget.inFlight == parkThreadBudget * 2,
                "having given up, the reservation must go ahead rather than hang")
        let reported = said.withLock { $0 }
        #expect(reported.count == 1, "the give-up must be reported exactly once")
        #expect(reported.first?.contains("ungoverned") == true,
                "the report must say what happened, not merely that something did: \(reported)")
    }

    /// A give-up in a real run is a test failure, not a silent one. Read off the source rather than
    /// triggered, since triggering it would leave a known issue on every package run's summary.
    @Test func theGiveUpDefaultsToARealTestFailure() throws {
        let source = try Self.testSources.first { $0.name == "TestSupport.swift" }?.text
        let text = try #require(source)
        let ctor = try #require(text.range(of: "init(giveUpAfter: Duration"),
                                "`ParkThreadBudget`'s initialiser was renamed — this scan measures nothing")
        let decl = String(text[ctor.lowerBound...].prefix(240))
        #expect(decl.contains("Issue.record"), """
            the default give-up reporter no longer records a test failure, so a wedged budget would \
            go unreported: \(decl)
            """)
    }

    // MARK: - Adoption: the two ways this fix rots

    /// Directory of this target's sources.
    private static var testSources: [(name: String, text: String)] {
        get throws {
            let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
                .filter { $0.hasSuffix(".swift") }.sorted()
            return try names.map { ($0, try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8)) }
        }
    }

    /// Every stand-in in this target that holds a seam call by blocking the calling thread. A test
    /// that builds one must declare it, because production reaches those seams from `Task.detached`
    /// and the thread it blocks is a cooperative-pool thread. Names are a weak key (`GateFileManager`
    /// is one letter from `GatedFileManager`; `SamplerObservedTrash` isn't gate-shaped at all), so
    /// the second scan below works from the source instead.
    private static let threadBlockingGates = [
        "ParkGate", "FirstStatGate", "FirstOpGate",
        "GatedFileManager", "GateFileManager", "DestinationStatGate", "BarrierCancelGate",
        "GatedWalkFileManager", "GatingFileManager", "SamplerObservedTrash", "LeftStatGate", "TailSampler",
    ]

    /// Rot #1: a new gated test that forgets the trait. It would pass on its own and cost the whole
    /// package run a pool thread at the moment every suite starts.
    @Test func everyTestThatBuildsAThreadBlockingGateDeclaresIt() throws {
        var undeclared: [String] = []
        var checked = 0
        for (name, text) in try Self.testSources where name != "ParkBudgetTests.swift" {
            let lines = text.components(separatedBy: "\n")
            for (i, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                // Locals only. A stored property (`private let gate = ParkGate()`) belongs to a
                // gate's own implementation, not to a test that uses one.
                guard trimmed.hasPrefix("let ") || trimmed.hasPrefix("var ") else { continue }
                guard Self.threadBlockingGates.contains(where: { trimmed.contains("= \($0)(") }) else { continue }
                // The nearest `@Test` above it is the test that owns the construction.
                guard let attr = lines[..<i].lastIndex(where: { $0.contains("@Test") }) else { continue }
                checked += 1
                if !lines[attr].contains("parksAThread") && !lines[attr].contains("parksThreads") {
                    undeclared.append("\(name):\(attr + 1) \(lines[attr].trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        // Non-vacuity: a wholesale rename would leave this scan matching nothing, which passes.
        #expect(checked >= 20, "the gate scan found only \(checked) constructions — it has stopped matching")
        #expect(undeclared.isEmpty, """
            these tests build a gate that blocks a cooperative-pool thread but do not declare it \
            with `.parksAThread` / `.parksThreads(n)`:
            \(undeclared.joined(separator: "\n"))
            """)
    }

    /// Rot #2: a new park primitive nobody registered. A list is only as complete as its last edit,
    /// so this half works from the source: every thread-blocking wait in the target must be one of
    /// these known lines. A new blocking wait or sleep is when to decide whether its test owes a
    /// reservation.
    @Test func everyThreadBlockingWaitInThisTargetIsAccountedFor() throws {
        // file → the distinct blocking-wait lines it is allowed to contain, and why each is fine.
        let known: [String: Set<String>] = [
            // `awaitSignal`'s wait runs on a serial queue of its own: neither the cooperative pool
            // nor GCD's global one, which does not overcommit and can start a block seconds late in
            // a package run. The two parks are the gates' own; their tests declare them.
            "TestSupport.swift": [
                "let signalled = semaphore.wait(until: deadline)",    // awaitSignal
                "let expired = !release.wait(until: deadline)",       // ParkGate.park
                "if !release.wait(until: deadline) {",                // FirstStatGate
                "if self.wait(timeout: .now() + 0.05) == .success { return true }",   // wait(until:)'s slice
                // SYNC_TESTS_POOL_WIDTH's hold: a pool thread kept from the run on purpose, so the
                // pool is as narrow as a hosted runner's. Never reached without that variable.
                "private func holdAPoolThreadForTheRun() { DispatchSemaphore(value: 0).wait() }",
            ],
            // `LeftStatGate`'s stat, waiting for the right side's first check, and that check,
            // waiting to be cancelled: each blocks a read's pool thread for milliseconds, until
            // another pool thread ends it. Bounded at 10 s; its test declares `.parksAThread`.
            "FileContentVerifierTests.swift": [
                "if p == path, rightIsChecking.wait(timeout: .now() + 10) == .timedOut {",
                "while !Task.isCancelled && Date() < deadline { usleep(1000) }",
            ],
            "DeepFolderIdentityTests.swift": [
                "Thread.sleep(forTimeInterval: 0.005)",                   // brief: a scheduling nudge
            ],
            "ProgressAccountingTests.swift": ["if gate.wait(timeout: .now() + 10) == .timedOut {"],
            // `GateFileManager` parks the landing's executor thread, a cooperative-pool one
            // (`enqueueFileOperation` runs in `Task.detached`). Both its tests declare
            // `.parksAThread`; the test-side wait is `awaitSignal`, under TestSupport.swift above.
            "RestructureApplyGuardTests.swift": [
                "if !release.wait(until: TurnDeadline(seconds: 10, turns: parkTurnFloor)) {",
            ],
            "MergeUndoPromiseTests.swift": ["if !release.wait(until: TurnDeadline(seconds: 10, turns: parkTurnFloor)) {"],
            "BulkSyncCancellationAndReservationTests.swift": [
                "if barrier.wait(timeout: .now() + 30) == .timedOut { recordTimeout() }",
                "Thread.sleep(forTimeInterval: 0.005)",
            ],
            "FileSyncManagerDuplicatesTests.swift": ["if mustWait { semaphore.wait() }"],
            "ScanSupersedenceTests.swift": ["mockFM.enumeratorDelay = 0.05"],
            // `MockFileManager`'s per-entry sleep blocks the walk's thread too, but its length is
            // set at the call sites, so those are registered as well. The one there is
            // (ScanSupersedenceTests, above) runs 50 ms per entry and always finishes on its own,
            // so it holds no reservation; a gate is held until its test lets go.
            "MockFileManager.swift": ["Thread.sleep(forTimeInterval: enumeratorDelay)"],
            "MergeCancelMidCopyTests.swift": ["Thread.sleep(forTimeInterval: 0.005)"],
            // `ScriptedObservedCopy` polls for the run's Progress from the copying worker, a pool
            // thread, until the test installs it (a `TurnDeadline` of 30 s and `parkTurnFloor`
            // turns, recorded when it runs out). Its bulk test declares `.parksAThread`; the
            // transfer test never reaches the poll.
            "ObservedCopyTests.swift": ["while progressBox.withLock({ $0 }) == nil, !deadline.hasPassed { Thread.sleep(forTimeInterval: 0.005) }"],
            // `SamplerObservedTrash`'s rendezvous: the trash blocks its pool thread until the
            // main-actor observation it enqueued signals back. Bounded in seconds and turns,
            // records its expiry, and its test declares `.parksAThread`.
            "MergeUndoGroupingAndGateTests.swift": ["if !sampled.wait(until: deadline) {"],
            // `TailSampler`'s rendezvous, the same shape: an off-main read blocks its pool thread
            // until the main-actor sample it enqueued signals back, and its trash blocks until the
            // Stop it enqueued has run. Bounded in seconds and turns, each records its expiry, and
            // every test that builds one declares `.parksAThread`.
            "RunTailLockTests.swift": ["if !done.wait(until: deadline) {", "if !stopped.wait(until: deadline) {"],
            // The MAIN thread, on purpose: holding the main actor is what that test measures. Not a
            // pool thread, so no reservation; bounded, and running out is the failure it records.
            "ColdScanStartsOffTheMainActorTests.swift": ["semaphore.wait(timeout: .now() + timeout)"],
            // The MAIN thread again: `dittoRunsHoldNoPoolThread` checks that a detached job still
            // runs while every ditto is held, and a poll would itself need the pool. Bounded at 30 s.
            "ArchiveItemsTests.swift": ["semaphore.wait(timeout: .now() + seconds) == .success"],
            // A volume that never answers, for `RestructureRootMap.whyGone`'s bound: production runs
            // the probe on a serial queue of its own, not the cooperative pool; released by the
            // test's `defer`, bounded at 10 s.
            "RestructureRootHistoryTests.swift": [
                "probe: { _, _ in _ = stuck.wait(timeout: .now() + 10); return true })",
            ],
            // The killed lock holder's "held" line: on `DispatchQueue.global`, GCD's pool, not the
            // cooperative one. GCD can start it seconds late; the 30 s count from when it starts.
            "OneWaySyncWritersTests.swift": [
                "DispatchQueue.global().async { done.resume(returning: read.wait(timeout: .now() + 30) == .success) }",
            ],
            // The coordination deadline, and Stop during a hash's download wait: a detached Thread
            // (not the pool) holds a coordinated write until released, bounded at 60 s and 40 s;
            // the tests' own two waits are bounded at 30 s and each declares `.parksAThread`, since
            // a coordinated read blocks its thread too.
            "OneWaySyncWriterTests.swift": [
                "#expect(holding.wait(timeout: .now() + 30) == .success)",
                "#expect(done.wait(timeout: .now() + 30) == .success)",
                "_ = release.wait(timeout: .now() + 60)",
                "_ = release.wait(timeout: .now() + 40)",
            ],
            // A hung upload read: it runs on `OneWaySyncUploads.readQueue`, a dispatch queue, never
            // the pool; bounded at 30 s and released by the test. The other wait is on
            // `DispatchQueue.global`, GCD's pool, not the cooperative one: bounded at 30 s, counted
            // from when GCD starts it, which can be seconds late.
            "OneWaySyncDropboxGateTests.swift": [
                "reading: { _ in _ = release.wait(timeout: .now() + 30); return .upload(.uploaded) }, documentID: { _ in 1 })",
                "reading: { _ in started.signal(); _ = release.wait(timeout: .now() + 30); return .upload(.uploaded) },",
                "DispatchQueue.global().async { _ = started.wait(timeout: .now() + 30); continuation.resume() }",
            ],
            // A listing whose provider doesn't answer, for `DatalessFolderReads`' threads: it runs
            // on the reads' own dispatch thread, never the cooperative pool or GCD's global one;
            // bounded at 30 s and `parkTurnFloor` turns, and released by the test.
            "DatalessFolderReadThreadsTests.swift": [
                "{ counts.start(); let answered = hold.wait(until: TurnDeadline(seconds: 30, turns: parkTurnFloor)); counts.end(); return answered }",
            ],
            // `OneThreadExecutor`'s wait for its probe job: on a serial queue of its own, neither
            // the cooperative pool nor GCD's global one, so nothing starts it late; bounded at 5 s.
            // The parks it measures are `ParkGate`'s, and every test that uses it declares
            // `.parksAThread`.
            "UnansweredListingTests.swift": [
                "done.resume(returning: ran.wait(timeout: .now() + 5) == .success)",
            ],
        ]
        var found: [String: Set<String>] = [:]
        for (name, text) in try Self.testSources where name != "ParkBudgetTests.swift" {
            for raw in text.components(separatedBy: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard !line.hasPrefix("//") && !line.hasPrefix("///") else { continue }
                let blocks = line.contains("Thread.sleep(forTimeInterval:") || line.contains("usleep(")
                    || line.contains("enumeratorDelay = ")
                    || (line.contains(".wait(") && !line.contains("await ") && !line.contains("waitUntil"))
                if blocks { found[name, default: []].insert(line) }
            }
        }
        for (file, lines) in found.sorted(by: { $0.key < $1.key }) {
            let allowed = known[file] ?? []
            #expect(lines.subtracting(allowed).isEmpty, """
                \(file) has a thread-blocking wait this scan does not know about:
                \(lines.subtracting(allowed).sorted().joined(separator: "\n"))
                A park that blocks a cooperative-pool thread needs its test to declare \
                `.parksAThread`; register the line here once you have decided which it is.
                """)
        }
        for (file, lines) in known where !lines.subtracting(found[file] ?? []).isEmpty {
            // A registered line that no longer exists means the scan guards less than it claims,
            // the same silent shrink `#expect(checked >= 20)` guards against above.
            Issue.record("""
                \(file) no longer contains \(lines.subtracting(found[file] ?? []).sorted()); \
                drop it from this scan's registry.
                """)
        }
    }
}
