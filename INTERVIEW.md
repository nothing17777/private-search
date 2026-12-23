# Interview questions about this code

**1. What happens between pressing a key and seeing results?**
`AppModel.search()` (Sources/PrivateSearchApp/AppModel.swift) cancels the previous search task, waits 150 ms for a pause in typing, then calls `Searcher.search` (Sources/PrivateSearchCore/Search.swift). That asks the `Store` actor for keyword hits, asks the `Embedder` actor for the query vector, asks the store for the closest vectors, fuses the two lists and loads the passages to show.

**2. Why combine two rankings, and why reciprocal rank fusion?**
BM25 scores have no fixed range and cosine similarity lies between -1 and 1, so adding them needs a made-up weight. `Fusion.reciprocalRank` uses positions only: `1 / (60 + rank)` per list. The weakness shows up in the evaluation: a file ranked poorly by both lists can beat a file ranked first by one. See the "no shared word" row in the README.

**3. How would you improve on that result?**
Options to try, none of them implemented: drop more filler words in `Query.ftsExpression`, ignore keyword hits that match only one common word, or weight the meaning list more when the best BM25 score is low. Each needs a new set of queries to judge it, because tuning on the existing 40 would only fit them.

**4. How are vectors stored and compared?**
`Vectors.encode` scales each unit vector so its largest component is 127 and keeps one signed byte per dimension: 512 bytes instead of 2,048. `decode` restores unit length. `Store.loadVectors` puts all of them into one contiguous matrix, and `Vectors.similarities` multiplies it by the query with `vDSP_mmul`. For unit vectors the dot product is the cosine similarity.

**5. Why no approximate nearest-neighbour index?**
An exact scan of 10,000 vectors takes a few milliseconds here (see the README). An approximate index adds code and can miss results. The cost that would grow first is memory: the decoded matrix is about 2 KB per passage, so a million passages would need about 2 GB.

**6. How does splitting avoid losing text?**
`Chunker.ranges` returns ranges into the original string. Each next range starts no later than the previous one ends, because the step back for overlap only moves forward to whitespace inside the old range. `ChunkerTests.losesNothing` checks this on awkward inputs, including emoji and a 700-character word.

**7. How does indexing use concurrency without data races?**
`Indexer.run` uses a task group as a sliding window: at most `maxConcurrent` files are read at once, and each result starts the next. Child tasks only return `Sendable` values. The SQLite connection lives inside the `Store` actor and the model inside the `Embedder` actor, so the compiler (Swift 6 mode) rejects unsynchronised access.

**8. Where is the bottleneck when indexing?**
Embedding. It happens one passage at a time in `Indexer.save`, behind the `Embedder` actor, because `NLEmbedding` is not marked thread-safe. Reading and OCR run in parallel; embedding does not. A next step would be to measure whether several model instances can safely run side by side.

**9. What if the user cancels halfway, or the app is killed?**
`Store.save` writes one file and its passages in a single transaction, so a file is either fully indexed or not at all. The next run compares modification date and size and carries on. `cancellingKeepsFinishedFilesAndTheNextRunCompletes` covers it.

**10. How are deleted, renamed and temporarily missing files handled?**
`Indexer.run` removes stored paths the scan did not find. A rename is a delete plus an add. `Scanner.scan` records folders it could not list, and nothing under them is removed, so an unplugged drive does not wipe the index. The catch: change detection by date and size misses an edit that preserves both.

**11. How do you know nothing is sent over the network?**
`PrivacyTests` fails the build if the sources mention networking APIs. That is a guard against mistakes, not a proof: it cannot see inside Apple's frameworks. The stronger check is running the tool under `sandbox-exec` with network access denied (README, Privacy).

**12. Can what a user types break the SQL or the full-text query?**
SQL values are bound as parameters in `SQLiteDatabase.run`. FTS5 has its own query language, so `Query.ftsExpression` keeps only letters and digits and wraps every word in quotes; operators such as `AND`, `*` or parentheses cannot get through.
