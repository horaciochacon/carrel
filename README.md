# Carrel

[![CI](https://github.com/horaciochacon/carrel/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/horaciochacon/carrel/actions/workflows/ci.yml)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](Package.swift)
[![macOS 26 or later](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)](#build-and-start)
[![No third-party packages](https://img.shields.io/badge/dependencies-none-2ea44f)](Package.swift)
[![MIT licence](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
[![Changes](https://img.shields.io/badge/changelog-Keep%20a%20Changelog-E05735)](CHANGELOG.md)

A Mac app for reading papers. It shows a list of papers, the PDF, and the highlights and thoughts of the paper beside it. Everything can be done with the keyboard. Notes, highlights and references are plain files that outlive the app. PDFs are never changed.

It needs macOS 26 on Apple silicon, and Xcode to build.

- **Main text and appendix in one place.** A paper can have several PDFs, and one key switches between them.
- **Papers come by themselves.** From a DOI, Carrel brings the details, the open PDF and its appendices. From Zotero it brings your highlights too.
- **BibTeX without a step in between.** Every paper has its `entry.bib`, and `library.bib` is always up to date.
- **Quick.** A paper opens in 150 ms and a search answers at each letter, with 2,000 papers.
- **Easy to extend.** Every part of the app is a feature in a list, and yours can be too.

## Build and start

```
tools/build                 makes build/Carrel.app
open build/Carrel.app
tools/test                  runs the tests
tools/speed                 checks the speed limits (about ten minutes)
```

The first start asks for a folder for the papers. Drop a PDF on the window, or press `Command-N`, to add a paper. If the paper is openly available, its PDF and appendices come by themselves. **Choose Library Folder…** in the File menu changes the folder.

## Main keys

| Key | What it does |
|---|---|
| `Command-K` or `:` | command palette: every command and every paper |
| `Command-Shift-O` | add papers from Zotero |
| `Command-Shift-F` | search papers, highlights and thoughts |
| `j` `k`, `Control-d` `Control-u` | scroll, half a page |
| `gg` `G` `12G` | first page, last page, page 12 |
| `/` then `n` `N` | find in the PDF, next and previous match |
| `v` then `w` `e` `$` `}` `j` | select text |
| `1` to `6`, or Return | highlight the selection in a colour, or in the last one |
| `]` `[` | next and previous highlight |
| `i`, then Escape | write a thought on the highlight, go back to reading |
| `y` | copy with citation |
| `L` `H` `x` | next tab, previous tab, close the tab (`gt` and `gT` too) |
| Return or a click | open the chosen paper in this tab |
| `Command`-Return or a click with the wheel | open it in a new tab |
| `ga` | switch between main text and appendix |
| `t`, `T` | tag the paper; show the papers with a tag |
| `dd` | in the catalogue, delete the paper; it goes to the Trash. A right click on a paper offers this too |
| `Control-h` `Control-l` | move to the panel on the left or right |
| `\` | only the paper, or everything |

The palette shows the keys of every command. They can be changed in the settings.

## More

| Page | What is in it |
|---|---|
| [Using Carrel](docs/GUIDE.md) | settings, files, tags, Zotero, your library's proxy, speed, known limits |
| [How it is built](docs/ARCHITECTURE.md) | the modules and the rules they keep |
| [Adding a feature](docs/ADDING-FEATURES.md) | a setting, a command, a panel section or a view, in a few lines |
| [Working on Carrel](CONTRIBUTING.md) | tools, tests and what to keep to |
| [What changed](CHANGELOG.md) | by version |

## Licence

[MIT](LICENSE).
