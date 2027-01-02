import SwiftUI
import AppKit
import Design
import FileExplorer

/// The content behind Help ▸ SyncCloud Help (⌘?). Pure data (sections of topics, each a short
/// article of typed blocks), kept UI-free so SyncCloudTests can pin the shape (unique ids,
/// resolvable cross-links, no empty copy) without a view.
///
/// Every article is a hand-maintained mirror of what the app does: when a feature changes, update
/// its topic and the pin test together. No Sync/Events dependency, since this is words about the
/// app. The `FileExplorer` import is only for the view half's wrapping layout for related chips.
enum HelpBook {

/// *Requires macOS N or later*, read off the bundle, never typed: a hand-typed number goes stale
/// across major bumps, and a reader checks it before downloading. It comes from
/// `LSMinimumSystemVersion`, which Xcode writes from `project.yml`'s `deploymentTarget`, so
/// raising the target moves this sentence too.
///
/// The fallback is vague on purpose: with no key to read (any host but the app bundle) it names no
/// version rather than a stale one. The app-target test keeps the real bundle off that path.
    static var minimumSystemRequirement: String {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String,
              !raw.isEmpty else {
            return "Requires a recent version of macOS."
        }
        // "26.0" is not how anyone says it; "15.4" is. Only a trailing `.0` goes.
        let shown = raw.hasSuffix(".0") ? String(raw.dropLast(2)) : raw
        return "Requires macOS \(shown) or later."
    }

    /// One rendered piece of an article. The renderer owns layout; the data owns words.
    enum Block: Equatable {
        /// A paragraph of running text.
        case paragraph(String)
        /// A short list of points, each rendered as its own row.
        case bullets([String])
        /// A highlighted aside — a tip or a safety note — set off with a bulb.
        case tip(String)
        /// The difference-badge key: icon, mood, label and one-line meaning. Only "Reading the
        /// list" uses it; as data, the legend stays testable and consistent.
        case legend([LegendItem])

        /// Flattened text of the block, for the sidebar search index.
        var searchableText: String {
            switch self {
            case .paragraph(let s), .tip(let s):
                return s
            case .bullets(let items):
                return items.joined(separator: " ")
            case .legend(let items):
                return items.map { "\($0.title) \($0.detail)" }.joined(separator: " ")
            }
        }
    }

    /// The mood of a legend row: the semantic colors the differences list uses, resolved to a
    /// concrete `Color` at render time so this stays pure data.
    enum Mood: Equatable {
        case accent, warning, danger, success, neutral
        /// The Differences list's name-conflict yellow (`DifferenceGlyph.color(for: .nameConflict)`),
        /// softer than danger-red, which the list never paints for a conflict.
        case caution
        /// The copy-direction tints the Differences list actually paints
        /// (`DifferenceGlyph.color(toRight:)`): blue for →, purple for ←.
        case copyRight, copyLeft
    }

    /// One row of the difference-badge legend.
    struct LegendItem: Equatable {
        let systemImage: String
        let mood: Mood
        let title: String
        let detail: String
    }

    /// A single help article, addressed by the `Topic` that owns it.
    struct Article: Equatable {
        /// The one-line summary under the title.
        let intro: String
        /// The body, top to bottom.
        let blocks: [Block]
        /// Ids of related topics, rendered as tappable chips. Every id must resolve to a real
        /// topic; `HelpBookTests` enforces it.
        let related: [String]

        init(intro: String, blocks: [Block] = [], related: [String] = []) {
            self.intro = intro
            self.blocks = blocks
            self.related = related
        }
    }

    /// A navigable entry in the sidebar.
    struct Topic: Equatable {
        /// Stable identifier used for selection and cross-links, never shown to the user.
        let id: String
        let title: String
        let systemImage: String
        let article: Article
    }

    /// A titled group of topics in the sidebar.
    struct Section: Equatable {
        let title: String
        let topics: [Topic]
    }

    // MARK: Content

