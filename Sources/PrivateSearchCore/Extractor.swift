import Foundation
import ImageIO
import PDFKit
import Vision
import os

public enum FileKind: Sendable {
    case text, pdf, image

    static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "csv", "json", "yaml", "yml", "xml", "html", "css",
        "swift", "py", "js", "ts", "jsx", "tsx", "java", "kt", "c", "h", "cpp", "hpp", "m",
        "go", "rs", "rb", "php", "sh", "sql", "r", "scala", "tex",
    ]

    public init?(path: String) {
        let ext = (path as NSString).pathExtension.lowercased()
        if Self.textExtensions.contains(ext) { self = .text }
        else if ext == "pdf" { self = .pdf }
        else if ["png", "jpg", "jpeg", "heic"].contains(ext) { self = .image }
        else { return nil }
    }

    /// Bigger files are reported as skipped, not silently truncated.
    public var byteLimit: Int {
        switch self {
        case .text: 5_000_000
        case .pdf: 100_000_000
        case .image: 50_000_000
        }
    }
}

public struct PageText: Sendable {
    public let text: String
    public let page: Int?  // set for PDFs only
}

/// A problem worth showing to the user as it is.
public struct ExtractionError: Error, CustomStringConvertible {
    public let description: String

    public init(description: String) { self.description = description }
}

public enum Extractor {
    private static let queue = DispatchQueue(label: "PrivateSearch.extract", attributes: .concurrent)

    /// Vision blocks the thread it is called on until other work finishes. Swift has only one task
    /// thread per core, so calling it from a task can freeze a Mac with few cores. This uses
    /// Dispatch's own threads instead.
    public static func extract(path: String, kind: FileKind) async throws -> [PageText] {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(with: Result {
                        try read(path: path, kind: kind) { cancelled.withLock { $0 } }
                    })
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private static func read(path: String, kind: FileKind, isCancelled: () -> Bool) throws -> [PageText] {
        let url = URL(fileURLWithPath: path)
        switch kind {
        case .text: return [PageText(text: try plainText(Data(contentsOf: url)), page: nil)]
        case .pdf: return try pdfPages(url, isCancelled: isCancelled)
        case .image: return [PageText(text: try imageText(url), page: nil)]
        }
    }

    static func plainText(_ data: Data) throws -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) {
            return text
        }
        if data.contains(0) { throw ExtractionError(description: "looks like a binary file") }
        // Latin-1 maps every byte to a character, so old files stay searchable.
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func pdfPages(_ url: URL, isCancelled: () -> Bool) throws -> [PageText] {
        guard let document = PDFDocument(url: url) else { throw ExtractionError(description: "not a readable PDF") }
        if document.isLocked { throw ExtractionError(description: "password protected") }
        var pages: [PageText] = []
        for number in 0..<document.pageCount {
            if isCancelled() { throw CancellationError() }
            guard let page = document.page(at: number) else { continue }
            var text = page.string ?? ""
            if text.allSatisfy(\.isWhitespace) {  // a scanned page: read it like a picture
                let image = page.thumbnail(of: CGSize(width: 2000, height: 2000), for: .mediaBox)
                if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    text = try recognizeText(in: cgImage)
                }
            }
            pages.append(PageText(text: text, page: number + 1))
        }
        return pages
    }

    private static func imageText(_ url: URL) throws -> String {
        // Decoding through a thumbnail caps memory use and applies the camera's rotation.
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else { throw ExtractionError(description: "not a readable image") }

        let text = try recognizeText(in: image)
        // A photo with little writing in it is described by what Vision sees instead.
        guard text.count < 40 else { return text }
        let labels = try classify(image)
        if labels.isEmpty { return text }
        return text + "\nPicture of: " + labels.joined(separator: ", ")
    }

    private static func recognizeText(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func classify(_ image: CGImage) throws -> [String] {
        let request = VNClassifyImageRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? [])
            .filter { $0.hasMinimumPrecision(0.7, forRecall: 0.01) }
            .prefix(8)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
    }
}
