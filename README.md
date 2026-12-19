# InstanTeX

InstanTeX is a native macOS LaTeX editor with an incremental, split-pane preview powered by [TeXpresso](https://github.com/let-def/texpresso). Edit a document and see the current page update as you type.

## Features

- Split editor + preview workspace (native AppKit)
- The preview updates automatically as you type using one persistent TeXpresso session.
- Bidirectional SyncTeX
- Light and dark preview themes, PDF zoom presets, page and text navigation
- Quick file switching, section navigation, and Go to Line
- Project sidebar for `.tex` / `.bib` / `.sty` files
- Package autocomplete, including project styles, and missing-package diagnostics
- Problems panel from LaTeX log stream
- TeX Live detection + install guidance
- Full `latexmk` / `xelatex` / `pdflatex` fallback and PDF export
- Background full build after 5 seconds without edits, so **Export PDF** is instant and full-build errors show up early
- LaTeX syntax colors for commands, sections, environments, math, labels and citations, comments, and verbatim text
- Return keeps indentation and closes a `\begin{…}` environment; Tab and Shift-Tab indent selected lines
- Toggle comment, bold and italic shortcuts, Find and Replace, and an approximate word count
- Unsaved-change protection when closing tabs, closing the window, or quitting

## Requirements

- macOS 14+
- [MacTeX](https://tug.org/mactex/) or BasicTeX (`kpsewhich` on `PATH`)
- TeXpresso binaries (build with the script below)
- Swift 5.9+ Command Line Tools (or Xcode)

## Quick start

```bash
# 1. Build TeXpresso (needs Homebrew: mupdf-tools, SDL2)
./Scripts/build-texpresso.sh

# 2. Build & package InstanTeX.app
./Scripts/package-app.sh
open dist/InstanTeX.app
```

Or run directly during development:

```bash
swift run InstanTeX
```

## Usage

1. Open InstanTeX and edit the sample document (or **Open…** / **Open Folder…**).
2. The preview updates as you type. Use **Preview → Auto-Update Preview** (⌘⇧A) to pause or resume updates for this session.
3. Scroll through the preview and select text to jump to its source. Use **Compile PDF** (⌘B) for a full build. Editing resumes automatic preview when enabled.
4. **Export PDF…** (⌘⇧E) builds the PDF when needed and saves a copy.

## Navigation

| Action | Shortcut |
|---|---|
| Jump from the preview to the corresponding source | Select text or ⌘-click in either preview |
| Select a word or line in the live preview | Double-click a word or triple-click a line, then ⌘C to copy |
| Reveal selected LaTeX in the preview | Select source text in the editor |
| Reveal the current editor line in the preview | ⌘⇧Y |
| Find text in the PDF | ⌘⇧F, then Return to find the next match |
| Go to a page in live or PDF preview | ⌘⇧P or click the page counter |
| Quick Open a project file or an open tab | ⌘P |
| Jump to a section in the current source document | ⌘⇧T |
| Go to a source line | ⌘L |
| Toggle comment on the selected lines | ⌘/ |
| Wrap the selection in `\textbf{}` / `\textit{}` | ⌘⇧B / ⌘I |
| Find and replace in the editor | ⌥⌘F |
| Indent / outdent the selected lines | Tab / Shift-Tab |
| Jump to a compiler error or warning | Click its row in **Logs** |

SyncTeX uses the first selected source line for editor-to-preview jumps. It can jump into included `.tex` files and scratchpads. Recompile to refresh a compiled PDF and its SyncTeX data.

Use the half-circle button in the preview header to choose **Follow System**, **Light**, or **Dark**. Both previews support **Fit Width**, **Fit Page**, and **Actual Size**. These settings apply only to the preview.

## LaTeX packages

- Type inside `\usepackage{…}` or `\RequirePackage{…}` to see common packages and local `.sty` files. Use the arrow keys to select a suggestion and Tab to insert it. Local paths are relative to the main document, for example `\usepackage{styles/my-style}`.
- Add package imports to the preamble of a full document. In a scratchpad without a document class, put imports above the snippet and InstanTeX places them before `\begin{document}`.
- Open a local `.sty` file from the sidebar and choose **Compile PDF** to build the main document with your edits. Full builds save the active source file and main document if they have unsaved changes.
- Put `% !TeX program = xelatex` or `% !TeX program = lualatex` at the top of the main document to select the full-build engine. For example, `fontspec` needs one of these engines. Live preview uses TeXpresso’s XeTeX engine.
- When a build reports a missing `.sty` file, check **Logs** for the file name. For a project package, check the file path. For a distribution package, install it in your TeX distribution and recompile.

## Project layout

```
InstanTeX/
  Package.swift
  Sources/InstanTeX/     # AppKit app + TeXpresso bridge
  Scripts/              # build-texpresso.sh, package-app.sh
  Vendor/texpresso/     # cloned & built by the script
  Samples/sample.tex
  dist/InstanTeX.app     # produced by package-app.sh
```

## How live preview works

```
Editor buffers --batched edits--> Resident TeXpresso worker
                                           |
                                 Nearby pages and text
                                           |
                                    InstanTeX preview
```

TeXpresso caches input files and keeps fork-based engine checkpoints. InstanTeX takes its first page checkpoint after the first shipout and spaces later checkpoints three pages apart. Edits to the preamble or loaded packages can require a fresh pass. Continuous preview keeps the current page and its neighbors ready as you scroll. Pages are rendered at the preview's on-screen pixel density, so text stays sharp on Retina displays; after a zoom change, window resize, or move to another display, InstanTeX asks the worker to re-render the nearby pages at the new resolution. The page counter shows a total once the engine reaches the end of the document.

The first edit after a pause goes straight to the worker. During bursts, InstanTeX batches edits at 65 ms intervals (150 ms in Low Power Mode). For same-page edits the bundled worker only sends the span of rows that changed. After a pause, the worker runs reference passes when labels or citations change, so `\ref` and `\cite` resolve in the live preview. Automatic cursor following searches pages that are already rendered. Select source text, use **Reveal Editor Line in Preview**, or use **Go to Page** to request a page ahead of the current preview. Long documents can use **Update References** for a full reference pass. InstanTeX waits for a pause in typing before building a full PDF when an embedded worker is unavailable or the document explicitly selects pdfLaTeX or LuaLaTeX.

After building TeXpresso, run `bash Scripts/test-live-parity.sh` to compare cold and incremental page renders across reproducible edits to body text, the preamble, and a local package. Run `python3 Scripts/test-live-latency.py --check-follow` to time a late edit in a 64-page source file and verify that passive cursor following leaves uncached pages alone.

### Background full builds

After 5 seconds without edits, InstanTeX builds the complete PDF at low priority, including every pass needed for references and the table of contents. It builds from a mirror of the main document's folder in `~/Library/Caches/com.instantex.app/Builds`, with unsaved editor text written over the mirrored files. Your files are not saved or changed, and build files such as `.aux` stay out of your project folder. The status reads **PDF ready** when the build matches the editor, and **Export PDF** then copies that PDF without rebuilding. If the full build fails where live preview succeeded, the status says so and **Logs** shows the full build's errors. Typing cancels a running background build. In Low Power Mode the pause is 10 seconds. Background builds are skipped while preview updates are paused. Files outside the main document's folder, such as `\input{../shared}`, are not mirrored; **Export PDF** and **Compile PDF** still build in place.

See [Release notes and packaging](RELEASE.md) for the local release build and the public distribution steps.

## Troubleshooting

| Issue | Fix |
|--------|-----|
| “TeX Live Required” | Install MacTeX/BasicTeX; ensure `/Library/TeX/texbin` is on `PATH` |
| TeXpresso missing | Run `./Scripts/build-texpresso.sh` |
| Live fails, PDF works | Some packages need full compile; use **Compile PDF** / export |
| Preview window behind app | TeXpresso is asked to stay on top; click its dock icon if needed |

## License

InstanTeX source is MIT licensed. See `Vendor/texpresso` for the TeXpresso license and `Vendor/SyncTeX/LICENSE` for the SyncTeX parser license.