    static let sections: [Section] = [
        Section(title: "Getting started", topics: [
            Topic(id: "setup", title: "Set up SyncCloud", systemImage: "checklist", article: Article(
                intro: "Setup is ten screens: five short questions, then a look at what SyncCloud made of your folders. It asks for the handful of things the app cannot work out on its own — which of the places on this Mac you use, which folder to read, your name as documents print it, who else your documents belong to, and which short folder names are countries. It runs itself once on a new install, and Help ▸ Set Up SyncCloud… opens it again any time.",
                blocks: [
                    .paragraph("The order matters: SyncCloud reads your folder early, on screen 2, so the three questions after it can be asked with your own folder names in front of you rather than in the abstract. Reading is names only — no document is opened at that stage."),
                    .bullets([
                        "1 Locations — everything found in the system’s cloud-storage folder, plus any folder you add. Everything arrives switched on; switch off what you don’t use. Settings calls this tab Sources, and it is the same list.",
                        "2 Learn — the folder SyncCloud reads. One folder, not a whole account: Documents is usually the right one. Skipping is allowed, and then Organize files by folder name alone.",
                        "3 You — your name, and the forms of it a document might print. Order matters, so surname-first is offered as its own form; initials are offered and left unticked. The surname is only used to build the forms — it is not saved on its own.",
                        "4 People — anyone else whose documents live in your folders. SyncCloud proposes the names it found — a folder sitting directly under one that says what its children are, like a person’s folder under Family — and each chip carries the folder that vouches for it. Nobody is added when you arrive, and you can type a name that has no folder at all.",
                        "5 Countries — the short folder names that might be country codes. A name is ticked for you only when it is a real country code and it splits several different parent folders; everything else is offered unticked, because a name like IT is as likely to be a department.",
                    ]),
                    .paragraph("Then Structure: the tree SyncCloud read, with its reading of each folder beside it — “a year”, “files go here”, “inbox: nothing will be filed here”. Nothing has been written at this point, so going back to fix a name, a country or the folder itself costs nothing. Save writes the folder profile: the record of how your tree is shaped, and the thing that lets Organize propose a destination for a loose file and a better name for a badly named one. It takes effect straight away, with no relaunch. On a big folder Structure can open before the reading is done: it says it is still reading, and its button is Skip Saving, which goes on without waiting and saves nothing — come back to Structure once the reading is in to save it. If the reading fails, Structure says why and offers Try Another Folder…; its button is then Continue, and nothing is saved."),
                    .paragraph("Save can also start reading your documents — page one of each, in the background, over a few hours. That is optional, the switch says so before you press the button, and it can be paused or stopped from any Organize lens."),
                    .paragraph("The last two screens decide nothing: Workspaces says what to do next, and Appearance offers text size, light or dark, and an accent. Nothing here is locked in — every answer has a home in Settings, and setup is a faster way to give them all at once rather than the only way. Settings ▸ Advanced has both: “Run Setup Again…”, which keeps your answers, and “Reset Setup…”, which forgets that setup has run and opens it again from the beginning. Leaving setup partway — Esc, ✕, a click outside it, opening Settings or Help over it, closing the window or quitting — keeps the answers on the screen you were on, as moving to another screen does, but not a reading that was never saved. On a Mac that hasn’t been set up yet, setup offers itself again on the next launch."),
                    .tip("It all happens on this Mac. Two things in SyncCloud can reach a third party, and neither is part of setup: Organize’s optional Refine pass, which asks Claude about a scan’s results, is off until you save a key and never runs on its own; and Ask Claude, which sends only when you ask it something. Both need an Anthropic API key you add yourself."),
                ],
                related: ["what-is-synccloud", "choose-folders", "people", "organize-workspace"]
            )),
            Topic(id: "what-is-synccloud", title: "What is SyncCloud?", systemImage: "sparkles", article: Article(
                intro: "SyncCloud works on your cloud folders through four workspaces — Browse one provider’s files, Compare two folders side by side, Organize what’s out of place, and Edit to write in a text file — without ever removing anything you didn’t approve.",
                blocks: [
                    .paragraph("They are four different kinds of place rather than four tasks. Browse shows one tree and proposes nothing, Compare holds two trees side by side, Organize is everything the app concludes about one tree, and Edit changes what is inside a single file."),
                    .bullets([
                        "Browse — the plain file browser: one provider’s tree at full width, nothing proposed, nothing changed.",
                        "Compare — pick any two cloud folders, or two folders inside the same provider, and scan them. The differences list shows everything that isn’t identical, and which way a copy would go.",
                        "Organize — seven sections over a single tree: To File, Duplicates, Renames, Restructure, Missing, Rules, and Storage. Most act on what they find; Missing lists the statements your account folders lack; Rules sets the standing instructions; Storage only reports where the space goes.",
                        "Edit — open a text file from the folder you are in and write in it. The only place in SyncCloud that changes what is inside a file, and it saves as you go, a couple of seconds after you stop typing.",
                    ]),
                    .paragraph("Two things reach across the workspaces. Ask Claude, ⌘J, is a chat that answers questions about what is on screen, takes you places, and proposes changes you apply. One-way sync copies chosen iCloud Drive folders to Dropbox when you click Sync Now, set up from Compare."),
                    .tip("Nothing is copied, moved, or removed until you ask, and ⌘Z takes back what you just did. ⌘1 through ⌘4 switch workspaces."),
                ],
                related: ["setup", "browse-workspace", "editor-workspace", "organize-workspace", "scan", "ask-claude", "one-way-sync"]
            )),
            Topic(id: "browse-workspace", title: "Browse your files", systemImage: "folder", article: Article(
                intro: "Browse is where SyncCloud opens, and it’s the plain file browser: one provider’s tree at the full width of the window, with nothing proposed and nothing changed. It’s where you go to work on files by hand, without a lens’s opinion.",
                blocks: [
                    .bullets([
                        "Move through Finder-style columns — clicking a folder opens the next column — or switch the pane to a tree; the choice is remembered for Browse on its own.",
                        "The preview is in the pane’s Info — click ⓘ in the pane bar, or choose View ▸ Info Inspector (⌘I), and the pane you are working in shows it as a column at its right edge, or as a drawer over the pane when the pane is too narrow for a column. Select a file and its preview fills the top of Info, with its name, kind and size under it, then a row of icon buttons — Open in Edit for a text file or a PDF, then Quick Look, Reveal in Finder and Copy Path — and its details. A folder shows its icon and a summary in the same place. Because Info keeps its own column, selecting a file or a folder never changes how wide the columns are. Drag the bar under the preview to give it more room or less: drag it to the top to hide it, double-click it to put it back, and SyncCloud remembers where you leave it. Each pane remembers whether its Info is open, and in Compare each pane describes its own selection. Space opens Quick Look on the selected file, in columns or in the tree.",
                        "In columns you can walk without the mouse: ⌘↓ opens the selected folder in a new column, and ⌘↑ closes the rightmost one. ⌘↓ is File ▸ Open and ⌘↑ is in the Go menu, and on folders they move only the columns — the scan and the folder each pane is comparing stay where they are. ⌘↑ stops at the first column rather than stepping back out of it; ⌘[ is the one that goes further back. On a folder, both are grayed out in the tree view, which has no columns to walk.",
                        "To open a file in its own app, as a double-click does in Finder, right-click it and choose Open, or press ⌘↓. Open With lists every app that opens it, its default first, and opens it in the one you pick just this once, without changing the default; Other… picks any app. A Keynote file, an app or another package opens the same way, and in Browse “Show Package Contents” goes inside one. A text file whose default app is SyncCloud opens in Edit.",
                        "Duplicate (⌘D) makes a copy of each selected item beside it, named as Finder names one: “Report copy.pdf”, then “Report copy 2.pdf”. ⌘Z takes the copies back to the Trash, unless you have changed one since. Compare doesn’t offer it, since a copy there would be a difference on one side only.",
                        "Compress makes a .zip beside the selected items, as Finder does: “Report.pdf.zip” for one, “Archive.zip” for several, which must be in one folder. Expand, on a .zip, unzips it beside it: an archive holding one item gives that item back under its own name, and one holding several gives a folder named for the archive. ⌘Z takes back what either made, unless you have changed it since. Both are grayed out for a file that is only in the cloud: download it first. Compare offers neither.",
                        "Share… opens the Mac’s share sheet for the selected items — AirDrop, Mail, Messages, Notes and the rest — from the row menu or File ▸ Share…. It writes nothing, so Compare offers it too, and it stays during a run. It is grayed out for a file that is only in the cloud: download it first.",
                        "Hold two places at once with tabs: right-click a folder and choose “Open in New Tab”, or press ⌘T to open a second tab on the folder you are in. The strip appears as soon as there is a second tab.",
                        "Each tab keeps its own folder, and its selection, search and Back history for as long as the app is open. With “Reopen panes where I left off” on — it is on by default — the tabs you leave open come back the next time you launch. ⇧⌘] and ⇧⌘[ step between them, and so do ⌃⇥ and ⌃⇧⇥ — though in Compare, ⌃⇥ moves focus to the other pane instead; ⌘W closes one, and closes the window on the last.",
                        "Drag a tab along the strip to reorder it. Right-click one to pin it: a pinned tab sits at the front, keeps its place when the strip runs out of room, survives “Close Other Tabs”, and drops its ✕ so a stray click can’t take it.",
                        "A status bar sits at the foot of the pane: how many items the tree holds, what your selection comes to, how many files are still in the cloud, and when the listing was read. Turn it off with View ▸ Status Bar. As the pane narrows the line drops facts from the right, keeping the item count longest.",
                        "The cloud-only count reads “—” for a while after the tree loads. Finding it means asking the filesystem about every file, so it is counted in the background rather than making you wait for the folder — and a dash is shown instead of a number still climbing toward the answer.",
                        "Filter, on the pane bar — or View ▸ Filter by Type — filters the pane by type of file. It lists every type in the folder and the folders inside it, grouped as Images, PDFs, Apps & installers, Archives and so on, with counts. Tick the types to show, or click Only beside one; unticking one from no filter shows every other type, “All but Images”. Folders that hold a match stay where they are with a count beside them, a folder you have open stays while it is open, and the rest are hidden. In Browse the status bar says how many items are shown, with a chip that clears the filter; in Compare and Edit the Filter button is lit while a filter is on. Each tab keeps its own filter until you quit, and a copy, move or Trash of a folder says what the filter was hiding inside it.",
                        "A pane notices when its folder changes on disk after it was read: the status bar’s reading time says “changed since”, and Compare’s scan age does the same. With Settings ▸ Browse’s “Rescan when files change” on — it is off to start with — the pane reads the folder again instead, at most once in 30 seconds. SyncCloud’s own changes don’t count, and a pane on a network volume isn’t watched.",
                        "⌘F searches the tree you’re browsing; ⌘K opens Go to, which reaches anywhere the app can go by name.",
                        "Right-click a folder for “Organize This Folder…”, “Check This Folder’s Shape”, “Plan This Folder’s Shape…” or “Set Up Like Its Siblings”, or a file for “Find Duplicates of This” — each lands in the matching Organize section. Most of them are in the Organize menu as well, aimed at whatever the focused pane has selected, with “Undo This Reorganization…” at the bottom for the last landing Restructure applied. “Check This Folder’s Shape” is the one that lives in the row menu and ⌘K instead.",
                        "Right-click a PDF for PDF Tools: Rotate All Pages, Split…, Compress…, Clean Metadata…, and Protect with Password… or Remove Password… — the same tools, sheets and copy names as the tools menu above a PDF in Edit, and in every file pane: Browse, either side of Compare, Organize’s and Edit’s own. Each writes a new copy next to the original — “Statement (compressed).pdf” — and leaves the original as it was, and the message it leaves in the pane offers Open in Edit and Reveal in Browse. Select several PDFs to rotate, compress or clean the metadata of all of them at once: one sheet sets the options, the files go one at a time, a file that cannot be done — one locked with a password, or already as small as Compress gets it — is skipped, and the banner afterwards names the files skipped and why — the first five, then how many more. Cancel keeps the copies already written. Combine 3 Files… makes one PDF of the PDFs selected: its sheet lists them in order, ↑ and ↓ move one, and the new file — “Receipt (combined).pdf” to start with, or the name you type — is saved where the first one is, keeping no bookmarks and no fillable forms. Split… makes several PDFs of one: type the pages the new files start at, like 4, 9, and each part is saved next to it, named for its pages — “Statement (pages 4–8).pdf”. Stop keeps the parts already written. The submenu is not there for a folder, a file still in the cloud, or a selection that is not all PDFs. File ▸ PDF Tools holds the same submenu for the PDFs selected in the focused pane — “PDF Tools · 3 files” for several — whenever Edit is not showing a PDF, and is grayed out where the submenu would not be there.",
                        "Right-click a Word, Excel or PowerPoint file, an RTF, a Markdown note or a .txt for Save as PDF: the PDF is written beside the file, under its name — “Lease.docx” becomes “Lease.pdf”, or “Lease 2.pdf” when that name is taken — and the file itself is not changed. Markdown and text come out as the pages Edit’s Print makes; Word, Excel and PowerPoint as macOS draws them in Quick Look, with each sheet of a workbook in turn and each slide on a page of its own. A slide that is a picture comes out as one, with its words recognized and laid invisibly over it so the PDF can be searched — the banner says so, how many of a deck’s slides it was when not all of them, and that a word may be misread. Select several files to save them all at once, one at a time, with Stop; a file that cannot be read is named in the banner. A folder you can’t write to asks where to save instead. It is not offered for a PDF, a folder or a file still in the cloud, and File ▸ Save as PDF does the same for the files selected in the focused pane.",
                        "To compare two files that are not duplicates of each other, select one in a pane and right-click the other: the menu offers “Compare with ‘…’ from ⟨the other pane⟩”, and opens the same side-by-side viewer. Two files picked in one pane offer “Compare These Two Files”. Both are read-only — the panes already own copying, moving and deleting.",
                        "The rest of a row’s right-click menu is in the File menu for the same reason — Open in Edit, Open in New Tab, Quick Look, Download, Reveal in Finder, Rename, Copy to…, Move to… and New Folder with Selection all act on the focused pane’s selection, so none of them needs you to find the right row to right-click first. File ▸ Download is offered for one file whose content is still in the cloud, and reads Download All for a cloud folder or several items, as the row’s menu does — the downloads run in the background, and the rows update as the files arrive. If the cloud refuses, SyncCloud shows the file in Finder instead, where opening it downloads it. Open in Edit has a key, ⌘O, which nothing else in the app had claimed, and New Folder with Selection has Finder’s, ⌃⌘N. Rename also answers to ↩ with a row selected, the way it does in Finder; the menu item carries no key because a bare ↩ registered there would take the Return that commits every sheet in the app.",
                        "Right-click a folder in iCloud Drive or another cloud folder — Google Drive, Dropbox, OneDrive — for Download All: every file inside it, at any depth, that is still in the cloud is downloaded in the background, and the rows update as the files arrive. Select several files and folders and it covers them all. Keep Downloaded, on a file or folder in iCloud Drive, is Finder’s own: SyncCloud downloads it now, and macOS keeps it on this Mac rather than removing it when space runs low. It is ticked on anything inside a folder that is kept downloaded — Desktop and Documents are, when iCloud syncs them — and grayed there, because the folder keeps it. It works on a selection of up to 20 items, ticked when every one is kept. It is offered for iCloud Drive alone because the other cloud folders were seen to ignore it, and it is on the right-click menu only. Untick it and the files stay downloaded; macOS may remove them later to free space.",
                    ]),
                    .tip("Browse and Compare’s left pane share the same spot, so switching over keeps you in the folder you were just browsing — tabs and all. To aim Organize at a folder, use “Organize This Folder…” from its right-click menu."),
                ],
                related: ["what-is-synccloud", "folder-sidebar", "choose-folders", "command-palette"]
            )),
            Topic(id: "editor-workspace", title: "Write in a text file", systemImage: "square.and.pencil", article: Article(
                intro: "Edit is the one place in SyncCloud that changes what is inside a file rather than moving files around. It lists the text files and PDFs in the folder you are in, opens one, and saves a text file for you — a couple of seconds after you stop typing, and whenever you leave it. ⌘S writes immediately if you want to be sure.",
                blocks: [
                    .bullets([
                        "The file list shows the text files and PDFs in the folder the file pane on its left is showing — Markdown, plain text, the other text kinds SyncCloud already reads, and PDFs under a heading of their own. That pane starts folded to a narrow strip; click it open to browse anywhere, or use the sidebar to jump — in Edit the sidebar stays beside the folded strip, and the list follows the folder you pick in it. Open that pane and the list steps aside: the pane is the list, files Edit cannot open are dimmed, and one click opens a file.",
                        "There are eight ways to bring a file here. Every one but Compare’s list of differences also takes the file pane on the left to the file’s folder — to the tab already showing it, or to a new tab on whichever source holds it, so the tab you were in keeps its place. From Compare or Organize it only goes as far as the pane’s own source reaches, because what is on screen there belongs to that source: a file on another one opens, and the pane stays where it is. Compare’s list leaves the pane where it is altogether, because in Compare it is half of the comparison, and runs the comparison again when you come back to it after editing the file. Three are wherever a file pane lists it — in Browse, either Compare pane or the columns view: right-click a text file and choose Open in Edit, the first line of its Open With submenu; click Open in Edit, the first of the buttons under the file’s name in a pane’s Info (⌘I); or choose File ▸ Open in Edit — ⌘O — for the one text file selected in the focused pane. The next two are right-click menus elsewhere: a row in Compare’s list of differences offers Open in Edit once for each side the file is on, and a copy in Organize’s duplicates offers it first. One more is the files you opened last: Edit’s page lists them when no file is open, and File ▸ Open Recent holds the same list in every workspace. The last two are from outside SyncCloud: in Finder, a text file’s Open With menu offers SyncCloud for any kind of text the Mac recognizes, and choosing SyncCloud under Open with in Get Info, then Change All…, makes a double-click open every file of that kind here — SyncCloud never makes itself the default; and a file dragged from Finder onto Edit’s page, while no file is open, opens as Open With opens it. Open several at once, or drop several, and the first opens here, while the others wait in the file pane: each folder not already open gets a tab of its own, behind the one you are in, with its files selected — and a folder among them is named in a banner, since Edit opens files. Opening a file with Open With when SyncCloud is not running opens Edit wide — the file pane and the sidebar closed, as Expand does, until you open them again. A file still in the cloud is downloaded and opens when it arrives, and one opened while you are already in Compare leaves the pane where it is, as the list of differences does — in Organize it keeps to the pane’s own source, as Organize’s own doors do.",
                        "A PDF opens here too, through the same doors, and the file you opened is never changed: its Tools and Fill & Sign write each change to a new PDF beside it. Reading one, finding in it, its tools and filling in and signing it are in Read, fill and sign a PDF.",
                        "A dim row is one that can be listed but not opened: a file too large to read, or one that is still in the cloud and has not been downloaded. Point at it and the list says which. A file that holds no readable text at all is not opened either, and the editor says so instead. Under the reason Edit gives for a file it can’t open, Quick Look and Reveal in Finder still reach it — and Try Again reads it once more when it kept changing while it was read.",
                        "Autosave can be switched off for one file at a time — the Autosave switch sits on the line under the file name, next to what kind of file it is. Off, nothing is written until you press ⌘S, and leaving the file asks whether to save it, the way documents used to. It is per file and it lasts for as long as the app is running: close the file and come back and it is still off, but quitting SyncCloud puts autosave back on everywhere, so the safe setting is always the one you start from.",
                        "The dot beside the file name is where your typing is. While you type it is on; a second or two after you stop it goes out, and that is the write having landed. There is no word for either — a header that said “saved” at all times would be saying it whether or not anything had ever been written, and the dot going out is the thing you can actually trust.",
                        "Words appear on that line only when they change what you have to do. If you switch Autosave off, the line says “unsaved — ⌘S”, because nothing is coming to write the file and you are the one who has to — click the words to save, as ⌘S does. If the dot turns amber and the line says “not saving”, something is in the way and nothing you type is reaching the file until you settle it — see below. And a file that cannot be written at all says “read only”.",
                        "⌘N makes a new text file in that same folder. It opens a name field in the file list — nothing exists on disk until you press ↩, and a name with no extension becomes .md. When that folder is no place for a file — a system folder such as the top of the disk, Applications or Library, the top of your home folder, the Trash, a folder you can’t write to, or no folder at all — the file goes in Notes, inside Documents, instead: ⌘N makes that folder if it is not there yet and takes the file pane to it, so you name the file where it will be — except from Compare, where the pane is half of the comparison and stays put, and the name field says Notes instead. From Organize the pane goes to Notes only if its own source holds it.",
                        "A Markdown file gets Source, Preview and Split above it: the text you typed, the rendered document, or both side by side with a divider you can drag — double-click it to put it back in the middle. The same three are the first items of the Text menu, ticked for the one showing, on ⌃⌘1, ⌃⌘2 and ⌃⌘3. Other text files are always just the text, so the choice is not offered — the capsule is hidden and Text ▸ Preview and Split are grayed. In Split the preview follows the text as you scroll it.",
                        "Expand, at the right-hand end of that row beside Close, gives the document the window: the Files list goes, and the file pane and the sidebar go too if they are open. While it is on it reads Files, lit, and pressing it brings back each of them as it was before. The Files button on the strip at the left edge — or View ▸ File List, ⌃⌘T — brings back just the list, and leaves the file pane folded. ⌃⌘S brings the sidebar back without leaving Expand. Open the file pane again and Expand is over: the sidebar is back beside it, and folding the pane later shows the Files list as usual; pressing Expand puts them away again. Text ▸ Expand does the same on ⌃⌘E, ticked while it is on, and it is remembered. In a narrow window the word goes first, before the Source, Preview and Split names, so the file’s name keeps its room.",
                        "⌘P prints what Preview shows: the rendered document, whichever of the three you are looking at — printing a Markdown file means the document, not its markup. File ▸ Export as PDF… — named for the document, Export “Plan.md” as PDF… — writes those same pages to a file instead, offering the folder the file list is reading and the document’s own name with .pdf on it. A plain text file has no rendered form, so both print it as text, wrapped to the page. Either way it is what is on screen that is printed, including typing that has not been saved yet.",
                        "⌘F searches the open document when the caret is in it — find, replace, replace all, and a count of the matches as you type. Find, beside the Source/Preview/Split buttons, does the same with the mouse. Anywhere else in SyncCloud ⌘F still finds files in the pane, exactly as it did; it follows the caret rather than the workspace, so ⌘F typed in a pane’s own search box is still about files. With the bar open, Text ▸ Find Next (⌘G) steps to the next match, Text ▸ Find Previous (⇧⌘G) back to the one before, and Text ▸ Use Selection for Find (⌘E) puts what you have selected into the search field.",
                        "The Markup menu carries the verbs in groups: Bold, Italic and Strikethrough on ⌘B, ⌘I and ⇧⌘X; Heading 1–3 and Body; Bulleted List, Numbered List and Task Item; Inline Code on ⇧⌘K, Code Block and Block Quote; then Link on ⇧⌘L, a Table submenu, and Divider, which draws a line across the page. Each one works on what you have selected, and the styles, headings, lists and Block Quote take themselves off if you choose them again; Link, Code Block, Divider and the Table items only ever add, so choosing one again adds another. ⌘Z steps back through all of them like any other edit. The same list, in the same order and with the same keys shown, is on the text’s right-click menu. Headings and lists have no keys because ⌘1 through ⌘4 are the workspaces. In the Table submenu, Insert Table puts a three-column table after the caret’s line, its first heading selected for you to type over; Make Table from Selection turns lines separated by tabs or commas — rows pasted from Numbers, say — into one; and with the caret in a table, Add Row Above or Below, Add Column Left or Right, Delete Row and Delete Column change it, and Format Table pads its cells so the pipes line up — only nearly, in cells holding emoji or Chinese, Japanese or Korean text, which the editor’s font draws a little wider or narrower than two letters. A table written the way Format Table writes it, its cells padded so the pipes line up, stays lined up after each change; any other keeps its own style and changes only where you asked — a new row is one new line, and adding or deleting a column changes just that cell on each row. With the caret in a table, the headings, lists, Code Block, Block Quote and Divider do nothing, because each would take rows out of the table: the right-click menu grays them, and the log says why when you choose one from the menu bar. The styles and Link work on words inside one cell, and do nothing over a selection that runs across cells, for the same reason.",
                        "Above a Markdown file’s text the format bar puts the same verbs on buttons, a group to each capsule: a Body menu that names the level the caret is on and shows each style drawn as it looks, then Bold, Italic and Strikethrough, then the bulleted, numbered and task lists, then Code, Code Block and Quote, then Link, Table and Divider. Table makes a table from the selected lines when they hold tabs or commas, and otherwise inserts a new one. With the caret in a table, a Table capsule appears with Row, Column, Delete and Format, and the buttons that would break the table gray out. Where there is room each button but B, I and S carries a short word beside its icon — Code, Bullets, Quote; right-click the bar and choose Icon Only to keep it to icons, or Icon and Text to bring the words back. Each does exactly what its Markup menu item does, and the caret stays in the text. A button is lit when pressing it would take that formatting off — select a bold word and Bold lights. Point at one to see its name, and its key where it has one. In Split the bar sits over the text half only, and with Edit in Preview on it acts on whichever half the caret is in, as the header’s Find does; when there is not room the words come off first, then each group folds into one button that lists its verbs, and in the narrowest panes the folded groups share one » menu beside B, I and S. It is not drawn for plain text, for a file that cannot be written, or in Preview unless Edit in Preview is on, and View ▸ Format Bar hides it — remembered, like Wrap Lines. To bring a hidden bar back, right-click the text and choose Format Bar, or use View ▸ Format Bar.",
                        "Lists carry on as you write them. In a Markdown file, Return at the end of a list item starts the next one — the same bullet, the next number, or an empty task box after a task — and Return on an item with nothing in it ends the list: its marker comes off and a blank line is left, so what you type next is a paragraph of its own, with a blank line kept under it too when more of the list follows. Return at the end of an item that has items under it is just a Return, because an empty item there would turn the item’s words into a heading — unless those items are tasks, where it starts the first of them with an empty box. Return anywhere else in an item — in the middle of its words, or at the end of a line they carry on from — is just a Return. Tab moves an item in a level, under the item above it, and ⇧Tab moves it back out; the lines under the item go with it, and a numbered item that starts a new sub-list becomes 1., the only number Markdown starts one with. One ⌘Z takes back the Return and the marker together. ⇧Return or ⌃Return is a plain Return: it never carries a list on, and it starts a real new line. None of this happens in a code block, in the front matter, in a quoted list or in a file that is not Markdown, and outside a list Tab and ⇧Tab do what they always did. Text ▸ Continue Lists turns it off, in Source and in an editable Preview — remembered, like Wrap Lines.",
                        "Select some words and paste a web address, and the words become a link to it — [words](address). It happens only when the clipboard holds one http or https address and nothing else — a picture copied in a browser carries its address too, and pastes as the picture — and only in a Markdown file, in Source: in Preview the address is pasted as text. Any other paste is a paste, and with nothing selected the address goes in as text. Words already in a link, or a link’s address, are pasted over as before — so the url that Markup ▸ Link selects for you is replaced by the address. One ⌘Z gives back the plain words.",
                        "The five keys act only while the caret is in the document’s text. In the Go to field, the rename row, a pane’s search box — or the find bar’s own field — they do nothing to the document, and ⌘I goes on meaning the pane’s Info there, as it does everywhere outside the document’s text — and with Edit’s file pane hidden it does nothing. Markup ▸ Italic and View ▸ Info Inspector both show ⌘I for that reason: it is one key with two jobs, decided by where you are typing.",
                        "In Preview or Split, the checkbox on a task item is a real checkbox — click it and the file itself changes from - [ ] to - [x]. Links are live too: a web link opens in your browser, and a link to a heading in the same document scrolls to it instead of leaving.",
                        "Preview can be typed in, for small changes, unless you turn that off: with Edit in the top-right corner of Preview — or of Split’s preview — or Text ▸ Edit in Preview (Experimental). It is experimental, and for Markdown files only; a file longer than 256 KB stays read-only there, and Edit is dimmed. Every change is written to the Markdown as you type — fix a word, add a sentence, press Return for a new paragraph or list item, tick a box — and ⌘Z undoes it, a run of typing at a time, as in Source. The format bar, the Markup menu and ⌘F work there too. A change Preview cannot make faithfully, such as joining two paragraphs or pasting several lines into one, is not made: the file is left as it was and the line under the document says That change needs Source., with Show in Source beside it. In a table, Tab and ⇧Tab move from cell to cell and Return goes down to the same cell in the next row; a table written with its columns padded to line up — as Format Table writes it — stays lined up as you type, and one too wide for the page is shown but left to Source. A click on a link puts the caret in it; ⌘-click opens it. Pictures go in through Source: one dropped on Preview or pasted into it — or a file — is not taken, and the line under the document says so. In Split both halves can be typed in, each showing the other’s changes as they are made, and whichever half you scroll, the other follows it.",
                        "An image written on a line of its own is drawn, as long as it is a file already on this Mac — beside the document, or at a path you gave. Nothing is downloaded: a web address shows its alt text and says so, and a file still in the cloud is left alone rather than fetched, because opening a note should not pull things onto your disk.",
                        "To put a picture in a Markdown note, drag an image file onto the text from Finder, or copy one in Finder and paste it — or paste a screenshot copied with ⌃⇧⌘4, or a picture copied in a browser, over selected words too. It is saved in an Images folder inside the note’s folder, made the first time and shared by every note there, and named after the note: Pasta-1.jpg, then Pasta-2.jpg. For a few seconds the status line says what was saved: the image, or how many, and the folder — and that it made the folder, the first time. An image file, dragged or copied in Finder, is copied as it is, and the original stays where it was; a pasted picture is saved as it came if it is a PNG, JPEG, HEIC, GIF or WebP, and as a PNG otherwise. Its link goes in on a line of its own — on the empty line you let go of it on or the caret is on, or else after the paragraph, heading, table or quote there, never in the middle of one, and inside a list item it stays in that item — so Preview draws it straight away. One drop or paste adds at most 25 MB of images, as Finder counts them, so Preview draws every one; over that nothing is added, and SyncCloud says how large they were; an image already in the Images folder is linked where it is, whatever its size. Nothing is ever written over — the number counts on past the highest one already there. ⌘Z takes the link back out but leaves the image in Images, because undo never deletes a file. A file still in the cloud has to be downloaded first, and a note that cannot be written takes no images. A drop holding anything that is not an image goes in as paths, every file of it, as drops always did.",
                        "Three switches say how the text is drawn: Wrap Lines, on to start with, and Readable Line Length and Check Spelling While Typing, off to start with. All three are on the Text menu and on the text’s right-click menu, and all three are remembered; an editable Preview follows Check Spelling too, and always wraps. Readable Line Length keeps wrapped text in a centered column — as wide as Preview’s at the default Text size — with the margins growing as the window widens — and the column grows with Text size, so a line holds about the same number of characters at every size. A window or pane narrower than that is unchanged, and the file name, the format bar and the line under the text keep the full width. It is grayed while Wrap Lines is off, because a line that does not wrap is meant to run on. Text ▸ Typewriter Scrolling, off to start with and on the Text menu only, keeps the line you are typing at mid-height in Source as you type and move with the keys — the arrows, Return, Go to Line, a heading picked under the text — with room below the last line so the end of the file comes up to the middle too. A click, a drag, the trackpad and a Find match scroll as they always have, and Preview is unchanged. Spell checking only underlines — nothing you type is replaced as you type it, so smart quotes, dashes and autocorrect stay off with no way to turn them on. In a file of YAML or shell, a curly quote is a broken file. Paper, the switch beside Autosave under the file name and also Text ▸ Paper Background, puts Source’s text on paper — white in Light Mode, dark gray in Dark Mode — and leaves the window around it as it was: with Readable Line Length on, the paper is only the centered column and its margins. It is off to start with, remembered, and grayed in Preview, which keeps its own look. In a column too narrow for it at a large Text size, the switch steps aside and Text ▸ Paper Background is the way to it.",
                        "Text ▸ Autosave This File is the header’s Autosave switch as a menu item — the same setting, ticked when it is on, and grayed on a file that could not be written anyway. Every item in the Text and Markup menus is grayed unless Edit is on screen with a document open — except Text ▸ Expand, which stays live with no file open while it is on, since it is then the way back to your files; in Preview, the Markup verbs and the find items are grayed too, because the rendered page has no text to select in — unless Edit in Preview is on, when they act on Preview’s text. The Markup items are grayed for a file that is not Markdown as well, and so are their keys and the Markup items on its right-click menu, so ⌘B never writes Markdown into a .txt or a .yaml; there ⌘I means the pane’s Info, as it does outside the text, and does nothing while the file pane is hidden. Text ▸ Go to Line… stays grayed in Preview either way: a rendered page has no line numbers to go to.",
                        "A file that opens with a --- block of settings shows it folded into one Front matter line at the top of the preview, with the number of keys in it. Click it to read them.",
                        "The file list has a Files tab, and Outline beside it while a Markdown file is open. While a PDF is open they are Files and Pages, with Outline after Pages when the PDF has two or more bookmarks. Files is the folder’s list, its text files and its PDFs each under a heading, with the folder it is reading named on the line under the tabs — that is also the folder ⌘N creates in, unless it is no place for a new file (see ⌘N above). Outline is the headings in the open Markdown file: click one to go to it, and the heading you are in is marked as you move about, the list scrolling to keep it in sight; a PDF’s Outline does the same for the bookmark at the page you are on. It keeps its place per file — come back to a document and the outline is where you left it, unless the heading you are in would be off the fold, in which case that is shown instead. A file with no headings says so rather than showing an empty list. Expand, above the document, hides the list too; the strip at the left edge has a button for each tab, and any of them brings the list back on that tab with the file pane still folded; Expand’s lit Files button or ⌃⌘E gives back everything Expand put away, as it was.",
                        "The line under the document counts its words and characters, says where the caret is, and names the file’s size, its text encoding and its line endings, so a file that came from Windows says CRLF. Edit writes Mac (LF) line endings: your first change to such a file converts it, the line says so for a few seconds, and ⌘Z undoes the change and the conversion together. Everything measurable about the file is there rather than in the header, which leaves the header to say which file it is and how you are looking at it.",
                        "In a Markdown file with headings, that line starts with the heading the caret is in — “in Method”. Click it for a menu of every heading, the one you are in ticked, and choose one to go to it: the Outline, one click away even with the file pane open or under Expand, when the file list is put away. Unless the list already shows the Outline, the menu’s last item, Show Outline in File List, opens it there — folding the file pane or ending Expand on the way, as the strip’s Outline button does. In a narrow window the heading’s name shortens first, then the character count goes, then both counts — and with text selected, the selection’s line count goes before either count does.",
                        "Select some text and the counts are the selection’s — 12 of 78 words, 64 characters selected — with the number of lines it covers too when that is more than one and there is room. Once nothing is selected, the line reads as before, and with several pieces selected at once — a column, ⌥-dragged — it keeps the document’s counts. It counts in Source, in Split and in Preview while Edit in Preview is on.",
                        "Click “Line 48, Col 12” to go to a line: type its number and press Return, and the caret goes to the start of that line, brought into view — or type 48:12 for a column on it too. Escape closes the field. A line here is a line of the file, the one an error message names, however many rows the window wraps it into; a number past the end goes to the last line, and 0 or anything that is not a number just beeps. Text ▸ Go to Line… (⌃⌘L) opens the same field. Both are for Source and Split — in Preview there are no lines to go to.",
                        "The filter button, beside the ＋ at the end of the folder’s row, filters the file list by name, for a folder with more files in it than fit. It belongs to the Files tab; ⌘N always brings that tab back, since that is where the name field opens. Click the folder’s name for a menu of the folders above it and inside it, and choose one to go there.",
                        "Under the filter’s field, Names | Contents chooses what it searches. On Contents, type a word — two letters or more — and the list shows every file in the folder and the folders inside it that contains it. Text files come first, each with its matching lines: the line’s number, and the line with the word lit. Then come PDFs, and Word and PowerPoint files, from Spotlight: Spotlight has already read them, so it says which contain the word, though not where, and it matches whole words and the starts of words. Click a line and the file opens with the word selected there, and Find holds the word, so ⌘G goes on to the next one; click a file’s name for its first match. A PDF opens with its Find searching for the word, and a Word or PowerPoint file opens in Quick Look. Return in the field opens the first result. Files that are not downloaded from iCloud are not searched — they are never downloaded to be searched — and nor are files too large for Edit to open; the line above the results counts both, and any folder that is not downloaded. Hidden files and folders, and packages, are passed over without a count. Changing the word, the folder or the switch starts the search again, and folding the filter away stops it.",
                        "A file that is not valid text opens for reading only, and says so. Saving it would replace the parts that couldn’t be read, so Edit won’t.",
                        "Edit watches the file you have open, and notices the moment it changes somewhere else — in another app, on another of your devices, by a script. If everything you typed is already saved, it simply reloads the file, keeping your place, and the line under the document says “Reloaded — changed elsewhere”. A reload is a fresh start: ⌘Z on the document does nothing after it. If the file changes into something that can’t be read as text, or can’t be read just then, the last text stays on screen, for reading only and saying why, and reloads once the file can be read again.",
                        "If you had typed something that is not saved yet, nothing is reloaded over it. A banner over the document says the file changed on disk while you were typing, and autosave stops until you answer: Compare… shows your version and the one on disk side by side; Use Disk Version takes the version on disk instead, and ⌘Z brings your typing back — and the banner with it, since the other version is still on disk; Keep Mine… writes your version over the one on disk — after asking, because the other changes are lost. Your ⌘Z history is untouched while the banner is up.",
                        "If the file is renamed or moved — in Finder, by Organize, or on another device — Edit follows it and you keep editing; the name above the document changes, and the line under it says where it went. If it is deleted, put in the Trash, or its disk is ejected, the text stays on screen with a banner saying it is no longer on disk, offering Close and Save Again, which writes it back where it was — making its folder again if that went too, and writing nothing if a file has turned up there meanwhile, which is shown instead. Close asks first, as leaving the file any other way does — opening another, ⌘N or quitting — because the text on screen may be the only copy left, typed in or not; its Save writes it back as Save Again does. A file in the Trash, and still there, isn’t asked about, since it can be put back, and nor is closing just the window, which leaves the text open. A rename on another device can arrive as a delete followed by a new file, and then it shows as a delete. A file whose newer version is still in the cloud is downloaded first, then reloaded — and with the banner up, Use Disk Version waits for it to arrive.",
                        "Saving checks once more, in case a change slipped past: pressing ⌘S over a file that changed on disk asks which version wins, in the banner’s words and order — compare the two (Compare…), take the one on disk (Use Disk Version), or keep your version (Keep Mine…, which asks once more before it writes over the other version). A file that is no longer on disk is offered Save Again, as the banner offers it, which writes it back where it was, and not the version on disk, because there is nothing left at that path to read. If you dismiss the question it stays stopped rather than asking again every couple of seconds; ⌘S brings it back when you are ready to decide.",
                        "You do not have to answer that question blind. For a file that changed, the question’s first button — Compare…, which Return presses — puts your version and the one on disk side by side, with what differs picked out line by line and word by word, and the same three answers along the bottom. Both sides can be selected and copied, which is often what you actually want: the usual case is one changed line on each side, where neither version is simply right and the honest answer is to merge them by hand. Nothing there writes anything until you press one of the three, and Keep Mine… asks first there too. A file that is no longer on disk is not offered it, for the same reason it is not offered Use Disk Version — there is nothing at that path to show.",
                        "Once autosave has stopped, the amber “not saving — changed on disk” words on the line under the file name are a button: click them to open that same comparison again. “not saving — couldn’t write” tries the save once more when clicked — point at it to see why it couldn’t — and “not saving — no longer on disk” is Save Again. Dismissing the question with Escape or Cancel leaves the file stopped and does not change anything, so this is the way back to it without pressing ⌘S. Two lines are just the state, not a button: “read only”, and “not saving — couldn’t check the save”, which means the save reached the disk and only the look afterwards failed — it clears by itself once Edit finds the file holding what it wrote.",
                        "⌘Z in Edit takes back what you did to the open file — typing, a Markup verb, a ticked box — whether the caret is in the text or in the find bar, you are reading Preview, or you have just switched between Source, Preview and Split. It is a separate history from the one that takes back file operations, so an undo here can never reach into a move or a copy; ⌘Z reaches those from Edit only while the file pane, or a field outside the document, has the keyboard. Each file keeps its own history while you work, so switching to another file and back leaves ⌘Z still able to take back what you did — the last several files you edited, for as long as the app is running. A file whose contents changed since you left it starts fresh instead, because an undo made against text that is no longer there would put back the wrong thing — and so does a file the editor reloaded while you had it open.",
                        "Right-click the file name at the top for Reveal in Browse: it takes you to the file where it lives, in Browse, without closing it here. Right-click a file in the Files list for the same, and for Reveal in Finder, Quick Look, Rename and Move to Trash… — each about the file you clicked, not the one that is open. Rename and Move to Trash are Browse’s own, with its confirmation and ⌘Z, and the open file answers them as it does from Browse: renamed, it stays open under its new name.",
                        "The line under a text file’s name says where it lives. With the file pane open it reads, say, “in Finance” — click it and the pane goes to that folder with the file selected. With the pane folded away it spells out the whole path, “iCloud › Documents › Finance”, and each part moves the folded pane there without opening it. The Files list follows it; under Expand, where neither is on screen, nothing visible changes until you bring the list or the pane back, and it is there when you do. A long path folds its middle into “…”, which lists the folders it hides, each one a click away. A file in another of your sources — the right-hand copy from Compare’s list of differences, say — is named from that source, “in Dropbox › Backup”, as words only, since the pane is on a different source.",
                        "New Text File, on the file name’s row, does what ⌘N does, in the folder its tooltip names — and it is there whether the file list, the file pane or neither is showing, and with no file open, so a new file never needs the key. When the row is too narrow for the whole name and the buttons’ words, New Text File, Find, Files and Close drop their words together and keep their icons — ＋, the magnifying glass, the arrows and × — and Source, Preview and Split drop theirs after them.",
                        "Close, at the right-hand end of that row, closes the file, and so does File ▸ Close Document — with no key, because ⌘W closes the tab. Closing saves the way leaving a file always does, and asks first only when autosave cannot write it; Cancel leaves the file open. The folder, the file pane and Expand stay as they were, and clicking the file again opens it again. The empty page keeps its header: “No document open”, New Text File, and the folder a new file would be made in.",
                        "With no file open, the page lists the last ten files you opened here — text files and PDFs, through any door — newest first, with the folder each is in and when you opened it. Click one to open it again: the file pane goes to its folder, as Open in Edit does. A file that has been deleted, or is on a disk that is not connected, is left off the list until it is back. Right-click a row for Remove from Recents. New Text File, under the list, does what ⌘N does: it asks for a name, then makes the file in the folder the sentence under it names, or in Documents › Notes when the pane is somewhere a file does not belong. File ▸ Open Recent holds the same list in every workspace, and Clear Menu at its foot empties it without touching a file. Until you have opened a file here, the page says how to open one.",
                    ]),
                    .tip("Editing always happens here, in one place, so there is only ever one unsaved document to keep track of."),
                ],
                related: ["pdf-workspace", "what-is-synccloud", "folder-sidebar", "browse-workspace", "keyboard-shortcuts"]
            )),
            // PDFs have a page of their own, where someone looking for how to sign a form will find
            // it.
            Topic(id: "pdf-workspace", title: "Read, fill and sign a PDF", systemImage: "signature", article: Article(
                intro: "A PDF opens in Edit to be read, searched, changed with its tools, or filled in and signed — and the file you opened is never changed: every change is written to a new PDF beside it.",
                blocks: [
                    .bullets([
                        "A PDF opens in Edit through the same doors as a text file: ⌘O, Open in Edit — in a pane row’s Open With submenu, on a row in Compare’s list of differences or on a copy in Organize’s duplicates — the Open in Edit button in a pane’s Info or a click in Edit’s file pane. Its header has a text file’s two rows: the name, then Find, Fill & Sign and Tools, then Expand and Close; and under the name what the file is — “PDF · Letter, 8.5 × 11 in · 42 KB · Text selectable”, the paper of the page you are on. Point at “PDF” for its version. Right-click the name for Reveal in Browse. The page number and the zoom float over the pages in a capsule, at the bottom to begin with: ‹ and › turn the page, − and + step through 50, 75, 100, 125, 150, 200 and 400%, and the zoom opens a menu with those steps and Fit Page, Fit Width and Actual Size — Fit Page and Fit Width keep fitting as the window is resized, while a step or a pinch stays as it is. Click into the pages and ⌘+, ⌘− and ⌘0 zoom them too, and ⌥← and ⌥→ turn the page. Page Layout, at the foot of that menu, picks Single Page, Continuous, Two Pages or Two Pages, Continuous, and Cover Page Separately for the two-page layouts, which pairs pages 2–3, 4–5 as a printed book does; in two pages the page number reads as the spread, 6–7, and ⌥← and ⌥→ turn a whole spread. SyncCloud remembers the layout; every PDF opens at Fit Page. Drag the capsule by its grip, the dots at its end, and it snaps to the nearest corner, the middle of the top or bottom, or the middle of either side, where it stands upright and shows the zoom as a percentage. It stays there for every PDF, across launches, until you move it again; double-click the grip to put it back at the bottom, or right-click the grip for Move To and Reset Position. The end of the last page always scrolls clear of it. In a narrow column it drops − and + first, then ‹ and ›, but never the page number or the zoom. The PDF you opened is never changed: Tools and Fill & Sign write each change to a new PDF beside it, so there is no Autosave switch or format bar. ⌘P prints its own pages. One that needs a password asks for it, and SyncCloud uses it only to open the file. The Files list shows the folder’s PDFs under their own heading, below its text files; with a PDF open the file list gains a Pages tab of thumbnails — click one to go to that page — and one with two or more bookmarks gains an Outline tab that lists them — click one to go to its place on its page. Finder’s Open With does not offer SyncCloud for PDFs. ⌘F, or Find beside the name, opens a small find card in the top-right corner of the pages, without moving them — the capsule steps aside if it is there: matches are tinted on the pages, a phrase broken across two lines is still found, and so is a word hyphenated at a line end, and ⌘G and ⇧⌘G step through them — ⌘E searches for what you have selected, and Esc or the card’s × puts it away. A long PDF is searched a page at a time, so the count says “so far” until every page has been read. A scanned PDF with no text in it says there is nothing to search.",
                        "Tools, after Fill & Sign, is the PDF’s Tools menu, and File ▸ PDF Tools holds the same items: rotate the pages you have selected or all of them, Extract Pages…, Delete Pages…, Compress…, Clean Metadata…, and Protect with Password… or Remove Password…. Each one writes a new copy beside the original and leaves the file you have open as it is; a banner across the top says what it saved, with Open in Edit and Reveal in Browse. Clean Metadata… opens with every field cleared and the file’s own value grayed in each, so you see what goes; Keep Current Values puts them back. In the Pages tab, click, ⌘-click and ⇧-click select pages and ⌘A selects them all; right-click a selection to rotate, delete or extract just those pages. Drag a page to a new place and nothing is written until Save Reordered Copy — on the bar at the top of the Pages tab, or in either menu — while that bar’s Reset, or Reset Page Order in the menus, puts them back. With a PDF open, the Text menu’s first three items become Fit Page, Fit Width and Actual Size on the same ⌃⌘1, ⌃⌘2 and ⌃⌘3, with Zoom In and Zoom Out under them, and Text ▸ Go to Line… becomes Go to Page… on ⌃⌘L, which puts the caret in the capsule’s page number. ⌘C copies the text you have selected, and ⌘A selects the text of the page on screen — the spread, in a two-page layout.",
                        "Fill & Sign, beside Find, floats a palette of tools at the left of the page for filling in a form that has no fields of its own, and leaves the page where it was: choose Text and click on a page to type, Date to drop today’s date in your Mac’s short format with a four-digit year, Marks for a ✓, ✗ or •, or Signature or Initials to place one you have saved. A tool with a small triangle in its corner opens its choices beside it. Drag the palette by its grip to any edge or corner, or right-click the grip for Move To; it stays where you put it, and double-clicking the grip puts it back. Add Signature… opens with the caret in its name field, to type it in one of seven of the Mac’s handwriting faces, each shown in your own name — or click Draw to draw one with the trackpad or mouse, Fine, Medium or Bold, with “Smooth out wobble” evening out the trackpad’s jitter, Undo Stroke (⌘Z) taking back the last stroke and Clear starting over; pick Blue or Black ink there, on a pad that stays paper-white in Dark Mode. While you have no saved initials, typing a signature offers “Also make initials”, which saves matching initials in the same face. It is a picture of your signature, not a certificate-based digital one, and a saved one stays on this Mac — a drawn one as pen strokes, a typed one as its words — never synced, never written to the log. Drag what you placed to move it, pull its corner handle to resize it, press Delete to remove it — the arrow keys nudge it a point, ⇧ by ten — and double-click text to change it; Aa (Style, to VoiceOver), Text Size and Ink change the selected item, and the next, and ⌘Z undoes. Style (Aa) sets text’s font — Sans, Serif, Rounded, Mono or Handwritten — a typed signature’s face or a drawn one’s pen, and right-clicking an item offers the same, with its Text Size, Ink and Delete — and Edit Text for text; restyling a saved signature changes the saved one too. Nothing is written until Save Filled Copy, which writes “Lease (signed).pdf” beside the original — “(filled)” when there is no signature or initials — and leaves the original as it was. While items are not saved a pill at the top of the page counts them, beside Discard, Save Filled Copy and Done, and closing the PDF, opening another file or quitting asks first — Save Filled Copy there saves the copy, then goes on. Done, or Esc once nothing is selected or chosen, puts the palette away. File ▸ Fill & Sign turns the palette on and off too, ticked while it is up, and File ▸ Save Filled Copy saves. Deleting a saved signature, under Delete a Saved Signature in the Signature menu, asks first. Fill & Sign works without the mouse too: File ▸ Fill & Sign Tool holds the palette’s tools — Form Fields, Select, Text, Replace, Date, the three marks, your saved signatures and initials with Add… and Delete, Ink and Text Size. With a tool chosen and the pages holding the keyboard, Return places its item in the middle of the part of the page you can see, selected, for the arrow keys and Delete, and text takes your typing at once. Return again places another just below it. Tab and ⇧Tab move through what you have placed, after a form’s fields, and Return on a text box you have reached that way types into it. VoiceOver reads each field and each item on the page — a field by the description its form gives it, a saved drawn signature as “Drawn signature 1, medium pen” — and pressing one fills or selects it; an item’s actions include Delete, and Edit Text for text. A PDF whose owner allows neither comments nor form filling gets no Fill & Sign: File ▸ Fill & Sign is grayed with “This PDF doesn’t allow filling” under it, and the Fill & Sign button says why and offers Remove Password…, which writes a copy without the restrictions.",
                        "Replace, after Text in the palette, retypes a few words on a page. With it chosen, the line of words under the pointer gets a dashed outline: click to pick them, or drag across just some. Outside Fill & Sign, select words and right-click for Replace Text…, which turns Fill & Sign on with them picked. A box opens over the words, holding them, in their size and color — and in their own font when your Mac has it. The line under the box names the font and says Same font, or that a stand-in is used for one your Mac doesn’t have. Return places the correction and Esc leaves the page as it was; Aa, Text Size, Ink and ⌘Z work on a selected correction as they do for text; with Replace chosen and nothing selected, Aa, Text Size and Ink are grayed, since the next correction starts in its words’ own. Save Corrected Copy writes “Invoice (corrected).pdf”. With text, a date or marks placed too, the button is Save Filled Copy and the copy is “(filled)”; with a signature, “(signed)”. The new words are drawn over a patch the color of the page. The old words are still in the copy, under the patch, so search and copy will find them: the note under the pill says so, and its button makes that page a picture, which takes them out along with the page’s selectable text. Replace says why when it can’t help: a page with no text, words on two lines, a page whose text doesn’t sit where it is printed, or a PDF with a fillable form, where what you place is kept as notes another app can delete. When a correction covers a link, “Also remove links under corrections” in the note leaves those links out of the copy, so the new words don’t open the old address; it is off to begin with and holds for the next save only.",
                        "A PDF that already carries comments — highlights, sticky notes, drawings — has them drawn into the pages of a filled copy, as they always were. “Keep comments as comments”, in the note under the pill, keeps them in the copy as comments instead, still editable, with their text, popups and replies. It is off to begin with, holds for the next save only, and is grayed while a page is saved as a picture.",
                        "A PDF with fields of its own — a W-9, a visa form — opens Fill & Sign on Form Fields, the first tool in its palette. Each field is tinted: click a text field and type, click a checkbox or a radio button to set it, click a pop-up or a list to choose from its options. Tab and ⇧Tab move through the fields in the form’s own order, signature fields among them, then through what you have placed, Space ticks the one you are on, Return opens a pop-up’s choices, and Esc lets it go. Click a signature field, or press Space or Return on it, to sign it: choose a saved signature, or add one, and it is placed to fit the field. A field that takes no value — read-only, a button — is tinted gray and says why when you point at it, and a field with a length limit stops taking characters at the limit. Text, dates, marks and signatures are still there for what the form has no field for. Save Filled Copy then writes a copy whose form is still fillable, in Preview, Acrobat or anywhere else, with what you placed kept as annotations; ⌘Z undoes a field as it does an item, and the pill at the top of the page counts the fields you changed. Typed text cannot go on a page of a form that is turned on its side, and a note under the pill says so before you save — a drawn signature can. A form whose owner allows filling but not adding to its pages fills its fields only — and when none of its fields can be filled, it gets no Fill & Sign, and says why. An older form that also carries XFA data says that Acrobat may show different values.",
                    ]),
                ],
                related: ["editor-workspace", "browse-workspace", "keyboard-shortcuts"]
            )),
            Topic(id: "folder-sidebar", title: "The folder sidebar", systemImage: "sidebar.left", article: Article(
                intro: "The column down the left of every workspace holds the folders you keep, the accounts you have signed into, and the folders you were last in. View ▸ Sidebar shows or hides it, and ⌃⌘S does the same from the keyboard.",
                blocks: [
                    .paragraph("It has three sections, and each heading folds away — a folded one says how many rows are behind it, so it never reads as empty. The column’s own edge sets its width."),
                    .legend([
                        LegendItem(systemImage: "star", mood: .accent, title: "Favorites",
                                   detail: "The folders and places you keep. It starts as your home folder, Desktop, Documents, Downloads and your startup disk."),
                        LegendItem(systemImage: "externaldrive", mood: .neutral, title: "Locations",
                                   detail: "Every account you have signed into, then any disks Favorites is not already holding, then the Trash."),
                        LegendItem(systemImage: "clock", mood: .neutral, title: "Recents",
                                   detail: "The folders you were last in, newest first — never one the two sections above already list."),
                    ]),
                    .paragraph("Favorites and Recents span every source, not one account at a time. A folder you keep in Dropbox is right there while you are looking at iCloud, and Recents is a single list ordered by when you were there — which is what “the folder I was in five minutes ago” actually means."),
                    .paragraph("A folder is only ever on the column once. Visiting somewhere Favorites or Locations already holds — your Documents folder, or an account’s own top level — writes no Recents row, so the eight it shows are eight places nothing else on the column will take you."),
                    .bullets([
                        "Put a place in Favorites by right-clicking it in Locations, and take one out by right-clicking it in Favorites. A place moves between the two rather than appearing in both.",
                        "Keep a folder you are looking at by right-clicking it in a pane and choosing “Add to Favorites”. The same menu removes it again.",
                        "“Restore Standard Places”, on the Favorites heading, brings the four it starts with back — your home folder, Desktop, Documents and Downloads — without disturbing anything you have added. It appears only when one of them is missing.",
                        "Drag a row to put the section in your own order. Locations shares its order with the pane header’s source menu, so the two always agree.",
                        "The icon that appears when you point at the Recents heading switches what it lists, one click at a time: Recents, then Revisited — folders you spent a few seconds in on two or more different days, newest first — then Frequent — the folders you have stayed in most often, most first. Only visits where you stayed count: folders you clicked through, or passed with Back and Forward, do not, and coming back within five minutes is the same visit. Both look back 90 days, and older visits count for less, so a folder you have stopped using drops off. The icon stays lit in Revisited and Frequent, and SyncCloud remembers which one you chose.",
                        "“Remove from Recents” — or Revisited, or Frequent, whichever the heading shows — takes that row off the column. Going back to the folder puts it there again — Favorites is the list that keeps a folder for good.",
                        "“Show in Enclosing Folder” opens the folder a favorite or a recent lives in, rather than the folder itself — what you want when two folders share a name.",
                        "A row for a local folder SyncCloud has not been given yet says so before it becomes a source, and offers to take it back. The Trash opens in Finder and is never scanned.",
                        "“Remove Source…”, on a folder you added yourself, takes it out of SyncCloud from where you are looking at it rather than from Settings. It asks first: the folder is untouched, but the name you gave the source and where it opens are not kept.",
                        "“Eject”, on a disk or memory card, is Finder’s own verb without leaving the app. It asks first, because it reaches past SyncCloud: the volume is unmounted from macOS, so it leaves Finder and every other app too. It appears on any volume you could eject in Finder, whether or not SyncCloud has it as a source.",
                    ]),
                    .paragraph("Eject a card — here or in Finder — and SyncCloud forgets the sources on it, so no row is left behind. A card that merely stops answering is a different thing and is left alone: its row dims until it comes back, because a source that is asleep has not gone. Favorites on that card are kept too, and are still there if you plug it in and add it again."),
                    .paragraph("Rename a disk or a memory card in Finder and SyncCloud follows it — the source, and anything on it you keep in Favorites, moves to the new name. Rename one while SyncCloud is closed and it cannot be followed; that is the row “Remove Source…” is for."),
                    .paragraph("In Compare the column acts on one pane, and says which below its last row: “Opens on Left” or “Opens on Right”. That is the pane you last clicked in — anywhere in it, not only on a row — and it is drawn with a faint border around its cards so you can see which one is listening. To send a single folder to the other side without changing that, right-click the row and choose “Open in Left Pane” or “Open in Right Pane”."),
                    .tip("A row’s right-click menu also holds “Open in New Tab”, which is the quickest way to keep the folder you are in and open another beside it."),
                ],
                related: ["browse-workspace", "choose-folders", "command-palette"]
            )),
            Topic(id: "choose-folders", title: "Choose your folders", systemImage: "cloud", article: Article(
                intro: "SyncCloud finds your cloud providers automatically, and any folder on this Mac can be a source too. Each pane names the one it’s showing, right in its header — click that name to point the pane somewhere else.",
                blocks: [
                    .paragraph("Providers are discovered from the system’s cloud-storage folder — iCloud Drive, Dropbox, OneDrive, Google Drive, Box, and others show up on their own, each in its own brand color."),
                    .paragraph("A plain folder works the same way. Add one under Settings ▸ Sources and it appears in every pane menu beside the clouds, with the same comparing, organizing and undo behind it."),
                    .bullets([
                        "Click the provider name at the top of a pane and pick another from the menu.",
                        "Use the swap button to flip the left and right panes.",
                        "Compare two folders inside one provider by choosing it on both sides.",
                    ]),
                    .tip("Don’t see a source? Add a cloud provider or a folder in Settings ▸ Sources."),
                ],
                related: ["scan", "providers"]
            )),
            Topic(id: "scan", title: "Scan for differences", systemImage: "arrow.triangle.2.circlepath", article: Article(
                intro: "A scan walks both folders and compares them file by file. It reads names, sizes, and dates — and optionally checksums — but never changes anything.",
                blocks: [
                    .bullets([
                        "Click Scan, or press ⌘R, to compare whatever the two panes currently show.",
                        "Large trees scan in parallel; the ↻ rung in each pane’s header turns into Stop while the scan runs, and the differences count says when it last finished.",
                        "Re-scan any time — after a copy, SyncCloud refreshes the affected rows for you.",
                        "⇧⌘V verifies date-only differences by checksum, so a file that merely has a different timestamp stops looking like a change.",
                    ]),
                    .tip("Turn on checksum verification in Settings ▸ Compare to compare contents byte-for-byte, not just size and date."),
                ],
                related: ["reading-differences", "sync-preferences"]
            )),
        ]),
        // Ask Claude has a section of its own, each page answering one question a reader brings
        // to it: what the chat can see, what it can change, and so on.
        Section(title: "Ask Claude", topics: [
            Topic(id: "ask-claude", title: "Ask Claude", systemImage: "bubble.left.and.text.bubble.right", article: Article(
                intro: "Ask Claude is a chat in a column at the window’s right edge that answers questions about what you’re looking at and takes you places in SyncCloud. Open or close it with ⌘J, View ▸ Ask Claude, or the button at the top right of the window. It uses your own Anthropic API key from Settings ▸ Ask Claude, and opens by itself once you have saved one; after that the window keeps it open or closed as you left it. Nothing is sent until you ask.",
                blocks: [
                    .bullets([
                        "With no API key saved, the panel opens on its setup: what Ask Claude does, where to make a key — the Claude Console, at platform.claude.com — and a field that saves it to your Keychain. Claude Max, Ultra and Team plans include monthly API credit, claimed by linking a Console organization in your claude.ai billing settings.",
                        "An empty chat offers three or four questions that fit what’s on screen: the folder in Browse, the differences in Compare, a file open in Edit. Click one and it’s sent as if you had typed it. They’re picked on this Mac, and nothing is sent until you click.",
                        "When there’s something it could help with, a chip waits above the text box: “6 new files in Downloads · File them?” when three or more arrive in a source’s Downloads or your loose-files inbox, or “The 9:40 scan found 38 differences · Ask about them” after a Compare scan. One shows at a time, and only while nothing is running, queued or typed. A click sends its question as if you had typed it; ✕ puts it away until there’s more, and right-click offers Don’t Suggest. It’s worked out on this Mac, never mentions a folder hidden from Claude, and nothing is sent until you click. Turn suggestions off in Settings ▸ Ask Claude.",
                        "It looks things up and moves your view: it lists and finds files and folders in any source, goes to folders, tabs, sources and either side of Compare, and reveals, selects, opens or Quick Looks a file. It changes views and opens Settings, Help and Activity. It ejects a disk, a card or an opened installer once you confirm, in the dialog the sidebar’s Eject shows. It never opens an app, a script or an installer. Ask it to find a file and, once it has the names, it reveals the best match itself, passing over copies in an Archive or Backup folder unless you ask for one. A name in an answer that opens in Browse is underlined.",
                        "Simple commands run on this Mac: open Settings, the Activity window at its Events or Log tab, Help or a workspace; go to a folder or source; show or hide hidden files; sort; switch between List and Columns; or eject a disk. Said in so many words, such as “Open the log”, “Edit” or “Go to Downloads”, they run at once, for a folder in the one you’re in or a source by name; an eject, or anything said another way, Apple Intelligence works out, where it is on. Nothing is sent then and they cost nothing, so they work offline too, and the chat shows just your words and what was done; Claude hears your words and what ran with your next question to it. They need your key saved, as Claude does. Anything else, anything that could mean two things, or a button under Claude’s question, goes to Claude.",
                        "Ask about Compare’s differences — “which files are only on Dropbox?” — and it answers from the list Compare shows, with both sides’ sizes and dates. A comparison over an hour old is scanned again first, and Claude can narrow the list and select the rows it means; the list scrolls to the first of them, and opens if it was collapsed to its bar.",
                        "Right-click files or folders in a pane and choose Ask Claude About This from the Claude submenu, or right-click rows in Compare’s differences and choose it there: the panel opens with them attached above the text box, and your question is about those.",
                        "The column runs from the toolbar to the bottom of the window, with the content making room. Drag its inner edge to make it wider or narrower. In a window too narrow to share the row, it slides over the right edge of the content instead; click in the content and it tucks away, and ⌘J or the button brings it back. It docks again once the window is wider.",
                        "Organize folds its folder pane and sidebar, and Edit its list, only when the window is squeezed, and unfolds them when there is room again. In the column, Esc stops a spoken question or an edit and never closes it; ⌘W or ⌘J with the keyboard in it does, and ⌘J from your files takes you to its text box first.",
                        "The menu under the text box picks the model — Sonnet 5.5, Opus 5.5 or Haiku 5.5 — and Brief or Detailed answers, for your next question. The chat carries on, with a line where it changed, and the pick becomes the one Settings ▸ Ask Claude shows. Switching mid-chat, the new model reads the chat once first, and the menu says what that costs.",
                        "In the text box, Up brings back the questions you typed before, newest first — the last 10, kept across a relaunch — and Down comes back to what you had typed and not sent. The box grows to eight lines.",
                        "Point at a question or an answer for its bar. Copy copies it — an answer with its lists and tables, so a table pastes into Numbers as cells. Edit on a question puts it back in the text box; sending it takes back that question and everything after it. Retry on the last answer asks its question again. Cards from what was taken back that you applied, or that are still running, stay in the chat with their Undo, and Claude is told what they did. The same items are on the right-click menu, and in VoiceOver’s actions.",
                        "You can type while Claude answers. Return then holds your question as Next, over the text box, with anything attached, and asks it when the answer ends; a second Return adds to it. Edit puts it back in the box, and Cancel drops it. After Stop, or an answer that ran into a problem, Next waits for you to click Send.",
                        "To say a question instead, click the mic beside Send, or press ⌥Space while the panel has the keyboard, and talk. Your words appear as you speak; a second ⌥Space or click sends them, and so do about two seconds of silence, while Esc throws them away. Said while Claude answers, they wait as Next, as typing does. A spoken question shows a mic in its bubble. The first time, macOS asks to let SyncCloud use the microphone, and may download its speech model to this Mac.",
                        "With the column left open, come back after an hour away and your next question starts a new chat; the earlier one stays above a line that says Claude doesn’t see it, with Continue on it. Open the column after an hour with nothing new in the chat, or start Refine with Claude, File with Claude or Ask Claude About This then, and the old chat goes straight to Past Chats so the new one starts clean — unless something on a card is still running, a question is back in the box for Edit, you pressed Continue within the hour, or the chat has no question of yours (Refine cards alone stay). New Chat starts a fresh one and clears the remembered questions. Either way the last chat is kept in Past Chats, the clock button at the top of the column.",
                        "Every answer says what it sent and what it cost. Spending counts against a monthly limit in Settings ▸ Ask Claude, $25 to start, with a note at 80%. At the limit a question isn’t sent: the chat shows the limit instead, and once you raise it there, Ask Again sends the question.",
                    ]),
                    .tip("Claude can’t copy, edit or delete for good, or move anything to another disk. What it changes, it proposes on a card you apply — or, for how SyncCloud looks and to lower its own spending or access, changes itself, with Undo on its card."),
                ],
                related: ["ask-claude-privacy", "ask-claude-past", "ask-claude-changes", "ask-claude-settings", "ask-claude-pdf", "ask-claude-where", "intelligence"]
            )),
            Topic(id: "ask-claude-privacy", title: "What Claude sees", systemImage: "eye", article: Article(
                intro: "Claude sees a description of the screen, not your files: the names, kinds, sizes, dates and tags of what is shown, with paths relative to their source — and only when you send a question about them. Where Apple Intelligence is on, a question that looks unrelated, such as the weather, goes without it, and Claude asks for the screen if it turns out to need it; the line under the answer says which.",
                blocks: [
                    .bullets([
                        "The panel’s header names the folder Claude sees. The shield beside it shows that folder in full, with Go to This Folder, what Claude gets from it (Ask Each Time, Share Without Asking or Hide from Claude), Edit Folder Settings… and this month’s spend.",
                        "When Claude looks up the folder on screen, or a folder inside it, it gets the names it finds, as it does those on screen. Elsewhere, a name search or a folder’s listing waits on a card, and so does a search for words inside files, since which files mention a word says what is in them. The card lists what was found as a table, Name, Folder and Date. Share Details sends each file’s name, folder, kind, size and date, and its tags. Customize… picks the files, with Select All and None, and the details, and its button says what goes; with every detail off it shares the names only. Share lookups without asking for the rest of this chat lets later lookups go without a card, with each file’s details, until the chat starts over. A search inside files waits even when it finds nothing, since “none” also says what the files hold: Share This Result tells Claude. In a folder shared without asking, lookups and searches inside files go without a card.",
                        "The shield beside the panel’s title chooses what Claude gets from the folder it sees: Ask Each Time, the cards above; Share Without Asking, where Apple Intelligence’s answers, page text, search names and lookups go without a card, though whole documents still ask; or Hide from Claude. Folders shared without asking are listed on the Privacy page of Settings ▸ Ask Claude, where Remove takes one off. On a card, Share answers without asking for the rest of this chat sends later answers without waiting for a click, until the chat starts over; their cards still offer the page and all content, and Ask Again under a shared answer turns it off.",
                        "A question you say is turned into text on this Mac, listening for the names on screen. No audio leaves the Mac: Claude gets only the text, as if you had typed it.",
                        "What is inside a file is read on this Mac, and only when Claude needs it: renaming, moving or a PDF tool never reads one. Apple Intelligence, Apple’s model built into macOS, answers Claude’s question about the file on this Mac, and a card shows the answer, word for word. Nothing from the file goes to Claude until you click Share This Answer, or Share Content from Page 2 (the card names the page) for the text the answer came from. Share All Content from the Document sends all the text read from it, up to about 40,000 tokens, and the card says how much that is first; past that, or when part of the file wasn’t read, it names the pages it sends instead. Only text goes, never the file itself. If the answer is all you wanted, you’re done: share it only when Claude should use it, to compare it with something or act on it. When one question reads several files, they share one card: each file’s answer with a tick, then Share Answers, Share Content and Share All Content for the ticked files. In a folder shared without asking, the answer and the content it came from go without a card; all of a document still waits for your click. A scanned PDF is read too: its pages with little or no text are read by recognizing the words in their picture, up to 10 of them, and Claude is told which, and that a word may be misread.",
                        "A file only in the cloud and over 25 MB is downloaded only when you click. Claude shows a card with the file’s size and where it lives; Download and Read, or Download and Open, fetches it and carries on. Smaller files download as part of the read, as opening them does.",
                        "Hide from Claude, in the Claude submenu of a file or folder’s right-click menu, puts it on the Hidden from Claude list, and Show to Claude takes it off; the list is on the Privacy page of Settings ▸ Ask Claude, where Remove takes one off it after asking. Hiding a file or folder during a chat starts a new chat, so nothing Claude saw of it stays. What you did on cards carries over, less anything that names what you hid.",
                        "Reset All Settings keeps the Hidden from Claude list, Notes for Claude, Claude’s spending limits and record, and your past chats with how long they’re kept.",
                        "A card you don’t share keeps none of the file’s text when the chat is saved: the answer, page and text it held stay in the panel until the chat ends, and after a quit or in Past Chats the card says what wasn’t kept.",
                        "Notes for Claude go with every new chat, and with the next question after you change them. Each note Claude writes quotes words you typed or said, and any name, address or number in it must be in those words.",
                    ]),
                    .tip("Everything Ask Claude sends goes to Anthropic’s API, with the API key you supply, kept in your Keychain. Reading your documents says what Organize reads on this Mac, and why none of that leaves it."),
                ],
                related: ["ask-claude", "ask-claude-past", "ask-claude-notes", "on-device-reading", "intelligence", "staying-safe"]
            )),
            Topic(id: "ask-claude-past", title: "Past chats", systemImage: "clock", article: Article(
                intro: "Every chat is kept on this Mac when a new one starts, so yesterday’s answer is still there. Click the clock button at the top of the Ask Claude column for Past Chats, by day.",
                blocks: [
                    .bullets([
                        "A chat moves to Past Chats when you click New Chat, when you come back after an hour away, when an update changes what Claude is told, or when you hide a folder it saw. A chat whose question never got an answer isn’t kept.",
                        "Each row shows your first question, its time, the folder it was about, how many questions it had and what it cost. Search, at the top, looks through your questions and Claude’s answers on this Mac, not inside files, and shows the matching line under each row.",
                        "Click a row to read it. Cards in a past chat are a record of what they did; their buttons and Undo ended with the chat. Copy as Text, on the right-click menu, copies the whole chat. A chat over an hour old that comes back on screen shows its cards with their buttons off too: ask again for a fresh one.",
                        "Continue makes a past chat the one you’re in. Claude reads it back in once with your next question, and the button says about what that costs, for the model in the menu under the text box: an hour after the last question, Claude no longer has the chat ready, so it pays to read all of it again. Within the hour, carrying on costs only a little.",
                        "A chat from before an update that changed what Claude is told, one stopped while Claude was answering, or one from before you hid a folder from Claude, can’t be picked up as it was. Continue then starts a new chat that carries its questions and answers as text, without what Claude read from files, and says what that costs; Cancel, beside the note over the text box, drops it. If the chat touched something you’ve hidden since, only your questions go.",
                        "Delete a chat with the bin on its row, or Delete Chat on its right-click menu; Undo brings it back until you close the list. A folder you hide from Claude later is hidden in past chats too: its names show as “a hidden item”, and search skips them.",
                        "Settings ▸ Ask Claude keeps chats for 30 days after their last question to start, or 7 days, or until you delete them, on its Privacy page. Clear All there deletes every past chat, after asking. Reset All Settings keeps them.",
                    ]),
                    .tip("Past chats stay on this Mac. Nothing in them is sent unless you click Continue and ask a question."),
                ],
                related: ["ask-claude", "ask-claude-privacy"]
            )),
            Topic(id: "ask-claude-notes", title: "Notes for Claude", systemImage: "square.and.pencil", article: Article(
                intro: "Claude keeps short notes about you across chats: who your people are, how your folders are laid out, how you like answers. Every new chat starts with them, so you don’t say the same things again.",
                blocks: [
                    .bullets([
                        "Claude adds a note when you ask it to remember something, or when your own words show something you’ll want next time. Each change shows in the chat as a line starting Noted, Updated or Removed from notes, with Undo, which takes it back while the line is still as Claude left it. Editing or retrying the question that wrote a note takes it back too.",
                        "A note quotes the words of yours it came from, and SyncCloud keeps it only if you typed or said those words in the chat and the note shares a word with them. Any name, email address, link or number in a note must be in those words, so a file, a shared passage or the screen can’t put one there.",
                        "Notes are preferences, never permission: a note can’t let Claude move, rename or trash anything without your click on a card. They never hold a key, a password, or an account or card number.",
                        "Where files go stays with Rules. When you correct where a file goes, Claude offers a rule; it doesn’t note it.",
                        "The notes are on the General page of Settings ▸ Ask Claude, line by line, each saying who wrote it, when, and from which of your words. Edit… changes them, Show in Finder shows the file, and Clear Notes… deletes them after asking. Let Claude add to its notes, off, keeps them as they are; Claude still reads them. Notes for Claude… in the menu under the text box opens that page.",
                        "They’re a Markdown file in your home folder, Notes for Claude.md, up to 4,000 characters, and any editor can change it. Ask Claude’s file tools leave that file alone.",
                        "Hiding a folder or file that your notes name — as a path such as People/Amma, as “the Amma folder”, or by a name of two words or with an extension — offers to remove those lines. Kept, they still tell Claude the name, never what’s in the folder.",
                        "The first question of a chat sends them, and its receipt says Sent your notes; later questions don’t repeat them unless you change them. At most about 1,000 tokens, that’s under a cent a chat.",
                    ]),
                ],
                related: ["ask-claude", "ask-claude-privacy", "ask-claude-settings"]
            )),
            Topic(id: "ask-claude-changes", title: "Changes Claude proposes", systemImage: "checklist.checked", article: Article(
                intro: "Ask Claude to move, rename, make a folder or move something to the Trash, and it shows a card of the changes. Nothing happens until you click Apply.",
                blocks: [
                    .bullets([
                        "Each change on the card is checked first. Moves stay on this Mac’s disk, and a move to the Trash starts unticked.",
                        "Apply checks each change again. One that can’t run is skipped with the reason, and nothing asks partway through.",
                        "One Undo on the card, or Edit ▸ Undo, takes the whole card back. The card’s Undo works while nothing else has been done since — otherwise Edit ▸ Undo takes back the latest step first — and ends when you quit or start a new chat; the Activity window’s Events tab lists every change it made, new folders included.",
                        "Claude hears what you did with a card — applied, undone or Not Now — with your next question.",
                        "“Where should this go?” answers offer Move Here, and the cards for loose files and for files you chose File with Claude on apply the same way, with the same Undo.",
                    ]),
                    .tip("Claude can’t copy a file, change what’s written in one, or delete anything for good. Its cards are the only way it moves a file, and every one waits for your click. Its PDF cards make a new file and leave the original as it was."),
                ],
                related: ["ask-claude", "ask-claude-where", "ask-claude-settings", "ask-claude-pdf", "undo-redo", "sync-history"]
            )),
            Topic(id: "ask-claude-pdf", title: "PDFs from the chat", systemImage: "doc.richtext", article: Article(
                intro: "Ask Claude to save a document as a PDF, make a PDF smaller, turn its pages, clear its metadata, put a password on it or take one off, take pages out, delete or reorder them, split it or combine several, and it shows a card that runs SyncCloud’s own PDF tool when you click.",
                blocks: [
                    .bullets([
                        "The card reads the files first and says what the new file will lose — Compress turns every page into a picture, so its text can’t be selected or searched — and its button waits until it has.",
                        "Each new file is saved next to its original — or, when that folder can’t be written to, in one you choose on the card — named the way PDF Tools names its copies: “Lease.pdf”, “Scan (compressed).pdf”, “Statement (pages 3–5).pdf”. Nothing is ever written over a file, and the original never changes.",
                        "A password is typed on the card and goes nowhere else: not to Claude, and not into the saved chat.",
                        "The card checks each file again when you click. One that has changed since is read again, and the card asks you to click once more.",
                        "Undo on the card moves the files it made to the Trash, while they are as it made them; Edit ▸ Undo does too, while it is the latest step. Undo isn’t kept once SyncCloud quits or the chat starts over: then the card says so, and you can move the new file to the Trash yourself.",
                        "To fill in or sign a form, Claude opens it in Edit with Fill & Sign on; you type and sign there.",
                    ]),
                ],
                related: ["ask-claude", "ask-claude-changes", "pdf-workspace", "browse-workspace"]
            )),
            Topic(id: "ask-claude-settings", title: "Settings from the chat", systemImage: "gearshape", article: Article(
                intro: "Ask about a setting and Claude answers from Settings: its value, its default, its choices and what it affects. Ask for a change and it shows a card holding the setting’s real control — or, for how SyncCloud looks, makes the change itself.",
                blocks: [
                    .bullets([
                        "A card holds the setting’s own control at its live value — a switch, segments, a menu, a stepper or a slider — and your click changes it, as Settings would. Claude’s pick is marked on it, the card says what it changed from, and Accent color shows its swatches. A setting a card can’t show yet opens Settings at its control.",
                        "Claude changes how SyncCloud looks when you ask, and can lower its own spending or access — lower the monthly limit — but never raise it, and never set a limit at or below what this month has already spent. Its card reads Changed by Claude, with what the setting was. Anything else waits for your click on a card, and while Settings or a sheet covers the chat Claude changes nothing itself.",
                        "A change that would raise Claude’s spending or access is marked ↑ Raises, one that removes a safeguard ⚠ Less safe, and one that lowers Claude’s reach ↓ Tightens. Rescans and Next launch say when it takes effect.",
                        "Undo on the card puts a setting back, and so does Edit ▸ Undo with the chat in front — “Undo Theme”, say. An undo that would raise Claude’s spending or access is on the card only, so ⌘Z can’t quietly turn it back on. Once the setting is changed anywhere else, the card stops offering Undo. New Chat clears the undo steps and keeps the changes.",
                        "A list — Ignored name patterns, Ignored items, Allowed names or Hidden from Claude — shows on a card with a remove beside each item. Claude can suggest a pattern, as a switch; only you add a folder to Hidden from Claude, with Add…. Each edit has its own Undo and a Revert in the Activity window’s Events tab, and nothing hidden from Claude is ever named to it.",
                        "A source’s name, its synchronized path and where it opens can be a card too, and so can Add Folder…: a folder always comes from Choose…, the macOS panel, never from Claude. A name saves on Return or when you leave the field.",
                        "A person in People can be a card with their name, relationship, full names and what else they’re called, plus Move Up and Move Down; each field saves on Return or when you leave it, with Undo. Add Person puts the same fields in the card, and adds the person when you click Add Person.",
                        "A button can be a card too: Refresh, Show in Finder, Sweep Now and the like run on a click. One that can’t be undone — removing a folder you added, a person or the API key, a Clear All, Clear Log, Reset Setup or Reset All — asks first inside the card, in Settings’ own words, with Cancel first — Escape presses it; Reset All also names what it would let Claude do again. Showing a hidden folder to Claude again asks too.",
                        "Ask for a new API key and the card holds a field for it, with 16 dots for the key already saved: the key goes to your Keychain and Claude never sees it. A message with your Anthropic API key in it isn’t sent — its card shows it masked, with Save as API Key and Edit Message.",
                        "Every setting changed from the chat, and every rule saved from a card, is listed in the Activity window’s Events tab for 90 days, after the chat is gone, among the runs by time, as a Setting entry that says who changed it. The path filter finds a setting by its name or values, and the action menu’s Settings Changes shows them alone. Revert puts a value back while the setting still holds what was set there; one that raises Claude’s spending or access asks first. The trash’s Clear Settings Changes… empties the list.",
                    ]),
                ],
                related: ["ask-claude", "ask-claude-changes", "appearance", "intelligence", "activity-log"]
            )),
            Topic(id: "ask-claude-where", title: "Where should this go?", systemImage: "questionmark.folder", article: Article(
                intro: "Ask Claude where a file belongs and it answers from your own folders, as Setup’s folder survey learned them: the best folder and why, a runner-up when it isn’t sure, and Go to Folder.",
                blocks: [
                    .bullets([
                        "The answer is worked out on this Mac from the file’s name and, when the file is on this Mac, its first page, and costs nothing. When it isn’t sure, Refine with Claude… opens the file in Organize and puts a plan in the Ask Claude chat, which shows what would go and what it costs before anything is sent. On a File with Claude card, Refine N with Claude… does the same for its rows that aren’t sure, when they are in one folder; Claude’s picks then show in Organize and on the card, marked Claude’s pick, unticked until you tick them, and Undo Refine puts back the rows you haven’t touched.",
                        "The file can be anywhere on this Mac, Downloads included, and is answered from the survey of its own source. Name a place — “into Travel” — and its folders come first, though a file that plainly belongs elsewhere is still placed there, and the card says so. A place the survey doesn’t cover, such as Dropbox, is answered as that.",
                        "In a folder such as Downloads, say “file the loose files”. Claude counts them, those in subfolders too, and asks where they go. Then one card shows a home for each, grouped by folder, 10 at a time with Next 10 for the rest, the High ones ticked. The sure ones come first: the next 50 files are read quickly, so the High ones among them apply together, and a folder with two or more of them has a tick box for those alone. Files no folder fits stay where they are, and Next doesn’t offer them again. Click a row for where exactly it goes and why, the file’s size and date, the other folders to pick from, Quick Look and Go to Folder.",
                        "Or select files or a folder in a pane and choose File with Claude, from the right-click menu’s Claude submenu or Organize ▸ File with Claude: the panel opens with them attached and asks for you. The files go on one card, grouped by the folder each goes to, with one Apply and one Undo — one file too — and a file no folder fits is on it under No Folder Fits, for you to choose a folder. More than 10 wait for Next, which brings only them. A folder has its loose files filed, never itself. While Claude answers, it waits as Next. With no API key saved yet, nothing is sent: they wait above the text box, with the question in it, for Return once the key is saved.",
                        "On that card, a file already put away byte for byte, and a subfolder the files would leave empty, get Trash rows, never ticked for you. A taken name is shown as the name the file would get. Hidden files, unfinished downloads and installers stay where they are. Apply moves what’s ticked, with one Undo.",
                        "Tell Claude a file goes somewhere else — “no, JAL tickets go in Travel/Trips” — and it offers a rule for every file of that kind: JAL is an airline, so any airline’s ticket. The card shows the words, the folder, and where this file goes, and nothing is saved until you click Save Rule. Year and month folders are filled in from the first travel date on the file’s first page.",
                        "A later correction adds words to your closest rule when its folder fits, or offers a rule beside it. Rules run free on this Mac, in To File and here, and Organize ▸ Rules is where you edit them.",
                        "When the folders beside a file’s best home follow a pattern its name fits — a folder per year, 2024, 2025, 2026, and a ticket for 2027 — the answer offers a new folder named the same way, first, with the closest folder you have as the other choice. Make and Move Here puts the new folder and the move on one card, so one Apply makes both and one Undo takes both back. Click its row for Rename…; if you pick a name already there, the files go into that folder instead. Where the folders are names, such as trips by country, Claude can suggest a new one, first on that file’s row of the card you have. Nothing new is ever offered inside a folder hidden from Claude, and a file with no clear pattern beside it stays where it is.",
                        "A file whose name says nothing, such as “Scan 0042.pdf” or “document (3).pdf”, gets a new name on the card, made on this Mac: Apple Intelligence reads its first page for the date, who it’s from and what it is, and the name follows the folder it goes to, like the files already there (“2025 Allway 1099-INT.pdf”) or numbered like them (“11. Oct 2025.pdf”). The row shows its old name and where the new one’s style came from; open it for Rename… or Keep. Apply renames and moves in one step, and one Undo puts the file back under its old name. A locked PDF, a picture, a blank first page or a file only in the cloud keeps its name, and so does every scan while Apple Intelligence is off. A new name comes from what the file says, so Claude doesn’t see it until you click Share Names and Folders on the card, unless the file’s folder shares without asking — and even then a name styled after the files in a folder that asks first waits for the click, since it tells what that folder holds. Once applied, it’s the file’s name like any other.",
                        "Send a row to another folder on a card yourself, or choose for one that needs your pick, and the row says Your pick. Ticking a row that needs your pick, as it stands, counts as your pick too, without the label. After Apply, the card offers a rule for files like it, made on this Mac from the file’s own name and first page, so nothing is sent to Claude. Rows that make one rule share one card. Your next pick adds its words to the same rule.",
                    ]),
                ],
                related: ["ask-claude", "ask-claude-changes", "file-loose-items", "automation-rules"]
            )),
        ]),
        Section(title: "Working with differences", topics: [
            Topic(id: "reading-differences", title: "Reading the list", systemImage: "list.bullet.rectangle", article: Article(
                intro: "After a scan, every item that isn’t identical on both sides appears here. A badge tells you what changed and which way a copy would go.",
                blocks: [
                    .legend([
                        // The badge shapes mirror `DifferenceGlyph` exactly (the filled card
                        // variants): the legend must show the symbols the list draws.
                        LegendItem(systemImage: "arrow.right.circle.fill", mood: .copyRight, title: "Only on the left", detail: "Missing on the right — copy it over"),
                        LegendItem(systemImage: "arrow.left.circle.fill", mood: .copyLeft, title: "Only on the right", detail: "Missing on the left — copy it back"),
                        // One row, one badge: the list draws a single glyph for a date or size
                        // mismatch, so the legend doesn't invent two.
                        LegendItem(systemImage: "arrow.triangle.2.circlepath", mood: .warning, title: "Different date or size", detail: "One copy is newer than the other, or the contents differ"),
                        LegendItem(systemImage: "exclamationmark.triangle.fill", mood: .caution, title: "Name conflict", detail: "Same name once surrounding spaces, trailing dots, and Unicode form are normalized — or differing only by case where the volume ignores case"),
                    ]),
                    .bullets([
                        "⇧⌘D shows or hides the list; ⇧⌘F collapses or expands every folder in it.",
                        "⇧⌘V verifies date-only rows by checksum — the ones that differ only by a timestamp drop out.",
                        "Some rows need your decision: two files of different sizes with no newer side, a folder against a file, or a missing folder holding a link to somewhere outside it. A bulk copy, Copy Remaining, and ⌘→ / ⌘← over several selected rows leave them out rather than guess, and the banner says how many need your decision. Right-click one to choose which way it goes; ⌘→ or ⌘← on that one row alone copies it the way its badge points.",
                        "Every row’s right-click menu has Copy to … for each side the item is on, the way against the suggestion included. Copying over the newer file is said in the prompts before anything is replaced; a row whose suggested source is a link offers no Copy.",
                        "Right-click a row that exists on both sides and choose “Compare…” to see the two files side by side — the same viewer the Duplicates page describes, with a facts strip, live previews, the pixel modes for PDFs and images, and a line diff for text. It is read-only: copying, moving and ignoring a row stay on the row.",
                    ]),
                    .tip("Select rows and press ⌘→ or ⌘← to copy them across. Add ⇧ to move instead of copy."),
                ],
                related: ["copy-move", "guided-review", "tidy-duplicates"]
            )),
            Topic(id: "copy-move", title: "Copy and move", systemImage: "arrow.left.arrow.right", article: Article(
                intro: "Copying leaves the original in place; moving removes it from the source once the copy safely lands. SyncCloud confirms before it changes anything on either side.",
                blocks: [
                    .bullets([
                        "Select one or more difference rows and use ⌘→ / ⌘← (⇧ makes it a move), or the row’s right-click menu.",
                        "In a pane, select rows and use its action bar — “Copy to …” and “Move to …” name the other side — or the row’s right-click menu.",
                        "Bulk-sync every difference in one direction from the toolbar.",
                        "The Compare menu carries the same four transfers, with Review and Verify below them.",
                        "File ▸ Copy to… and Move to… are a different offer: they open a folder picker rather than sending the selection to the other pane, so they are the way to put something somewhere neither pane is showing.",
                        "The picker opens where the item is: its own folder and the one above, with the item drawn in place and nothing picked yet. The column at its left starts with Here — the item’s folder and the two above it — then a suggestion, your recent moves, and the sidebar’s Favorites, Locations and Recents, under the heading the sidebar shows; a place in another source moves the columns there. The one suggestion is a year folder, offered only when the item’s neighbors plainly imply one — a trip dated 2026 among folders 2012 to 2025 offers “2026”, made when you move. Under the columns, a preview shows where the item lands in the folder you picked, and whether a name there is taken.",
                        "New Folder with Selection, on a row’s right-click menu and in the File menu (⌃⌘N), puts the selected items in a new folder beside them, as Finder’s does: name the folder — “New Folder With Items” to begin with — and they move into it. One ⌘Z moves them back and removes the folder. It is offered when everything selected is in one folder, and not for rows from different folders in a tree.",
                        "For anywhere else — including Finder — use the clipboard: ⌘C or ⌘X in a pane, then ⌘V where you want them.",
                        "A folder that already exists where you are copying or moving one can be merged rather than replaced. Merge is the default button: everything already in the existing folder stays, anything missing is added, and each file that is in both folders is asked about on its own, with “Apply to all” covering the rest of that merge. Replace sends the existing folder to the Trash instead. Before you choose, the alert counts what each answer would do, unless the folders are too large to count quickly. A move merge sends the emptied source folder to the Trash, and leaves it where it was if anything in it was skipped. A package — an app, a photo library, a document your Mac shows as a single file — is one item, never merged.",
                        "Cancel, on the progress capsule in the middle of the toolbar, stops the item being copied as well as the ones after it, even when that item is one very large file or folder. Nothing half-copied is left behind: the copy is abandoned before any of it reaches the destination. When one item takes more than a moment to copy, point at the capsule to see how much of it has been copied. A bulk sync does not show this, because several copies run at once. ⌘. presses Cancel whatever the capsule is showing — a copy, a move, a delete, a bulk sync, a verify or a duplicate merge. When two things run at once — say Save as PDF and then a merge — the capsule shows the one you started last, and a count such as 2 takes the place of Cancel: click it, or press ⌘., to list each with its own Stop. In that list ⌘. or Return stops the one at the top.",
                    ]),
                    .tip("A transfer that would overwrite a newer file, or remove the last copy, always asks first. Tune these prompts in Settings ▸ General, under Copying and moving."),
                ],
                related: ["clipboard", "reading-differences", "undo-redo", "staying-safe"]
            )),
            Topic(id: "clipboard", title: "Cut, copy and paste", systemImage: "doc.on.clipboard", article: Article(
                intro: "Edit ▸ Cut, Copy and Paste work on files, in any pane, and they exchange files with Finder in both directions. ⌘X then ⌘V is a move; ⌘C then ⌘V is a copy.",
                blocks: [
                    .bullets([
                        "Select rows in a pane and press ⌘C, or ⌘X to take them. ⌘V pastes into whichever pane has focus — so selecting on the left, pressing ⌃⇥, then ⌘V carries the files across. Cut and copy read the selection wherever it is; paste always aims at the focused pane’s current folder.",
                        "⌘C here and ⌘V in Finder puts the files down where you are in Finder, and ⌘C in Finder then ⌘V here brings them the other way. Whichever clipboard was written last is the one that answers.",
                        "A cut pasted into Finder copies rather than moves. Only SyncCloud’s own clipboard records that you cut, and the Mac’s pasteboard carries no flag for it — in Finder that is ⌥⌘V, a decision made at the receiving end.",
                        "Once a cut has been pasted the clipboard lets go of what moved, so ⌘V is not left armed over files that are no longer where it would look for them.",
                        "⌘A selects everything in the focused pane’s current folder. In a tree that is the top-level rows: selecting a folder already covers what is inside it, because every verb here treats a folder as its contents.",
                        "In Edit, while the file pane is folded, ⌘X, ⌘C, ⌘V and ⌘A beep outside the text and the PDF, because the rows they would act on are out of sight. ⌘A in a PDF’s Pages tab still selects every page, and ⌘C in Preview copies the words you selected there.",
                        "All three are on a row’s right-click menu as well — “Cut”, “Copy” and “Paste Here” — and “Paste Here” is on the empty space below the rows too, which is where you want it when nothing is selected.",
                        "A paste spends through the same copy or move as any other transfer — one undo step for the whole paste, the same banner, and the same prompt before anything is overwritten.",
                    ]),
                    .tip("Cut, Copy, Paste and Select All are never grayed out, because with a caret in a field they still mean text: ⌘C copies the words in the pane search, a rename box, the differences search or the ⌘K field. The price is that Paste stays available over an empty clipboard, where it does nothing."),
                ],
                related: ["copy-move", "browse-workspace", "undo-redo"]
            )),
            Topic(id: "guided-review", title: "Guided review", systemImage: "checklist", article: Article(
                intro: "Guided review steps through the differences one at a time so you can decide each on its own — ideal for a first big reconcile.",
                blocks: [
                    .paragraph("Open it from the Review button below the differences list, from Compare ▸ Review Differences, or with ⇧⌘R — then work through the queue from the keyboard."),
                    .bullets([
                        "↩ takes the item — copying or moving it, whichever that row calls for. The keypad’s Enter does the same thing.",
                        "Copy Remaining N copies every item left, each its own way, but not the ones that need your decision: N counts only what it copies, and the review stays on the rest. Right-click one of those rows in the review’s list for Copy to … either side.",
                        "⌫ skips it, as it does in Organize’s Rules walkthrough, where → also skips; here → is left alone, since in Compare it means the right pane. A skipped row does not come back around, so ⌫ acts once per press: holding it down will not run through the queue behind your back.",
                        "Both want a plain keystroke, and both want the card itself to have focus. ⌘↩ and ⇧⌫ do nothing here, and with Full Keyboard Access on, an ↩ aimed at the focused Skip button no longer moves anything — a Mac button answers Space, not Return.",
                        "Space opens Quick Look. Esc ends the review.",
                    ]),
                ],
                related: ["reading-differences", "keyboard-shortcuts"]
            )),
            Topic(id: "one-way-sync", title: "One-way sync to Dropbox", systemImage: "arrow.right.circle", article: Article(
                intro: "One-way sync copies chosen folders, and the files directly beside them if you like, from iCloud Drive to Dropbox when you click Sync Now: new files, edits, renames, moves and deletions. Nothing in Dropbox is deleted outright, and nothing syncs until you click.",
                blocks: [
                    .bullets([
                        "Set it up from Compare: the One-Way Sync pill beside the differences count, shown when Compare holds an iCloud Drive folder beside a Dropbox one, or Add a Sync… in the Syncs section of Compare’s sidebar.",
                        "Setup takes three steps: the folders with the same name on both sides, what to do when someone changes a copy in Dropbox, and what the first sync will do — how many files it copies, how many it replaces with iCloud’s newer version, and how many it leaves for you to choose. The folders Dropbox manages aren’t offered; SyncCloud can’t see Dropbox’s own sharing, so you confirm none is shared there. Every folder found on both sides starts ticked; untick any to leave it out. Above them, Files directly in Documents covers the files sitting in Documents itself, not in any folder: it starts ticked too, and covers that one level only. Left unticked, a message says so when a new file arrives there, and its Add to Sync… opens Choose Folders with it ticked. SyncCloud starts reading the ticked folders while you choose, so step 3 is often ready when you reach it. If it isn’t, Check in Background closes the sheet: the pill counts as it checks, then a message with Review… says it is ready — with a notification too, when SyncCloud is behind other apps — and Review… opens step 3 again, read once more so it is current. Nothing syncs until you click Start Syncing. Start Syncing needs the Dropbox app to have run for five minutes and be quiet; if Dropbox changed something after the check, Check Again reads both sides again, without reading again the files already read.",
                        "Sync Now copies what changed in iCloud. A renamed folder moves once in Dropbox, with nothing uploaded again, and an edit that keeps a file’s size and date is copied too. A deletion is copied once the file has been gone 30 minutes and a later Sync Now still finds it gone; a folder left empty by it goes too, when it is gone from iCloud. A folder shared in iCloud syncs like any other, and changes made by the people you share it with sync too.",
                        "The sync counts what changed since it last ran. Once a file or folder is added, edited, renamed, moved or deleted on either side, in any synced folder, the sync’s row in Compare’s sidebar shows 3, and where the panes don’t show those files, Compare’s bar says “3 changes since 14:02” with Sync Now. Sync Now’s own copies, opening a file, and iCloud downloading or offloading one don’t count, and nor does an edit that keeps a file’s size and modification date, though Sync Now still copies it. When SyncCloud can’t tell what changed, it says “Changes may be waiting”. Before the sync is set up, the One-Way Sync pill shows while Compare holds an iCloud Drive folder beside a Dropbox one; when the sync stops or something needs you, the pill shows whatever you compare.",
                        "Whatever the sync removes or replaces goes to a SyncCloud Removed folder in Dropbox. A file Dropbox won’t take is listed as skipped, and tried again once it changes in iCloud.",
                        "What needs you waits at the top of the Activity window’s Events tab: a file changed directly in Dropbox, with Choose a Version…, and more removals in a day than the limit, with Review… and Match iCloud. A folder someone shared with you that is gone from iCloud waits there too, however few files it had, since they may only have stopped sharing it. Review… lists the files by folder, all ticked: untick what should stay in Dropbox, then remove the rest. The whole sync stops there, and says why, when Dropbox isn’t running, hasn’t uploaded a changed file for 30 minutes or is full, or when SyncCloud can’t read a folder. A stop because Dropbox or iCloud wasn’t there clears as soon as it’s back. A row about files, such as files only in Dropbox, has Show Them, which lists them in the row, each with Show in Browse.",
                        "While a sync runs it is listed under Running in the Activity window, with Stop. Each sync is then a row in its Events tab for 90 days, saying how many files it synced and how many it removed, with Reverse in iCloud…, which also moves a file moved in from a folder that isn’t synced back to it.",
                        "In Compare, while the two panes show the same place in the sync’s iCloud and Dropbox folders, the bar below them speaks for the sync. It leads with what the sync means for the folders on screen, such as “3 changes to sync · last synced 9:45 PM” with Sync Now, or “Dropbox is up to date”, then splits Compare’s differences by what the sync does with each: to sync (copied to Dropbox, or removed there once gone from iCloud 30 minutes), changed in Dropbox (or otherwise held for you, such as a synced folder renamed; the sync asks first), only in Dropbox (yours: the sync leaves them), already synced (the same file on both sides, only the dates differ), and not synced (outside the synced folders, stopped, skipped, or a kind the sync never copies, such as a Photos library). Sync Now syncs every synced folder, not only the ones on screen. Click a count to open the list at those files; the open list groups them the same way. Click the verdict to open the sync, as its row in Compare’s sidebar does. With no differences and nothing waiting, the bar says “iCloud and Dropbox match · synced 9:45 PM”, with the scan’s age. In any workspace, select a synced file in a Dropbox pane and the bar under it says “synced from iCloud”: Move and Delete give way to Show in iCloud, for a single item, and renaming one isn’t offered either.",
                        "Settings ▸ Compare has a One-Way Sync page: Pause, Choose Folders…, what to do with changes made in Dropbox, files you stopped syncing, SyncCloud Removed with Show and Choose Items to Empty…, whose list also offers Restore to iCloud, and Turn Off One-Way Sync…. Resume says what the next sync would do first. Taking the sync over from another Mac, with Sync From This Mac Instead…, lists the files only in Dropbox as one group to review before anything moves.",
                    ]),
                    .tip("Only SyncCloud in the Applications folder syncs. A file in a synced Dropbox folder that is online-only stops the sync until it’s made available offline."),
                ],
                related: ["scan", "reading-differences", "cloud-app-status", "sync-history"]
            )),
            Topic(id: "undo-redo", title: "Undo and redo", systemImage: "arrow.uturn.backward", article: Article(
                intro: "If a copy or move wasn’t what you wanted, take it straight back — ⌘Z reverses it. Two things it cannot reach: a removal that never went to the Trash, because there is nothing to bring back from, and anything from a session you have already quit.",
                blocks: [
                    .bullets([
                        "⌘Z undoes the last operation; ⇧⌘Z redoes it.",
                        "Undoing a move restores the file to where it came from.",
                        "A removal offers an undo only when all of it reached the Trash. If even one item in the batch had to be destroyed outright, no undo is offered at all — rather than one that would restore part of it and leave the rest gone without saying so.",
                        "A Restructure landing is one ⌘Z for the whole thing, however many folders it touched.",
                        "Activity’s log records every operation with a timestamp.",
                    ]),
                    .paragraph("Restructure’s landings have a second undo of their own, and the difference matters. ⌘Z lives in memory and is gone when you quit; “Undo This Reorganization…” replays a reversal kept on disk, so it still works tomorrow. It runs through the same guards as the landing did, it can partly fail on a file that has moved on since — which it names rather than glossing over — and only the newest landing can be taken back."),
                    .tip("Undo won’t overwrite a file that changed in the meantime — it refuses rather than clobber your newer copy."),
                ],
                related: ["staying-safe", "activity-log", "sync-history", "restructure-apply"]
            )),
        ]),
        Section(title: "Organize", topics: [
            Topic(id: "organize-workspace", title: "The Organize workspace", systemImage: "folder.badge.gearshape", article: Article(
                intro: "Organize is everything the app concludes about a single tree, and each conclusion is a section in its rail. Seven of them, always in the same order — and before you pick one, the overview is what you see.",
                blocks: [
                    .bullets([
                        "To File — loose files, and where each one belongs.",
                        "Duplicates — identical content under different names or folders.",
                        "Renames — names worth changing: ones that won’t store cleanly, files that ignore their folder’s convention, and files whose numbering has drifted.",
                        "Restructure — families of sibling folders that were set up differently at different times. It finds them, derives a plan you review operation by operation, and can carry it out — keeping the way back on disk.",
                        "Missing — the statements your account folders lack, read from the names of the ones they have. It lists them and never moves or fetches a file.",
                        "Rules — say once where a kind of file belongs, so To File stops asking the same question every time one turns up.",
                        "Storage — what is taking the space, and where. It reports and proposes nothing.",
                    ]),
                    .paragraph("A rail item is always there, whatever the counts are. The badge beside it is not: it appears when there is something to see and is absent at zero rather than showing one. So an empty section is a place you can legitimately stand — it says nothing here rather than vanishing from under you."),
                    .paragraph("The overview in front of the seven sections raises one thing on its own. When a new year’s folder turns up holding files and no folders, it says so in a line with a Set Up… beside it — the month it happens, rather than whenever you next open Restructure. Dismiss it and it stays gone until the year turns again."),
                    .paragraph("There is an Organize menu in the menu bar too. The seven sections are at the top, ticked so it says which one is on screen. Under them come the verbs that aim a section at whatever the focused pane has selected — Organize This Folder…, Find Duplicates of This, File with Claude, Plan This Folder’s Shape… and Set Up Like Its Siblings — then the two about a name, Fix Name and Always Allow This Name, which appear only for a name SyncCloud would rewrite. Undo This Reorganization… sits alone at the bottom, and is the one item there that needs no selection: it takes back the newest reorganization Restructure applied, from a record on disk, even after a quit. Everything above it but File with Claude acts on one thing, so selecting two rows grays them out, and the two that need a finding are grayed out when the folder you have selected has none. ⌘3 reaches the workspace they all live in; none of the items takes a chord of its own."),
                    .tip("Right-click a folder in any pane and choose “Organize This Folder…” to point Organize at it. The section then answers about the folder you aimed it at, rather than wherever Organize happened to be."),
                ],
                related: ["file-loose-items", "tidy-duplicates", "fix-names", "restructure-shapes", "missing-statements", "automation-rules"]
            )),
            Topic(id: "file-loose-items", title: "Put loose files away", systemImage: "tray.and.arrow.down", article: Article(
                intro: "Organize’s To File section suggests a home for the files sitting loose in a folder and can move them there — reusing the folders you already keep, and proposing a new one only when it’s sure.",
                blocks: [
                    .bullets([
                        "SyncCloud reads your folder layout — the survey setup learned — and proposes where each loose file belongs.",
                        "That survey is iCloud’s, and it serves every source laid out like iCloud’s Documents, such as a Dropbox copy. A source laid out differently places files by name until you click Learn Its Folders, which reads its folder names in seconds and downloads nothing. The header names the survey in use, and Folder surveys on the To File page of Settings ▸ Organize lists every source. A source with its own survey can also have its documents read, page 1 of each — “Read Google Drive’s Documents…” in the header’s survey menu, or Read Documents… in Folder surveys — with a sheet that counts them first. Its cloud-only documents download first and stay downloaded, and To File’s strip shows the reading, with Pause and Stop.",
                        "On-device content signals handle files whose name says nothing on its own.",
                        "Accept a suggestion to move the file. For a pattern you will meet again, say it once as a rule in Organize ▸ Rules.",
                        "Each section says how sure To File is, and the survey’s pick leads over a match on a folder’s name; the name match stays on the card as a second choice. One word in common with a folder’s name is never more than Medium. A rule you set up always wins.",
                        "Each card writes out where its files are now and where they go, and shows each file as a row: click its page-1 picture to see what was read marked on the page. Open Folder, Quick Look and Move to Trash sit at the right end of the card’s buttons; on a card of several files, Quick Look and Trash act on the file you click. Right-click a file to open it, reveal it, open its folder, copy its path or where it goes, choose a folder for it alone, set it aside or move it to the Trash. A card with no sure home leads with Choose a Folder…, and offers its best guess as a second button. A card you file leaves a line in its place for a moment, saying where its files went, with Undo, which also puts the card back.",
                        "Cards come in three sections. Matched cards rest on an account number page 1 prints, a sure match on the file’s name, or a rule you taught; File All N… lists every one of them, each ticked, so you can untick any before anything moves, and one ⌘Z puts the whole batch back. Check first and Needs your pick are never in it: each of those is a click of its own.",
                        "Refine with Claude replaces a card’s home when Claude picks one of the folders the survey shortlisted for that file, or, on a card that says weak signal, any folder Claude picked after reading the first page (or from the name alone, when reading file contents is off, since that weak home came from the name too). Any other pick goes second on the card, so Try Another Folder shows it next. It sends Claude the first page of a file only from a folder you share without asking, or when you tick that on the plan; a file only in the cloud is downloaded first, and stays downloaded, and the plan says how many will.",
                        "Corrections teach. Try Another Folder, or putting the file somewhere else with Choose a Folder, means the words it shared with the suggested folder are no reason to suggest that folder again; picking a folder inside the suggested one counts as agreeing. And a file you put away here is learned at once: the next one like it is suggested there, even when the folder was empty, until the survey next reads your documents and takes it in for good.",
                        "Ask for a specific folder from a pane: right-click it and choose “Organize This Folder…”.",
                        "Loose files can be anywhere on this Mac. Right-click Downloads in the Home folder and choose “Organize This Folder…”, and To File suggests homes in your primary survey’s folder — Documents in iCloud, usually — rather than across the whole Home folder. File into, above the list, names where the files go: pick another source’s Documents, or Choose Folder…, and each source keeps its choice. A cloud source files into its own folders unless you pick another.",
                        "A folder where files wait, such as TODO or Downloads, often keeps most of them in subfolders. Before scanning one, To File asks “Scan TODO’s subfolders too?” and says how many files sit in the folder itself and how many below, by folder. Scan All reads every one; Only the 1 in TODO reads the folder’s own. It asks at every new scan you start, and a rescan it runs for you keeps your answer. Tick Always scan subfolders to stop asking; turn it off again from the Rescan menu or the To File page of Settings ▸ Organize. A folder your documents are filed in is never scanned with its subfolders.",
                        "A file only in the cloud is placed by its name, because reading it would download it, and its card says “Not downloaded · placed by name”. Download and Read, above the list, downloads those files, reads the first page of each and suggests again. A scan never downloads on its own, and the files stay downloaded.",
                        "Point Organize at a folder To File hasn’t read yet and it says so, with a button to scan it, rather than reporting the folder empty.",
                        "Restructure hands work here rather than growing its own. A year’s worth of files parked above the year folders, and the files left loose after a new year has been given its shape, both arrive as To File scoped to that one folder — the same evidence and the same undo as anything else here.",
                    ]),
                    .tip("Nothing moves without your say-so, and every move is undoable. Which engines run is up to you — see Settings ▸ Organize, under Suggestions."),
                ],
                related: ["organize-workspace", "automation-rules", "intelligence",
                          "restructure-scaffold", "on-device-reading"]
            )),
            // The one article about SyncCloud opening a file rather than reading its name, and the
            // only place the app makes a privacy claim in its own words.
            //
            // Every sentence must stay checkable against the code: `ContentSignalExtractor` is
            // PDFKit, Vision and NaturalLanguage and opens no socket;
            // `FilingSurvey.document(fromPage1:stamp:salt:)` keeps 400 characters and hashes
            // anything with a digit under a salt minted on this Mac; and `NoTelemetryTests` keeps
            // the network code to the paths named in the last paragraph.
            //
            // The exception is volunteered: claiming "nothing leaves this Mac" beside a Refine
            // button would make a reader doubt the true parts too, so the claim is scoped to the
            // reading. `testNoArticleUsesRetiredVocabulary` bans "tidy" and "filing", hence "To
            // File" and "Organize's suggestions".
            Topic(id: "on-device-reading", title: "Reading your documents",
                  systemImage: "doc.text.magnifyingglass", article: Article(
                intro: "Some of what Organize knows comes from opening your files and reading a little of them, rather than going on their names alone. All of that happens on this Mac, using the same parts of macOS that draw you a preview — and none of what it reads is sent anywhere.",
                blocks: [
                    .paragraph("Three things read a file rather than its name. To File reads a short piece of a loose file whose name says nothing on its own, so it can suggest somewhere to put it. Refresh, on Organize’s overview, reads the first page of documents that are new or have changed since last time, so the app keeps up with what your folders are for. Duplicates reads a document’s text, which is how it tells two real copies apart from two files that merely share a name."),
                    .bullets([
                        "What can be opened — PDF, plain text and CSV, and JPEG or PNG images. Word, PowerPoint and Excel files are not read at all.",
                        "How much — a few hundred characters, from the first page. The reading stops as soon as it has enough, and no page after the first is opened for this.",
                        "What is kept — ordinary words, so a folder can be recognized by what its documents talk about. Anything with a digit in it, an account number or a claim reference, is kept only in scrambled form: the scrambling uses a random key made on this Mac, so two documents can be matched to each other while the number itself cannot be read back, by you or by anybody else.",
                        "What is not kept — the document. Nothing is copied, and the text that was read is thrown away once the words are out of it.",
                        "A file that is still in the cloud is left alone rather than fetched. Reading it would pull the whole thing down onto your disk, which is not a thing a scan should decide for you.",
                    ]),
                    .paragraph("All of it lives in one folder — ~/Library/Application Support/SyncCloud/profiles — and nothing else holds a copy. Delete that folder and everything the app learned from your documents is gone with it. Reading contents can also be switched off outright, on the Suggestions page of Settings ▸ Organize."),
                    .tip("Nothing is sent anywhere. The reading opens no network connection at all: no upload, no account, no sign-in, no key. Nothing about your files reaches SyncCloud’s developer or anyone else — not their contents, not their names, not how many there are, not that you ran a scan. SyncCloud has no server of its own, collects no usage statistics, and sends no crash reports."),
                    .paragraph("Two features in the app can reach the internet, and this is not one of them. Organize’s Claude passes — Refine with Claude, Try Another Folder and Refine Names with Claude — send your folder names and file names, plus the first page of a file whose folder you share without asking, or when you tick that on in Refine’s plan or click Ask Claude with Page 1…, to Anthropic’s API, using an API key you supply and that stays in your Keychain. A long number on that page, such as an account or card number, is sent as •• and its last four digits. They cannot run before you add that key, each runs only when you click it, and Refine prices each pass before you agree to it. Ask Claude, the Ask Claude button in the toolbar, sends a description of the screen you ask about — the names, kinds, sizes, dates and tags of what is shown — and only when you send a question, and where Apple Intelligence is on, not with one that looks unrelated to your files; when it looks up the folder on screen, or one inside it, it gets the names it finds too; elsewhere they wait on a card until you share them. When it needs what is inside a file, this Mac reads the file and shows you its answer, and nothing from the file goes until you share it on the card, unless its folder is shared without asking. Everything on this page works exactly the same on a Mac that has no key and no internet."),
                ],
                related: ["file-loose-items", "intelligence", "staying-safe", "tidy-duplicates"]
            )),
            Topic(id: "tidy-duplicates", title: "Clear out duplicates", systemImage: "doc.on.doc", article: Article(
                intro: "Duplicates scans one folder’s tree for content that repeats under different names or in different places, and offers to trash the extra copies — keeping the best one.",
                blocks: [
                    .bullets([
                        "Scan the folder you’re standing on from Organize ▸ Duplicates, or right-click a file and choose “Find Duplicates of This”.",
                        "SyncCloud picks a keeper — shortest path, cleanest name — and marks the rest.",
                        "Filter the groups by how they match: Needs review, Identical, Same text, Overlapping, or Versions.",
                        "The counts above the list are that filter too, not decoration beside it. Clicking “groups” is the way back to everything, and “need review” shows only the same-name-different-contents groups. The reclaimable figure describes the whole scan rather than a subset of the rows, so it is plain text and deliberately not clickable — a header that answers some clicks and not others is worse than one that never invited them.",
                        "A badge marks the exception, not the rule. Most groups are byte-identical, so they wear none and their line simply reads “byte-for-byte”. “Same text” is the badge worth having: copies whose bytes differ, which no byte-for-byte check could have matched.",
                        "Review the groups, then move the extras to the Trash.",
                        "To compare two files anywhere in Browse or Compare: select one and press Compare with… in the action bar, or ⇧⌘C, or right-click it and choose “Compare with…”. Then click the file to compare against — either pane, any folder, and navigating to find it is expected. Click the marked file again, or press esc, to call it off.",
                        "“Compare Copies” opens any two copies side by side — for files as well as folders. A facts strip across the top shows name, location, size and date for both, with whatever differs picked out; below it, two live previews. Pick which copy to keep with ←/→ or the button over either pane, then Done, or trash the other one from the same bar. ↩ and esc both mean Done: trashing is always a deliberate click.",
                        "A byte-identical pair says so, and offers to re-check it: “Verify Now” hashes both files as they are on disk right now. If they no longer match, the scan is stale and it says so rather than letting you act on it.",
                        "A copy that hasn’t been downloaded shows why its pane is empty, with a Download button — previewing it would pull the whole file down, which on a cloud folder is the normal case rather than the exception.",
                        "Two PDFs or two images scroll and zoom together, and hold ⌥ to move one pane on its own until you let go.",
                        "Paging is the PDF half — two images have no pages to turn. ⇞/⇟ move both sides at once, and scrolling onto another page moves the page strip with you, so 1–4 open on the page you were actually reading rather than the one you started at. ⌥ breaks that too. A strip under the panes marks every page once it has been compared, each meaning with its own shape as well as its color: a green tick where nothing changed, an amber dot where something did, a blue half circle where only one document has that page, and a red cross where a side could not be rendered. A page with no mark has not been compared yet. Where one document is longer, the shorter side stops at its last page rather than hiding the pages only one file has.",
                        "In a PDF pair, ↑/↓ jump to the next and previous page that differs, rather than to the next page. Pages that have not been compared yet are compared as the search walks them — you can watch the strip fill in — and one press stops after twenty-five of them so a long document pauses rather than hangs; press again to carry on from there. The strip counts what it has judged, not what the document holds: “1 of 2 compared differ”.",
                        "1–4 switch how the two sides are shown: side by side, a draggable swipe divider, a blend, or the pixel difference on black where identical is black and anything changed glows. That last one lines the two pages up first where it can — two scans of the same sheet fed in a degree apart are corrected for skew and offset, and the view says what it corrected. Where the match is not sharp enough to trust, it compares the pages as they are and says that instead, so it never claims an alignment it did not manage.",
                        "The difference view outlines each changed region and counts them beside the mode buttons — “1 region differs”. A page changed in more than twelve places is counted but not outlined: at that point the boxes are a mesh rather than something to look at.",
                        "Text, source, CSV and JSON files get a read-only line diff instead. An edited line is one row with both versions and the changed words picked out; ↑/↓ step between changes rather than between lines. A file that is too large, not downloaded, or not really text says which of those it is. Two files too different to line up, and a line too long to compare word by word, are declined up front and say so rather than leaving you watching a spinner.",
                    ]),
                    .paragraph("What counts as a duplicate is yours to set. The Duplicates page of Settings ▸ Organize turns on version detection — Report, Report (1), Report-final as one family — and reading PDFs to find copies a byte-for-byte hash would miss. That same content reading is what lets Restructure notice two whole branches holding the same documents under different names."),
                    .tip("The last remaining copy of a file is never trashed, and removed files go to the Trash — never a hard delete."),
                ],
                related: ["organize-workspace", "staying-safe", "storage-lens"]
            )),
            Topic(id: "fix-names", title: "Fix names", systemImage: "textformat", article: Article(
                intro: "Renames looks across the provider for names worth changing, and shows you every one of them before anything happens.",
                blocks: [
                    .bullets([
                        "Names that won’t store cleanly — this provider’s own rules, plus the invisible hazards any cloud mangles, which is why an iCloud or a plain-folder source fills this section too.",
                        "Files that don’t follow the convention their own folder uses.",
                        "Files renumbered to make room for one of those.",
                        "Files respelled without moving their number: a month written out, as in 4. June 2018.pdf becoming 4. Jun 2018.pdf, or a leading zero added or dropped to match the folder.",
                    ]),
                    .paragraph("What gets renamed here is always a file. A folder is how the list groups the work — never the thing being renamed. Folders are Restructure’s half, and it only renames one as part of a plan you have reviewed."),
                    .tip("Nothing is renamed without your say-so, and every rename is undoable. Organize ▸ Fix Name renames a pane’s selected item to its safe form at once, and Always Allow This Name tells SyncCloud to stop proposing a change for it."),
                ],
                related: ["organize-workspace", "undo-redo", "providers", "restructure-shapes"]
            )),
            Topic(id: "restructure-shapes", title: "What Restructure finds", systemImage: "square.stack.3d.up", article: Article(
                intro: "Restructure is the section that looks at whole families of folders rather than one file at a time: siblings set up differently at different times, a year that never got its folders, two spellings of one name. It names what it saw and says what fixing it would cost, and nothing changes until you apply a plan.",
                blocks: [
                    .paragraph("It compares sibling families across the whole surveyed tree, not inside the one folder you happen to be standing in. A finding carries the family, what it found, and the class of change that would fix it — so you can tell a rename from a merge before any sheet opens. Once a plan is drafted the card drops the general sentence for the actual numbers: how many folders would be renamed, how many merged, and how many files would move."),
                    .bullets([
                        "Shape — a family whose siblings are organized more than one way: “17 folders, 3 internal shapes”. Each way is listed with the siblings that vouch for it and the subfolders they agree on. Renames or merges folders.",
                        "Series — the newest member of a year run holds files and no folders yet. Creates the folders its siblings expect; see “Set up a new year”.",
                        "Year in name — a folder like IRS Docs - 2023 sitting beside bare-year siblings. A rename, or a merge where that year already exists beside it.",
                        "Echo — two names for one thing: a child restating its parent, or Form W-2 sitting beside Form W2. A merge.",
                        "Mirrored inbox — a folder inside an inbox that mirrors a real destination beside the inbox. A merge into the destination.",
                        "Loose files — files parked in the parent of a year run that has folders for them. These are per-file judgments, so they hand off to To File rather than growing a plan.",
                        "Loose folder — a leaf sitting beside the folder that owns its concept. Moves the folder in; its files ride along.",
                        "Duplicated — two branches holding the same documents under parallel names. It reads the duplicate scan rather than the folder survey, so where no scan has covered a pair it says exactly that instead of calling it clean.",
                    ]),
                    .paragraph("Above the findings sit three counts — pass-through folders, single-file folders, and empty ones. Crowding is a property of any real tree rather than a list of defects, so none of them takes a badge and none becomes a card. Each opens its list, grouped by top-level folder once there are more than a few dozen. Only the empty one offers to do anything about it, because only it has a rule anyone could state: “Remove Empty Folders…” takes the ones you tick to the Trash, with date buckets ticked to begin with and category names left alone. An empty 2019 is debt; an empty Payslips is a destination waiting for its next file."),
                    .bullets([
                        "The badge on the rail counts only the findings that can end in a plan — a badge you cannot drive to zero is a badge people stop reading. The “Show N findings” button counts everything the list will show, so the two numbers differ on purpose.",
                        "Two detectors can both be right about one folder. Their cards sit together, and the second drops the path heading so it reads as a second thing about the same place rather than a repeat.",
                        "Findings about a folder your scope sits inside are shown too, kept visually subordinate and labeled — under a scope pointed at a leaf they are often the only honest answer there is.",
                        "Where a family’s members are years, a strip across the card shows the eras in order and colors them by shape, so “the last three years all disagree” reads in a glance rather than out of a list. The rows underneath stay, and they are the authority.",
                        "Children named for a year, a person, a jurisdiction or an inbox are set aside before two siblings are compared. Those recur by design, and counting them as structure would bury the real findings under hundreds of folders doing nothing wrong.",
                        "A small trend line says how the finding count has moved since the survey started keeping them, with a dot for each landing — the counts the detectors produced, not a score.",
                    ]),
                    .paragraph("Restructure reads a survey of your folder names rather than the disk, so it has nothing to say until SyncCloud has learned your tree — setup’s Structure screen is what writes one. The card says when the tree was last looked at; once that stamp is old enough to matter it says so with “Update the Survey” beside it — the same re-read the card’s own “Update the Survey” offers at any time. That re-read is the only thing here that makes the answer current: showing the findings costs nothing, because they are already in hand."),
                    .paragraph("Each folder Setup has learned keeps its own Restructure history: the findings you set aside, your answers and drafts, the last reorganization and its Undo, and your person checks. Point Setup at another folder and that one starts with its own; come back and yours is there again. The one exception is Undo: if a folder inside this one, or around it, was reorganized since you left, the card says why it won’t offer Undo, because the folders it would move back may have changed."),
                    .paragraph("“Nothing is wrong” and “I could not check” never share words here. A clean result names how many folders it checked; a missing survey says it has nothing to read; and the one detector that depends on a duplicate scan says when no scan has reached a pair, rather than calling it clean."),
                    .tip("Looking is entirely read-only, and so is every count on this screen. Everything that writes goes through a plan you review first — see “Plan a new shape”."),
                ],
                related: ["organize-workspace", "restructure-plan", "restructure-scaffold", "setup"]
            )),
            Topic(id: "restructure-plan", title: "Plan a new shape", systemImage: "list.bullet.rectangle.portrait", article: Article(
                intro: "A plan is one mapping — every folder name the family uses, listed once — applied to every member of that family. You answer “what should this be called” once per name instead of moving the files by hand, and every operation is derived from your answers rather than typed.",
                blocks: [
                    .paragraph("“Plan…” on a finding opens the sheet. It runs top to bottom, and nothing in it moves a folder."),
                    .paragraph("Which sheet depends on where the two folders sit. A family of siblings, and a pair under one parent — two spellings of one name, or a year hiding inside a longer name beside the bare year — are a mapping, so they open the sheet described here; a pair is simply opened with its one row already filled in. A folder that belongs under a different parent — an inbox mirroring the real destination, a loose folder beside the container it belongs in, a child restating its parent — cannot be written as a mapping row at all, so it opens a shorter sheet instead: the two paths, the operations they imply, and the same Export and Apply. Both derive every operation the same way, and neither moves anything until Apply."),
                    .bullets([
                        "Target shape — the shapes actually in use, each listing the siblings that vouch for it, with the largest group and the most recent marked. Nothing is pre-selected: neither of those is automatically the right answer, and a field under them lets you name the folders yourself instead. Where the newest folders all disagree the sheet says outright that there is no current shape to continue, so choosing one is a decision rather than carrying on.",
                        "Mapping — one row per distinct name found across the whole family, every row defaulting to “keep”. Point two names at one target and the row says it is a merge, and in how many members. A count says how many rows you have mapped; above about a dozen rows a filter appears, and near-identical names — Payment beside Payments — are sorted next to each other so the choice between them is made in one place.",
                        "Refine Names with Claude — optional and paid, on the names only. It answers row by row against your own mapping, declines where the folder says nothing, and flags a proposal that reverses another. Accepting a row edits your mapping, and the plan is then derived from it exactly as before.",
                        "Derived operations — one line per operation, each naming the member it happens in and the files it carries, in the order they will run. Above them is the one-line count the footer repeats; beside them, a before-and-after of one member’s folders, so the shape is visible and not only listed.",
                    ]),
                    .paragraph("The rules that turn a mapping into operations are fixed, and worth knowing, because they decide how much actually moves. A mapping is one level deep: it names a member’s direct children, and whatever is inside a folder is carried along. One name to one free target is a rename — a single operation that carries every file inside it, and on a cloud tree it never forces a stored-online file to download. Several names to one target renames the fullest and merges the rest into it. A merge moves the contents in; it never puts one folder inside the other, which would be the opposite of converging."),
                    .bullets([
                        "Nothing is dropped to make the shape fit. A folder the target shape has no slot for stays exactly where it is and is listed as kept.",
                        "Collisions keep both. A file whose name already exists at the destination arrives under a new name and is counted on its own line — never an overwrite, never a deletion.",
                        "The footer keeps apart the numbers people confuse: folders renamed, files moved by a merge, and files merely carried along by a rename — which move nothing at all. Folders kept, folders created and collisions join them when there are any, and a count of zero stays out of the sentence.",
                        "“Export Plan” is the safe way to stop, and it does two things. It writes the plan as a dated JSON file beside your survey — readable in any text editor, with nothing at risk — and names the file in the sheet. The file moves with the survey when you update it. It also keeps the plan, so the finding card swaps “Plan…” for “Review N operations” and still says so after you quit and come back. Closing the sheet keeps a changed plan the same way, without the file — so the button reads Close, not Cancel, whenever there is a plan to keep. A change that can’t be planned yet, such as two names clashing, isn’t kept: the sheet says so beside the button, and closing leaves the plan saved before. To drop a saved plan, reopen it and click Discard Plan, or set every row back to keep and close. The shorter sheet, for a folder that belongs under a different parent, has Discard Plan too.",
                        "Where sibling families share this one’s vocabulary the sheet names them, because a shape chosen for one alone can leave the others disagreeing with it. You can plan them together on a single shared mapping — each family’s operations are still derived, reviewed and applied separately, since a row that is right for one can be wrong for its sibling.",
                    ]),
                    .tip("The only button in this sheet that touches your folders is Apply, and it is styled as the destructive act it is — see “Apply, and take it back”."),
                ],
                related: ["restructure-shapes", "restructure-apply", "intelligence", "organize-workspace"]
            )),
            Topic(id: "restructure-apply", title: "Apply, and take it back", systemImage: "arrow.uturn.backward.circle", article: Article(
                intro: "Apply is the only thing in Restructure that writes. It runs the operations you reviewed, and it puts the way back on disk before it starts. The steps tick past as they run, so the reversal is visibly in place before the first folder moves.",
                blocks: [
                    .paragraph("What one landing does, in order:"),
                    .bullets([
                        "It refuses to start while a scan, a Verify All, or another file operation is running — with a sentence saying so, rather than a queue that would run later without you.",
                        "The reversal is written to disk first, so a crash halfway still leaves something to undo.",
                        "Every source and destination is re-probed immediately before its own operation. A folder holding a file the plan never listed is skipped and named, and the rest of the plan still runs. A destination taken since the plan was made gets a new name rather than an overwrite.",
                        "The result is checked by re-listing every touched folder and counting it a second way, independently of the code that did the work. The card carries the verdict. A mismatch is reported and never rolled back on its own — a checker that says everything is broken is usually the thing that is broken.",
                        "The survey is re-derived from a fresh walk of the tree. That walk reads folder and file names only, so it takes seconds — and it is why a finding disappears because the tree was re-read, not because something was marked done.",
                    ]),
                    .paragraph("The banner afterwards has the same shape whether or not everything ran: what happened, what did not, and what to press. A pass that skipped something never reports the way a clean one does. If the operations landed but the survey could not be refreshed, the card says that in its own words rather than borrowing either the success or the failure sentence."),
                    .paragraph("Removing folders is a separate, opt-in step, and it only ever removes folders — no file is deleted by Restructure at any stage. “Remove Emptied Folders…” on an applied card offers the folders that landing itself emptied; the empty count in the crowding strip offers the same sheet for folders that were already empty before you started. Both split the list the same way: date buckets ticked, category names left for you to decide, each path printed in full because there are few enough to read. Everything ticked goes to the Trash."),
                    .bullets([
                        "⌘Z takes back the whole landing as one step. It lives in memory, so it is gone once you quit.",
                        "“Undo This Reorganization…” is the other one, and it is not ⌘Z. It asks first, naming what the landing did, then replays the reversal kept on disk through the same guards and the same re-probing, points the survey back at the profile the landing started from, and survives quitting. It can’t be redone, and it clears Edit ▸ Undo for everything done before it. It can partly fail — a file or folder that has moved on since, or a new one put in its place under the same name, is left where it is and named — and the card says what could not be put back. A file that changed since, because you edited it or saved another document over it, goes back too, and the message names it so you can check it.",
                        "Only the newest landing can be taken back. Older ones are listed under it, newest first, each saying to undo the newer landing first rather than offering a button that would refuse.",
                        "Undo This Reorganization… is in the Organize menu too, where it needs no selection at all.",
                    ]),
                    .tip("Every landing is written to Activity’s log on one line — what ran, what it counted, what the check said, and which survey it produced. That line is how the truth of an apply is found months later."),
                ],
                related: ["restructure-plan", "undo-redo", "staying-safe", "activity-log"]
            )),
            Topic(id: "restructure-scaffold", title: "Set up a new year", systemImage: "calendar.badge.plus", article: Article(
                intro: "Every January a folder turns up with files in it and no structure. “Set Up Like Its Siblings” gives it the folders the rest of the series already has — and moves nothing.",
                blocks: [
                    .bullets([
                        "Restructure reports it as a Series finding, listing the folders the family expects and how many of its siblings have each one.",
                        "“Set Up Like Its Siblings” creates exactly those folders and nothing else. No file moves, and ⌘Z removes them again — as long as they are still empty.",
                        "To File then opens scoped to that folder alone and proposes a home for each loose file, with its usual evidence and its usual undo.",
                        "A family whose members all disagree offers no button, because there is no shape to copy. The card says so; the loose files still go to To File as they are.",
                        "Until the survey catches up the card reads “Scaffolded”. “Update the Survey” re-reads the tree, and the finding then resolves itself.",
                    ]),
                    .paragraph("It is the smallest thing Restructure does and the one you will reach for most often, which is why the Organize overview raises it on its own the month it happens rather than waiting for you to go looking."),
                    .tip("It is also the safest thing Restructure does: the worst it can leave behind is a few empty folders in the wrong place, and one ⌘Z removes them."),
                ],
                related: ["restructure-shapes", "file-loose-items", "organize-workspace", "undo-redo"]
            )),
            Topic(id: "automation-rules", title: "Rules that run for you", systemImage: "wand.and.stars", article: Article(
                intro: "Rules is where you say once where a kind of file belongs — “PDFs that mention ‘invoice’ go in Documents/Invoices/{year}” — instead of answering the same question every time one turns up.",
                blocks: [
                    .bullets([
                        "A rule is a set of conditions — all of them, or any of them — and a destination. Every condition is matched on this Mac.",
                        "The destination is relative to the provider root and can carry tokens like {year}, filled from each file. A file that can’t supply one is flagged as needing a look rather than guessed at.",
                        "Preview the rule against the folder you’re standing in before keeping it, so one that’s too broad shows itself immediately. A word too generic to match on is refused with a reason.",
                        "Conditions include Mentions the words, which needs every word, and Mentions any of, which needs one of them — “JAL, ANA, Emirates” for any airline’s ticket.",
                        "A rule can also start in Ask Claude: tell it a file goes somewhere else, or send a row to another folder on its card, and it offers one, which lands here once you click Save Rule.",
                        "A rule is written once and steers every scan of that provider’s tree, not one folder’s.",
                        "The To File page of Settings ▸ Organize holds the inbox, and Open Rules there brings you back here.",
                    ]),
                    .tip("Rules steer suggestions — they never move anything on their own, and nothing moves without your confirmation."),
                ],
                related: ["organize-workspace", "file-loose-items", "intelligence", "ask-claude-where"]
            )),
            Topic(id: "missing-statements", title: "Find missing statements", systemImage: "calendar.badge.exclamationmark", article: Article(
                intro: "Missing lists the statements your account folders lack. It reads the names of the statements you have — 3. Mar 2026, 4. Apr-Jun 2026 — and works out which months never arrived. No file is opened, and nothing is moved, renamed, or fetched.",
                blocks: [
                    .bullets([
                        "An account is a folder holding four or more statements named that way, directly or under year folders. Archive and Deleted folders are never checked.",
                        "Each row is one account, with a cell a month for the last three years: filled where a statement is, orange where one is missing, hollow where a stretch is listed and not counted. A year tag marks a gap older than that.",
                        "A gap is counted when the account is steady around it — the same pause between statements before and after — and it is twelve statements or fewer. A longer one is a long silence, shown with an estimate and not counted.",
                        "The newest finished month is never counted. A statement for it is only expected next.",
                        "A card sends nothing in a month it was not used, so a card’s silence sits in its own group, uncounted, unless you choose Count as Missing on it.",
                        "After the newest statement of an account with no steady rhythm, every month counts until its next statement arrives or you choose Stop Tracking.",
                        "Documents dated to the day, like payslips named 21. Nov 15 2025, are checked as a schedule when a folder keeps one. A month holding one of its two says which is absent, and its cell is drawn half filled.",
                        "A month whose named statement is waiting in your inbox folder shows as waiting, not missing. A gap beside PDFs that do not follow the naming is listed and not counted until they are named.",
                    ]),
                    .paragraph("You decide what counts. Hide Account takes an account out of every list and the count, and the Hidden filter brings it back. Not Expected takes one gap off the count. Stop Tracking stops expecting statements after an account’s newest one, until the next arrives. Each can be undone with ⌘Z, and all of them are kept with the folder’s survey."),
                    .paragraph("To close a year’s books, pick the year in the menu beside the filters. The list, the counts and Copy List then show only what that year is missing, and the summary says how many hidden accounts it left out."),
                    .paragraph("Once Missing has checked a folder, To File marks a statement that would close one of its gaps with Fills a Gap, so you can tell which loose file is the one you were waiting for. And you can ask Claude what is missing: the counts go to Claude at once, and the accounts, which are your folder names, wait on a card for you to share, as other lookups do."),
                    .paragraph("Copy List puts the whole list on the clipboard as text, one account a line, newest first. Hidden accounts and gaps marked Not Expected are left out."),
                    .tip("Missing reads names only, so it is quick: it checks every account in a second or so, and reads them again when you come back to it. From a terminal, synccloud missing prints the same list.",),
                ],
                related: ["organize-workspace", "file-loose-items", "fix-names"]
            )),
            Topic(id: "storage-lens", title: "See where space goes", systemImage: "chart.pie.fill", article: Article(
                intro: "Storage is Organize’s last section. It maps a folder’s biggest areas, ranks its largest and longest-untouched files, and flags large idle ones worth keeping online-only — and it only ever reports.",
                blocks: [
                    .bullets([
                        "Analyze a folder to get a treemap of where its bytes actually are. It is a single ramp in your accent color ordered by size — the deepest tile is the biggest — so the color is the ranking, with no legend to learn.",
                        "The ranked lists show the largest files, the ones untouched longest, and the large-and-idle overlap worth reclaiming. Switch between them — and back to all three — with the capsule above the list.",
                        "The two size-ordered lists draw a magnitude bar beside each size, measured against that section’s own largest file, so a four-fold difference reads as one without comparing digits. Filtering removes rows rather than rescaling the ones left, so the bar keeps meaning the same thing while you search.",
                        "The oldest-first list has no bar — it would rise and fall against an order it has nothing to do with. Every row of all three carries its share of the scan instead, and a file too small to round reads “<1%” rather than “0%”, which would claim it is not there at all.",
                        "Set a scope and Storage re-analyzes that folder rather than filtering what it already had — a treemap is a picture of a whole, so a filtered one would misstate every proportion in it.",
                        "Reopening Storage shows your last analysis, with when it ran and which folder it describes — re-analyze for current numbers. It is the one section whose results survive quitting.",
                    ]),
                    .tip("Storage never moves, deletes, or evicts anything. “Offload” reveals a file in Finder so you can decide there — the reading is the whole feature. That is also why it never wears a count badge: a badge means there is something to act on.",),
                ],
                related: ["organize-workspace", "what-is-synccloud", "tidy-duplicates"]
            )),
        ]),
        Section(title: "Settings and more", topics: [
            // The id stays `providers`: cross-links and the settings deep link resolve through it,
            // and it is not copy. The title follows the tab, which lists plain folders alongside
            // the cloud accounts.
            Topic(id: "providers", title: "Sources and connections", systemImage: "externaldrive", article: Article(
                intro: "Settings ▸ Sources is where SyncCloud lists everywhere it can work: the cloud accounts it found on this Mac, and any folder you add yourself. Rename them, hide the ones you don’t use, or point one somewhere else.",
                blocks: [
                    .bullets([
                        "Cloud Providers lists the accounts discovered from the system’s cloud-storage folder; toggle any off to hide it from the pane menus. At least one source has to stay on.",
                        "Local Folders adds any folder on this Mac as a source — Compare and Organize work the same over it.",
                        "Name Checks says which provider’s naming rules a folder source is held to, and lists the names you allowed with Always Allow This Name, so their badges stay off.",
                        "Rename a source to whatever makes sense — the pane colors follow the name.",
                        "One source can be marked primary during setup: that’s the tree SyncCloud learns your folder conventions from.",
                    ]),
                ],
                related: ["choose-folders", "setup", "appearance"]
            )),
            Topic(id: "people", title: "People and names", systemImage: "person.2", article: Article(
                intro: "The People page of Settings ▸ Organize is who Organize works for — family, colleagues, anyone your documents name. It is a short list of names, and it is what lets the app tell one person’s document from another’s.",
                blocks: [
                    .bullets([
                        "It keeps one person’s document out of another’s folder.",
                        "It chooses between two folders that differ only by person — School/Daughter beside School/Son.",
                        "Add each person’s full names as documents print them. That is what makes a shared surname attributable to the right person.",
                        "Names are matched longest-first, so “Daughter Father” reads as Daughter alone rather than as two people — which matters when a first name is also somebody else’s surname.",
                        "“Look for Names” reads the documents you have already filed and offers the forms it finds, so a name you never thought to type can still be added with one click.",
                        "The list is in relationship order — you, spouse, children, parents, siblings, then everyone else — until you move someone with Move Up or Move Down, after which your order is kept; Use Default Order brings the rule back.",
                        "Open a person’s row for Show Their Files, which gathers everything that is theirs across the whole source, and Show Folder, which reveals any of their folders in Finder.",
                    ]),
                    .paragraph("Setup asks for the list and proposes what a walk of your folders found, but nothing is ever locked in: a name can be added, changed or removed here at any time, and ⌘K’s People rows gather everything belonging to whoever is on it."),
                    .tip("Nothing here leaves your Mac, and no document text is kept — only the names you add. A name left off costs nothing but attribution; those documents are sorted by their content instead."),
                ],
                related: ["setup", "file-loose-items", "command-palette", "vault"]
            )),
            Topic(id: "vault", title: "The Vault", systemImage: "lock.doc", article: Article(
                intro: "The Vault keeps the IDs you get asked for — a passport number, a member ID, a loan number — sealed on this Mac and shown only once you prove it is you. Open it with the lock in the toolbar, View ▸ Vault, or ⌘U.",
                blocks: [
                    .bullets([
                        "IDs are shown as cards by kind: Passports, Visas, I-94 Records, USCIS Cases, Work Permits, Known Traveler Numbers, Driver’s Licenses, Social Security & ITIN, PAN Cards, Aadhaar, Voter IDs, Health & Medical, Utilities & Phone, Loans & Mortgage, Insurance, and Vehicles. A policy number filed under an Insurance or Vehicles folder goes on Insurance, and a car’s VIN, plate or lease account filed under Vehicles on Vehicles; visitor insurance filed under Health stays on Health & Medical. After them come the Contact group’s cards, Home Addresses, Phones and Emails, which hold everyone’s: an address several people share is one row naming them all. They are not IDs, so nothing in them is hidden or counted beside the IDs. Click one to see it in the details, each part ready to copy, with the papers that print it; the arrow keys walk on into them after the last ID, and Return copies the one chosen. A search finds a street, a city, a ZIP code, a phone’s digits or an email, but never an ID’s number. The switch above the cards changes to one list, or to People: a section for each person, opening with tiles for their name as their papers print it, their date of birth, which stays hidden until an ID of theirs is shown, their home address, their phone and their email. Each tile holds its value on one line and, under it, where it comes from. Click a tile that holds something to see it in the details, as an ID is: an address, a phone or an email with each part ready to copy, and under an address or a phone the IDs whose papers print it; a name or a date of birth with every one their IDs give, then those IDs, each a click from its own details. The home address is read from a driver’s license’s barcode and, on the papers an ID is read from, from the address they are mailed to or a form’s home address field, the newest leading; Archive lists the ones they have left. A phone is read where such a paper prints it under their full name, labeled as a phone, as a form’s Cell or Home Phone field is; the phones you type come first. An address or phone printed for a business, such as a provider’s, a seller’s, a Customer Service or Customer Care number, or mail sent in care of someone else, is not taken as theirs. Add Phone…, Add Email… and Add Address… type one in. Right-click an address to copy its street, city or ZIP code alone, to edit it, or to say it is not theirs, and a phone to edit it or to say it is not theirs. License differs means a driver’s license still prints an address they have left. Each spelling of their name has a role: Legal name (the passport’s, until you choose), Goes by, Also used, or Misread; click +1 on their name to see every spelling, and a role’s chip to change it. A spelling one or two letters off the legal name on a single paper is marked Looks misread: Correct to Legal Name shows the legal name on every ID read with it, keeping what was read in its details, and Not a Misreading keeps it. When two documents disagree on a date of birth, +1 date lists both, each with the ID it was read from: click the wrong one to choose its ID, then give it to whoever it belongs to with Belongs to, or remove it. A row is marked only when something needs noticing: Expired, Expires in so many days (within six months), or To confirm. Drag any edge or corner of the Vault to make it bigger; it keeps that size.",

                        "Above the cards, Showing says what the list holds: where, whose and which kinds. Click one to choose again, and its × to go back to every country, everyone or all kinds; the Vault opens as you left it. Where appears once the Vault holds IDs from both the United States and India: each ID’s country comes from its document, and a passport shows in every country. Used In, under Belongs To, changes it for one ID. Customize Groups, among the Kinds choices, renames a group, moves it up or down, or moves a kind to another. The cards follow the groups’ order, each group under a heading with its name: click a heading to fold its cards, or right-click it to move the group. Hide Group Headings, in the menu on a heading or a card’s title, draws the same cards in the same order without them. A search looks past all three.",
                        "Each card is tinted with its group’s color, its title more than its rows, so a kind can be found by its color: Travel & Immigration is blue, Legal & IDs violet, Health rose, Home & Money green, Insurance & Vehicles teal, and Contact clay. Right-click a card’s title and choose Color, or use Color beside Kind once an ID is chosen: the first row of colors is for that card alone, and Same as Group lets it follow its group again; the second row recolors its whole group. Customize Groups shows every group and card together, and turns the colors off.",
                        "Add an ID with +: what it is, the ID, whose it is, its kind (which card it goes on), and a note such as the issuer. The people are the ones on the People page of Settings ▸ Organize; Household is for an ID nobody in particular owns.",
                        "Each row shows whose an ID is and its last four characters, never the whole ID. The whole ID appears beside the cards, for the row you chose, with its details: expiry, issuing country, validity and the like, each with its own Copy. A date copies as MM/DD/YYYY.",
                        "Showing or copying an ID asks for Touch ID. Opening the Vault asks at once, so one touch opens everything until it locks again. Until then, and whenever it locks, the panel shows only its lock: no name, date or ending. Add and Discover More still work while it is locked, since neither shows what is in it; each asks one touch first, for the Vault’s key. If you choose For every ID in Settings ▸ Vault ▸ Lock, opening the Vault asks one touch for its key, and the list then shows names with each ID behind its own proof, and a Social Security or Aadhaar number shows no ending until it is shown.",
                        "Type in the search field to narrow the list by name or note, move with the arrow keys, and press Return to copy the chosen ID.",
                        "A copied ID is marked as a secret for clipboard managers and cleared from the clipboard after a minute, or as soon as the Vault locks.",
                        "Large Type, the AA button beside Copy, draws the ID big for reading it out on a call, grouped as its card prints it, with its details under it. Each detail has its own AA, which lights that detail with the ID still above it; ↑ and ↓ light another line, and esc closes it.",
                        "Discover More, the page button beside +, reads the folders chosen in Settings ▸ Vault ▸ Read for passports, visas, I-94 records, USCIS receipt numbers, work permits and Known Traveler Numbers. A passport number is taken from the passport’s own photo page, and counts only when its check digits agree; its issue date comes from the page. A US visa is known by its Control Number, and shows its foil number, the one printed in red, once two scans of the foil, or a scan and a DS-160 or Global Entry application, agree on it (one scan saved twice is one reading); an OCI card by its own number (from the card or the e-OCI), and a visa granted online, such as India’s e-Visa, by its application number. A work permit (EAD) is known by its card number. The code on its back, when its check digits agree, gives the USCIS #, the birth date and when it runs out; its front gives the USCIS #, the category and when it runs out, with the date it starts and the birth date where printed, and a page holding several cards gives each. On the card that number is the card’s, not a case’s, and the notices about its application join its row. Of one person’s cards, the one that runs out last is current and the ones it replaced go to Archive. A Known Traveler Number is read from a Global Entry approval letter, or its conditional approval, and a TSA PreCheck number, TT and seven digits, from a page that says TSA PreCheck; a page that only quotes one, such as an airline itinerary, is listed as mentioning it. It is the person’s whose folder the letter is filed in, else the person in People the letter greets by name.",
                        "It reads identity cards too: a US driver’s license from the barcode on its back, an Indian one, a Social Security card or an ITIN notice, a PAN card, an Aadhaar letter and a voter ID. Each ID is kept only where its kind can be checked, such as Aadhaar’s check digit or a PAN’s surname letter; a scan too blurred to read cleanly is skipped, never guessed at. A card on colored security paper, such as a Social Security card, is read again in its ink alone, without the pattern behind its type, and that reading is kept only when it finds everything the first did. An ITIN moves to Archive once the same person has a Social Security ID.",
                        "Under Health, Home, Vehicles and School it reads account numbers: a plan’s member ID, a utility’s or a phone’s account, a loan, a policy, a VIN, a student ID. Each account is its folder, and papers filed side by side under different names, such as three plans’ cards, are an account each. Only one paper a year is opened, the newest first, until two years agree on its number; folders of records, such as test results, visits or homework, are passed over. Elsewhere only a file named as an ID is opened. Who issued an account comes from its folder, or, under a folder of its kind such as Insurance, from its document, and whose it is from the name on the paper, else the person whose folder it is in, else the household. A family’s card that prints a row for each person gives each person’s number, and the birth date in its row says whose it is. Numbers that are someone else’s are left out: a policy on a homeowners’ association’s papers covers the association, and a group plan’s Master Policy Number covers everyone on it. A loan number an insurer’s paper prints for a lienholder, a loss payee or a mortgagee is a loan, named for the lender printed beside that word, or for no one, wherever the paper is filed; any other loan number on a paper filed under Insurance is read as a loan, not as the insurer’s.",
                        "An ID read from a document is marked To confirm until you add it to the Vault. Beside its ID are three answers: Add to Vault… when it is right, Correct the ID… when the document is right but the ID taken from it isn’t, which opens the same editor with the cursor in the ID, and Not an ID… when it isn’t anyone’s ID. Under it, Documents with this ID lists the page it was read from and every other file that names it; click a file’s name for Quick Look, or its folder button to reveal it in Browse. The file marked Read from is the one the ID’s dates, name and details come from. Where one document is filed twice, such as a passport page in its own folder and a copy in a petition, the copy in its own folder is read from. Read from This Copy, under another copy, reads the ID from that one instead: its name and details are shown, and it is the file that opens, while the ID’s dates, tab and Kind stay as they are. Let the Vault Choose goes back. A card made out to another of the household’s people, such as a family member’s card that prints only the subscriber’s ID, says whose card it is and that it names this ID: its name and dates are never this ID’s. A renewal under the same number is read from as soon as it is read.",
                        "Current shows one ID of each kind for each person: the newest passport, I-94 and case. Archive keeps the older ones, expired, replaced, or filed in an Archive folder, for when a form asks for a past ID. An old passport that still holds a valid visa stays current, marked In use. A policy renewed under a new term number, such as one ending -02 then -03, is one policy: its latest term is current, and the earlier terms are in Archive. An account, a policy or a car’s number goes to Archive by itself when its newest paper is a cancellation, a payoff or a closing letter of its own, or is filed in a Sold or Sale folder, though a loan ends only with its payoff, its closing or that sale, and a car only with its sale or a lease’s end; when a policy’s term has ended; when no paper has come for it in 18 months, a paper named only for its month counting from that month’s end, and no date on it says it is still good; or when the household’s next account from the same issuer, filed as the same plan, starts after its papers stop. A policy whose term runs on is never replaced. Its Tab says why. Tab, under Used In, says which tab an ID is in and why; choosing the other tab overrides this, reads You moved it here, and later reads keep your choice. Let the Vault Choose, in the same menu, goes back. An ID moved out of the tab you are in leaves a note on the next one, with Undo. A search looks in every tab.",
                        "A name a scan misread can be put right: Edit, or Add to Vault, has Name on the Document for an ID read from one. The correction is kept through every later read, and the ID’s detail says what was read. With Every ID Read As ticked, the same correction reaches every other ID read with that name, and those later reads find; untick it, and the name is this ID’s alone.",
                        "A number a scan misread is put right the same way: change it in Add to Vault or Edit. Its document keeps a note of what it reads for this ID, known by what the file holds rather than where it is, so the note holds when the file moves. Later reads give that document’s dates to this ID, and the misreading isn’t offered To Confirm. Edit says what the document reads, with Forget.",
                        "Correct the ID…, Add to Vault and Edit list the other IDs the card prints under On this card, each with the label it is printed next to; Use puts one in the ID field. An ID already in the Vault can’t be added again, for its person or anyone else: the editor says whose it is. Once a correction is saved, the ID says what was corrected, with Undo until the Vault locks or a read finds another file that prints either number.",
                        "A reading a character or two away from an ID the same person already has says so under it, with Merge…: the sheet lists their saved IDs of that kind, closest first, and asks which number to keep. The reading’s files join the saved ID, which keeps its own Read from file, and the number not kept is remembered for the files that print it, with Undo. Merge… holds back when the two cards print different names, or when only the last one or two characters differ, as family members’ IDs on one plan often do.",
                        "A file listed under an ID that names it but isn’t its own, such as a claim or someone else’s card, has Not for This ID. The file comes off the ID, and stays off when it moves, and Discover More reads it again without this ID, so an ID of its own can come up To Confirm. The file an ID is read from has no such link: choose Read from This Copy on another copy instead.",
                        "Under a read ID’s details, More Fields on its card reads the card and lists what it prints that the details don’t show yet, each with Add, and an X for one that isn’t a field: it isn’t offered for that ID again, until Show Dismissed under the list; Add a Field… takes a label and a value you type, with Hide It Like an ID. An added field shows wherever details do: Copy and Large Type. A field that looks like an ID stays hidden until it may be shown, while plan codes such as RxBIN and RxPCN show as printed. Remove one in Edit, under Added Fields.",
                        "Belongs to, under an ID’s name or when you right-click its row, says whose it is: one of the household’s people, or Household. New Person… takes a name, adds them to People and gives them the ID, for someone who isn’t listed yet; a name someone in People already has, whole or shortened, is theirs, and they aren’t added again. A choice wins over the name the document was read with, so a scan filed as someone else’s can be put right, and later reads keep it. To take a choice back, choose As the Document Says, or Let the Vault Choose for a document that prints no name: the ID goes by its document, its folder or its kind again.",
                        "Kind, under Belongs to or when you right-click an account, moves it to another card: Health & Medical, Utilities & Phone, Loans & Mortgage, Insurance, Vehicles, Other, or a kind of your own made with New Kind…. Choosing a kind for an account read from its own folder, such as an LVMUD folder under Home and Utilities, teaches that folder, so its other IDs, and those later reads find there, follow; the ID says so, and Forget What It Taught undoes it. An ID always shows what it was read as, and As Read puts it back. Passports, visas, I-94 records, cases, licenses and other IDs checked when read keep their kind. Your kinds are listed in Customize Groups, to rename, group or remove. A kind of yours made before the Vault had its own of that name, such as Insurance or Work Permits, is merged into the Vault’s own the next time the Vault opens, with its IDs, and the Vault says so. An ID saved while the Vault put a policy or a VIN on Other, or a work permit on USCIS Cases, moves to Insurance, Vehicles or Work Permits once its document is read as one, unless you gave it a kind with Kind; it moves only that once.",
                        "An account is named for who issued it: the folder it is filed in when that folder names the issuer, such as LVMUD; under a folder of its kind, such as Insurance or Dental, the name its file leads with when the document prints it too, such as Marten; otherwise a company named at the top of the document. Rename Issuer…, when you right-click an account, gives every ID from that issuer the name you type, now and at later reads, and keeps the old name so documents that print it still count. An issuer read only from a folder of its kind names no one, so there the name goes to that ID’s documents, and to every ID read from them. Settings ▸ Vault ▸ Read lists the issuers you’ve named, to rename, merge or remove, and Add… names one for the Vault to look for on documents.",
                        "A name read from a document is someone’s in People when it is a name People has for them, each word whole or cut to its initial, or when it gives the name they go by: the first name People lists for them, or what else they’re called there, printed first or after their own surname. Its initial stands for it when every other word on the line is theirs, as a bank prints S. Lindqvist, and so does the name with one letter a scan took for its look-alike, an l for an i. A surname or a middle name alone is not enough, so a parent’s or a sibling’s card is not taken for theirs, and a folder named for the family is nobody’s. A first name that is also a surname in the household, as a father’s is where children take it, needs another of their names beside it. A name that matches nobody in People says so, and Belongs to offers to add them in one click; the heading of their card in the People view does too, and gives them every ID on the card. They’re added under the first word of the name, the one after the comma when a surname is printed first, or under their whole name when someone in People already goes by that word. Adding the ID asks whether to add that person to People first, the same list Organize files by; only people in People get a filter of their own.",
                        "Click a card’s header to fold it to one line, or Collapse All above the cards; Option-click a header to fold or open every card. Folded cards stay folded the next time.",
                        "After the first read, Discover More opens only new and changed files, so a large folder is quick to read again and a read that was stopped carries on. A read goes on when you close the Vault, and what it finds waits, sealed, for the next time you open it; it stops if the Mac sleeps or its screen locks. The arrow beside the button has Refresh, lists the folders, adds one, or reads everything again.",
                        "Refresh reads again only the document each ID is read from, so it is quick: it picks up a renewed date or a replaced scan, and marks the ID Updated with what changed. It runs by itself as the Vault opens, and after an update that reads documents better, unless you turn that off in Settings ▸ Vault ▸ Read. A saved ID is never changed for it: if its document now reads as another number, the Vault asks which to keep. A document that is no longer where it was is marked File not found and its ID is kept; Discover More finds a moved document again, by its number or, where it does not read the document (an Archive folder, outside Health, Home, Vehicles and School), by its size and date, and looks through any other document an ID was also read from that has changed. Refresh beside Documents with this ID reads one ID’s documents.",
                        "Remove a saved ID with Remove… in its editor, ⌘⌫, or a right-click. The Vault asks first, and a removed ID is gone for good. A misread is set aside with Not an ID and isn’t offered again until you choose Forget beside IDs set aside, in Settings ▸ Vault ▸ Read.",
                    ]),
                    .paragraph("The Vault locks when it closes, after a minute with nothing done in it, and whenever the Mac sleeps or its screen locks; in its last ten seconds it counts down, and any click keeps it open. While Touch ID is asked for, the Vault’s IDs behind the prompt are blurred. Settings ▸ Vault ▸ Lock changes when it asks and when it locks again; the lock is always on. There is no password instead: with the lid closed, or after too many missed touches, the Vault stays locked until Touch ID works again, and on a Mac without Touch ID set up the Vault isn’t used at all, and says how to set it up. It also sets how long a copied ID stays on the clipboard, and whether SyncCloud’s window is kept out of screen sharing and recordings while an ID is shown in full, which it is unless you turn that off; your own screenshots come out without the window then too."),
                    .paragraph("The Vault’s file opens only on this Mac, so Settings ▸ Vault ▸ Backup can also back it up: set a passphrase, and a backup of every saved ID is written to the folder you choose, by hand or every week as you open the Vault. A backup is sealed under the passphrase, so it opens on another Mac and for nobody without it; keep the passphrase somewhere safe. Restore from a backup there either adds the IDs this Vault is missing or replaces it, and replacing sets the Vault that was here aside rather than deleting it. If the Vault can’t be opened on this Mac, the panel offers the same two ways on: restore a backup, or set the file aside and start a new Vault."),
                    .paragraph("The Vault keeps a list of what is done in it: each unlock, each ID shown or copied, each change, each read of your documents, and each proof that was refused. It names an ID and never its number, is sealed with the Vault and kept for ninety days, and is not the app’s log. Show… beside Keep an activity list, in Settings ▸ Vault ▸ Lock, shows it after Touch ID and clears it, leaving one line that says it was cleared; turning that switch off stops keeping it."),
                    .tip("Nothing in the Vault is sent to Claude or written to the log, and search never looks at the IDs themselves. They are kept in one encrypted file whose key stays on this Mac behind Touch ID, so the file alone cannot be read anywhere else. The documents in the folders it reads are still your files: Ask Claude sees them as it sees any folder, unless you hide that folder from Claude, though Ask Claude’s lines in the log mask every number in their names."),
                ],
                related: ["people", "ask-claude-privacy"]
            )),
            Topic(id: "sync-preferences", title: "Copying and comparing preferences", systemImage: "slider.horizontal.3", article: Article(
                intro: "Control how SyncCloud decides and confirms. Each setting applies to the very next operation.",
                blocks: [
                    .bullets([
                        "Settings ▸ General, under Copying and moving, covers every copy, move and sync: what to do when a file already exists — ask, keep both, replace, or skip — and whether to confirm before copying or moving and before deleting.",
                        "Settings ▸ Compare sets how strict a match has to be on its Differences page — the date tolerance and checksum verification — and keeps what you ignored on its Ignored page.",
                    ]),
                ],
                related: ["scan", "staying-safe"]
            )),
            Topic(id: "appearance", title: "Appearance", systemImage: "paintbrush", article: Article(
                intro: "Tune how SyncCloud looks — theme, accent, translucency, and the shape of its surfaces.",
                blocks: [
                    .bullets([
                        "Theme — System follows macOS (including its light/dark schedule); Light and Dark pin SyncCloud regardless of the system setting.",
                        "Accent color — the hue everything is tinted with — and Tint, how strongly the window carries it. Subtle keeps a faint tint rather than removing it; for none at all, pick the None accent.",
                        "Glass effect — Clear, Frosted, or Solid surfaces. In Clear and Frosted, the marker on whatever you’ve chosen is a piece of glass that glides to each new choice, and toolbar buttons sit on glass, as in Finder; Solid keeps filled markers.",
                        "Content surface — Unified or Cards panes.",
                        "Settings ▸ Browse holds how every pane lists files — hidden files, sort order, column widths, rescanning when files change — and the Browse window’s switches. Settings ▸ Edit holds the editor’s text, Markdown and PDF reading switches, the same ones its menus have.",
                        "Floating panels — Settings, Help, Setup, Go to, the folder picker and Compare’s overlays — sit on the window’s own tinted ground in Dark Mode at Frosted and Clear. Ask Claude’s column takes the accent too, and None keeps it gray. At Clear, the window behind an overlay dims less, and the card over it lets more show through.",
                    ]),
                    .tip("Text size and row spacing are on the Text & Spacing page beside Look, in Settings ▸ Appearance."),
                ],
                related: ["readability", "providers"]
            )),
            Topic(id: "readability", title: "Text size and row spacing", systemImage: "textformat.size", article: Article(
                intro: "The Text & Spacing page of Settings ▸ Appearance answers one question — how much do you want on screen? Text size and row spacing sit together, with a row of presets over them and a live preview under them.",
                blocks: [
                    .bullets([
                        "The presets are one click for both settings at once: every step to the right shows less and reads bigger. Default is 100% text with comfortable rows.",
                        "Text size runs from 90% to 135%, in steps of 5, with Small, Default, Large and Largest named under the slider’s ticks.",
                        "The boost is spent where it’s needed — the 9 to 11pt captions and secondary rows grow noticeably, while headings barely move. It’s a readability setting, not a uniform zoom.",
                        "Row spacing is Comfortable or Compact. Comfortable keeps the standard row height and shows each file’s size and date in Tree view — Columns shows names alone, as Finder’s column view does; Compact fits more rows and hides that line to do it.",
                        "The preview under the controls draws real file rows at the pair you’ve chosen — the one thing on screen that shows what Compact actually costs.",
                    ]),
                    .tip("The presets are a shortcut over the two controls, never a replacement for them. Large text with compact rows is a perfectly good combination; choose it below and the preset row simply shows nothing selected."),
                ],
                related: ["appearance", "keyboard-shortcuts"]
            )),
            Topic(id: "intelligence", title: "Suggestions and AI", systemImage: "sparkles", article: Article(
                intro: "Organize’s suggestions come from more than one place, and the Suggestions page of Settings ▸ Organize is where you choose which of them run. Everything that costs money is off until you save a key and click Refine — or, for Ask Claude, send it a question — and nothing leaves this Mac unless you say so.",
                blocks: [
                    .bullets([
                        "Names and layout, always — matching a file against what your folders are called and what its own metadata says. No model involved.",
                        "On-device AI (Apple Intelligence) — free, private, and the first pass. Where it isn’t available, Organize falls back to names and metadata.",
                        "Reading file contents on-device — more to go on for a file whose name says nothing. What gets opened, how much of it is read and what is kept afterwards are all in Reading your documents; none of it leaves this Mac.",
                        "Refine with Claude — the opt-in second pass. Once a scan has results, a Refine button re-asks Claude about them, billed to an API key you supply and kept in the macOS Keychain.",
                        "“Try Another Folder” on a single suggestion is the second route that can spend, asking the better model again about that one file. It has no confirmation of its own, on purpose — a dialog on every card would cost more attention than it saves — so it is the one paid click you make without being asked twice.",
                        "“Refine Names with Claude”, inside a Restructure plan, is the third — and the only one not about a file. It asks what a family’s folders should be called, sending their paths and the candidate names, plus up to five file names per folder if you turn that on, and never a file’s contents. What comes back edits your mapping, so nothing from it reaches your folders except through the operations you review.",
                    ]),
                    .paragraph("Ask Claude, ⌘J or the Ask Claude button in the toolbar, is separate from these and uses the same key. Settings ▸ Ask Claude holds its model and answer style, its privacy — the Hidden from Claude list and the folders shared without asking — and the key with its monthly limit, $25 to start. Refine, Try Another and Refine Names use that model and count against that limit too. The Ask Claude pages of this book say what it sees, what it can change and what it costs."),
                    .paragraph("The cloud pass never runs on its own. You press Refine, and a plan appears in the Ask Claude chat: what goes to Claude, what waits for your tick, what is left out, the model and what it costs. Nothing is sent until you click Send on that plan; typing or saying “go ahead” does not. All three answer to Ask Claude’s one monthly limit, together with the chat. Reaching it stands the paid work down and leaves the suggestions as they were; nothing on this Mac answers in Claude’s place."),
                    .paragraph("While a Refine runs, its card in the chat and Organize’s button both offer Stop. Stopping, or a request that fails partway, keeps the answers that had already arrived and leaves the other suggestions as they were. Nothing on this Mac answers in Claude’s place, and the message says whether the request may have been billed."),
                    .paragraph("None of the three sends anything on the Hidden from Claude list. Refine leaves a hidden file out and says how many it left; a hidden folder is never offered to Claude as a home; Try Another Folder doesn’t ask Claude about a hidden file; and Refine Names with Claude doesn’t run on a plan that names a hidden folder."),
                    .tip("A file that hasn’t been edited, renamed, or moved keeps the suggestion it already had, so scanning the same folder again doesn’t ask the model — or pay for it — a second time."),
                ],
                related: ["file-loose-items", "automation-rules", "staying-safe", "on-device-reading", "ask-claude"]
            )),
            Topic(id: "command-palette", title: "Go to anything (⌘K)", systemImage: "magnifyingglass", article: Article(
                intro: "⌘K grows the Go to pill at the right of the toolbar into a field, with its results hanging underneath — so the tree you are navigating stays on screen while you type the name of the folder you want. It reaches anywhere the app can go, including places that aren’t on screen at all, and Go ▸ Go to… is the same field, first in that menu because it’s the only item there that can reach a destination you’re not already near.",
                blocks: [
                    .bullets([
                        "Places — the four workspaces, and each of Organize’s seven sections.",
                        "People — everything belonging to someone on your list.",
                        "Folders — anywhere SyncCloud has surveyed, plus recent folders and your Favorites. Type a path and it will take you there.",
                        "Sources — point the pane at another cloud account or folder.",
                        "Actions — Rescan, New Folder…, Choose Folder…, Check This Folder’s Shape, Find in Pane…, Settings…, Keyboard Shortcuts, Activity Log.",
                        "Settings — one row per tab, titled “Settings ▸ Appearance”, and matched on the words of the controls on that page rather than on the tab’s own name: “glass”, “accent” and “log level” each find the page that carries them. These appear once you type. The empty field answers with where you have been and where you can go, and “Settings…” in Actions is the honest reply there — somebody who has typed nothing has not named a tab.",
                    ]),
                    .paragraph("It answers to your words rather than the menu’s: “keys” finds Keyboard Shortcuts, “preferences” finds Settings…, “search” finds Find in Pane…, and “refresh” finds Rescan — not one of which is the item’s own name."),
                    .bullets([
                        "Your recent folders are kept between launches, so the first ⌘K of the day opens on the folder you were in yesterday rather than on nothing.",
                        "A typed path inside another of your sources is delivered rather than refused: the row reads “Open in Dropbox”, and ↩ points the pane at that source and lands it on the folder. Only that pane moves, and the one beside it in Compare stays where it is.",
                        "A path it can’t deliver says which of three things is in the way rather than doing nothing: “Not in any source”, “Backup SSD is not mounted”, or “No folder at that path”. Only the last is a claim that nothing is there.",
                        "Folders on a drive that isn’t awake are still listed, marked “Not available” — an empty ⌘K would otherwise read as “you have no recents”. The highlight skips past them and ↩ won’t run one.",
                        "⌘K with the field already open selects what you typed, the way it does in every Mac search field, so the next keystroke replaces it rather than closing the field.",
                    ]),
                    .tip("Everything here already exists as a menu item or an on-screen control — Go to is a second way to reach them, never the only way. A row it can’t act on says so rather than doing nothing."),
                ],
                related: ["keyboard-shortcuts", "browse-workspace", "organize-workspace"]
            )),
            Topic(id: "keyboard-shortcuts", title: "Keyboard shortcuts", systemImage: "keyboard", article: Article(
                intro: "SyncCloud is fully keyboard-drivable, and it will show you its own shortcuts — hold ⌥ and they appear on the buttons.",
                blocks: [
                    .bullets([
                        "Hold ⌥ on its own for a moment and every control with a shortcut grows a key badge; let go and they vanish. Press any key, click, or add a second modifier and the badges stay away — so ⌥-click and ⌥-typed characters work exactly as before.",
                        "Because ⌥ is held, the shortcut itself won’t fire while the badges are up: look, release, then press.",
                        "The full reference is a window of its own: Window ▸ Keyboard Shortcuts (⌘/), or ask for it by name in ⌘K.",
                        "⌘1 – ⌘4 switch workspaces; ⌘→ / ⌘← copy the selected differences, and ⇧ makes it a move.",
                        "Space opens Quick Look; ⌥-click a breadcrumb navigates both panes at once.",
                        "⌘J opens and closes Ask Claude, and ⌥Space, while its panel has the keyboard, starts a spoken question and sends it.",
                        "⌘X, ⌘C and ⌘V are the file clipboard, and they reach Finder; ⌘A selects everything in the focused pane’s current folder; ↩ renames the selected row.",
                        "⌘+ and ⌘− make the whole app’s text bigger or smaller, and ⌘0 puts it back to the default — the same steps as the Text size slider in Settings ▸ Appearance, never a size it cannot reach. While a PDF’s pages in Edit have the keyboard, the same keys zoom the PDF instead: View ▸ Text Size reads Zoom then, with Zoom In, Zoom Out and Actual Size, and clicking into the file pane or the sidebar puts them back to the text size. In Edit’s text, ⌘B, ⌘I, ⇧⌘X, ⇧⌘K and ⇧⌘L are the Markup verbs and ⌃⌘1, ⌃⌘2 and ⌃⌘3 pick Source, Preview or Split; ⌃⌘E is Expand.",
                    ]),
                    .paragraph("The menu bar carries the rest, a menu per place. File holds New Text File…, Open Recent — the files Edit opened last — and New Folder…, the tab items, the verbs that act on the selected row — Download among them, for a file whose content is still in the cloud, and Download All for a cloud folder or several items — then Move Selection to Trash…, then Close Document and Save, and Export as PDF…, Print…, PDF Tools, Fill & Sign, Fill & Sign Tool, Save Filled Copy and Save as PDF at the end — File ▸ PDF Tools holds the same items as the Tools menu above a PDF open in Edit, and anywhere else the PDF Tools of the PDFs selected in the focused pane, as their right-click menu has them; Fill & Sign and Save Filled Copy are the PDF’s Fill & Sign button and the Save Filled Copy button in its save pill, and Fill & Sign Tool between them holds the palette’s tools. Save as PDF saves the selected files as PDFs beside them, as their right-click menu does. Its Ignore in Comparison is grayed out in Browse, because ignoring is a statement about a comparison and Browse has none. Edit holds the file clipboard — Cut, Copy, Paste and Select All — with Find… under them, which searches the open document when the caret is in one and the focused pane otherwise. Go holds ⌘K and the per-pane Back and Forward. Compare holds the four transfers plus Review and Verify. Organize holds its seven sections, the verbs that aim them at the selected folder, and Undo This Reorganization…, which is the only item there that needs no selection. Text and Markup are Edit’s two menus, grayed until Edit is showing a document — all but Text ▸ Expand, which stays live on the empty page while it is on: Text holds the Source, Preview and Split modes, Expand and Edit in Preview (Experimental), Find Next, Find Previous, Use Selection for Find and Go to Line… — for a PDF, its fit, zoom and Go to Page… instead — the Wrap Lines, Readable Line Length, Paper Background, Typewriter Scrolling, Check Spelling While Typing and Continue Lists switches, and Autosave This File; Markup holds the same verbs as the text’s right-click menu, in the same order. View holds the four workspaces and the show/hide switches — View ▸ Hidden Files, View ▸ Info Inspector, View ▸ Ask Claude, View ▸ Status Bar and View ▸ Format Bar among them, the last two Browse’s own and Edit’s own and grayed out elsewhere — then View ▸ Filter by Type, the focused pane’s type filter, and View ▸ Text Size, whose Bigger, Smaller and Default Size step the app’s type on the same stops as the Text size slider in Settings ▸ Appearance."),
                ],
                related: ["command-palette", "copy-move", "clipboard"]
            )),
        ]),
        Section(title: "Help and safety", topics: [
            Topic(id: "staying-safe", title: "Staying safe", systemImage: "checkmark.shield", article: Article(
                intro: "SyncCloud is built so a wrong click can’t quietly cost you data. Several guards stand between you and any irreversible change.",
                blocks: [
                    .bullets([
                        "Confirmations before transfers, overwrites, and deletes — each tunable in Settings.",
                        "Removed files go to the Trash wherever the volume has one, and the last copy is always kept.",
                        "Some volumes have no Trash — a network share, most often — and there is nowhere to put a file on the way out. SyncCloud says so and asks before removing anything there, naming the files it is about to destroy rather than counting them. That removal is permanent, and no undo is offered for it.",
                        "⌘Z undoes an operation, and refuses to overwrite something that changed underneath it. It cannot reach the permanent removal above, and it does not outlive the session — for a reorganization, that is what the reversal on disk is for.",
                        "Quitting mid-operation warns you first, so a sync is never left half-done.",
                        "Organize proposes and never acts on its own. Every section shows what it would do and waits; nothing moves, renames or goes to the Trash without your confirmation.",
                        "Restructure’s plan is the longest reach any of them has, so it carries the most guards: every operation is listed with its reason before you agree to it, re-checked against the disk at the moment it runs, counted afterwards by a second piece of code, and reversible from a record written to disk before the first folder moves.",
                        "Restructure deletes no files, at any stage. It renames, moves and merges folders; the only removal it offers is empty folders, ticked one at a time, to the Trash.",
                        "Ask Claude proposes and never acts on your files by itself. Its moves, renames, new folders and moves to the Trash wait on a card for Apply, and one Undo takes the card back. Its PDF cards write a new file only when you click, and leave the original as it was.",
                        "One-way sync deletes nothing in Dropbox outright: what it removes or replaces goes to a SyncCloud Removed folder there.",
                        "In Settings, controls that remove something ask first: removing a folder source, Clear All for ignored items and for allowed names, clearing saved suggestions, choosing All columns while columns are sized on their own, Remove on the Hidden from Claude list, which shows that folder or file to Claude again, deleting past chats, and Clear Notes… for Notes for Claude. Cancel is the default, and Escape presses it.",
                        "Reset All Settings keeps what you made — Rules, signatures, Favorites, pins and your choices while organizing — the folders hidden from Claude, Notes for Claude, your past chats with Claude and how long they’re kept, and Claude’s spending limits and record. Your files aren’t affected.",
                    ]),
                ],
                related: ["undo-redo", "activity-log", "intelligence", "restructure-apply",
                          "on-device-reading", "ask-claude-privacy", "cloud-app-status"]
            )),
            Topic(id: "cloud-app-status", title: "When a cloud app isn’t syncing", systemImage: "exclamationmark.icloud", article: Article(
                intro: "With Dropbox, OneDrive or Google Drive quit, its folder still lists — here and in Finder — but nothing from your other devices arrives. SyncCloud says so, so a folder that looks complete isn’t taken for one that is.",
                blocks: [
                    .bullets([
                        "One amber line runs along the top of the file list — “Dropbox isn’t running · files may be out of date” — with Open Dropbox at its end.",
                        "An amber dot marks the source in the source menu, the sidebar and Settings ▸ Sources, and the top of the Activity window’s Events tab has a row for it, with Dismiss.",
                        "It also covers a cloud folder that doesn’t answer, iCloud signed out or iCloud Drive turned off, and a file SyncCloud changed that still hasn’t uploaded after 30 minutes. A hidden folder that never answers, such as OneDrive’s Trash, doesn’t count.",
                        "Picking a source checks it at once. A warning that appears on its own waits until the app has been missing five minutes, and sources turned off in Settings get none.",
                    ]),
                    .tip("A pane that reaches a cloud account through a link in your home folder, such as ~/OneDrive, shows no line."),
                ],
                related: ["choose-folders", "one-way-sync", "activity-log", "providers"]
            )),
            Topic(id: "activity-log", title: "Activity, the log and troubleshooting", systemImage: "clock.arrow.circlepath", article: Article(
                intro: "Every scan and file operation is logged. If something looks off, Activity is where to look — and its log is what to send if you need help.",
                blocks: [
                    .paragraph("Activity is one window with two tabs. Events lists, at its top, what is running, each with its own Stop, and what is waiting on you. Under that is everything SyncCloud did, newest first and by day. A sync run is one row, led by the message it showed with its buttons — Reveal in Browse, Open in Edit — and it opens to the files it changed. A message with no run, each one-way sync, and the settings changed from Ask Claude’s chat are rows beside the runs. All of it stays after you quit: runs, syncs, settings changes and messages, except a message that only said something couldn’t start yet, such as “Wait for the current operation to finish”, or that a download was still under way. Messages are kept for 90 days, the newest 500, and one from an earlier session has no Undo. Log is the live event stream."),
                    .bullets([
                        "Open it from Window ▸ Activity, the Activity button in the toolbar, or ⌘L. It opens on the tab you used last since SyncCloud started.",
                        "Click the progress capsule in the middle of the toolbar for a quick look at what is running and the latest messages. Open as Window at its foot opens the window, and a message’s Show in Events opens its run’s row there.",
                        "A long run that ends after you moved to another workspace — a merge started in Organize finishing while you are in Browse — says so in the capsule for five seconds, with its Undo or Reveal, rather than in a pane you are not looking at. If another run is still going, the capsule’s count says so, and the run comes back after.",
                        "A PDF tool run on several files from a pane asks its question in a sheet and then goes on in the capsule, with Stop, so the window stays usable. A PDF run waiting for other PDF work shows a clock.",
                        "Reading documents, a duplicate scan and a reorganization being applied are listed at the top of Events too, with Show, which goes to their card — their Pause and Stop stay there. They never bring up the capsule.",
                        "The top of Events also holds what is waiting on you rather than running: a one-way sync’s questions and stops, and a cloud app that isn’t syncing, with Dismiss.",
                        "With “Notify when operations finish in the background” on in General, a notification names the run that ended; click it to open Activity on that message.",
                        "A red dot on the Activity button means a problem arrived that you may not have seen: while you were away from SyncCloud, or shown in the capsule while you worked elsewhere. Activity opens on Events while it is there, and opening Activity clears it.",
                        "A run you stopped is listed in gray, saying what it kept — it is not a problem, so it leaves no red dot.",
                        "A message’s Undo works while its step is the newest one. After something newer, it says what to undo first; ⌘Z in the main window steps back through them.",
                        "The newest run of this session has Undo… on its row while nothing newer is on top of the undo stack. It lists what it will put back, then reverses the whole run in one step.",
                        "A run’s records button opens its files in place. A path or action filter opens every run with a match and lists only the matching files, as “3 of 24 records”. Show in Log narrows the log to the minutes around the message, reading earlier sessions’ log for a message from one, and Show All puts the whole log back. The log keeps only its newest few megabytes, so an older message’s minutes may be gone from it.",
                        "In Log, filter by severity and copy lines straight from the window.",
                        "Copy Log for Sharing, in Log’s bar and in the Advanced settings, copies the whole log with email addresses, your home folder and the names in your People lists masked. The log file itself keeps everything.",
                        "The full log is written to sync-cloud.log — Help ▸ Reveal Log File in Finder opens it.",
                        "The log keeps Info and above: every operation, what it did, and anything that went wrong. For per-click detail, set Log level to Debug in the Advanced settings; the “launched” line that opens each session says which level it kept.",
                    ]),
                    .tip("Copy Log for Sharing, pasted into a bug report, is the fastest way to get a problem understood."),
                ],
                related: ["sync-history", "staying-safe", "about"]
            )),
            Topic(id: "sync-history", title: "Sync History", systemImage: "clock.arrow.circlepath", article: Article(
                intro: "Copies, moves, deletes and date matches are recorded in a durable history that survives quitting — filterable, exportable, and reversible a whole run at a time.",
                blocks: [
                    .paragraph("Unlike the live log, which forgets when you quit, Sync History is written to disk as a structured record of each operation — its time, action, direction, the paths involved, and the size."),
                    .bullets([
                        "It is in Activity’s Events tab, where each run is one row that opens to its records.",
                        "Filter by action, date range, or path, and search across everything recorded.",
                        "Export the current view to CSV or JSON for a spreadsheet or your own tooling.",
                        "Undo… on the newest run shows what it did, then reverses it in one step: a copy is removed, and the file it replaced comes back from the Trash; a moved file goes back where it came from; a file whose date was matched gets its own date back. A file that changed since is left as it is, and the banner says so.",
                        "An item moved to the Trash is listed as Move to Trash, and Undo… puts it back. Delete is kept for an item deleted outright, on a disk with no Trash, which has no way back. Undo… takes back only a whole run: if one item in it was deleted outright, or the Mac did not say where in the Trash one went, it leaves that run alone. ⌘Z still puts back the items it knows the place of, and an item the Mac did not place is in the Trash for Finder to put back.",
                        "A Restructure landing is the one thing that does not appear here. It moves files, but it keeps its own reversal — the one behind “Undo This Reorganization…” — and writes a single summary line to Activity’s log.",
                    ]),
                    .tip("Undoing a run reuses the same safe reversal as ⌘Z — files come back from where they went, and you can redo afterward."),
                ],
                related: ["undo-redo", "activity-log", "staying-safe", "restructure-apply"]
            )),
            Topic(id: "about", title: "About SyncCloud", systemImage: "info.circle", article: Article(
                intro: "SyncCloud compares and organizes your cloud folders — a macOS app, plus a matching synccloud command-line tool for scripted workflows.",
                blocks: [
                    .bullets([
                        "SyncCloud ▸ About SyncCloud gives the version and the build number; the foot of the Settings rail carries the version on its own.",
                        "The CLI mirrors the app’s scan and sync for the terminal.",
                        "It also reports structure: synccloud restructure prints what Restructure would find in the surveyed tree, as a summary or as JSON for your own tooling. It is report-only by design — there is no flag that applies a plan, because every guard around Apply is about a person reading the operations first.",
                        minimumSystemRequirement,
                    ]),
                ],
                related: ["what-is-synccloud", "activity-log", "restructure-shapes"]
            )),
        ]),
    ]

