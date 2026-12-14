# FileCue

Find the file you mean, privately, on your Mac.

FileCue is a free, open-source file browser for macOS. You add the folders you care about, and FileCue shows them as a calm grid or list, keeps the busiest ones on its Home screen, and finds files by name as you type. Ask Cue, which lets you describe a file in everyday words, comes next. It will run on a private AI model on your Mac, or with your own API key if you choose.

Nothing leaves your Mac. FileCue reads only the folders you add.

## What works today (0.2)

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

## Ask Cue

Type a description in the Ask Cue bar on Home, like "the slides I sent Maya in March" or "invoices from last month". FileCue turns it into filters you can see: kind, dates, folder, words in the name, and people or phrases inside files. Remove any filter to widen the results.

- **Private AI is built into FileCue.** The app carries [Ollama](https://ollama.com)'s engine (MIT License) and runs its own private copy on port 11435, with models kept in `~/Library/Application Support/FileCue/Models`. The first time you open FileCue, it downloads the model (`qwen2.5:3b`, about 1.9 GB) and shows progress in the sidebar. After that it works offline, and nothing is sent anywhere. An Ollama you installed yourself is left alone.
- Words inside files are found with Spotlight's index, which macOS already keeps.
- If private AI isn't set up, or you choose **No AI** in Settings, FileCue reads dates, kinds and folders with simple built-in rules.

### Reading inside files and answering questions

FileCue reads the text inside your PDFs, documents, and photos and scans (with Apple's text recognition) into its own index on your Mac, in `~/Library/Application Support/FileCue/content.sqlite`. It only re-reads files that changed. Ask Cue then finds files by what they say, so "health insurance card" finds `IMG_3310.png`, and answers questions in a sentence with the file, page and quoted words it came from:

- "How much was invoice 1041?"
- "Can I have a cat in my apartment?"
- "What's my car's VIN?"

The preview card also shows a short summary of the selected file.

### Your own API key (optional)

In Settings › AI you can use an Anthropic, OpenAI or Google Gemini key instead of private AI, for harder questions. For Gemini, FileCue picks the newest Flash model your key can use. The key is kept in your Keychain. Before anything is sent, FileCue shows exactly what will go: your words, folder names, and a few short excerpts, never whole files. The footer says what was sent.

Try it from the command line against your own folders:

```sh
swift run cue-check "invoices from last month" "photos from the offsite"
```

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

1. **Bring your own key**: optional Anthropic or OpenAI key, kept in Keychain. FileCue shows exactly what is sent before it is sent.
2. Live updates while FileCue is open (FSEvents), Quick Look on Space, Finder tags.
3. Signed and notarised releases.

## Licence

MIT. See [LICENSE](LICENSE).
