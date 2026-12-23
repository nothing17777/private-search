# Private Search

A native macOS app that searches your own documents, screenshots and photos by meaning as well as by keyword. Everything happens on the Mac. There is no networking code and no third-party dependency.

**[Project page](https://nothing17777.github.io/private-search/)**

![Search results with matched words in bold and a reason under each result](docs/images/keyword.png)

- Reads plain text, Markdown, source code, PDF (including scanned pages), PNG, JPEG and HEIC.
- Ranks by BM25 (SQLite FTS5), by sentence-embedding similarity, or both combined.
- Shows the matching passage, the file and why it matched; Quick Look, Open and Show in Finder.
- Comes with a command-line tool, `psearch`, built on the same library.

A project page with screenshots is in [docs/](docs/index.html). Likely interview questions about the code are answered in [INTERVIEW.md](INTERVIEW.md).

## Quick start

Needs macOS 14 or later and Swift 6 (Xcode 16 or the matching Command Line Tools).

```sh
sh scripts/build-app.sh
open "dist/Private Search.app"
```

To try it on synthetic documents first:

```sh
swift build -c release -j 5
.build/release/psearch samples Eval .build/demo/docs
.build/release/psearch --db .build/demo/index.sqlite index .build/demo/docs
.build/release/psearch --db .build/demo/index.sqlite search security deposit notice
```

| Shortcut | Action |
|---|---|
| Up, Down | Move through results from the search field |
| Return | Open the selected file |
| Cmd-Y (or Space in the list) | Quick Look |
| Cmd-R | Show in Finder |
| Cmd-F | Focus the search field |
| Cmd-Shift-O | Add a folder |
| Cmd-Shift-R | Update the index |

## Architecture

```
folders -> Scanner -> Extractor (text / PDFKit / Vision) -> Chunker -> Embedder (NaturalLanguage)
                                   Indexer drives these                     |
                                                                            v
query -> Searcher -> FTS5 BM25  ----\                               Store (SQLite)
                  -> vDSP cosine ----> reciprocal rank fusion -> results
```

| Path | Contents |
|---|---|
| `Sources/PrivateSearchCore` | All logic. `Indexer`, `Store` and `Embedder` hold the concurrency; `Search.swift` holds the ranking. |
| `Sources/PrivateSearchApp` | SwiftUI window and view model. |
| `Sources/psearch` | Command line: index, search, status, evaluation and benchmark. |
| `Eval/` | Synthetic documents, images to render, and labelled queries. |

The index is kept at `~/Library/Application Support/private-search/index.sqlite`. It contains the text of your files, unencrypted, in a folder only your account can read. Deleting that folder removes everything the app has stored about your documents.

## Privacy

There is no networking code in `Sources/`, and a test fails if any appears. You do not have to trust that:

```sh
# Run with network access denied by the system. Indexing and searching still work.
sandbox-exec -p '(version 1)(allow default)(deny network*)' \
  .build/release/psearch --db .build/demo/index.sqlite search rent

# While the app is running, list its network connections. This prints nothing.
lsof -a -i -p "$(pgrep -x PrivateSearch)"
```

The app itself is not sandboxed, so these are checks you run, not a restriction the system enforces on every launch. The text recognition and embedding models are Apple's and ship with macOS.

## Testing

```sh
sh scripts/test.sh
```

24 tests (Swift Testing): passage splitting loses no text, rank fusion, query escaping, vector quantisation, reading rendered PNG, JPEG, HEIC, PDF and scanned-PDF files, indexing (add, update, rename, delete, empty, binary, unreadable, too large, hidden and linked files, unavailable folders, cancellation), search, and the privacy scan. They use real Apple models, so they need macOS. The script adds the flags the Command Line Tools need to find Swift Testing.

The GitHub Actions workflow builds, tests and assembles the app on macOS. The evaluation is run locally, because it hangs on GitHub's virtual Macs. The SwiftUI views have no automated tests.

## Results

### Search quality

```sh
swift run -c release -j 5 psearch eval Eval .build/eval --verbose
```

61 synthetic documents, 40 queries, one correct document each. The queries were written before the search code and have not been changed since. No ranking constants were tuned on them.

| Queries | Ranking | recall@5 | MRR |
|---|---|---|---|
| all (40) | keyword | 0.700 | 0.692 |
| all (40) | vector | 0.550 | 0.373 |
| all (40) | combined | 0.800 | 0.727 |
| keyword (14) | keyword | 1.000 | 1.000 |
| keyword (14) | vector | 0.571 | 0.350 |
| keyword (14) | combined | 1.000 | 1.000 |
| paraphrase (16) | keyword | 0.375 | 0.354 |
| paraphrase (16) | vector | 0.438 | 0.252 |
| paraphrase (16) | combined | 0.562 | 0.420 |
| paraphrase, no shared word (9) | keyword | 0.000 | 0.000 |
| paraphrase, no shared word (9) | vector | 0.444 | 0.275 |
| paraphrase, no shared word (9) | combined | 0.222 | 0.135 |
| image and PDF (10) | keyword | 0.800 | 0.800 |
| image and PDF (10) | vector | 0.700 | 0.599 |
| image and PDF (10) | combined | 0.900 | 0.838 |

What this says, including the parts that do not flatter the design:

- Combined is best overall.
- **Combined is worse than meaning alone on true paraphrases** (0.222 against 0.444). Files that happen to share a minor word such as "make" get points from both lists and push the right file down.
- The embedding model is weak by itself: it puts the right file in the top five for only 8 of 14 plain keyword queries.
- The queries meant as paraphrases were supposed to share no words with their targets; 7 of the 16 turned out to share one. The "no shared word" row counts only the other 9.
- The set is small, synthetic and written by the author of the project. Every document is a single passage, so it does not measure passage splitting.

### Speed

Apple M5 Pro (18 cores), 48 GB, macOS 26.6, release build. The machine was busy with other builds (load average 18 to 37), so an idle one may do better.

```sh
.build/release/psearch bench 1000 .build/bench1k
.build/release/psearch bench 10000 .build/bench10k
```

| | 1,000 passages (100 files) | 10,000 passages (1,000 files) |
|---|---|---|
| First index | 22.5 s (45 passages/s) | 221.0 s (45 passages/s) |
| Rescan, nothing changed | 0.001 s | 0.006 s |
| First search (loads vectors) | 5.3 ms | 16.2 ms |
| Keyword search, median / p95 | 5.0 / 5.9 ms | 29.1 / 31.7 ms |
| Vector search, median / p95 | 3.2 / 3.8 ms | 3.5 / 4.0 ms |
| Combined search, median / p95 | 8.1 / 9.0 ms | 24.9 / 32.8 ms |

At 10,000 passages the keyword and combined medians are within the run-to-run noise of each other on this loaded machine.

Search times include embedding the query and are over 40 three-word queries, run three times, on generated text where each word is common. Indexing is limited by the embedding model, which runs one passage at a time: a large folder takes minutes the first time.

## Limitations

- The app is ad-hoc signed and not notarized. Build it yourself; a copy downloaded from elsewhere would be blocked by Gatekeeper.
- Meaning search is English only, using Apple's `NLEmbedding` sentence model.
- Meaning search always returns the nearest files, even when nothing is really related.
- Photos without text are described by Vision's image classifier. This has not been evaluated: the test images are all pictures of text.
- File names are not searched, only contents.
- Changes are found when the app starts or when you press Update Index; it does not watch folders.
- A file whose contents change without changing its date or size is not re-read.
- Limits: text 5 MB, PDF 100 MB, images 50 MB. Larger files, and files that cannot be read, are listed in the sidebar.
- Word, Pages and other office formats are not read.
- All vectors are held in memory while searching, about 2 KB per passage.
- Removing a file removes it from search, but this is not a secure erase of the disk.
- VoiceOver labels are in place but have not been tested with VoiceOver.

## Screenshots

`sh scripts/screenshots.sh` regenerates them: the app draws its own window over the synthetic documents, so no screen recording permission is needed. The translucent sidebar does not survive this, so it is drawn a second time on a flat background (the window buttons and a few sidebar icons are lost), and the dark-mode picture leaves it out.

## License

MIT. See [LICENSE](LICENSE).
