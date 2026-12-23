/// Cuts a short excerpt out of a passage, keeping track of which parts matched.
public enum Snippet {
    public struct Piece: Sendable, Equatable {
        public let text: String
        public let isMatch: Bool
    }

    static func pieces(marked: String) -> [Piece] {
        var result: [Piece] = []
        var current = ""
        var inside = false
        for character in marked {
            if character == "\u{2}" || character == "\u{3}" {
                if !current.isEmpty { result.append(Piece(text: current, isMatch: inside)) }
                current = ""
                inside = character == "\u{2}"
            } else {
                current.append(character.isNewline || character == "\t" ? " " : character)
            }
        }
        if !current.isEmpty { result.append(Piece(text: current, isMatch: inside)) }
        return result
    }

    public static func matchedWords(marked: String) -> [String] {
        var seen: Set<String> = []
        return pieces(marked: marked).filter(\.isMatch).map { $0.text.lowercased() }.filter { seen.insert($0).inserted }
    }

    public static func make(marked: String, lead: Int = 60, length: Int = 220) -> [Piece] {
        var all = pieces(marked: marked)
        // Start a little before the first match so it is visible.
        if let first = all.firstIndex(where: \.isMatch), first > 0 {
            let before = all[..<first].map(\.text).joined()
            if before.count > lead {
                // Drop the partial word the cut leaves at the front.
                let tail = before.suffix(lead).drop { $0 != " " }.drop { $0 == " " }
                all.replaceSubrange(..<first, with: [Piece(text: "…" + tail, isMatch: false)])
            }
        }
        var result: [Piece] = []
        var room = length
        for piece in all {
            if piece.text.count <= room {
                result.append(piece)
                room -= piece.text.count
            } else {
                result.append(Piece(text: piece.text.prefix(room) + "…", isMatch: piece.isMatch))
                break
            }
        }
        return result
    }
}
