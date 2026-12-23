import PrivateSearchCore
@preconcurrency import QuickLookThumbnailing
import SwiftUI

struct ResultRow: View {
    let result: SearchResult
    @State private var thumbnail: NSImage?

    private var name: String { (result.path as NSString).lastPathComponent }
    private var title: String { result.page.map { "\(name), page \($0)" } ?? name }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: thumbnail ?? NSWorkspace.shared.icon(forFile: result.path))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(snippet).lineLimit(2)
                Text(result.reason).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(result.snippet.map(\.text).joined()). \(result.reason)")
        .task(id: result.path) { await loadThumbnail() }
    }

    /// Matched words are bold rather than coloured, so they stand out in both appearances and on selection.
    private var snippet: AttributedString {
        result.snippet.reduce(into: AttributedString()) { text, piece in
            var part = AttributedString(piece.text)
            if piece.isMatch { part.inlinePresentationIntent = .stronglyEmphasized }
            text += part
        }
    }

    private func loadThumbnail() async {
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: result.path), size: CGSize(width: 56, height: 56), scale: 2,
            representationTypes: .thumbnail)
        thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
}
