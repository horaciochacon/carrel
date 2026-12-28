# Changes

What a user notices, the newest first. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- A reader for PDFs with tabs, Vim movements, search, and highlights in six colours, each with a thought in Markdown.
- A catalogue of papers with search, groups and tags, and a palette for every command and paper.
- References as BibLaTeX, one file for each paper and one for all of them.
- Papers from a PDF, a DOI or an arXiv number, with their open PDF and appendices. Word supplements become PDFs.
- **Add from Zotero…** brings chosen papers with their PDFs, highlights and comments.
- **Open Through My Library** for papers that are not open.
- Main text and appendices side by side, replacing a PDF without losing highlights, and export with highlights.
- Settings and keys in `~/.config/carrel/config.toml`.

### Changed
- A library with many highlights is read much sooner when Carrel starts.
- Open PDFs take up less memory, and closed ones give theirs back at once.
- Reading keeps the processor less busy: without VoiceOver, pages are no longer searched for forms and for words in pictures.
