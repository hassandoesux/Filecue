# FileCue

Find the file you mean, privately, on your Mac.

FileCue is a free, open-source file browser for macOS. You add the folders you care about, and FileCue shows them as a calm grid or list, keeps the busiest ones on its Home screen, and finds files by name as you type. Ask Cue, which lets you describe a file in everyday words, comes next. It will run on a private AI model on your Mac, or with your own API key if you choose.

Nothing leaves your Mac. FileCue reads only the folders you add.

## What works today (0.1)

- **Home**: a greeting, the Ask Cue bar with live name matches, Busy folders (most changes in the last 30 days), and Pick up where you left off.
- **Folders**: add folders with the sidebar's Add Folder… button, from the menu (⇧⌘O) or by dragging one onto the sidebar. Each folder gets a colour and a tree of subfolders, and you can save any folder to the sidebar.
- **Browse** in a grid (folders open on hover) or a sortable list (⌘1 and ⌘2), with Quick Look thumbnails and a preview pane (⌥⌘I).
- **Search by name** from the toolbar or the Ask Cue bar. It ignores case and accents, ranks the best matches first, and shows where each file lives.
- **Recent**: files changed most recently across all your folders.
- Clear messages when macOS hasn't given access to a folder or a folder has moved.
- **Settings** (⌘,):
  - **General**: open to Home or the last folder, grid or list, preview pane, folders above files, file extensions, hidden files, reset.
  - **Appearance**: Match System, Light or Dark theme; small, medium or large icons; folder hover animation; sidebar counts.
  - **Folders**: colours and removing folders.
  - **Search**: include folders, skip code dependency folders, read folders again.

## Run it

**Download:** every push builds a ready-to-run app. Open the repo's **Actions** tab, pick the latest green run, and download **FileCue-app**. Unzip it, then right-click FileCue.app and choose **Open** the first time, because the app isn't notarised yet.

**Build from source** (macOS 14 or later, with Xcode 16 or later, or its Command Line Tools):

```sh
git clone https://github.com/<you>/filecue.git
cd filecue
scripts/build-app.sh        # makes build/FileCue.app
open build/FileCue.app
```

Or open `Package.swift` in Xcode, pick the **FileCue** scheme, and press Run.

Run the tests with `swift test`.

## How it's built

| Part | Where |
| --- | --- |
| Folders, listing, the name index, search ranking, activity | `Sources/FileCueCore` (no UI, fully tested) |
| SwiftUI app: sidebar, Home, grid and list, preview, settings | `Sources/FileCue` |
| Paper & Sky colours and the Ask Cue gradient | `Sources/FileCue/Theme.swift` |
| App bundle, icon and signing | `scripts/build-app.sh`, `Support/` |

FileCue is a SwiftUI app packaged with Swift Package Manager. Your folder list is saved in `~/Library/Application Support/FileCue/library.json`. The name index lives in memory and is rebuilt when you open FileCue or change folders.

## Roadmap

1. **Ask Cue with private AI**: describe a file ("the invoice from the offsite in late November") and get matches, using a local model through Ollama, with a clear line saying what was used and that nothing was sent.
2. **Bring your own key**: optional Anthropic or OpenAI key, kept in Keychain. FileCue shows exactly what is sent before it is sent.
3. Live updates while FileCue is open (FSEvents), Quick Look on Space, Finder tags.
4. Signed and notarised releases.

## Licence

MIT. See [LICENSE](LICENSE).
