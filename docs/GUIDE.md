# Using Carrel

Settings, files, tags, and where papers come from. The [README](../README.md) has the main keys, and the palette (`Command-K`) shows the keys of every command.

- [Settings](#settings)
- [Where the files are](#where-the-files-are)
- [Tags](#tags)
- [From Zotero](#from-zotero)
- [Open PDFs and appendices](#open-pdfs-and-appendices)
- [Through your library](#through-your-library)
- [Speed](#speed)
- [Known limits](#known-limits)

## Settings

**Settings…** in the Carrel menu, or `Command-,`, opens `~/.config/carrel/config.toml`. The first time, Carrel makes that file with every setting and every key in it, each behind a `#`. Take the `#` away to change one:

```toml
[window]
appearance = "dark"          # "system", "light" or "dark"

[reader]
width = "comfortable"        # "full", or with margins and at most one and a half times its size
highlight = "green"          # the colour of Return, until another is used

[downloads]
automatic = true             # open PDFs and appendices come when a paper is added or first opened
appendices-mb = 200          # so much of them by itself for one paper; 0 for none

[access]
library-proxy = "https://proxy.example.edu/login?url="   # see "Through your library"

[editor]
command = "open -a TextEdit" # what opens notes, references and this file; see below

[tags.use]
values = ["framing", "methods", "limits"]   # see "Tags"

[keys.reader]
"J" = "half-page-down"
```

What is left out stays as usual. The file is read again whenever you come back to Carrel. A line with a mistake is named at the top of the window, and the others still count. Carrel never changes a file that is there. For a new one with settings that came later, rename yours and choose **Settings…** again.

`command` under `[editor]` is a program and what it needs before the file, with blanks between them. It can be a path, or a name in `~/.local/bin`, the folders of Homebrew or your `PATH`. It has to open a window by itself, so an editor for the terminal needs a command that opens one. Without it, or if it fails, a file opens in its usual app.

It is a small part of TOML: tables, and a text, a number, `true` and `false` or a list of texts on one line. Keys stand in a table for their mode: `any`, `list`, `reader` or `select`.

## Where the files are

Each paper has a folder in the library, named after its citation key:

| File | What is in it |
|---|---|
| `entry.bib` | the reference; edit it freely |
| `<key>.md` | your notes and thoughts; edit it freely |
| `highlights.json` | place, colour and text of each highlight |
| `paper.json` | the PDFs and their labels, when the paper was added, and the DOI that was looked for |
| `main.pdf` and others | the PDFs, named after what they were called when they came |
| `appendix.docx` and the like | the Word file that came for the PDF of the same name |

`library.bib`, beside those folders, is made by the app from every `entry.bib`. Do not edit it. Changes made in other programs show in the app at once.

A note must keep its name. If it gets another one, nothing is written to it, and the paper's panel offers to give the name back. If you renamed it in Obsidian, rename it back there, so that links in other notes follow: the button in Carrel changes only the file's name.

## Tags

Papers are tagged in several classifications. There are three to begin with: **Use in my paper**, **Topic** and **Status**, of which a paper has only one. Press `t` on a paper. `h` `j` `k` `l` move, Space chooses and Return saves; `/` finds a tag by its letters, or makes a new one.

The classifications are tables in the settings, such as `[tags.topic]`, with `title`, `values`, `colour` (violet, teal, orange, blue, pink, green or grey), `one = true` for at most one to a paper, and `hide = true` for one you do not want. A table with a new name adds a classification.

A paper's tags are in the YAML of its note, in a field for each classification, so Obsidian can filter by them:

```yaml
use:
  - methods
status: key paper
```

The search takes them with any other words: `use:methods topic:population lee`. With quotes, as in `status:"read"`, it finds that tag and not `reading`. A click on a tag, or `T`, does the same. Other fields that you put in the YAML can be searched this way too.

## From Zotero

**Add from Zotero…** in the File menu, or `Command-Shift-O`, finds papers in your Zotero library by author, title or year. Space ticks the ones to add, `c` narrows the list to a collection, and Return adds them.

- A paper comes with its details, its PDFs and, unless you take the tick away, your highlights and comments. A comment becomes the thought on its highlight. If Zotero has no PDF, Carrel looks for an open one.
- A paper that is in Carrel already gets only what it lacks: highlights, and a main text or an appendix if it has none. What you wrote in Carrel stays. A highlight that you deleted in Carrel comes again if you add its paper again.
- Carrel never writes to Zotero. It reads a copy of the database, which is deleted at once, and copies the PDFs.
- Zotero's tags and drawings stay there, and so do highlights in web pages, or in PDFs that are not on this Mac. Carrel says how many. A highlight that goes on over the page keeps all its words, and shows on its first page. Orange becomes red, the nearest colour that Carrel has.
- If your Zotero folder is not `~/Zotero`, set `folder` under `[zotero]` in the settings.

## Open PDFs and appendices

When a paper with a DOI is added, Carrel looks for its PDF and appendices in PubMed Central's open archive, on arXiv and, through OpenAlex, at publishers and universities. Only the DOI is sent. A paper from before is looked for once, when you open it. **Find the Open PDF and Appendix** in the Paper menu looks again.

- Files from a place that may be wrong are kept only if the paper's title is on their first pages.
- Renaming the paper, removing it or adding your own PDF meanwhile is safe: a download goes only to the paper it was meant for.
- Word files (`docx`, `doc`, `rtf`, `odt`) are made into PDFs with LibreOffice, if it is installed, and the Word file is kept beside its PDF. LibreOffice has no network meanwhile and cannot write to your folders. Its icon may be in the Dock for a few seconds. Its layout can differ a little from Word's.
- No file in the paper's folder is written over: a name that is taken gets a number. Removing a PDF puts it in the Trash, with its Word file.
- Up to 200 MB of appendices come by themselves. If more are left, **Get Them** beside the page number brings them.
- Appendices come only from PubMed Central, so very new papers and closed journals often have none. Peer reviews and reporting checklists are left out. Tables such as Excel files are named but not fetched.
- Many publishers give PDFs only to a browser. Then **Open in Browser** shows the page, and the saved file can be dropped on the window.

## Through your library

For papers that are not open, **Open Through My Library** in the Paper menu opens the paper in your browser through your university's proxy. Set `library-proxy` to what your library puts before an address; its help pages on off-campus access have it. You sign in and download the PDF there. Carrel sees nothing of that: for 20 minutes it looks in Downloads for a new PDF, checks by the DOI or the title that it is this paper, and copies it into the paper's folder. If it cannot tell, it asks. The Mac asks once whether Carrel may look in Downloads.

## Speed

`tools/speed` makes a library of 2,000 papers and 40,000 highlights in a temporary folder and runs the built app on it, without showing a window. It fails when a median passes its limit, or when a step was not timed as often as it should be. The times end when everything is drawn, just before the Mac puts it on the screen.

The limits: 500 ms to launch, 150 ms to open a paper, 50 ms to switch tabs and for each letter in a search, 16 ms to highlight or scroll. Switching tabs is as quick as that with ten tabs open. With more, Carrel keeps the last ten PDFs in memory, among them the tabs on both sides of the one on show, which it reads ahead. Any other tab takes as long as opening its paper. With ten tabs the whole app took about 640 MB, and with sixty about 680 MB.

To measure your own library:

```
build/Carrel.app/Contents/MacOS/Carrel --measure --library <folder>
```

Your library is only read. The app first copies its papers to a temporary folder, follows every link while it does so, checks that nothing in the copy leads out of it, and works on that copy alone. The copy is deleted at the end. On the same disk it takes next to no room; from another disk every PDF is really copied. Ten papers with a PDF are needed, and what the library has nothing for, such as a paper with two PDFs, is named in an error at the end. `--papers key1,key2` chooses the papers, and `--only first`, `--only tabs` or `--only highlights` does one part.

With `--visible` the window is in front of you, and each time ends when the screen shows the result. Leave the Mac alone while it runs, as a covered window stops it with an error. This has not been tried yet.

`Carrel --snapshot <folder> --library <folder>` makes pictures of the window in its main states.

## Known limits

- **Export PDF with Highlights.** In the copy, searching and copying text can miss some letters, such as joined ones (`fi`) and `µ`. Digital signatures do not survive, and the copy can be several times larger. The original is not touched.
- **Replacing a PDF.** Highlights are looked for in the new file by their text and the words around it.
  - Where those words changed, a highlight is listed as not found, even if its passage is still there. It keeps its thought.
  - Rarely, a highlight without a number in it can land on a like sentence about another place or year. Look over the highlights after replacing a PDF.
  - A country named only in the sentence before is not noticed.
- PDFs dragged straight from a browser or Mail are not accepted. Save them first, then drop the file.
- Retraction notices are not shown yet.
- The app is signed for the Mac it was built on, and is not sandboxed.
