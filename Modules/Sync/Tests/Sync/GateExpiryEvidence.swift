import Foundation
import Testing

/// What held the process when a gate's bound ran out: a `sample` of every thread and a
/// `swift-inspect dump-concurrency` of every task, printed to stderr between two `=== gate expiry`
/// lines and kept in `$TMPDIR/SyncTests-gate-expiry-<pid>.txt`.
///
/// A gate that expires has already failed its test (`#require(!gate.releasedByTimeout)`), but the
/// failure says only that the release never came, not what kept it. That is gone a moment later:
/// once the gate lets go, the thread it held is back and whatever waited for it runs. So the
/// evidence is taken here, on the expiring gate's own thread, before it returns, while everything
/// else is still where the hold left it. Nothing outside the process can do this: `test-shards`
/// sees the failure only after the gate has let go (`docs/flaky-tests.md`, "Every gate parks at
/// once, on the pool their releases need").
///
/// Once per process: the first expiry is the hold; later ones are its aftermath, and each costs
/// the run a few seconds. Those get one line each. Under `test-shards` the stderr lands in the
/// chunk's output, which a red chunk prints whole, so a CI log carries it.
///
/// A park its test left behind (never released, or the test failed before releasing it) runs out
/// after the test has ended, in a run that may be green. That expiry holds up nothing, so it gets
/// one line and no evidence, and the one capture is kept for a gate whose test is still waiting.
/// `ParksThreads` records which gated tests are running; every gate's test declares it.
enum GateExpiryEvidence {
    private static let taken = LockedBox(false)
    /// Gated tests by id: how many of their cases are running now. Present once one has begun.
    private static let gatedTests = LockedBox<[String: Int]>([:])

    static func testBegan(_ id: String) { gatedTests.withLock { $0[id, default: 0] += 1 } }
    static func testEnded(_ id: String) { gatedTests.withLock { $0[id, default: 1] -= 1 } }

    /// True only for a test that `ParksThreads` saw begin and has seen end, every case of it. A
    /// test it never saw (no trait, or no test at all) is not known to have ended.
    static func isRunning(_ test: String?) -> Bool {
        guard let test else { return false }
        return gatedTests.withLock { ($0[test] ?? 0) > 0 }
    }

    static func hasEnded(_ test: String?) -> Bool {
        guard let test else { return false }
        return gatedTests.withLock { $0[test].map { $0 <= 0 } ?? false }
    }

    /// The running test's id, for a gate to keep when it is built: the thread a gate parks on is a
    /// detached one, which carries no `Test.current`.
    static var currentTest: String? { Test.current.map { "\($0.id)" } }

    /// Blocks the calling thread until both tools have finished: a few seconds, longer on a loaded
    /// machine, and each tool is stopped after 60 s.
    static func capture(_ gate: String, test: String? = nil, spent: String? = nil) {
        let what = [gate, test.map { "in \($0)" }, spent].compactMap { $0 }.joined(separator: ", ")
        if hasEnded(test) {
            FileHandle.standardError.write(Data(
                "=== gate expiry after its test had ended (a park left behind; no evidence): \(what)\n".utf8))
            return
        }
        guard taken.withLock({ value -> Bool in defer { value = true }; return !value }) else {
            FileHandle.standardError.write(Data(
                "=== gate expiry (no evidence: taken for an earlier expiry in this process): \(what)\n".utf8))
            return
        }
        let pid = getpid()
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("SyncTests-gate-expiry-\(pid).txt").path
        // Each tool's output goes to the file first and is printed whole after, so the two never
        // interleave; a tool that fails says so in its place. The watchdog ends a tool that hangs,
        // writing nowhere: killing it leaves its `sleep` behind, which must not keep the test
        // process's stdout and stderr open for a minute after the evidence is out.
        let script = #"""
            pid=$1; file=$2
            { echo "=== gate expiry evidence, pid $pid: $3"
              echo "pool width $4, park budget $5; uptime: $(uptime)"; } > "$file"
            run() {
              echo "--- $*" >> "$file"
              "$@" >> "$file" 2>&1 & tool=$!
              ( sleep 60; kill "$tool" ) >/dev/null 2>&1 & dog=$!
              wait "$tool" || echo "--- (exit $?)" >> "$file"
              kill "$dog" 2>/dev/null
            }
            run /usr/bin/sample "$pid" 2 -file "$file.sample"
            cat "$file.sample" >> "$file" 2>/dev/null; rm -f "$file.sample"
            run /usr/bin/swift-inspect dump-concurrency "$pid"
            echo "=== end of gate expiry evidence (kept in $file)" >> "$file"
            cat "$file" >&2
            """#
        let arguments = ["/bin/sh", "-c", script, "sh", "\(pid)", file, what,
                         "\(cooperativePoolWidth)", "\(parkThreadBudget)"]
        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var child: pid_t = 0
        guard posix_spawn(&child, "/bin/sh", nil, nil, &argv, environ) == 0 else {
            FileHandle.standardError.write(Data("=== gate expiry (posix_spawn failed, errno \(errno)): \(what)\n".utf8))
            return
        }
        // A plain blocking wait: no pool thread, queue or run loop is needed to finish it, and
        // this thread is held already.
        var status: Int32 = 0
        while waitpid(child, &status, 0) == -1 && errno == EINTR {}
    }
}
