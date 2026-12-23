/// Splits long text into overlapping passages, so a match points at a paragraph rather than a whole file.
public enum Chunker {
    public static func ranges(in text: String, size: Int = 500, overlap: Int = 100) -> [Range<String.Index>] {
        precondition(size > 1 && overlap >= 0 && overlap < size / 2, "overlap must be under half the size")
        var result: [Range<String.Index>] = []
        var start = text.startIndex
        while start < text.endIndex {
            guard let limit = text.index(start, offsetBy: size, limitedBy: text.endIndex), limit < text.endIndex else {
                result.append(start..<text.endIndex)
                break
            }
            // Only look for a natural break in the second half, so passages never get tiny.
            let earliest = text.index(start, offsetBy: size / 2)
            let end = breakPoint(in: text, from: earliest, to: limit) ?? limit
            result.append(start..<end)

            // Step back for the overlap, then forward to a word start. Never past `end`, so nothing is lost.
            var next = text.index(end, offsetBy: -overlap)
            if let space = text[next..<end].firstIndex(where: \.isWhitespace) {
                next = text.index(after: space)
            }
            start = next
        }
        return result
    }

    public static func split(_ text: String, size: Int = 500, overlap: Int = 100) -> [String] {
        ranges(in: text, size: size, overlap: overlap)
            .map { String(text[$0]) }
            .filter { !$0.allSatisfy(\.isWhitespace) }
    }

    /// The position just after the best break: a blank line, else a line end, a sentence end, or any space.
    private static func breakPoint(in text: String, from low: String.Index, to high: String.Index) -> String.Index? {
        let window = text[low..<high]
        let tests: [(Character, Character) -> Bool] = [
            { $0.isNewline && $1.isNewline },
            { _, b in b.isNewline },
            { a, b in ".!?".contains(a) && b.isWhitespace },
            { _, b in b.isWhitespace },
        ]
        for isBreak in tests {
            var index = window.endIndex
            while index > window.index(after: window.startIndex) {
                let last = window.index(before: index)
                if isBreak(window[window.index(before: last)], window[last]) { return index }
                index = last
            }
        }
        return nil
    }
}
