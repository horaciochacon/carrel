# Working on Carrel

You need a Mac with Apple silicon, macOS 26 or later, and Xcode 26 or later. There is nothing else to install.

```
tools/setup       once: Git then checks each commit and push
tools/build       makes build/Carrel.app
tools/test        runs the tests; arguments go to swift test, such as --filter ZoteroTests
tools/format      formats the code
tools/check       formatting, build and all tests, as on GitHub (about five minutes)
tools/speed       the speed limits (about ten minutes)
```

If Xcode is not in `/Applications/Xcode.app`, set `DEVELOPER_DIR`.

Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it fits together, and [docs/ADDING-FEATURES.md](docs/ADDING-FEATURES.md) to add something.

## A change

1. Make a branch from `main`.
2. Write a test that fails, then the code. A fix gets a test that failed before it.
3. Run `tools/check`, and `tools/speed` if the change touches opening, scrolling, searching or the start.
4. Say in `CHANGELOG.md` what the user will notice, and bring the README or the [guide](docs/GUIDE.md) up to date.
5. Open a pull request. One change to each is easiest to look at.

## What to keep to

- **No third-party packages.** What macOS brings is enough so far, and the app stays small and quick.
- **Features know `Kit`, not each other.** Only `Library` writes the user's files.
- **Never lose the user's words.** Read [the rules on files](docs/ARCHITECTURE.md#rules-that-hold-everywhere) before you touch `LibraryStore`.
- **Plain words.** This goes for comments and for everything the user reads. A comment says why something is as it is, not what the line does.
- **Nobody's papers.** Tests make their PDFs with `SamplePDF`, and their Zotero with `SampleZotero`. No PDF, page or library of a person goes into the repository.
- A test may not start another program, reach the internet or show a window.

A test whose point is a time limit is marked `.timed`. GitHub's Macs are shared and slow, so these run only on your own.
