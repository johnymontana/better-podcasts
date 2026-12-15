import Foundation
import NaturalLanguage

struct EmbeddingSpace: Equatable, Sendable {
    let encoder: String
    let revision: Int
    let language: String
    let width: Int
    let tokenizer: String
    let pooling: String
    let preprocessing: String

    var fingerprint: String {
        let fields = [encoder, String(revision), language, String(width), tokenizer, pooling, preprocessing]
        return fields.map { "\($0.utf8.count):\($0)" }.joined()
    }
}

protocol EmbeddingProvider: Sendable {
    func space(for language: String) async -> EmbeddingSpace?
    func vector(for text: String, in space: EmbeddingSpace) async throws -> [Float]?
}

// Use only the local sentence model. No contextual asset or download requests.
actor SentenceEmbeddings: EmbeddingProvider {
    private var model: NLEmbedding?

    func space(for language: String) -> EmbeddingSpace? {
        let locale = NLLanguage(rawValue: language)
        let revision = NLEmbedding.currentSentenceEmbeddingRevision(for: locale)
        guard NLEmbedding.supportedSentenceEmbeddingRevisions(for: locale).contains(revision) else { return nil }
        if model?.language != locale || model?.revision != revision {
            model = NLEmbedding.sentenceEmbedding(for: locale, revision: revision)
        }
        guard let model, model.language == locale, model.revision == revision else { return nil }
        return EmbeddingSpace(encoder: "Apple.NLEmbedding.sentence", revision: revision,
                              language: language, width: model.dimension,
                              tokenizer: "system", pooling: "sentence", preprocessing: "NFC-v1")
    }

    func vector(for text: String, in space: EmbeddingSpace) -> [Float]? {
        guard self.space(for: space.language) == space else { return nil }
        return model?.vector(for: text)?.map(Float.init)
    }
}