    // MARK: Lookups

    /// Every topic across all sections, in sidebar order.
    static var allTopics: [Topic] { sections.flatMap(\.topics) }

    /// The topic with the given id, or nil.
    static func topic(id: String) -> Topic? { allTopics.first { $0.id == id } }

    /// The page ⌘? opens at: the workspace's own, since a reader pressing ⌘? in Compare wants
    /// Compare (Help ▸ Set Up SyncCloud… is the way to setup). A pointer to a named page
    /// (Settings' "Reading your documents", say) opens that page instead. Edit with a PDF open
    /// opens at the PDF's page.
    static func topicID(for workspace: Workspace, pdfIsOpen: Bool = false) -> String {
        switch workspace {
        case .browse: return "browse-workspace"
        case .compare: return "scan"
        case .filing: return "organize-workspace"
        case .editor: return pdfIsOpen ? "pdf-workspace" : "editor-workspace"
        }
    }

    /// The section title that owns a topic — the eyebrow above an article's heading.
    static func sectionTitle(forTopicID id: String) -> String? {
        sections.first { $0.topics.contains { $0.id == id } }?.title
    }

    /// Sections filtered to topics matching `query` (case-insensitive over title, intro and body).
    /// An empty or whitespace query returns everything; sections with no match drop out.
    static func filteredSections(matching query: String) -> [Section] {
        let needle = searchFolded(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return sections }
        return sections.compactMap { section in
            let hits = section.topics.filter { $0.matches(needle) }
            return hits.isEmpty ? nil : Section(title: section.title, topics: hits)
        }
    }
}

