# SyncCloud

**Your documents, in order, across every cloud you use.**

SyncCloud is a Mac app for the files you keep in iCloud Drive, Dropbox, OneDrive and Google Drive.
It shows what differs between two folders, files what's loose, finds duplicates, keeps the ID
numbers you get asked for behind Touch ID, and lets you write notes and sign PDFs. Every change it
makes can be undone.

🌐 **[See it in pictures →](https://agirish.github.io/sync-cloud/)**

<p align="center">
  <img src="docs/assets/screenshots/hero-compare.png" alt="SyncCloud comparing two folders side by side" width="900">
</p>

## What it's for

### 🔍 See what differs, then make it match

Point **Compare** at two folders: iCloud Drive and Dropbox, say, or two folders on one disk. It
lists what is only on one side, what is newer, and names that only look the same. Copy
or move with a click, or step through each difference with **Guided Review**. **One-way sync**
keeps chosen iCloud Drive folders, and the files beside them, copied to Dropbox each time you
press Sync Now.

### 🗂️ A Documents folder that stays tidy

**Organize** looks after one folder:

- **To File** suggests where each loose file belongs, learned from how you already file things.
- **Duplicates** finds identical copies and drifted versions, and never trashes the last copy.
- **Renames** catches names a provider would reject before they cause trouble.
- **Missing** lists the monthly statements an account folder doesn't have yet.
- **Storage** shows where the space went.

### 🔐 The number you need, while you're on the phone

The **Vault** (⌘U) reads passports, visas, driver's licenses, insurance policies and the account
numbers on your papers, from folders you choose, on this Mac. It keeps them sealed behind Touch ID.
Search, press Return to copy, or show an ID in Large Type to read it out.

### 💬 Ask about your files

**Ask Claude** (⌘J) answers questions about what you're looking at, finds files, and proposes
moves, renames and PDF jobs on a card you apply. It runs on your own Anthropic API key. It sees a
description of the screen, not your files, and nothing from inside a file is sent until you share it.

### ✏️ Write, read and sign

**Edit** is a Markdown and plain-text editor with a live preview. It is also a PDF workspace that
rotates, reorders, compresses, fills in and signs, always into a new file beside the original.

### 📁 Everything you expect from Finder

**Browse** a folder in columns, with tabs and a sidebar of favorites. Open, Open With, Duplicate,
Compress, Expand and Share are on every file's right-click menu.

| Reviewing differences | Filing loose files | Finding duplicates | Signing a PDF |
|---|---|---|---|
| ![Guided Review](docs/assets/screenshots/compare-review.png) | ![To File](docs/assets/screenshots/tidy-organize.png) | ![Duplicates](docs/assets/screenshots/tidy-duplicates.png) | ![Edit a PDF](docs/assets/screenshots/edit-pdf.png) |

## Your files stay yours

- **It runs on your Mac.** SyncCloud itself talks to one server only: Claude's, when you ask
  something, with your key. Your cloud apps keep doing the syncing they already do.
- **Nothing is lost by accident.** Deletes go to the Trash. A replaced file is staged and swapped
  in, with the old one kept. Each run is one ⌘Z.
- **It asks rather than guesses.** When a move or a name is ambiguous, it stops and says so.

## Get started

You need **macOS 26** or later, and Touch ID for the Vault. Apple Intelligence and an Anthropic
API key are optional.

SyncCloud is built from source, with **Xcode 26** and
**[XcodeGen](https://github.com/yonaskolb/XcodeGen)**:

```bash
brew install xcodegen
xcodegen generate
open SyncCloud.xcodeproj      # then Build & Run (⌘R)
```

The first launch walks you through a short setup. Reopen it any time from
**Help ▸ Set Up SyncCloud…**.

**To use Claude**, get a key from the [Claude Console](https://platform.claude.com/settings/keys)
and paste it in **Settings ▸ Ask Claude ▸ Key & Spending**. It is kept in the Keychain. Each answer
shows what it sent and what it cost, under a monthly limit you set. Without a key, everything else
works, and filing suggestions come from an offline engine.

## Command line

`synccloud` compares and syncs folders from the terminal, with no window:

```bash
cd SyncCloudCLI
swift run synccloud scan -L iCloud/Documents -R OneDrive/Documents
swift run synccloud sync -L ~/A -R ~/B --direction to-right --strategy keep-both
```

Full docs: [`SyncCloudCLI/README.md`](SyncCloudCLI/README.md).

## For contributors

```
MacApp/          the SwiftUI app
Modules/         Swift packages: Sync (engine), FileExplorer (panes, Compare, Organize, Edit),
                 Dashboard, Settings, Design, Events
SyncCloudCLI/    the command-line tool
docs/            the website and engineering notes
```

Tests run on every push ([`docs/ci.md`](docs/ci.md)). What's planned is in
[`ROADMAP.md`](ROADMAP.md), and what changed is on the
[releases page](https://agirish.github.io/sync-cloud/releases.html).

## License

Provided as-is for educational and personal use. SyncCloud is not affiliated with Apple,
Microsoft, Dropbox, Google or Anthropic.
