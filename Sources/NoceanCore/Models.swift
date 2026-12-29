// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Object replacement character (`U+FFFC`) that stands in for an inline media item.
public let MEDIA_CHAR: Character = "\u{FFFC}"
public let MEDIA_CHAR_STRING: String = "\u{FFFC}"

/// Inline media kinds supported by Nocean, matching upstream `MediaKind`.
public enum MediaKind: String, Codable, CaseIterable, Sendable {
    case image = "image"
    case video = "video"
    case audio = "audio"

    public static let typeNames: Set<String> = Set(MediaKind.allCases.map(\.typeName))

    public var typeName: String { rawValue }

    public static func fromTypeName(_ name: String) -> MediaKind? {
        MediaKind(rawValue: name)
    }

    public static func fromMime(_ mime: String?) -> MediaKind? {
        guard let mime = mime?.lowercased() else { return nil }
        if mime.hasPrefix("image/") { return .image }
        if mime.hasPrefix("video/") { return .video }
        if mime.hasPrefix("audio/") { return .audio }
        return nil
    }
}

/// A style range over plain text; compatible with Nocean's JSON `SpanData` format.
///
/// `type` values: `"bold"` | `"italic"` | `"font"` (`value` = font id) |
/// `"heading"` (`value` = `"1"`..`"3"`) | `"image"` / `"video"` / `"audio"`
/// (`value` = stored file name, `label` = original display name).
public struct SpanData: Codable, Equatable, Hashable, Sendable {
    public let type: String
    public let start: Int
    public let end: Int
    public let value: String?
    public let label: String?

    public init(type: String, start: Int, end: Int, value: String? = nil, label: String? = nil) {
        self.type = type
        self.start = start
        self.end = end
        self.value = value
        self.label = label
    }

    public var isMedia: Bool {
        MediaKind.typeNames.contains(type)
    }

    public var mediaKind: MediaKind? {
        MediaKind.fromTypeName(type)
    }

    /// Validates that the span fits inside a UTF-16 text length and has non-negative range.
    public func isValid(forUTF16Length length: Int) -> Bool {
        start >= 0 && end >= start && end <= length
    }
}

/// Plain text plus a list of style ranges; the on-disk rich text format.
public struct RichBody: Codable, Equatable, Hashable, Sendable {
    public var text: String
    public var spans: [SpanData]

    public init(text: String = "", spans: [SpanData] = []) {
        self.text = text
        self.spans = spans
    }

    enum CodingKeys: String, CodingKey {
        case text
        case spans
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        self.spans = try container.decodeIfPresent([SpanData].self, forKey: .spans) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(text, forKey: .text)
        try container.encode(spans, forKey: .spans)
    }

    /// Drops spans that don't fit the text so a malformed backup can't crash the editor.
    public func sanitized() -> RichBody {
        let len = text.utf16.count
        let validSpans = spans.filter { $0.isValid(forUTF16Length: len) }
        return RichBody(text: text, spans: validSpans)
    }

    /// Plain-text preview without media placeholder characters.
    public var plainTextWithoutMedia: String {
        text.replacingOccurrences(of: MEDIA_CHAR_STRING, with: "")
    }

    /// Text split by UTF-16 offsets, matching Android/Kotlin `String.length` indexing.
    public var utf16Length: Int {
        text.utf16.count
    }
}

/// A single offline note, matching every field of upstream `Note`.
public struct Note: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var title: String
    public var body: RichBody
    public var createdAt: Int64
    public var updatedAt: Int64
    /// Pinned notes sort ahead of every unpinned note, still newest-edited first among themselves.
    public var pinned: Bool
    public var deletedAt: Int64?

    public init(
        id: String,
        title: String = "",
        body: RichBody = RichBody(),
        createdAt: Int64,
        updatedAt: Int64,
        pinned: Bool = false,
        deletedAt: Int64? = nil
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.pinned = pinned
        self.deletedAt = deletedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case body
        case createdAt
        case updatedAt
        case pinned
        case deletedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.body = try container.decodeIfPresent(RichBody.self, forKey: .body) ?? RichBody()
        self.createdAt = try container.decode(Int64.self, forKey: .createdAt)
        self.updatedAt = try container.decode(Int64.self, forKey: .updatedAt)
        self.pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        self.deletedAt = try container.decodeIfPresent(Int64.self, forKey: .deletedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(body, forKey: .body)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(pinned, forKey: .pinned)
        try container.encodeIfPresent(deletedAt, forKey: .deletedAt)
    }

    public var isBlank: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && body.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Plain-text preview without media placeholder characters; capped at 600 characters.
    public var preview: String {
        let capped = String(body.text.prefix(600))
        return capped.replacingOccurrences(of: MEDIA_CHAR_STRING, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var mediaCount: Int {
        body.spans.filter { MediaKind.typeNames.contains($0.type) }.count
    }

    public func mediaFiles() -> Set<String> {
        Set(body.spans.compactMap { span -> String? in
            guard MediaKind.typeNames.contains(span.type) else { return nil }
            return span.value
        })
    }
}

/// Shared JSON coder compatible with Kotlin kotlinx.serialization `NoteRepository.json`.
public enum NoceanJSON {
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    public static let decoder: JSONDecoder = JSONDecoder()

    public static func encodeNote(_ note: Note) throws -> Data {
        try encoder.encode(note)
    }

    public static func decodeNote(from data: Data) throws -> Note {
        try decoder.decode(Note.self, from: data)
    }

    public static func encodeString<T: Encodable>(_ value: T) throws -> String {
        let data = try encoder.encode(value)
        return String(decoding: data, as: UTF8.self)
    }

    public static func decodeString<T: Decodable>(_ type: T.Type, from string: String) throws -> T {
        try decoder.decode(type, from: Data(string.utf8))
    }
}