extension HelpBook {
    /// Text as search compares it: lowercased, with ’ and ‘ read as '. Help writes "doesn’t" and a
    /// keyboard types "doesn't", and both must match.
    static func searchFolded(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
    }
}

extension HelpBook.Topic {
    /// Whether this topic matches a needle already folded by ``HelpBook/searchFolded(_:)``.
    func matches(_ needle: String) -> Bool {
        if HelpBook.searchFolded(title).contains(needle) { return true }
        if HelpBook.searchFolded(article.intro).contains(needle) { return true }
        return article.blocks.contains { HelpBook.searchFolded($0.searchableText).contains(needle) }
    }
}

extension HelpBook.Mood {
    /// The concrete color for a legend icon, in the differences list's vocabulary
    /// (copyRight/copyLeft are the blue and purple direction tints, warning a mismatch, caution the
    /// yellow name-conflict badge). `.accent` is the user's hue, handed in by the article.
    func color(accent: Color) -> Color {
        switch self {
        case .accent: return accent
        case .warning: return SemanticColor.warning
        case .danger: return SemanticColor.error
        case .success: return SemanticColor.success
        case .neutral: return .secondary
        // The exact colors `DifferenceGlyph` paints (mirrored, since it is internal to
        // FileExplorer): nameConflict caution-yellow, → blue, ← purple. The legend must describe
        // what the list renders.
        case .caution: return SemanticColor.caution
        case .copyRight: return .blue
        case .copyLeft: return .purple
        }
    }
}

