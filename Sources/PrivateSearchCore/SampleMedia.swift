import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draws text into images and PDFs, so tests and the evaluation need no real photos or documents.
public enum SampleMedia {
    public static func write(lines: [String], to url: URL) throws {
        let isPDF = url.pathExtension == "pdf"
        var box = CGRect(x: 0, y: 0, width: isPDF ? 612 : 1200, height: isPDF ? 792 : 800)
        let fontSize: CGFloat = isPDF ? 14 : 42
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)

        func draw(in context: CGContext) {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(box)
            context.setFillColor(gray: 0.05, alpha: 1)
            let attributes: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorFromContextAttributeName as String): true,
            ]
            var y = box.height - fontSize * 3
            for line in wrap(lines, width: isPDF ? 70 : 48) {
                context.textPosition = CGPoint(x: fontSize * 2, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attributes)), context)
                y -= fontSize * 1.8
            }
        }

        let failure = ExtractionError(description: "cannot write \(url.path)")
        if isPDF {
            guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw failure }
            context.beginPDFPage(nil)
            draw(in: context)
            context.endPDFPage()
            context.closePDF()
            return
        }
        let type: UTType = url.pathExtension == "png" ? .png : url.pathExtension == "heic" ? .heic : .jpeg
        guard let context = CGContext(
                data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw failure }
        draw(in: context)
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        else { throw failure }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw failure }
    }

    private static func wrap(_ lines: [String], width: Int) -> [String] {
        lines.flatMap { line in
            var rows = [""]
            for word in line.split(separator: " ") {
                if !rows[rows.count - 1].isEmpty && rows[rows.count - 1].count + word.count >= width { rows.append("") }
                rows[rows.count - 1] += (rows[rows.count - 1].isEmpty ? "" : " ") + word
            }
            return rows
        }
    }

    /// Copies the text documents of an evaluation folder into `output` and renders its images and PDFs there.
    public static func buildCorpus(evaluationFolder: URL, output: URL) throws {
        let files = FileManager.default
        try? files.removeItem(at: output)
        try files.createDirectory(at: output, withIntermediateDirectories: true)
        let corpus = evaluationFolder.appendingPathComponent("corpus")
        for name in try files.contentsOfDirectory(atPath: corpus.path) {
            try files.copyItem(at: corpus.appendingPathComponent(name), to: output.appendingPathComponent(name))
        }
        let rendered = try String(contentsOf: evaluationFolder.appendingPathComponent("rendered.tsv"), encoding: .utf8)
        for row in rendered.split(separator: "\n") {
            let columns = row.split(separator: "\t").map(String.init)
            try write(lines: columns[1].split(separator: "|").map(String.init),
                      to: output.appendingPathComponent(columns[0]))
        }
    }
}
