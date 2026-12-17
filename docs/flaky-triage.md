# Flaky test triage card

**Start here when a suite goes red, or when an absence assertion goes suspiciously green.** One
page, in the order the questions are cheapest to answer. Every row links to
[flaky-tests.md](flaky-tests.md), which carries the mechanism, the measurements and the fix pattern
— this card carries only what tells one from another.

Steps 1–3 cost about a minute and have each been skipped, at least once, in favour of a wrong
conclusion.

---

## 0. Is there a verdict at all?

No output, log frozen mid-line — often right after `Build complete!` — no test named, one core
pegged near 100%? **Nothing below applies.** Go to
[mechanism 8](flaky-tests.md#8-the-wait-that-hangs-instead-of-failing); `sample <pid>` is the only
truth, because neither the log nor a live pid will say which test is stuck. If `sample` puts the main
thread in a test's own pixel loop under `colorAt` rather than in a wait, it is not a hang but
[a probe that load stretches](flaky-tests.md#34-a-pixel-probe-that-calls-colorat-per-pixel-so-load-stretches-it-into-a-hang--fixed). **At 0% CPU instead**,
with dozens of tests in flight, it is not a spin but a deadlock: `sample` it, and if the main thread
waits on a mutex under `NSSpellCheckerCheckString`, go to
[A spell check and a defaults change from another process deadlock a SwiftUI focus move](flaky-tests.md#30-a-spell-check-and-a-defaults-change-from-another-process-deadlock-a-swiftui-focus-move--fixed).

And the other half of the same question — **a verdict, but no test named**. Exit 65,
`** TEST FAILED **`, every package suite green, and **no `Test run with N tests` line anywhere in
the app-target step**? Then no test ran there either: the *build* failed, and only the reporting
makes it look like a test did. **Nothing below applies**, `gh run rerun --failed` will not clear
it, and the commit in front of you is almost certainly not the cause. Go to
[mechanism 13](flaky-tests.md#13-the-build-failed-before-any-test-ran).

```bash
gh run view <run-id> --log | grep 'Test run with' || echo 'NO TEST-COUNT LINE — nothing ran'
```

Use that form rather than `grep -c`, which **exits 1 when the count is zero** and so reads as a
failed command instead of an answer.

**And read the number on the end of that line.** A green app-target run on `main` normally ends
`… passed with 1 known issue` — one, always, and always the same one: the last block of
`testTheReaderIgnoresDeclarationsThatAreOnlyComments` hands `declarationBody` two identical
declarations to prove its ambiguity guard refuses them, and `withKnownIssue` absorbs the refusal.
That line is an assertion *passing*. **Two means something new** — and the run stays green either
way, so the count is the only thing that says so.

On `v2.x` and `v3.x` the baseline is **0**. Neither line carries `BrowseWorkspaceCallSiteTests` or
the `declarationBody` guard, so any known issue there is new by definition. Do not port the "1 is
normal" reading backward; it would wave through the first real one.

A third way to have no count line: the test process **crashed**. `swift test` reports
`exited with unexpected signal code 11` (or `6`) on stderr, so the line can print before the test
output — search for it rather than reading the end of the log — and the grep above then says
`nothing ran`, which is wrong: tests ran until one took the process down. The log lists every test
in flight; on signal 11 only the crash report in `~/Library/Logs/DiagnosticReports/` names the one
that died, while an uncaught exception (signal 6) also prints a mangled first-throw call stack that
`swift demangle` reads. Take the faulting frames to the table below.

## 1. Match the signature

Read down until one fits. The first four are decided by the *shape* of the failure and need no
machine state at all.

| What you are looking at | Mechanism | First move |
|---|---|---|
| A **cluster** at one wall clock (~12.5 s), same expectation, every member a `ParkGate` / `FirstStatGate` user, membership **changes between runs** | [10](flaky-tests.md#10-every-gate-parks-at-once-on-the-pool-their-releases-need) | `--no-parallel`. If it clears, the commit in front of you is not the cause. A member that fails **every** time, serial included, is a real gate regression |
| Only the **app-target** step red, window assertions reading `nil` / `[]` in **under 0.1 s** | [11](flaky-tests.md#11-five-palette-tests-the-fixture-dismissed-out-from-under-itself--fixed) — **fixed 2026-08-16** | Treat a fresh instance as a real regression. The fixture now names every dismissal with the app's activation state; read that, do not rerun |
| An assertion on `Logger.shared.entries`, failing **only** in the full suite | [12](flaky-tests.md#12-a-log-assertion-reading-a-window-that-has-already-rolled) | Do not bisect the code that writes the line — check whether the test reads the buffer whole |
| A suite asserting a surface **ignored** something, newly failing since an unrelated suite gained a mounted-view test | [9](flaky-tests.md#9-a-mounted-view-is-a-live-subscriber-in-every-suite-at-once) | Give each mounted pane its own `NotificationCenter` |
| Whole deadline burned, **machine idle**, siblings waiting on the same thing pass | [7](flaky-tests.md#7-the-machine-decides-the-verdict--the-keyboard) | An ambient global read — `NSEvent.modifierFlags` is the keyboard, not the event |
| **Several assertions about one object, every one `nil` on the left**, immediately after a wait helper that returns `Void` | [2](flaky-tests.md#2-fixed-pumps-and-fixed-sleeps) — see *A bound whose expiry is discarded* | The state never arrived; the wait expired and said nothing. Do not debug the object. Make the bound's expiry a labelled failure |
| The failing expectation is the test's **own vacuity control** (`samples > N`, "too few to have observed…") while every substantive assertion **passes** | [17](flaky-tests.md#17-the-control-that-stops-an-absence-being-vacuous-is-itself-load-dependent--fixed) | Do **not** lower the threshold — that restores the silent pass it exists to prevent. Re-express it in something the code produces, not the scheduler |
| A pasteboard (or other daemon-brokered) assertion whose actual value names a fixture **this process never created** — a foreign UUID in the path | [18](flaky-tests.md#18-a-named-nspasteboard-is-machine-global-so-two-test-processes-share-it) | Was another test process alive on this machine — CI beside a local run? Suffix the shared name with the pid |
| Whole deadline burned, **machine loaded**, the rest of the suite slow too | [2](flaky-tests.md#2-fixed-pumps-and-fixed-sleeps) | Was the budget denominated in seconds when the test needed *main-actor turns*? Add a pass floor — polled on the main actor, or the polls do not count turns (*A poll count is a diagnosis only if…*) |
| Passes under `--filter`, fails in the full suite; flake rate **drifts** between batches | [2](flaky-tests.md#2-fixed-pumps-and-fixed-sleeps) | Wait for the movement you expect, then drain turns — never wall time |
| A count one main-actor hop sets, read after a **fixed pause**, red **fast**; a later read of the same count in the same test **green** | [2](flaky-tests.md#2-fixed-pumps-and-fixed-sleeps) — see *A count that lands two hops after its request* | Wait for the value the assertion reads. One long main-actor job elsewhere can queue the test's wake-up ahead of the hop that sets it |
| A **rendering/pixel** assertion, deterministic delta, red in the full package and green under `--filter`, after any suite gained a test that focuses a text field | [16](flaky-tests.md#16-text-field-focus-is-arbitrated-process-wide-so-any-suite-can-evict-anothers-field-editor--fixed) | Diff the two bitmaps and find the bounding box before trusting the failure message — focus is process-wide here, so the delta is often a field editor, not the subject |
| Fails only when a **specific other suite** runs; two suites pass alone and fail together | [3](flaky-tests.md#3-process-wide-state-and-suites-running-in-parallel) | Check which line failed: an absence assertion, or the fixture? Only the first is this |
| An animated end state reported as its **start** state; pushes made overnight, nobody at the machine | [1](flaky-tests.md#1-the-machine-decides-the-verdict--throttled-coreanimation) | check `lowpowermode` in `pmset -g` (step 2) |
| A timing or **ratio** assertion, red busy and green idle | [6](flaky-tests.md#6-load-scaled-benchmarks) | Interleave the arms — never all of one then all of the other |
| Fails near a **time boundary** — a freshness cutoff, a recency window | [5](flaky-tests.md#5-tests-racing-a-real-time-window) | Inject the instant so the window is a value, not a race |
| **Many** tests at ≥10 s at once, and `~/Library/Preferences` is filling with `<Suite>-<UUID>.plist` | [4](flaky-tests.md#4-leaked-defaults-suites) | Read the *passing* durations, not just the failures — one global `cfprefsd` freeze looks selective |
| The same shape on **green** runs too — a window where **no** app-target test completes, then hundreds together — and one test red at a **seconds-only** wait's bound | [2](flaky-tests.md#2-fixed-pumps-and-fixed-sleeps) — see *A third spelling* | `sample` the test host inside the window before blaming `cfprefsd`: a busy main thread in other suites' test bodies is main-actor saturation. Floor the wait in turns |
| A test that failed **every** run of a batch stops failing partway through, on unchanged code — and the batch has been running for minutes | [20](flaky-tests.md#20-the-display-fell-asleep-mid-batch-so-a-suite-left-the-denominator--a-vacuous-green) | It did not start passing; a gated suite stopped running. `grep '\[ground-truth\]'` each run — a skip is not a pass, and it makes a constant failure look intermittent |
| Red **fast** (~2s) under `--filter` on an **idle** machine, on the commit in front of you **and every commit behind it**, and the failing value is a framework's **class name, coordinate origin or ordering** | [21](flaky-tests.md#21-an-os-upgrade-repealed-a-framework-convention-a-test-had-pinned--a-red-about-no-commit-at-all) | Check `sw_vers` against the last green CI date before bisecting anything. A convention is not a contract — restate the claim, do not widen the assertion to accept both |
| `signal code 6` with **no `Test run with` line at all**, `CIAreaAverage` / `perceptuallyCompare` in the crashing thread, every run, idle | [23](flaky-tests.md#23-a-snapshot-mismatch-that-aborts-the-process-instead-of-failing--a-red-with-no-verdict) | Not a load flake. The compare died on an image that merely was not byte-identical — which may even be a pass. Check the helper still calls `installPerceptualCompareShim()`, then read the real verdict before re-recording anything |
| A test reads back what it **itself just stored** in an `NSCache` and gets `nil`, while its **miss** assertions pass; `--filter` green in milliseconds, a same-SHA re-run green | [24](flaky-tests.md#24-an-nscache-emptied-by-memory-pressure-between-a-store-and-the-next-line--fixed) — **fixed 2026-09-26** | `log show` for a memory-pressure *warning* before the **issue's** timestamp — CI stamps UTC, `log show` local time. The test's duration is not the tell. Inject the storage; never store-then-peek through an `NSCache` |
| A `LogCapture` presence assertion red for a line the code **does** write, green on a same-SHA rerun, and the line reaches `Logger` through `Task { @MainActor in … }` | [26](flaky-tests.md#26-a-log-line-hopped-to-the-main-actor-so-the-captures-flush-marker-finishes-without-it--fixed) — **fixed 2026-09-27** | Not the rolled window: nothing was evicted. Drop the hop and call the `nonisolated` logger directly; queue a flush before the call under test to make it red every time |
| The process **crashes**, signal 11 or 6, and the receiver is `0x8000000000000000` — `x0` in the `.ips`, or `unrecognized selector sent to instance 0x8000000000000000` in the log; a subscript shows `Dictionary._Variant.lookup(_:)` under the message send | [An unlocked read of the mock's disk lands inside the write the test is waiting for](flaky-tests.md#27-an-unlocked-read-of-the-mocks-disk-lands-inside-the-write-the-test-is-waiting-for--fixed) — **fixed 2026-10-02** | A data race, not load — about one crash per hundred loaded full runs, so a rerun passes and proves nothing. The address is Swift's mid-mutation placeholder for a dictionary, and the frame under the dictionary code is a read that took no lock. `MockFileManager`'s collections lock now, so a recurrence is another dictionary — possibly in app code |
| A test that **trashes a real file** times out waiting for it to leave the disk, every run, with **hundreds** of polls and **no** refusal or `Moved … to Trash` line for its path; its copy turns up in `~/.Trash` **~5 s** after the suite started | [A privacy prompt nobody answered wedges `sandboxd`, so a move into the real Trash outlasts the wait](flaky-tests.md#28-a-privacy-prompt-nobody-answered-wedges-sandboxd-so-a-move-into-the-real-trash-outlasts-the-wait) | Not the code. Look for a gap in `tccd`'s `msgID=408.N` sequence, and for a Files & Folders dialog on screen. Answering it clears the machine; rerunning first only grows the backlog |
| **No verdict**: a test-shards chunk or package never reports and the job hits its time limit; `sandboxd` logged a `FileProviderDomainFromPath` check for the CI runner's `node` with **no** `result was` line after it | [A consent dialog for iCloud Drive nobody answered holds a main-actor `lstat` until the job times out](flaky-tests.md#46-a-consent-dialog-for-icloud-drive-nobody-answered-holds-a-main-actor-lstat-until-the-job-times-out--fixed) | Not the code, and not load. Answer the dialog on the runner Mac; then find the suite that reads below the real `~/Library/Mobile Documents`, `~/Library/CloudStorage`, `~/Desktop` or `~/Documents` and give it a scratch home |
| The process **crashes**, signal 6 or 11, no `✘`, and the crash report's main thread is `-[NSTextFinderIndicatorManager _delayedUpdate]` under `__NSFireDelayedPerform` — often inside some other test's `spin()` | [A find indicator's redraw outlives the text view it was asked for](flaky-tests.md#29-a-find-indicators-redraw-outlives-the-text-view-it-was-asked-for--fixed) — **fixed 2026-10-15** | The test under the timer is a bystander. Find the test that opened a find bar without `PlainTextEditor.retireFindBar(of:)` in a `defer` — any find bar can search, because the Find pasteboard is machine-wide |
| **No verdict at 0% CPU**, dozens of tests in flight, an Editor suite among them; `sample` shows main waiting on a mutex under `NSSpellCheckerCheckString` and an `NSTextCheckingOperation` thread in `UpdateGroup.enqueueAction` | [A spell check and a defaults change from another process deadlock a SwiftUI focus move](flaky-tests.md#30-a-spell-check-and-a-defaults-change-from-another-process-deadlock-a-swiftui-focus-move--fixed) — **fixed in package tests 2026-10-16** | In a package test process, the target has stopped linking `TestProcessTextChecking`: its `TestProcessTextCheckingTests` are red or missing. Anywhere else, look for the outside writer: another test process alive at the time, or `pgrep -fl 'defaults write'`. A green rerun proves nothing — the window is milliseconds wide |
| The process **crashes**, signal 6, no `✘`, and the `.ips` names `attempt to insert nil object from objects[0]` in `initWithObjects:forKeys:count:` under `-[NSAttributeDictionary mutableCopyWithZone:]` under a `Builder` frame (`endBlock`) — so far always in a full run's **first two seconds** | [An attribute dictionary freed under a projection's own run — cause not found](flaky-tests.md#31-an-attribute-dictionary-freed-under-a-projections-own-run--cause-not-found) — **not fixed**: one projection at a time (2026-10-17) did not stop it | The test on the faulting thread is a bystander, and no other projection is needed. Keep a copy of the `.ips` and add a row to the entry: seconds since launch, the note, every thread's test. A green rerun proves nothing |
| The process **crashes**, signal 6, no `✘`, minutes into a full run; the `.ips` has an `OBJC` termination, main in `weak_register_no_lock` under `-[NSViewFocusProxy initWithView:]` under `-[NSTableRowView dealloc]`, and a `com.apple.SwiftUI.DisplayLink` thread in `_MovableLockSyncMain` | [A table row's teardown runs SwiftUI's display-link update, which takes a weak reference to the dying row](flaky-tests.md#42-a-table-rows-teardown-runs-swiftuis-display-link-update-which-takes-a-weak-reference-to-the-dying-row--fixed) — **fixed in FileExplorer's tests 2026-10-26, not reproduced** | Not the projection abort. In FileExplorer, `TestProcessRenderingTests` red or missing means the target stopped linking `TestProcessRendering`; elsewhere, link it. A green rerun proves nothing |
| The process **crashes**, signal 6, no `✘`; the `.ips` crashing stack ends in `ScratchDefaultsLedger.record` → `-[NSConcreteFileHandle writeData:]` with an `NSFileHandleOperationException` | [A scratch-defaults ledger line that failed to write raised an Objective-C exception](flaky-tests.md#43-a-scratch-defaults-ledger-line-that-failed-to-write-raised-an-objective-c-exception--fixed) — **fixed 2026-10-26** | A ledger copy still calling `write(_:)` or `seekToEndOfFile()` (`git grep`); there are seven copies |
| A wrap/no-wrap or present/absent test comparing two `fittingSize` heights, red by **~2pt** with the **same numbers** each time, green on a same-SHA rerun | [A threshold measured with its padding in sits inside the jitter it was set against](flaky-tests.md#32-a-threshold-measured-with-its-padding-in-sits-inside-the-jitter-it-was-set-against--fixed) — **fixed 2026-10-19** | Check what the threshold is half of: the cost of the defect alone, or that plus fixed padding? Work out the headroom on both sides at every argument |
| A Save as PDF render test failing with **"macOS couldn’t read it"** or a picture page's **empty text**, full run only | [A wedge guard that counts time spent waiting for the main thread](flaky-tests.md#33-a-wedge-guard-that-counts-time-spent-waiting-for-the-main-thread--fixed) — **load guard fixed 2026-10-19; picture blanks fixed 2026-10-20** | Compare the suite's duration with a `--filter` run; a 50× gap means its awaits are queued behind other suites on the main thread. A picture blank with no cap warning: look for a picture that reached `createPDF` without `decoding = 'sync'` |
| `quickLookStillWritesHTML` (or a Save as PDF render) red for **one** argument at the Quick Look guard's bound, its siblings fast | [A Quick Look run that waits for ever on its own reply](flaky-tests.md#36-a-quick-look-run-that-waits-for-ever-on-its-own-reply--fixed) — **fixed 2026-10-21** | A red now needs two wedges in a row. `sample` a `qlmanage` past 15 s; idle in `-[QLPreview synchronousGetData]` is this. Look for "Quick Look didn’t finish" in the log |
| A Save as PDF test **stops with no verdict**, the process idle, its task in `WebPDFView.pdf(of:)`, `print` or a script call; or, since the fix, red with **"macOS stopped answering while drawing it"** | [A hidden web view's process drops to the background band, so load starves its draws](flaky-tests.md#37-a-hidden-web-views-process-drops-to-the-background-band-so-load-starves-its-draws--fixed) | `ps -M -p <web process>`: priority 4 means it was starved, not dead. A view that never called `holdForeground()` — one made without `WebPDFView.load` — has no foreground hold |
| Several Save as PDF **text-recognition** tests red at once, **fast**, `isRecognised` false, under `--filter` too and on old code; `e5rtError(… precompiled_compute_operation …, 13)` in the output | [Vision's Neural Engine refuses text requests for hours](flaky-tests.md#38-visions-neural-engine-refuses-text-requests-for-hours--a-red-about-the-machine-not-the-display--fixed) — **fixed 2026-10-25** | Count `e5rt` lines in `log show` by process: `mediaanalysisd` among them means it is the machine. Since the fix the render reads again on the CPU; "failed on the CPU too" is new |
| A mounted **PDF** test red at a seconds bound, waiting for a document to load or a find to finish, and slow on **green** runs too (hundreds of seconds) | [A mounted PDF's wait counted seconds while its document waited in the PDFKit lane](flaky-tests.md#39-a-mounted-pdfs-wait-counted-seconds-while-its-document-waited-in-the-pdfkit-lane--fixed) — **fixed 2026-10-25** | Not a slow load. Pace the wait on the lane (`LaneWait.pump`); a longer seconds bound only moves the red |
| An Ask Claude **scan-reading** test red at `#require(await AskClaudeReading.read(…))` with nil ~34 s in, 1.6 s under a filter | [A scan's text layer counted seconds while it waited in the PDFKit lane](flaky-tests.md#55-a-scans-text-layer-counted-seconds-while-it-waited-in-the-pdfkit-lane--fixed) — **fixed 2026-11-09** | Production's 30 s `extractTimeout` ran out in the lane queue. Pass the test's own `extractWithin:` |
| An Ask Claude **voice** test red at a 60 s wait after 65–129 s, `voice.notice == nil` red beside it, thousands of polls; green alone; another app test run going at the time | [A spoken clip another test was rewriting in place was missing or half-written when a turn read it](flaky-tests.md#57-a-spoken-clip-another-test-was-rewriting-in-place-was-missing-or-half-written-when-a-turn-read-it--fixed) — **fixed 2026-11-11** | `grep 'couldn’t listen' $TMPDIR/sync-cloud-tests-<pid>.log`. Since the fix a clip is never missing, so that line now means a real failure to read or start |
| `AskClaudePromptHistoryTests.throughQuestionsOfSeveralLinesTheSameKeyGoesOn` red with the last two presses `@0`, once, green on rerun | [A recalled question that never reached the box, so the next Down walked past it](flaky-tests.md#58-a-recalled-question-that-never-reached-the-box-so-the-next-down-walked-past-it--cause-not-found) — **cause not found** | The failure message traces each press; copy it into the entry |
| Many reds at once, each **fast** by its reported duration, waits at exactly **50 polls**, `waited out 60.0 seconds` in a test that took 35 s; log timestamps minutes apart between neighbouring tests | [A run left going while the Mac slept](flaky-tests.md#59-a-run-left-going-while-the-mac-slept-continuousclock-limits-ran-out-in-sleep-that-swift-testings-durations-leave-out) | `pmset -g log` over the run's span. Sleep or DarkWake there: no verdict, rerun awake |
| An Ask Claude **voice** test red in a loaded **full app run**, the Mac awake: a 60 s wait with hundreds of polls and `voice.notice == nil` red, or `aSecondTapSendsWhatWasSaidSoFar` at "nothing on the strip"; green alone | [A voice turn in a loaded full app run ends with nothing heard](flaky-tests.md#60-a-voice-turn-in-a-loaded-full-app-run-ends-with-nothing-heard-or-shows-no-words-by-the-clips-end--cause-not-found) — **cause not found** | Copy the host log's `Ask Claude:` lines into the entry before they are swept, then rerun the two voice suites |
| `PaneColumnsAxisLockTests.testAFightingScrollCannotRecurseTheHold` (or any count of things done once per runloop turn) red on hosted CI at a fixed bound, green here, after an unrelated commit | [A fight the fixture meant to end at once that AppKit's pixel alignment kept going on a 1x display](flaky-tests.md#62-a-fight-the-fixture-meant-to-end-at-once-that-appkits-pixel-alignment-kept-going-on-a-1x-display--fixed) — **fixed 2026-11-15** | Is the count a rate? Check whether a sub-pixel fixture value behaves differently at 1x, and whether the `test-shards` chunks were re-dealt |
| `PaneColumnsScrollTests.testTheMountedStackAtRestIsLeftAlone` red at "the drill's reveal never reached the stack's far end (origin 0.0, N passes)" with N well over 50, in a slow FileExplorer chunk | [A drill that reached the pane's first render was never revealed](flaky-tests.md#68-a-drill-that-reached-the-panes-first-render-was-never-revealed--fixed-in-the-fixture-trigger-not-known) | Check the drill came after a render known to have happened. Under 50 passes it is the starved wait under "Fixed pumps and fixed sleeps" instead |
| A **scroll-to** test red in a loaded run only, at "drawn" or at the offset against the document's end, green alone | [A lazy stack inside a lazy stack's item scrolled to an ID from estimated heights](flaky-tests.md#64-a-lazy-stack-inside-a-lazy-stacks-item-scrolled-to-an-id-from-estimated-heights--a-real-bug-that-two-proxies-hid--fixed) — **fixed 2026-11-22** | Look at a bitmap of the window after the jump. Assert where the row is laid out, not the offset or its body having run |
| A test that a change **skips** a SwiftUI view red under load only, every row drawn again, green idle | [SwiftUI compares a view with its own equality only once it has worked out how](flaky-tests.md#65-swiftui-compares-a-view-with-its-own-equality-only-once-it-has-worked-out-how-so-under-load-every-row-is-drawn-again--fixed) — **fixed 2026-11-22** | Log inside `==`. Never called means SwiftUI had not yet worked out how to compare the type: wait for a quiet publish before counting. Called and false is a real change |
| A local app run red at `Time limit was exceeded`, then `Restarting after unexpected exit…` and a test count far under the green one; green alone, green on hosted CI | [A cfprefsd agent that has cached every scratch suite makes each defaults wipe a quarter-second wait](flaky-tests.md#56-a-cfprefsd-agent-that-has-cached-every-scratch-suite-makes-each-defaults-wipe-a-quarter-second-wait) | Check your `cfprefsd agent`'s age and size, and time one flush (the entry's step 3). Hundreds of ms: restart the agent and rerun before looking at the commit. `build-slot` warns at 50 ms before each test run |
| A local full **Sync** run with dozens of `a park reservation … waited out 60.0 seconds … N more are queued`, across `Unanswered*`, `DifferenceResolution`, `ScanSupersedence` and other gated suites; the test process near one core; green on hosted CI | The same [cfprefsd agent](flaky-tests.md#56-a-cfprefsd-agent-that-has-cached-every-scratch-suite-makes-each-defaults-wipe-a-quarter-second-wait) | The give-up's "never gave it back" is wrong here: the holders are waiting on `cfprefsd`. Time one flush; a red last tag means the machine, not the commit |
| A local single-process **Sync** run red at `Time limit was exceeded: 60.000 seconds` in a `@MainActor` test that passes alone in seconds; many unrelated tests in the same run end at the same duration | [A park budget's give-up counted seconds while its queue waited for the main actor](flaky-tests.md#67-a-park-budgets-give-up-counted-seconds-while-its-queue-waited-for-the-main-actor--fixed), its `DocumentSurveyVerbsTests` sighting | Look up the test's time in a green full run. Near the limit already: the limit measures the run, so make it a two-minute hang guard |
| A **Sync** test red at a seconds-only wait for work it started with `Task { … }` from a `@MainActor` test, in a local single-process full run only; green there at tens of seconds, 2–5 s alone | [A read started from a main-actor test waited for its first turn past the test's wait for it](flaky-tests.md#69-a-read-started-from-a-main-actor-test-waited-for-its-first-turn-past-the-tests-wait-for-it--fixed) — **fixed 2026-12-15** | `Task { … }` inherits the main actor. A `Thread.sleep` queued on the main queue just before it makes it red every time; take the test off the main actor |
| A **Vault copy** test (`VaultAppPiecesTests`) red at a copy it expected kept, `nil`, in a full app run only; green alone in 0.1 s | [A lock elsewhere in the run cleared every Vault copy still waiting, on every pasteboard](flaky-tests.md#70-a-lock-elsewhere-in-the-run-cleared-every-vault-copy-still-waiting-on-every-pasteboard--fixed) — **fixed 2026-12-16** | `clearPending()` clears every pasteboard's copy. The display turned off mid-run, and a `VaultHost` left mounted by `VaultHostPeopleTests` locked. A test that waits for a timed clear copies a witness and runs again when a lock took it (`untilNoLockCame`) |
| A **Sync** `@MainActor` test red at a premise that a real-time window was still open ("the restart below tests nothing"), in a local single-process full run only; green there at 11–37 s, 10.2 s alone | [Tests racing a real-time window](flaky-tests.md#5-tests-racing-a-real-time-window), its `FolderWatcherLiveTests` sighting — **fixed 2026-12-15** | The test acted on the window's event on its next main-actor turn, seconds late. Act where the event is delivered, off the main actor; a `Thread.sleep` queued on the main queue makes the old shape red |
| A **Sync** test red at a park or signal bound (`!gateTimedOut.value`, `releasedByTimeout`, `awaitSignal`), with the whole package slow | [A park's bound counted seconds while its release waited for scheduler turns](flaky-tests.md#40-a-parks-bound-counted-seconds-while-its-release-waited-for-scheduler-turns--fixed) — **fixed 2026-10-25** | Read the turns in the message: hundreds means the release really never came; a handful means the 300 s ceiling ended a wedged main thread |
| A **Sync** main-queue rendezvous red at `rendezvousExpired … == false`, its gate-expiry evidence naming `TailSampler` (a tail-lock test: "a main-actor sample never ran") or `SamplerObservedTrash` (`noUndoGroupIsEverOpenWhileTheMergeIsSuspended`, `duringTrash != nil` red beside it), early in a local single-process full run (`TailSampler`'s two: about 75 s in); the tail-lock tests green there at 56–336 s, 2–7 s alone | [A park's bound counted seconds while its release waited for scheduler turns](flaky-tests.md#40-a-parks-bound-counted-seconds-while-its-release-waited-for-scheduler-turns--fixed), its `RunTailLockTests` sighting — **`TailSampler` fixed 2026-12-15**; `SamplerObservedTrash` was never red this way, and was converted the same day ahead of time ([The control that stops an absence being vacuous is itself load-dependent](flaky-tests.md#17-the-control-that-stops-an-absence-being-vacuous-is-itself-load-dependent--fixed)) | The sample waited for the main queue behind other tests' work. Since the fix the wait is in turns too; an expiry now at 300 s with a handful of turns means a wedged main thread |
| A **Trash-identity** test red under load only, ⌘Z having restored the stranger or tampered item it should refuse, its tampering on the line right after the operation returned | [A move returned before its undo had read the Trash, so the fixture's stranger was recorded as the original](flaky-tests.md#41-a-move-returned-before-its-undo-had-read-the-trash-so-the-fixtures-stranger-was-recorded-as-the-original--fixed) — **fixed 2026-10-26** | Not file-number reuse: APFS does not reuse them. Check that the operation awaits the task its undo registration returns |
| A premise read right after `Task.immediate` (`isScanning`, "still running") red **alone** and **fast**, every later expectation green, `hasScanned` or the result already in | [An await on a task that has already finished does not suspend](flaky-tests.md#49-an-await-on-a-task-that-has-already-finished-does-not-suspend-so-a-premise-read-after-taskimmediate-finds-the-work-done--fixed) — **fixed 2026-10-31** | Not the code. The work finished inside `Task.immediate`. Accept "done" in the premise too, and check that an enqueued start still fails it |
| A count of cancellation checks or chunks **one past** the cancel (`== 2` was 3), red once, alone, on a loaded runner | [A cancel that lands before the caller has installed its handler reaches a detached read late](flaky-tests.md#52-a-cancel-that-lands-before-the-caller-has-installed-its-handler-reaches-a-detached-read-late--fixed) — **fixed 2026-11-01** | A real late cancel, not a tight count. Look for a task detached before `withTaskCancellationHandler` is entered; spawn it inside the handler |
| An `Unanswered…` suite red on `ranWhileWaiting` or `disk.isParked` at **a little over 120 s**, `asked` and the value green, in a slow chunk | [A harness that answered the provider from the pool raced a fake provider that answers on a clock](flaky-tests.md#50-a-harness-that-answered-the-provider-from-the-pool-raced-a-fake-provider-that-answers-on-a-clock--fixed) — **fixed 2026-10-31** | Not the code. The disk answered itself at 120 s before a starved pool let the test answer it. Since the fix a red `ranWhileWaiting` comes at 30 s, and it means `body` really held its thread |
| A clip- or scroll-view **origin** assertion off by **under a pixel**: the expected value unaligned (`-0.4`), the actual on the half-point grid (`-0.5`), and nothing in the code sets that value | [A clip view parked before its window's first display cycle is pixel-aligned later, by AppKit](flaky-tests.md#45-a-clip-view-parked-before-its-windows-first-display-cycle-is-pixel-aligned-later-by-appkit--fixed) — **fixed 2026-10-27** | Not the code under test. Check the clip had a layer when the fixture set the origin; `window.displayIfNeeded()` in the mount builds it |
| A test that **holds the main thread** red at its bound in the full app target only, green alone in milliseconds; `sample` shows pool threads in `_CFXNotificationPost → -[NSOperation waitUntilFinished]` | [A main-queue defaults observer parks every scratch-suite wipe on the main thread](flaky-tests.md#35-a-main-queue-defaults-observer-parks-every-scratch-suite-wipe-on-the-main-thread--fixed) — **fixed 2026-10-20** | Name the `queue: .main` observer from the notification in the frames, and observe on the posting thread instead. If the stalled work is a global-queue block that never started, it is the pool: give the test its own thread |

## 2. Check what else is running

**The self-hosted runner IS this Mac.** A local build competes directly with CI, and there are
routinely many worktrees open at once. A CI red that coincides with your own full-suite run is very
likely yours, and not in the way you think.

```bash
uptime                          # load average — anything over ~8 on this Mac is contention
pmset -g | grep lowpowermode    # 1 = CoreAnimation throttled
pgrep -fl 'xcodebuild|swift-frontend' | grep -v actions-runner
git worktree list               # every one of these is a session that may be building
```

## 3. Run the OLD source under the SAME conditions

**"The same conditions" includes what the machine was doing to itself.** A batch measured over
several minutes can lose a suite partway through without saying so — the display sleeps, a
`.machinePinned` gate closes, and the run that was red goes green because the question stopped being
asked. Establish that every run in a comparison asked the same questions before you read a rate off
them; [mechanism 20](flaky-tests.md#20-the-display-fell-asleep-mid-batch-so-a-suite-left-the-denominator--a-vacuous-green)
is the worked example, measured at 8/8 → absent inside one afternoon on a failure that is entirely
deterministic.

**And load the machine with work of the right shape.** The spinner recipe below is right for
CPU-bound timing, and wrong for anything waiting on the **main actor**: `yes` contends for cores and
not for the main thread, so a main-actor-latency failure can be unreproducible under a loadavg of 70
and reproduce readily beside a real `xcodebuild`. Measured both ways 2026-09-01 — see the correction
in [mechanism 17](flaky-tests.md#17-the-control-that-stops-an-absence-being-vacuous-is-itself-load-dependent--fixed).

This is the step that settles it, and the one easiest to skip. On 2026-08-01 a suite failed 4/4 and
CI had been green on the previous commit, so the new commit looked guilty. It wasn't:

| Source | Machine | Result |
|---|---|---|
| new commit | idle | 573/573 pass, 10s |
| **previous commit** | **load ~10** | **4 failures, 52s** |

The second row is the whole argument. Without it you are comparing a commit against a *different
machine state* and calling the difference a regression.

---

## The silent half — read before writing any absence assertion

**Nine mechanisms here can leave an assertion passing having examined nothing.** A false failure is
noisy and costs you a day; a vacuous pass is silent and permanent, so it costs you nothing to notice
and everything to miss.

- [2](flaky-tests.md#2-fixed-pumps-and-fixed-sleeps) — a fixed sleep before the absence. "Nothing
  happened" and "it hasn't happened yet" are indistinguishable.
- [8](flaky-tests.md#8-the-wait-that-hangs-instead-of-failing) — a bound whose **expiry is
  discarded**. Record the timeout and assert on it.
- [9](flaky-tests.md#9-a-mounted-view-is-a-live-subscriber-in-every-suite-at-once) — an absence with
  no paired control proving the signal could ever have arrived.
- [12](flaky-tests.md#12-a-log-assertion-reading-a-window-that-has-already-rolled) — a log window
  that rolled past the interval being read. Read 12 before **any** assertion about
  `Logger.shared.entries`.
- [22](flaky-tests.md#22-a-probe-gated-on-a-notification-measures-nothing-unless-it-waits-for-delivery--a-vacuous-green)
  — a phase entered by someone else's callback, asserted on the line after the post. Observe that
  the phase was entered; posting the notification is not entering it.
- [24](flaky-tests.md#24-an-nscache-emptied-by-memory-pressure-between-a-store-and-the-next-line--fixed)
  — a miss read from a cache the OS emptied. "This key answers nil" holds for every key once the
  entry it is contrasted with is gone; `#require` a hit on the same store first.
- [An `ImageRenderer` render with nothing to draw hands back an earlier render's pixels](flaky-tests.md#25-an-imagerenderer-render-with-nothing-to-draw-hands-back-an-earlier-renders-pixels--a-vacuous-green-fixed)
  — a "this is not blank" floor read from the renderer's own image. A page that draws nothing can
  come back holding the last page of the same size; render into a context you own, and prove a
  blank reads as blank in the same harness.
- [26](flaky-tests.md#26-a-log-line-hopped-to-the-main-actor-so-the-captures-flush-marker-finishes-without-it--fixed)
  — an absence read from a capture before the line under test was even enqueued. A flush marker
  vouches only for what was queued before it; a line sent through `Task { @MainActor in … }` is not.
- [A lock elsewhere in the run cleared every Vault copy still waiting](flaky-tests.md#70-a-lock-elsewhere-in-the-run-cleared-every-vault-copy-still-waiting-on-every-pasteboard--fixed)
  — a wait for a timed clear that a lock elsewhere in the process does first. Check something only
  the clear under test could have done, or that no lock came (a witness copy).

The first three are visible in the test's own source, as are the fifth and sixth. The fourth fires
on the volume of unrelated suites, so the same test is honest or vacuous depending on what else was
scheduled beside it — and the sixth, though visible, is armed by the machine's memory. The seventh
is visible only as a harness that reads `nsImage` or `cgImage`, and it is armed by test order: the
same blank reads blank or painted depending on whether a same-sized render was freed just before it.
The eighth is visible in the code under test, not in the test, as a hop around its log call.
The ninth, like the fourth, depends on what else was going on beside it: a lock anywhere in the
process, the display turning off included.

---

## Before you conclude

**Do not stop at `--filter`.** Passing in isolation proves almost nothing — most of these mechanisms
need the rest of the suite present to fire. Confirm against the full suite, ideally twice. The one
exception is [mechanism 10](flaky-tests.md#10-every-gate-parks-at-once-on-the-pool-their-releases-need),
where passing in isolation *is* evidence.

**Never judge `swift test` from piped output.** Under the x64 agent it exits 1 with everything
passing; `… | tail` masks the real exit code. See
[ci.md](ci.md#rosetta-corollary-swift-test-exit-code-lies-under-x86_64).

**Check whether the failure spent time.** A starved test *spends* its ceiling — 25 s or 32 s. A
missing object fails in under 0.1 s. A stall and an absence look nothing alike, and reaching for a
timing cause before checking which one you have is how mechanism 11 accumulated two dead hypotheses.

If steps 1–3 point at the environment, say so *with the evidence* and re-run. If they don't, it's
your commit — keep going.

---

## Reproducing a load-sensitive failure on purpose

Suspected flakes are worth confirming rather than assumed. Load the machine, run the suite, then
**verify the load generators actually died** — a leaked spinner poisons every later measurement on a
machine that also runs CI.

```bash
scripts/build-slot --exclusive bash -c '   # no session builds beside the probe (CLAUDE.md §7)
  trap "kill \$(jobs -p) 2>/dev/null" EXIT
  for i in $(seq 1 6); do yes > /dev/null & done
  uptime
  arch -arm64 swift test --package-path Modules/<Package> --filter <Suite>'
pgrep -x yes || echo "clean"
```

The spinners are this shell's own jobs, not `(yes &)`: that form hands each one to launchd at once,
where neither the trap nor `build-slot`, which ends what a stopped command started, can find it — a
probe stopped part-way left six spinners running.

Use CPU spin, not `sleep`, when validating that a timing test can actually fail — a sleeping process
contends for nothing and proves nothing.

**The leak that is not a spinner: a killed `swift test` orphans its test process.** Killing the
`swift test` parent — a tool timeout, a `^C`, a mutation harness giving up on a hang — does not
always take `swiftpm-testing-helper` with it, and a test that was mid-hang keeps running in that
orphan. On 2026-08-26 one sat at **100% CPU for twenty minutes** after a mutation run was timed out,
which took this Mac's load average from 2.2 to 4.7 and made the next twelve full `Modules/Sync` runs
1.5 s slower apiece; one of them then went red on mechanism 12, a load-sensitive flake that had not
appeared in the previous 44 runs. Nothing about that red named its cause. So before trusting any
measurement, and always after a run you interrupted:

```bash
ps -Ao pid,etime,%cpu,command | grep -e swiftpm-testing-helper -e PackageTests | grep -v grep
uptime      # and compare against the load you started at, not against "feels idle"
```

---

## When you have the mechanism

Go to [flaky-tests.md](flaky-tests.md) for the fix pattern, then read
[**When you fix one**](flaky-tests.md#when-you-fix-one) — a test written against a flake is
especially prone to passing for the wrong reason, so mutation-test it *after* writing it.
