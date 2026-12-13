# SyncCloud — releasing

Read before any release cut or version bump. `main` is the only line; its live marker is in the
branch table in [`CLAUDE.md`](CLAUDE.md) §1.

**A cut is never automatic.** Build the whole cut locally, then ask him once before anything reaches
`origin` (step 3 of §4). The one ask covers the whole cut.

---

## 1. Rules

- The version bump and the release notes are part of the release.
- Tags have two components — `v2.9`, never `v2.9.0` — and are used only for releases. This prints
  nothing:
  ```sh
  git tag | grep -v '^v[0-9]*\.[0-9]*$'
  ```
- A release is a tag on `main`. Tags are never branched from.

---

## 2. The version

`project.yml` is the source of truth:

```yaml
CFBundleShortVersionString: "<MAJOR>.<MINOR>-dev"   # marketing version
CFBundleVersion: "<MAJOR × 100 + MINOR>"            # build number
```

- `MacApp/Info.plist` is generated from it by `xcodegen` and tracked in git — regenerate and commit
  both.
- Only display code reads the version — the Settings rail
  (`Modules/Settings/Sources/Settings/SettingsLayout.swift`) and the launch line in
  `~/sync-cloud.log` (`MacApp/SyncCloudApp.swift`) — so changing it is safe.
- **Three copies move with it, in the same commit:** `MacApp/Info.plist`; the `versionMarker`
  literal in `Modules/Settings/Tests/Settings/SettingsLayoutTests.swift`; the branch table in
  `CLAUDE.md`.

Check the table against `project.yml` from the repo root — this prints nothing when they match:

```sh
m=$(grep -o '"[0-9.]*-dev"' project.yml | tr -d '"')
r=$(grep '^| `main`' CLAUDE.md | grep -o '`[0-9.]*-dev`' | tr -d '`')
[ "$m" = "$r" ] || echo "main: table says $r, project.yml says $m"
```

**Marketing version.** Between releases `main` carries `<next version>-dev`. A release drops the
suffix; `main` is re-bumped straight after, so a plain number like `7.3` appears only on the tagged
commit. A non-numeric string is fine: SyncCloud is distributed
directly, not through the App Store, and Launch Services orders builds by `CFBundleVersion`.

**Build number.** `CFBundleVersion` = MAJOR × 100 + MINOR (`2.9` → `209`, `2.10` → `210`, `3.0` →
`300`). It changes in the same edit as the marker; the `-dev` build shares it with the release it
becomes. Keep MINOR under 100 (ordering) and MAJOR under 100 (the rail's width budget, §5).

---

## 3. The notes

- They live in `RELEASE_NOTES.md` and `docs/releases.html`. Pages serves `docs/` from `main` and
  publishes on push.
- **Until the cut, notes are a draft:** the article is `<article class="rel draft">`, the previous
  release keeps `latest`, and `RELEASE_NOTES.md` has `## <version> — DRAFT, not released`.
- **Audit every claim against the previous tag, one command per claim**, with
  [`docs/release-notes-audit.md`](docs/release-notes-audit.md) (§4 step 1).

---

## 4. Cutting it

Work in a worktree ([`COMMIT.md`](COMMIT.md)). The examples cut `v7.3`.

1. **Drop the suffix and publish the notes, in one commit.**
   - `project.yml`: `7.3-dev` → `7.3`; `CFBundleVersion` is already `703`.
   - `RELEASE_NOTES.md`: remove the DRAFT heading and blockquote.
   - `docs/releases.html`: remove `class="rel draft"`; the tag `draft` / "In development" becomes
     `latest`; the previous release swaps `latest` for a theme tag; the footer changes from
     `Changes so far: <prev>...main` to `Full changelog: <prev>...<new>`.
   - Before committing, work through [`docs/release-notes-audit.md`](docs/release-notes-audit.md):
     convert "Still to come", run the draft-word grep (the markup list is not the whole set), and
     audit every claim.
   - **Work owed before the cut.** On `main`, read "Owed before the next cut" in
     [`docs/vault-tech-debt.md`](docs/vault-tech-debt.md): what is listed there lands first, or the
     ask names it as not done.
   - **The front pages move with the notes.** `README.md` and `docs/index.html` headline the new
     version ("New in <version>"), drop every "new in <previous>" tag, and say nothing the release
     changed. Grep both for each feature the notes retire or rename. Then look at each screenshot
     in `docs/assets/screenshots/` they show: a shot of a layout the release changed is reshot
     before the cut, or named in the ask as out of date. v7.1 was cut with both stale; nothing here
     said to check.

2. **Regenerate and update the marker.** Run `xcodegen`; set `versionMarker` in
   `SettingsLayoutTests.swift` to the same string; run the table check (§2).

3. **Commit, ask, land on `main`, and wait for CI to pass on that SHA.**
   - Stay off the machine while CI runs — the runner is this Mac, and load causes flakes.
   - Before rerunning a red, check `uptime` and
     `gh api repos/agirish/sync-cloud/actions/runners --jq '.runners[].busy'`. Budget a rerun into
     the cut. Failing suites that pass in under a second locally at the same SHA (against a ~12 s
     timeout on CI) are load, not code.
   - Check that the folder survey's ground truth ran — `FolderSurveyGroundTruthGateTests` prints the
     verdict, and a `SKIPPED` line names the gate that closed it:
     ```sh
     gh run view <run-id> --log | grep '\[ground-truth\]'   # want: RAN — …
     ```
     On CI it always reads `SKIPPED` (`liveProfile is in SYNCCLOUD_SKIP_MACHINE_PINNED`). To get a
     RAN, run `FolderSurveyGroundTruthTests` locally with the display woken and held:
     `nohup caffeinate -u -t 1200 &`, run the suite, then `pkill` the hold (`caffeinate -u <cmd>` or a
     short `-t` is not enough). A SKIPPED does not block the cut.

4. **Tag that commit, push the tag, then create the release:**
   ```sh
   git tag v7.3 <sha> && git push origin v7.3
   gh release create v7.3 --target main \
     --title "v7.3 — <the lede, shortened>" --notes-file <body> --latest
   ```
   Then confirm the tag did not move:
   `gh api repos/agirish/sync-cloud/git/refs/tags/v7.3 --jq .object.sha` is unchanged.

5. **Re-bump `main` immediately, in its own commit** — it becomes `7.4-dev` / `704`:
   `project.yml`, `xcodegen`, the test marker and the `CLAUDE.md` table.

6. **Install and confirm.** Run the `install-sync-cloud` skill; the newest `launched` line
   of `~/sync-cloud.log` must name the new version.

---

## 5. The version line has a width budget

- The Settings rail is fixed-width (176 pt) and does not scroll; its version line has no `lineLimit`,
  so a long version wraps and pushes the Large text size past its opening.
- **The ceiling is 19 characters including `SyncCloud `.** The column is 142 pt:
  `SyncCloud 10.10-dev` measures 136 pt; `SyncCloud 100.10-dev` measures 145 pt and wraps. The
  per-size table is in the test's doc comment.
- Tests lay the line out through `SettingsRail.versionText` with `versionMarker`, because
  `Bundle.main` under `swift test` has no version. Keep `versionMarker` equal to `project.yml`.
- `theVersionLineFitsTheRailOnOneLine` fails if a version is too long. Do not widen the rail without
  re-measuring the tabs that share its opening.
