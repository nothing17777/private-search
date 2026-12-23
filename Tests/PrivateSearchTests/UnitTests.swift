import Foundation
import ImageIO
import Testing
@testable import PrivateSearchCore

@Suite struct ChunkerTests {
    static let samples = [
        "", "short", String(repeating: "x", count: 1234),
        String(repeating: "One sentence here. ", count: 100),
        String(repeating: "Paragraph of text\nwith lines.\n\n", count: 60),
        String(repeating: "héllo 👩‍👩‍👧 wörld ", count: 200),
        "start " + String(repeating: "y", count: 700) + " end",
    ]

    /// Every character is inside some passage, passages move forward and none is too long.
    @Test(arguments: samples) func losesNothing(text: String) {
        let ranges = Chunker.ranges(in: text, size: 100, overlap: 30)
        var covered = text.startIndex
        for range in ranges {
            #expect(range.lowerBound <= covered)
            #expect(range.upperBound > covered)
            #expect(text[range].count <= 100)
            covered = range.upperBound
        }
        #expect(covered == text.endIndex)
    }

    @Test func passagesOverlapAndEndAtSentences() {
        let text = String(repeating: "The cat sat on the mat. ", count: 40)
        let ranges = Chunker.ranges(in: text, size: 100, overlap: 30)
        for (first, second) in zip(ranges, ranges.dropFirst()) {
            #expect(second.lowerBound < first.upperBound)
            #expect(text[first].hasSuffix(". "))
        }
    }

    @Test func blankTextHasNoPassages() {
        #expect(Chunker.split("  \n\n  ").isEmpty)
    }
}

@Suite struct RankingTests {
    @Test func fusionRewardsAgreement() {
        let fused = Fusion.reciprocalRank([[1, 2, 3], [3, 4, 1]])
        #expect(fused.map(\.id) == [1, 3, 2, 4])
        #expect(abs(fused[0].score - (1.0 / 61 + 1.0 / 63)) < 1e-12)
    }

    @Test func fusionBreaksTiesById() {
        #expect(Fusion.reciprocalRank([[9], [5]]).map(\.id) == [5, 9])
    }

    @Test func queryIsQuotedAndStopWordsDropped() {
        #expect(Query.ftsExpression("How do I fix the \"wheel\" AND (tire)*?") == #""fix" OR "wheel" OR "tire""#)
        #expect(Query.ftsExpression("to be") == #""to" OR "be""#)
        #expect(Query.ftsExpression(" ?! ") == nil)
    }

    @Test func quantizingKeepsSimilarity() {
        var random = SystemRandomNumberGenerator()
        let a = Vectors.normalized((0..<512).map { _ in Float.random(in: -1...1, using: &random) })
        let decoded = Vectors.decode(Vectors.encode(a))
        #expect(Vectors.similarities(matrix: decoded, query: a)[0] > 0.999)
    }

    @Test func similaritiesAreOnePerRow() {
        #expect(Vectors.similarities(matrix: [1, 0, 0, 1, 0.6, 0.8], query: [1, 0]) == [1, 0, 0.6])
        #expect(Vectors.similarities(matrix: [], query: [1, 0]).isEmpty)
    }

    @Test func metrics() {
        let m = Metrics(ranks: [1, 2, 10, nil])
        #expect(m.recallAt5 == 0.5)
        #expect(abs(m.meanReciprocalRank - 0.4) < 1e-12)
    }

    @Test func snippetKeepsTheMatchVisible() {
        let marked = String(repeating: "filler ", count: 50) + "the \u{2}needle\u{3} here"
        let pieces = Snippet.make(marked: marked)
        #expect(pieces.first?.text.hasPrefix("…filler") == true)
        #expect(pieces.contains { $0.isMatch && $0.text == "needle" })
        #expect(Snippet.matchedWords(marked: marked) == ["needle"])
    }
}

@Suite struct ExtractorTests {
    @Test func decodesOldEncodingsAndRejectsBinary() throws {
        #expect(try Extractor.plainText(Data([0x63, 0x61, 0x66, 0xE9])) == "café")
        #expect(try Extractor.plainText("hi".data(using: .utf16)!) == "hi")
        #expect(throws: ExtractionError.self) { try Extractor.plainText(Data([1, 0, 2])) }
    }

    @Test(arguments: ["png", "jpg", "heic", "pdf"]) func readsRenderedText(format: String) async throws {
        let box = try await Sandbox()
        defer { box.cleanUp() }
        let path = box.path("sample." + format)
        try SampleMedia.write(lines: ["Quarterly zebra report", "Total 4821"], to: URL(fileURLWithPath: path))
        let pages = try await Extractor.extract(path: path, kind: try #require(FileKind(path: path)))
        let text = pages.map(\.text).joined()
        #expect(text.contains("zebra") && text.contains("4821"))
        #expect(pages.first?.page == (format == "pdf" ? 1 : nil))
    }

    /// Little text sends the image through Vision's classifier as well; the writing must survive that.
    @Test func keepsShortTextFromAPicture() async throws {
        let box = try await Sandbox()
        defer { box.cleanUp() }
        let path = box.path("short.png")
        try SampleMedia.write(lines: ["PLATE 7XYZ"], to: URL(fileURLWithPath: path))
        #expect(try await Extractor.extract(path: path, kind: .image)[0].text.contains("7XYZ"))
    }

    /// A scanned PDF has a picture on the page and no text layer, so it has to go through OCR.
    @Test func readsScannedPDFPages() async throws {
        let box = try await Sandbox()
        defer { box.cleanUp() }
        let picture = URL(fileURLWithPath: box.path("scan.png"))
        try SampleMedia.write(lines: ["Scanned giraffe invoice"], to: picture)
        let source = try #require(CGImageSourceCreateWithURL(picture as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))

        var page = CGRect(x: 0, y: 0, width: 600, height: 400)
        let path = box.path("scan.pdf")
        let context = try #require(CGContext(URL(fileURLWithPath: path) as CFURL, mediaBox: &page, nil))
        context.beginPDFPage(nil)
        context.draw(image, in: page)
        context.endPDFPage()
        context.closePDF()

        #expect(try await Extractor.extract(path: path, kind: .pdf)[0].text.contains("giraffe"))
    }
}
