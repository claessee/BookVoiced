import Foundation

struct BookSection: Codable, Identifiable, Sendable {
    let index: Int
    let title: String
    let titleSource: String
    let charCount: Int
    let text: String
    let href: String
    var id: Int { index }
}

struct NarrationVoice: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let detail: String
}

/// The Python CLI owns these values. Swift only renders its JSONL protocol.
struct ConverterEvent: Decodable, Sendable {
    let event: String
    var title: String?
    var author: String?
    var language: String?
    var characterCount: Int?
    var chapters: [BookSection]?
    var warnings: [String]?
    var excluded: [String]?
    var coverBase64: String?
    var voices: [NarrationVoice]?
    var languages: [String]?
    var phase: String?
    var message: String?
    var current: Double?
    var total: Double?
    var path: String?
    var chapterTitle: String?
    var text: String?
    var durationSeconds: Double?

    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Self.self, from: data)
    }
}

struct ProcessResult: Sendable {
    let status: Int32
    let diagnostic: String
    let cancelled: Bool
}
