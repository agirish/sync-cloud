import Foundation
import Testing
@testable import FileExplorer

/// `MainThreadStallWatch` takes one stack per stall and says where it put it.
///
/// Driven over a private serial queue rather than the main one: a 1.5 s sleep on the main thread
/// would stall every other suite's main-actor work in the same process. The watch treats any queue
/// the same way, and is told which thread the stall is on. The real `/usr/bin/sample` runs against
/// this test process.
@Suite(.serialized) struct MainThreadStallWatchTests {

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func append(_ line: String) { lock.withLock { lines.append(line) } }
        var stalls: [String] { lock.withLock { lines.filter { $0.hasPrefix("[stall] main thread went") } } }
        var all: [String] { lock.withLock { lines } }
        private var port: thread_act_t?
        var thread: thread_act_t? {
            get { lock.withLock { port } }
            set { lock.withLock { port = newValue } }
        }
    }

    /// A watch over `queue` reporting into fresh `Lines`, its stacks going to a fresh directory the
    /// caller removes. Beat 0.2 s, `tweak` sets the rest; not started. `thread` defaults to the
    /// one `Lines` records.
    private static func watch(queue: DispatchQueue, thread: (@Sendable () -> thread_act_t?)? = nil,
                              _ tweak: (inout MainThreadStallWatch.Configuration) -> Void)
        -> (watch: MainThreadStallWatch, lines: Lines, directory: URL,
            configuration: MainThreadStallWatch.Configuration) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("stall-watch-\(UUID().uuidString)", isDirectory: true)
        var configuration = MainThreadStallWatch.Configuration()
        configuration.directory = directory
        configuration.beat = 0.2
        tweak(&configuration)
        let lines = Lines()
        let watch = MainThreadStallWatch(configuration: configuration, queue: queue,
                                         thread: thread ?? { lines.thread }, report: { _, line in lines.append(line) })
        return (watch, lines, directory, configuration)
    }

    @Test("An idle queue yields nothing; a 3 s stall yields one line and one stack of it")
    func aStallLeavesOneLineAndOneStack() async throws {
        let queue = DispatchQueue(label: "stall-watch-test")
        let (watch, lines, directory, _) = Self.watch(queue: queue) {
            $0.minimumGap = 0
            $0.perSession = 10
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        watch.start()
        defer { watch.stop() }

        // The control: answered heartbeats are not stalls, however many go by.
        try await Task.sleep(for: .seconds(2))
        #expect(lines.stalls.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.path))

        queue.async {
            lines.thread = pthread_mach_thread_np(pthread_self())
            // 3 s, not 1.5: noticed 1.0–1.2 s in, a 1.5 s stall would leave a loaded runner only a
            // few hundred milliseconds to take its first stack.
            Thread.sleep(forTimeInterval: 3)
        }

        // The sample records 2 s and then symbolicates; bounded, never open-ended.
        let deadline = Date().addingTimeInterval(45)
        while lines.stalls.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        // Long enough for a second, wrongful sample to have been started and reported.
        try await Task.sleep(for: .seconds(3))

        let stalls = lines.stalls
        #expect(stalls.count == 1, "\(stalls)")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        #expect(files.count == 1, "\(files)")
        let line = try #require(stalls.first)
        let file = try #require(files.first)
        #expect(line.contains("Stack: \(directory.appendingPathComponent(file).path)"), "\(line)")
        // The line gives the stall's length, or says it is still going and then ends it.
        #expect(line.contains("— it lasted ") || line.contains("— still stalled "), "\(line)")
        let stack = try String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8)
        // The stack is OF the stall: the in-process half, taken the moment it was noticed, has the
        // sleep in it. `sample`'s stacks are not asserted on: it attaches half a second late, which
        // is why the in-process half exists, and a short stall can be over by then.
        let inProcess = try #require(stack.components(separatedBy: "---- /usr/bin/sample").first)
        #expect(inProcess.contains("Main thread, sampled in-process"), "\(inProcess.prefix(300))")
        #expect(inProcess.contains("__semwait_signal") || inProcess.contains("nanosleep"),
                "the in-process stacks missed the stall: \(inProcess.prefix(1500))")
        // `sample`'s half is closed one of two ways, both the watch's: its report, or the watch
        // stopping it after `sampleSeconds + sampleGrace`. On a loaded 3-vCPU VM `sample`
        // symbolicates past that grace (docs/flaky-tests.md), a wall clock no test wait can close.
        // Not "still running" (the file was never finished) nor "wrote nothing" (it failed).
        let stopped = stack.contains("---- /usr/bin/sample did not finish in time and was stopped ----")
        #expect(stack.contains("Call graph") || stopped,
                "sample's half is neither its report nor the watch's stop: \(stack.suffix(300))")
        #expect(watch.samplesTaken == 1)
    }

    /// Instants on the watch's own clock, uptime, stamped from another thread.
    private final class Instants: @unchecked Sendable {
        private let lock = NSLock()
        private var stamps: [String: TimeInterval] = [:]
        static func now() -> TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000 }
        func stamp(_ name: String) { let at = Self.now(); lock.withLock { stamps[name] = at } }
        subscript(_ name: String) -> TimeInterval? { lock.withLock { stamps[name] } }
    }

    /// A queue suspended, as when the system holds the heartbeats. Resumed once, by whichever of
    /// `resume()` and the test's `defer` comes first: a queue released while suspended crashes.
    private final class HeldQueue: @unchecked Sendable {
        let queue: DispatchQueue
        private var resumed = false
        init(_ label: String) {
            queue = DispatchQueue(label: label)
            queue.suspend()
        }
        func resume() { if !resumed { resumed = true; queue.resume() } }
    }

    /// The seconds a stall line says the stall lasted.
    private static func lasted(_ line: String, _ comment: Comment? = nil,
                               sourceLocation: SourceLocation = #_sourceLocation) throws -> Double {
        let figure = try #require(line.range(of: "it lasted ").map { line[$0.upperBound...].prefix { "0123456789.".contains($0) } },
                                  comment, sourceLocation: sourceLocation)
        return try #require(Double(figure), "\(line)", sourceLocation: sourceLocation)
    }

    /// A semaphore wait outside the async context (unavailable there), bounded.
    private static func waitBriefly(_ semaphore: DispatchSemaphore) { _ = semaphore.wait(timeout: .now() + 5) }

    /// A thread idle in its own outermost run loop, entered through Foundation's `RunLoop` the way
    /// the main thread's is entered through HIToolbox. It waits for `.distantFuture`, so it never
    /// leaves the wait between samples; `perform` runs a block inside the loop, nested waits included.
    private final class RunLoopThread: Thread, @unchecked Sendable {
        private let ready = DispatchSemaphore(value: 0)
        private(set) var port: thread_act_t = 0
        private var loop: CFRunLoop?
        override func main() {
            port = pthread_mach_thread_np(pthread_self())
            loop = CFRunLoopGetCurrent()
            RunLoop.current.add(NSMachPort(), forMode: .default)   // a source, so it waits instead of returning
            ready.signal()
            while !isCancelled { _ = RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        func startAndWait() -> thread_act_t { start(); _ = ready.wait(timeout: .now() + 5); return port }
        func perform(_ block: @escaping () -> Void) {
            guard let loop else { return }
            CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue, block)
            CFRunLoopWakeUp(loop)
        }
        func finish() { cancel(); if let loop { CFRunLoopStop(loop) } }
    }

    /// The idle test has to tell "idle in the outermost run loop" from every other kernel wait —
    /// nested run loops above all, which park in the very same frames — or it would throw real
    /// stalls away.
    @Test("Only an outermost idle run loop reads as idle; nested loops, port requests, opens, sleeps and semaphores do not")
    func theRunLoopParkIsToldFromOtherWaits() async throws {
        func parked(_ port: thread_act_t) -> Bool {
            ThreadStackSampler.isParkedInRunLoop(ThreadStackSampler.snapshot(of: port), enteredFrom: "Foundation")
        }
        let idle = RunLoopThread()
        let idlePort = idle.startAndWait()
        defer { idle.finish() }
        try await Task.sleep(for: .milliseconds(300))   // into its wait
        #expect(parked(idlePort), "an idle outermost loop must read as idle — the test proves nothing otherwise")

        // A nested run loop in a private mode: the same four frames, and a real stall.
        let nested = RunLoopThread()
        let nestedPort = nested.startAndWait()
        defer { nested.finish() }
        nested.perform {
            RunLoop.current.add(NSMachPort(), forMode: RunLoop.Mode("stall-watch-private"))
            _ = CFRunLoopRunInMode(CFRunLoopMode("stall-watch-private" as CFString), 3, false)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!parked(nestedPort), "a nested run loop read as idle")

        // Nested through the same entry as the outer loop — as a modal session nests through
        // HIToolbox on the main thread — so only the second `__CFRunLoopRun` tells it apart.
        let modal = RunLoopThread()
        let modalPort = modal.startAndWait()
        defer { modal.finish() }
        modal.perform {
            RunLoop.current.add(NSMachPort(), forMode: RunLoop.Mode("stall-watch-modal"))
            _ = RunLoop.current.run(mode: RunLoop.Mode("stall-watch-modal"), before: .now + 3)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!parked(modalPort), "a loop nested through the outer loop's own entry read as idle")

        // A synchronous message-port request whose reply is slow, as an Apple Event waits.
        let name = "stall-watch.\(getpid()).\(UUID().uuidString)" as CFString
        let server = RunLoopThread()
        _ = server.startAndWait()
        defer { server.finish() }
        let made = DispatchSemaphore(value: 0)
        server.perform {
            let local = CFMessagePortCreateLocal(nil, name, { _, _, _, _ in sleep(2); return nil }, nil, nil)!
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMessagePortCreateRunLoopSource(nil, local, 0), .defaultMode)
            made.signal()
        }
        Self.waitBriefly(made)
        let client = RunLoopThread()
        let clientPort = client.startAndWait()
        defer { client.finish() }
        client.perform {
            guard let remote = CFMessagePortCreateRemote(nil, name) else { return }
            var reply: Unmanaged<CFData>?
            _ = CFMessagePortSendRequest(remote, 1, nil, 5, 5, CFRunLoopMode.defaultMode.rawValue, &reply)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!parked(clientPort), "a port request waiting on its reply read as idle")

        let lines = Lines()
        // An open that blocks in the kernel: a FIFO with no writer, read through CoreFoundation.
        let fifo = FileManager.default.temporaryDirectory.appendingPathComponent("stall-watch-\(UUID().uuidString)")
        mkfifo(fifo.path, 0o600)
        defer { unlink(fifo.path) }
        let opener = DispatchQueue(label: "stall-watch-open")
        opener.async {
            lines.thread = pthread_mach_thread_np(pthread_self())
            let stream = CFReadStreamCreateWithFile(nil, fifo as CFURL)!
            _ = CFReadStreamOpen(stream)
            CFReadStreamClose(stream)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!parked(try #require(lines.thread)), "a blocked open read as idle")
        let writer = open(fifo.path, O_WRONLY | O_NONBLOCK)   // lets the open finish
        if writer >= 0 { close(writer) }

        let gate = DispatchSemaphore(value: 0)
        lines.thread = nil
        DispatchQueue(label: "stall-watch-blocked").async {
            lines.thread = pthread_mach_thread_np(pthread_self()); _ = gate.wait(timeout: .now() + 10)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!parked(try #require(lines.thread)), "a semaphore wait read as idle")
        gate.signal()

        lines.thread = nil
        DispatchQueue(label: "stall-watch-sleeper").async {
            lines.thread = pthread_mach_thread_np(pthread_self()); Thread.sleep(forTimeInterval: 1)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!parked(try #require(lines.thread)), "a sleep read as idle")
    }

    /// A heartbeat held back by the system while the watched thread sits idle in its run loop is
    /// not a stall: no line, no file, no sample spent, and the count reaches the next real line.
    @Test("An overdue heartbeat over an idle run loop is not sampled")
    func anIdleRunLoopIsNotAStall() async throws {
        let idle = RunLoopThread()
        let port = idle.startAndWait()
        defer { idle.finish() }
        // The heartbeats queue here and never run, as when the system holds them.
        let held = HeldQueue("stall-watch-held")
        defer { held.resume() }
        let (watch, lines, directory, _) = Self.watch(queue: held.queue, thread: { port }) {
            $0.minimumGap = 0
            $0.runLoopEntry = "Foundation"
            $0.reportHeldAfter = 1
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        watch.start()
        defer { watch.stop() }
        try await Task.sleep(for: .seconds(3))
        #expect(lines.stalls.isEmpty, "\(lines.stalls)")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(watch.samplesTaken == 0)
        #expect(watch.heldWhileIdle == 1, "one held heartbeat counts once, however often it is looked at")
        held.resume()
        let deadline = Date().addingTimeInterval(5)
        while !lines.all.contains(where: { $0.contains("held by the system") }), Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(lines.all.contains { $0.contains("held by the system") && $0.contains("__CFRunLoopServiceMachPort") },
                "a held heartbeat leaves one line naming the idle stack: \(lines.all)")
    }

    /// A run of stalls costs one sample: a second, inside `minimumGap`, is not taken — and with no
    /// gap it is, which is what makes the first half mean something. The second stall is queued
    /// only after the first is reported and heartbeats are answering again, so the two are two
    /// stalls, not one long one.
    @Test("A second stall inside the gap is not sampled; with no gap it is", arguments: [600.0, 0.0])
    func theGapHoldsASecondStall(gap: TimeInterval) async throws {
        let queue = DispatchQueue(label: "stall-watch-gap-\(gap)")
        let (watch, lines, directory, _) = Self.watch(queue: queue) { $0.minimumGap = gap }
        defer { try? FileManager.default.removeItem(at: directory) }
        watch.start()
        defer { watch.stop() }
        func stall() { queue.async { lines.thread = pthread_mach_thread_np(pthread_self()); Thread.sleep(forTimeInterval: 2) } }
        func waitForStalls(_ n: Int) async throws {
            let deadline = Date().addingTimeInterval(45)
            while lines.stalls.count < n, Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        }
        stall()
        try await waitForStalls(1)
        try await Task.sleep(for: .seconds(1))   // heartbeats answer again: the first stall is over
        stall()
        if gap == 0 { try await waitForStalls(2) } else { try await Task.sleep(for: .seconds(5)) }
        #expect(watch.samplesTaken == (gap == 0 ? 2 : 1))
        #expect(lines.stalls.count == (gap == 0 ? 2 : 1), "\(lines.stalls)")
        // The one the gap held off is counted once, however many looks it got, for the next line.
        #expect(watch.stallsNotSampled == (gap == 0 ? 0 : 1))
    }

    /// A stall that follows a hold, whose heartbeat the system goes on holding after it: the line
    /// dates it from the busy look, not the hold, and ends it at the first idle stack, not when
    /// the heartbeat finally runs — here, never.
    @Test("A stall after a hold is dated by its own stacks")
    func aStallAfterAHoldIsDatedByItsOwnStacks() async throws {
        let thread = RunLoopThread()
        let port = thread.startAndWait()
        defer { thread.finish() }
        let held = HeldQueue("stall-watch-held-then-stalled")
        defer { held.resume() }
        let (watch, lines, directory, configuration) = Self.watch(queue: held.queue, thread: { port }) {
            $0.minimumGap = 0
            $0.runLoopEntry = "Foundation"
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        let instants = Instants()
        instants.stamp("armed")
        watch.start()
        defer { watch.stop() }
        try await Task.sleep(for: .seconds(2.5))          // held over an idle loop
        #expect(watch.heldWhileIdle == 1 && watch.samplesTaken == 0)
        thread.perform { instants.stamp("began"); Thread.sleep(forTimeInterval: 3); instants.stamp("ended") }
        let deadline = Date().addingTimeInterval(45)
        while lines.stalls.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        let line = try #require(lines.stalls.first, "the stall after the hold was never reported")
        let seconds = try Self.lasted(line)
        let armed = try #require(instants["armed"]), began = try #require(instants["began"])
        let ended = try #require(instants["ended"])
        // Dated from the busy look and ended at the idle stack after it, the line spans at most the
        // sleep as it ran; dated from the hold, it would add the hold. Bounded halfway between, both
        // measured here, not against a fixed wall-clock figure a loaded hosted VM overshoots.
        let slept = ended - began, hold = began - armed - configuration.beat
        #expect(seconds > 0.5 && seconds < slept + hold / 2,
                "\(line) — slept \(String(format: "%.2f", slept)) s after a \(String(format: "%.2f", hold)) s hold")
        // One line for the heartbeat: the stall's, not a "waited … held by the system" beside it.
        #expect(!lines.all.contains { $0.contains("a heartbeat waited") }, "\(lines.all)")
        #expect(line.contains("1 earlier heartbeat(s) this launch were held by the system"), "\(line)")
    }

    /// The sampler found the stall's end; the system held the heartbeat on after it. The late
    /// heartbeat must not move the end it found, or the stall is logged longer than it was.
    @Test("A heartbeat held past a stall's end does not stretch it")
    func aHeldHeartbeatDoesNotStretchTheStall() async throws {
        let thread = RunLoopThread()
        let port = thread.startAndWait()
        defer { thread.finish() }
        let held = HeldQueue("stall-watch-held-past-the-end")
        defer { held.resume() }
        let (watch, lines, directory, configuration) = Self.watch(queue: held.queue, thread: { port }) {
            $0.minimumGap = 0
            $0.runLoopEntry = "Foundation"
            // `sample` records past the late heartbeat, so the line cannot go out before it runs.
            $0.sampleSeconds = 8
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        watch.start()
        defer { watch.stop() }
        try await Task.sleep(for: .seconds(2.5))          // held over an idle loop
        try #require(watch.heldWhileIdle == 1)
        let instants = Instants()
        thread.perform { instants.stamp("began"); Thread.sleep(forTimeInterval: 3); instants.stamp("ended") }
        // The in-process stacks are written once the sampler stops at the first idle stack, the end
        // it found. Waited for, so a sampler a loaded VM starves past the release cannot let the
        // heartbeat date the end — that is the load, not the claim.
        func stacksWritten() -> Bool {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            return names.contains { $0.hasPrefix("stall-") && $0.hasSuffix(".txt") }
        }
        let deadline = Date().addingTimeInterval(20)
        while instants["ended"] == nil || !stacksWritten(), Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(instants["ended"] != nil, "the stall never ended")
        try #require(stacksWritten(), "the in-process sampler never stopped")
        // Held past the end, then let run — while `sample` is still recording or symbolicating.
        try await Task.sleep(for: .seconds(4))
        try #require(lines.stalls.isEmpty, "the stall's line went out before the late heartbeat ran — nothing to test")
        instants.stamp("released")
        held.resume()
        let lineDeadline = Date().addingTimeInterval(45)
        while lines.stalls.isEmpty, Date() < lineDeadline { try await Task.sleep(for: .milliseconds(100)) }
        let line = try #require(lines.stalls.first, "the stall was never reported")
        let seconds = try Self.lasted(line)
        let began = try #require(instants["began"]), ended = try #require(instants["ended"])
        let released = try #require(instants["released"])
        // Dated from the busy look, inside the sleep, and ended at the idle stack after it: at most
        // the sleep as it ran. Ended by the heartbeat instead, it runs from that look to the release;
        // the look came at least `stallAfter` before the sleep's end (a second busy look a full
        // `stallAfter` later started the sample), so at least `held + stallAfter`. Bounded halfway
        // between, both measured here, not against a fixed figure a loaded hosted VM overshoots.
        let slept = ended - began, heldOn = released - ended
        let bound = (slept + heldOn + configuration.stallAfter) / 2
        #expect(seconds > 0.5 && seconds < bound,
                "\(line) — slept \(String(format: "%.2f", slept)) s, heartbeat held \(String(format: "%.2f", heldOn)) s past it, bound \(String(format: "%.2f", bound)) s")
    }

    /// A stall that outlasts the in-process sampler, with its heartbeat held: its end is found by
    /// the watch's own looks, not by the heartbeat when the system lets it run — and that late
    /// heartbeat is the stall's, not a hold of its own to report and count.
    @Test("A stall outlasting the sampler is ended by the watch, not booked as a hold")
    func aStallOutlastingTheSamplerIsNotBookedAsAHold() async throws {
        let thread = RunLoopThread()
        let port = thread.startAndWait()
        defer { thread.finish() }
        let held = HeldQueue("stall-watch-outlasting")
        defer { held.resume() }
        let (watch, lines, directory, _) = Self.watch(queue: held.queue, thread: { port }) {
            $0.minimumGap = 0
            // The app's shape: the in-process stacks stop a second in, while `sample` records on.
            $0.sampleSeconds = 6
            $0.stacksSeconds = 1
            $0.reportHeldAfter = 1
            $0.runLoopEntry = "Foundation"
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        watch.start()
        defer { watch.stop() }
        try await Task.sleep(for: .seconds(2.5))          // held over an idle loop
        try #require(watch.heldWhileIdle == 1)
        // Noticed up to `stallAfter` in; the in-process sampler stops one second after that.
        thread.perform { Thread.sleep(forTimeInterval: 4) }
        let deadline = Date().addingTimeInterval(45)
        while lines.stalls.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        // `sample` records 6 s, past the 4 s sleep: the watch's own looks found the end by then.
        let line = try #require(lines.stalls.first, "the stall was never reported: \(lines.all)")
        let seconds = try Self.lasted(line, "the end was not found while `sample` ran: \(line)")
        // From the busy look, up to `stallAfter` into the 4 s sleep, to the first idle look a beat
        // after it: at most 4 s and a few beats.
        #expect(seconds <= 4.6, "\(line)")
        held.resume()
        try await Task.sleep(for: .seconds(1))
        #expect(!lines.all.contains { $0.contains("a heartbeat waited") }, "\(lines.all)")
        #expect(watch.heldWhileIdle == 1, "the sampled stall's own heartbeat was counted as a hold")
    }
}