// MARK: - Resizing

/// The Help card's eight grips: a forward to ``ResizableCardGrip`` in `Design`, which Compare
/// Copies shares, so there is one direction table. The card stays centred, so a drag moves the
/// opposite edge too; see ``HelpCardSize/resized(from:by:grip:within:)``. The name stays because
/// the tests use it.
typealias HelpCardGrip = ResizableCardGrip

/// The Help card's size: its bounds, and the one rule that resolves a drag into a new one. Pure,
/// because `HelpView` can't be built in a test; the call site is pinned separately so the rule
/// can't become one nobody calls.
enum HelpCardSize {

    /// What the card opens at on a machine that has never resized it.
    static let initial = CGSize(width: 760, height: 520)

    /// The floor. The sidebar is a fixed 220pt, so the width floor is really the article column's:
    /// 560 leaves it 339pt, which still sets a bullet's second line without hyphenating.
    static let minimum = CGSize(width: 560, height: 400)

    /// The topic rail's width. Fixed, not growing with the card, so a title too long for it is too
    /// long at every card size; `everyTopicTitleFitsTheRail` measures against this.
    static let sidebarWidth: CGFloat = 220

    /// The width a topic's title has to set in, derived from the row: the rail, less the row's 6pt
    /// outer and 8pt inner inset a side, the 18pt glyph, and the 9pt between glyph and text. A
    /// title wider than this wraps (truncating would silently lose its tail);
    /// `HelpRailFitTests` holds every title to two lines at this width.
    static let sidebarTitleWidth: CGFloat = sidebarWidth - 2 * 6 - 2 * 8 - 18 - 9

