import Accelerate
import NaturalLanguage

/// Turns text into a unit-length vector with Apple's on-device English sentence model.
public actor Embedder {
    private let model: NLEmbedding
    public nonisolated let dimension: Int
    public nonisolated let revision: Int

    public init() throws {
        guard let model = NLEmbedding.sentenceEmbedding(for: .english) else {
            throw ExtractionError(description: "The on-device English embedding model is not available on this Mac.")
        }
        self.model = model
        dimension = model.dimension
        revision = model.revision
    }

    /// Returns nil for text the model has no vector for.
    public func vector(for text: String) -> [Float]? {
        // Line breaks from OCR and hard-wrapped files are layout, not meaning.
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !flat.isEmpty, let raw = model.vector(for: flat) else { return nil }
        return Vectors.normalized(raw.map(Float.init))
    }
}

public enum Vectors {
    public static func normalized(_ v: [Float]) -> [Float] {
        let length = sqrt(vDSP.sumOfSquares(v))
        return length > 0 ? vDSP.divide(v, length) : v
    }

    /// One byte per dimension: a quarter of the size of Float32. The largest component maps to 127;
    /// the scale need not be stored because `decode` restores unit length.
    public static func encode(_ v: [Float]) -> [Int8] {
        let peak = vDSP.maximumMagnitude(v)
        guard peak > 0 else { return [Int8](repeating: 0, count: v.count) }
        return v.map { Int8(($0 / peak * 127).rounded()) }
    }

    public static func decode(_ bytes: [Int8]) -> [Float] {
        var out = [Float](repeating: 0, count: bytes.count)
        vDSP.convertElements(of: bytes, to: &out)
        return normalized(out)
    }

    /// Cosine similarity of `query` against every row of a row-major matrix of unit vectors.
    public static func similarities(matrix: [Float], query: [Float]) -> [Float] {
        let rows = query.isEmpty ? 0 : matrix.count / query.count
        var out = [Float](repeating: 0, count: rows)
        guard rows > 0 else { return out }
        vDSP_mmul(matrix, 1, query, 1, &out, 1, vDSP_Length(rows), 1, vDSP_Length(query.count))
        return out
    }
}
