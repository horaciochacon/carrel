# How Carrel is built

Carrel is a native Mac app in Swift 6, with SwiftUI and AppKit, PDFKit for the pages and nothing from third parties. This page says where things are and which rules hold everywhere. [ADDING-FEATURES.md](ADDING-FEATURES.md) shows how to add something.

## Modules

```mermaid
graph TD
    App --> Reader
    App --> PaperPanel
    App --> Sources
    Reader --> Kit
    PaperPanel --> Kit
    Kit --> Library
    Kit --> Design
    Sources --> Library
```

| Module | What it is for |
|---|---|
| `Library` | Papers, highlights, notes, BibTeX and search. The only one that writes the user's files. |
| `Design` | Colours, type and shared controls. |
| `Sources` | Bringing papers in: from a PDF, a DOI, the open archives or Zotero. |
| `Kit` | What features are made of: commands, keys, settings, panel sections, views, and the `Workspace` they share. |
| `Reader` | Showing a PDF, selecting, finding, highlighting. |
| `PaperPanel` | The right panel: a paper's details, highlights and thoughts. |
| `App` | The window, tabs, catalogue, palette, forms, and the list of features. |

`Reader` and `PaperPanel` do not know each other. They meet in `Workspace`, which says what is open, what is on show and which highlight is the current one. `Sources/App/Features.swift` is the only place that names all features. Menus, keys, the palette, the panel and the settings file are built from that list.

## Rules that hold everywhere

**The files are the truth.** What the user has is in plain files: BibTeX, Markdown, JSON and PDFs. Memory is only a copy of them, read again when a file changes. There is no database, so any other program can read and edit the files.

**No file is lost or written over blindly.** `LibraryStore` makes every change. It reads the file again, applies the change to what is there now, writes a new file beside it and swaps it in only if the old one is still what was read. A file that cannot be read is never written. What Carrel does not know in a file, it keeps. Removing something puts it in the Trash. PDFs are never changed.

**The app answers at once.** Reading, writing and looking through text happen away from the main thread, and a change shows before it is saved. What could not be saved stays in sight with a way to try again. [The limits](GUIDE.md#speed) are checked by `tools/speed`.

**Little leaves the Mac.** Looking up a paper sends its DOI, or its arXiv or PubMed Central number, and nothing about the user. Nothing is counted or reported.

**Everything has a key.** An action is a `Command`, so it is in the menu and the palette, and its key can be changed in the settings.

## The life of a change

A highlight is a good example:

1. `Reader` turns the selection into a `Highlight` and draws it.
2. `HighlightEdits` sends it to `LibraryStore`, together with what the reader had before, so that a change made meanwhile elsewhere is kept.
3. The store writes `highlights.json` and tells who listens what changed.
4. `Catalogue`, on the main thread, takes the new paper over. Every view that reads it is drawn again.

## Tests

| Folder in `Tests` | What it tests |
|---|---|
| `LibraryTests`, `SourcesTests`, `KitTests` | rules, formats and state, without a window |
| `ReaderTests` | the reader, in a window that is never on the screen |
| `AppTests` | the whole app by its keys, in such a window too |
| `SpeedTests` | the built app against the speed limits; only `tools/speed` runs them |
| `Support` | generators for papers, PDFs and a Zotero folder, and shared helpers |

Tests make their own PDFs and use temporary folders. None reaches the internet, the user's library, Zotero, the settings or the clipboard.

PDFKit has oddities that several tests stand guard over. After an update of macOS, run `PageAnnotationsTests` first, and `pagesAreNotSearchedForForms`: the switch for that is not documented, and should it go, Carrel would only take up more memory and time.