    /// The defaults keys. Two, not one archived `CGSize`, so a width survives a height's decoding
    /// failure; and `@AppStorage` reads `Double` natively.
    static let widthDefaultsKey = "helpCardWidth"
    static let heightDefaultsKey = "helpCardHeight"

    /// The new size for a drag of `translation` that started with the card at `start`. The
    /// translation is doubled because the card is centred: half of any growth goes to each side,
    /// so moving an edge 10pt takes 20pt of growth, or the edge would lag the pointer.
    static func resized(from start: CGSize, by translation: CGSize,
                        grip: HelpCardGrip, within available: CGSize) -> CGSize {
        ResizableCardSize.resized(from: start, by: translation, grip: grip,
                                  minimum: minimum, within: available)
    }

    /// A size held to the floor and to what the window can show. The `max(minimum, available)`
    /// matters: `GeometryReader` reports `.zero` on its first pass, and clamping to that would
    /// collapse the card. An overflowing card is legible; a 0×0 one is gone.
    static func clamped(_ size: CGSize, within available: CGSize) -> CGSize {
        ResizableCardSize.clamped(size, minimum: minimum, within: available)
    }
}

// MARK: - Overlay

/// The in-window Help overlay (⌘? / Help ▸ SyncCloud Help): a dimmed backdrop behind a centered
/// card, like the Settings and Welcome overlays. Click outside, Esc or the ✕ dismiss. Inside the
/// main window, not a separate scene, so it floats over the content even in full screen.
struct HelpOverlay: View {
    let glassHue: LiquidGlassHue
    let glassLevel: GlassLevel
    let surfaceTint: Double
    /// The topic to open on, when something pointed here rather than opening Help cold.
    var openAt: String?
    let onClose: () -> Void

