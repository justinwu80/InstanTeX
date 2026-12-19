# InstanTeX 0.4.0

InstanTeX is a native macOS LaTeX editor with an incremental live preview. Pages update as you type, usually within a few dozen milliseconds, instead of after a full recompile.

## Install

1. Download `InstanTeX.dmg` and drag **InstanTeX** to **Applications**.
2. Open it. This build is not notarized by Apple, so macOS blocks the first launch. Open **System Settings → Privacy & Security**, scroll to the message about InstanTeX, and click **Open Anyway**.

**Requirements:** a Mac with Apple silicon (M1 or later) and macOS 14 or later. You don't need to install TeX. InstanTeX includes Tectonic, which downloads the LaTeX packages a document uses the first time it compiles, so the first build needs an internet connection. If MacTeX or BasicTeX is installed, InstanTeX uses TeX Live instead.

## Changes

- **Crash fix:** scrolling the live preview no longer crashes the app when the bottom of the view lands between two pages, which happened often in long documents.
- **Sharper preview:** pages render at the display's pixel density, so text is crisp on Retina screens. They re-render after zoom or window changes.
- **Sturdier preview engine:** a page that is still being written no longer stops the renderer, and a Tectonic package that fails to download is reported as a missing file instead of stopping the engine.
- **Background full builds:** after 5 seconds without edits (10 in Low Power Mode), InstanTeX builds the complete PDF from a mirror of your project, with unsaved text included and your files untouched. **Export PDF** then uses that build without waiting, and full-build errors show up before you export.
- **References in Low Power Mode:** `\ref` and `\cite` now resolve in the live preview in Low Power Mode too.
- **Syntax colors:** commands, sections, environments, math, labels and citations, comments, and verbatim text each have their own color, in light and dark appearances.
- **Editing:** Return keeps indentation and closes `\begin{…}` environments. Tab and Shift-Tab indent selected lines. New commands: Toggle Comment (⌘/), Bold (⌘⇧B), Italic (⌘I), Find and Replace (⌥⌘F), and Word Count.
- Earlier unreleased work: light, dark, and system preview themes; page picker and zoom options for compiled PDFs; faster editing in long documents.

## Build and verification

```bash
./Scripts/build-texpresso.sh
swift test
bash Scripts/test-live-parity.sh
python3 Scripts/test-live-latency.py --check-follow
INSTANTEX_OUTPUT_DIR="$PWD/dist/0.4.0" ./Scripts/package-app.sh
```

The output directory contains the app and its ZIP and disk image. Without TeX Live, pass `tectonic` to the parity script and `--engine tectonic` to the latency script.

The local build uses ad hoc signing. To remove the first-launch warning, sign with a Developer ID certificate (`CODESIGN_IDENTITY="Developer ID Application: …"`) and notarize the disk image by following [Apple's notarization instructions](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

## Third-party software

The app bundles TeXpresso, MuPDF, Tectonic, SyncTeX, and their native libraries. MuPDF is distributed under the AGPL, and the TeXpresso worker that links it is built from the upstream revision pinned in `Scripts/build-texpresso.sh` with the changes in `Scripts/texpresso-live.patch`. See [Third-party components](THIRD-PARTY-NOTICES.md) and the license files inside the app.