    var body: some View {
        // The card can be dragged bigger, so it needs to know where "bigger" runs out. Read here,
        // where this view fills the window, not inside the card, whose size is what is changing.
        GeometryReader { proxy in
            ZStack {
                OverlayScrim(level: glassLevel)
                    .ignoresSafeArea()
                    .onTapGesture(perform: onClose)

                card(available: proxy.size)
                    // Absorb clicks on the card so they don't fall through to the dismiss backdrop.
                    .contentShape(Rectangle())
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .transition(.opacity)
    }

    /// The card, decorated like the Settings and Welcome cards: the accent tint, then the glass
    /// material at the level's face value via `groundedGlassCard`, whose ground keeps Clear and
    /// Frosted distinct over live content.
    @ViewBuilder
    private func card(available: CGSize) -> some View {
        HelpView(available: available, openAt: openAt, onClose: onClose)
            // Help's own controls take the window's hue, not the Mac's accent.
            .nativeControlAccent(glassHue)
            .contentSurface(hue: glassHue, tint: surfaceTint)
            // No hairline overlay here: `groundedGlassCard` draws it for both schemes, and a second
            // would double the dark specular edge.
            .groundedGlassCard(level: glassLevel)
            .overlayPanelShadow()
    }
}

/// The Help card's content: a searchable topic sidebar on the left and the selected article on
/// the right. Resizable from any edge or corner, held between ``HelpCardSize/minimum`` and what
/// the window can show, and remembered, since the longest articles scroll well past the default.
struct HelpView: View {
    /// What the window can show, the ceiling a drag is clamped to. Passed in, not measured here,
    /// because this view is what is being measured.
    let available: CGSize
    let onClose: () -> Void

    @State private var selectedTopicID: String
    /// The part of the topic list on screen, for the selection lens.
    @State private var visibleTopics = SelectionLensVisibleRegion()
    /// Help wears the hue the user picked, like the card it sits on (`HelpOverlay` tints that); the
    /// row pairs a deepened fill with white.
    @AppStorage(LiquidGlass.hueKey) private var glassHueRaw: String = LiquidGlassHue.blue.rawValue
    private var glassHue: LiquidGlassHue { LiquidGlassHue(rawValue: glassHueRaw) ?? .blue }
    /// The open topic's fill: the hue, deepened. Named once, because the selection lens wears it too.
    private var topicFill: Color { glassHue.accentFillColor }
    /// The topic list's selection lens; see `SelectionLens`.
    static let topicLensChannel = SelectionLensChannel("help.topics")
    @State private var query: String = ""

    /// The remembered size. Two `Double`s, not an archived `CGSize`; see
    /// ``HelpCardSize/widthDefaultsKey``.
    @AppStorage(HelpCardSize.widthDefaultsKey) private var storedWidth: Double
        = HelpCardSize.initial.width
    @AppStorage(HelpCardSize.heightDefaultsKey) private var storedHeight: Double
        = HelpCardSize.initial.height

    /// The size for the drag in progress, or nil when none is. Kept apart from the stored pair so
    /// an abandoned drag writes nothing, and the defaults are written once per drag, not per frame.
    @State private var dragging: CGSize?

    init(available: CGSize, openAt topic: String? = nil, onClose: @escaping () -> Void) {
        self.available = available
        self.onClose = onClose
        // An opening topic, so a surface can point at its own page. An id that doesn't resolve
        // opens the front, as no id does: a broken pointer must not be a blank card.
        let opening = topic.flatMap { id in
            HelpBook.sections.contains { $0.topics.contains { $0.id == id } } ? id : nil
        }
        _selectedTopicID = State(
            initialValue: opening ?? HelpBook.sections.first?.topics.first?.id ?? "")
    }

    private var results: [HelpBook.Section] { HelpBook.filteredSections(matching: query) }

    /// The size to draw at: the live drag if there is one, otherwise what was remembered, clamped
    /// either way since the window may have shrunk or the stored pair come from a larger display.
    private var size: CGSize { dragging ?? baseSize }

    /// The size with no drag in progress: what is remembered, held to what the window can show.
    ///
    /// This is also every drag's base, so no drag start is captured. `DragGesture.translation` is
    /// cumulative, and the stored pair doesn't change until `commitDrag` writes it on release.
    /// A captured start would survive a gesture that ends without `onEnded`, and the next drag
    /// would jump by the previous one's delta.
    private var baseSize: CGSize {
        HelpCardSize.clamped(CGSize(width: storedWidth, height: storedHeight), within: available)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                sidebar
                    .frame(width: HelpCardSize.sidebarWidth)
                Divider()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay { resizeHandles }
    }

    // MARK: Resize handles

    /// The eight grips, laid over the card's own edges and corners. Corners come after edges, so
    /// they sit on top where an edge strip runs under them.
    ///
    /// The 8pt strips and 16pt corners are clearances. The grips sit over the content, so what
    /// they cover can't be clicked: the close button is inset 16pt by 12pt, so the strips stop short
    /// of it and the corner ends where it begins, and the search field is inset 10pt, 2 clear of the
    /// leading strip. Re-measure both before thickening a grip.
    private var resizeHandles: some View {
        ZStack {
            edgeGrip(.top)
            edgeGrip(.bottom)
            edgeGrip(.leading)
            edgeGrip(.trailing)
            cornerGrip(.topLeading)
            cornerGrip(.topTrailing)
            cornerGrip(.bottomLeading)
            cornerGrip(.bottomTrailing)
        }
    }

    /// One side, using the window's own seam component, so the fixed-coordinate-space rule every
    /// other resize here follows isn't re-derived.
    private func edgeGrip(_ grip: HelpCardGrip) -> some View {
        ResizeHandle(
            axis: grip.vertical == 0 ? .horizontal : .vertical,
            thickness: 8,
            // **Never** `.local`: the strip moves as the card grows, so in its own space the gesture
            // feeds back on itself and the drag stutters. `ResizeHandle` requires the parameter for
            // this reason.
            coordinateSpace: .global,
            onDrag: { apply($0.translation, grip: grip) },
            onCommit: commitDrag
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: grip.alignment)
    }

    /// One corner. `ResizeHandle` is single-axis by construction (a strip, a column-or-row
    /// pointer), so the diagonal grips are their own small view rather than a third axis on a
    /// component four pane seams depend on.
    private func cornerGrip(_ grip: HelpCardGrip) -> some View {
        Color.clear
            .frame(width: 16, height: 16)
            .contentShape(Rectangle())
            .pointerStyle(.frameResize(position: grip.pointer))
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { apply($0.translation, grip: grip) }
                    .onEnded { _ in commitDrag() }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: grip.alignment)
    }

    /// Resolve a drag into a live size, always from ``baseSize``; see there for why no starting
    /// size is captured.
    private func apply(_ translation: CGSize, grip: HelpCardGrip) {
        dragging = HelpCardSize.resized(from: baseSize, by: translation,
                                        grip: grip, within: available)
    }

    /// Write the dragged size once, on release.
    private func commitDrag() {
        if let dragging {
            storedWidth = dragging.width
            storedHeight = dragging.height
        }
        dragging = nil
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "lifepreserver")
                .foregroundStyle(.secondary)
            Text("SyncCloud Help")
                .scaledFont(.headline)
            Spacer()
            CloseButton(action: onClose)
                .keyboardShortcut(.cancelAction)
                .shortcutKeycap("esc")
                .help(ShortcutHint.tooltip("Close Help", "esc"))
                .accessibilityLabel("Close Help")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if results.isEmpty {
                        EmptyStateView(
                            icon: "magnifyingglass",
                            title: "No topics found",
                            layout: .compact
                        )
                        .padding(.top, 8)
                    }
                    ForEach(results, id: \.title) { section in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(section.title)
                                .scaledFont(.caption2.weight(.semibold))
                                .textCase(.uppercase)
                                .kerning(0.4)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 12)
                                .padding(.bottom, 2)
                            ForEach(section.topics, id: \.id) { topic in
                                topicRow(topic)
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
                // Frosted and Clear: the open topic's fill as one glass lens that glides between
                // rows. On the scroll view's content, so `visibleTopics` is in the lens's own
                // coordinates; a move to a topic off screen (a link, a search) switches instantly.
                .selectionLensHost(Self.topicLensChannel, selected: selectedTopicID,
                                   style: .fill(.roundedRect(Radius.chip), color: topicFill),
                                   visibleRegion: visibleTopics)
            }
            // Into the region, not `@State`: a state write would re-render Help every scroll frame.
            .selectionLensTracksVisibleRegion(visibleTopics)
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .scaledFont(.callout)
            TextField("Search Help", text: $query)
                .textFieldStyle(.plain)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .hoverInk(rest: .tertiary)
                }
                .buttonStyle(.hoverAffordance(.inline))
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .searchFieldSurface()
    }

    private func topicRow(_ topic: HelpBook.Topic) -> some View {
        let isSelected = topic.id == selectedTopicID
        // White on a deepened accent fill, as a native selected row is: AppKit's
        // alternateSelectedControlTextColor pairs with a darkened accent, and white on the raw
        // accent fails contrast on light hues (white on Yellow is about 1.6:1).
        let accentFill = topicFill
        let onAccent = Color.white
        return Button {
            selectedTopicID = topic.id
        } label: {
            HStack(spacing: 9) {
                Image(systemName: topic.systemImage)
                    .frame(width: 18)
                    .selectionLensLabelInk(isSelected: isSelected, onFill: onAccent, unselected: Color.secondary)
                Text(topic.title)
                    .selectionLensLabelInk(isSelected: isSelected, onFill: onAccent, unselected: Color.primary)
                    // No line limit, like `SettingsRail.railRow`: the rail is a fixed 220pt and
                    // doesn't widen with the card, so a one-line limit would truncate a long
                    // title, worse at larger text sizes. Wrapping costs a taller row in a rail
                    // that already scrolls.
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .scaledFont(.callout)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .background {
                if isSelected {
                    SelectionLensTodayMarker {
                        RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
                            .fill(accentFill)
                    }
                }
            }
            .selectionLensStop(Self.topicLensChannel, id: topic.id)
        }
        // Selected already wears the accent fill, so it takes the ring-and-lift treatment; the
        // rest wash the same shape. Under the lens the open topic takes `.row`, with no lift or
        // shadow, since its label no longer has a fill under it (`SelectionLens`).
        .selectionLensChoiceButtonStyle(isSelected: isSelected, tint: glassHue.accentColor, unselected: .row,
                                        shape: .roundedRect(6))
        // Which topic is open is shown by ink and fill, neither of which VoiceOver hears, so mark
        // it selected, as `SettingsRail.railRow` does.
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .padding(.horizontal, 6)
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if let topic = HelpBook.topic(id: selectedTopicID) {
            ScrollView {
                HelpArticleView(
                    topic: topic,
                    sectionTitle: HelpBook.sectionTitle(forTopicID: topic.id),
                    accent: glassHue.accentColor,
                    onSelectRelated: { selectedTopicID = $0 }
                )
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            // Only reachable if a search leaves the selection off the list; keep it graceful.
            EmptyStateView(
                icon: "book",
                title: "Choose a topic from the list.",
                layout: .compact
            )
        }
    }
}

/// Renders one `HelpBook.Article`: an eyebrow, title and intro, the typed body blocks, and a row
/// of related-topic chips that jump the selection.
struct HelpArticleView: View {
    let topic: HelpBook.Topic
    let sectionTitle: String?
    /// The hue the user picked: the eyebrow, a tip's bulb and wash, an accent legend icon.
    let accent: Color
    let onSelectRelated: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                if let sectionTitle {
                    Text(sectionTitle)
                        .scaledFont(.caption2.weight(.semibold))
                        .textCase(.uppercase)
                        .kerning(0.4)
                        .foregroundStyle(accent)
                }
                Text(topic.title)
                    .scaledFont(.title2.weight(.semibold))
                Text(topic.article.intro)
                    .scaledFont(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(Array(topic.article.blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }

            if !topic.article.related.isEmpty {
                relatedChips
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: HelpBook.Block) -> some View {
        switch block {
        case .paragraph(let text):
            Text(text)
                .scaledFont(.callout)
                .fixedSize(horizontal: false, vertical: true)

        case .bullets(let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "circle.fill")
                            .scaledFont(.system(size: 4))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 5)
                        Text(item)
                            .scaledFont(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

        case .tip(let text):
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lightbulb")
                    .foregroundStyle(accent)
                Text(text)
                    .scaledFont(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.well, style: .continuous))

        case .legend(let items):
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 { Divider() }
                    HStack(spacing: 10) {
                        Image(systemName: item.systemImage)
                            .scaledFont(.system(size: 12, weight: .semibold))
                            .foregroundStyle(item.mood.color(accent: accent))
                            .frame(width: 22, height: 22)
                            .background(item.mood.color(accent: accent).opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.chip, style: .continuous))
                        HStack(spacing: 6) {
                            Text(item.title)
                                .scaledFont(.callout.weight(.medium))
                            Text("— \(item.detail)")
                                .scaledFont(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: Radius.well, style: .continuous)
                    .strokeBorder(.quaternary, lineWidth: 0.5)
            )
        }
    }

    private var relatedChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Related")
                .scaledFont(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .kerning(0.4)
                .foregroundStyle(.tertiary)
            FlexibleChips(ids: topic.article.related, onSelect: onSelectRelated)
        }
        .padding(.top, 4)
    }
}

/// The related-topic chips under an article, wrapping onto as many rows as they need. Each shows a
/// real topic's title and jumps the selection; `HelpBookTests` validates the ids.
///
/// A wrapping layout, not an `HStack`: an `HStack` squeezes rather than wraps, so a long title
/// would wrap and hyphenate inside its capsule. `FileExplorer.FlowLayout` clamps an over-wide child
/// to the row and is tested in `FlowLayoutMathTests`; named with its module so it can't be
/// confused with `Settings.FlowLayout`.
private struct FlexibleChips: View {
    let ids: [String]
    let onSelect: (String) -> Void

    var body: some View {
        FileExplorer.FlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(ids, id: \.self) { id in
                if let topic = HelpBook.topic(id: id) {
                    Button {
                        onSelect(id)
                    } label: {
                        HStack(spacing: 4) {
                            Text(topic.title)
                            Image(systemName: "arrow.right")
                                .scaledFont(.caption2)
                        }
                        .scaledFont(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .overlay(
                            Capsule().strokeBorder(.quaternary, lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.hoverAffordance(.segment))
                }
            }
        }
    }
}
