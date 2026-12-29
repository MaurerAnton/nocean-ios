// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// How a search query is matched against notes, matching upstream `NoteSearchMode`.
public enum NoteSearchMode: String, Codable, CaseIterable, Sendable {
    case plain = "PLAIN"
    case fuzzy = "FUZZY"
    case regex = "REGEX"

    public var label: String {
        switch self {
        case .plain: return "Plain"
        case .fuzzy: return "Fuzzy"
        case .regex: return "Regex"
        }
    }

    public var badge: String {
        switch self {
        case .plain: return "ABC"
        case .fuzzy: return "~"
        case .regex: return ".*"
        }
    }

    public var hint: String {
        switch self {
        case .plain: return "Search notes"
        case .fuzzy: return "Fuzzy search"
        case .regex: return "Regular expression"
        }
    }

    public func next() -> NoteSearchMode {
        let all = NoteSearchMode.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }

    public static func byName(_ name: String?) -> NoteSearchMode {
        guard let name = name else { return .plain }
        return NoteSearchMode(rawValue: name) ?? .plain
    }
}

/// The outcome of a search: the notes to show, plus the regex error to surface if there was one.
public struct NoteSearchResult: Equatable, Sendable {
    public let notes: [Note]
    public let error: String?

    public init(notes: [Note], error: String? = nil) {
        self.notes = notes
        self.error = error
    }
}

private let titleBonus = 40
private let fuzzyLimit = 4000

/// Filters `notes` by `query` using Plain, Fuzzy, or Regex mode.
/// The input list is already pinned-first / newest-first; Plain and Regex keep that order,
/// while Fuzzy re-ranks by match quality with pinned notes still held at the front.
public func searchNotes(notes: [Note], query: String, mode: NoteSearchMode) -> NoteSearchResult {
    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return NoteSearchResult(notes: notes)
    }
    switch mode {
    case .plain:
        let needle = query.lowercased()
        let filtered = notes.filter { note in
            note.title.lowercased().contains(needle) || note.body.text.lowercased().contains(needle)
        }
        return NoteSearchResult(notes: filtered)

    case .regex:
        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: query, options: [.caseInsensitive])
        } catch {
            return NoteSearchResult(notes: [], error: "Invalid pattern")
        }
        let filtered = notes.filter { note in
            matchesRegex(regex, in: note.title) || matchesRegex(regex, in: note.body.text)
        }
        return NoteSearchResult(notes: filtered)

    case .fuzzy:
        var scored: [(note: Note, score: Int)] = []
        scored.reserveCapacity(notes.count)
        for note in notes {
            let titleScore = fuzzyScore(haystack: note.title, query: query).map { $0 + titleBonus }
            let bodyScore = fuzzyScore(haystack: note.body.text, query: query)
            let candidates = [titleScore, bodyScore].compactMap { $0 }
            guard let best = candidates.max() else { continue }
            scored.append((note, best))
        }
        let sorted = scored.sorted { lhs, rhs in
            if lhs.note.pinned != rhs.note.pinned {
                return lhs.note.pinned && !rhs.note.pinned
            }
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.note.updatedAt != rhs.note.updatedAt {
                return lhs.note.updatedAt > rhs.note.updatedAt
            }
            return lhs.note.id < rhs.note.id
        }.map(\.note)
        return NoteSearchResult(notes: sorted)
    }
}

private func matchesRegex(_ regex: NSRegularExpression, in text: String) -> Bool {
    let ns = text as NSString
    let range = NSRange(location: 0, length: ns.length)
    return regex.firstMatch(in: text, options: [], range: range) != nil
}

/// Scores a subsequence match of `query` in `haystack`, or returns nil when characters don't appear in order.
/// Higher is better: adjacent matches and matches at a word start score more, and gaps cost slightly.
public func fuzzyScore(haystack: String, query: String) -> Int? {
    if query.isEmpty { return 0 }
    let text = haystack.count > fuzzyLimit ? String(haystack.prefix(fuzzyLimit)) : haystack
    if text.isEmpty { return nil }

    let chars = Array(text)
    let folded = Array(text.lowercased())
    let count = min(chars.count, folded.count)

    var score = 0
    var run = 0
    var at = -1
    var first = -1

    for needleScalar in query.unicodeScalars {
        if CharacterSet.whitespacesAndNewlines.contains(needleScalar) { continue }
        let needle = needleScalar
        var found = -1
        var cursor = at + 1
        while cursor < count {
            let ch = folded[cursor]
            let lowerScalar = String(ch).lowercased().unicodeScalars.first ?? ch
            if lowerScalar == needle || ch == Character(needle) {
                found = cursor
                break
            }
            cursor += 1
        }
        guard found >= 0 else { return nil }
        let gap = found - at - 1
        if at >= 0 && gap == 0 {
            run += 1
            score += 8 + run * 4
        } else {
            run = 0
            let boundary = found == 0 || !chars[found - 1].isLetter && !chars[found - 1].isNumber
            score += boundary ? 10 : 3
            score -= min(gap, 12)
        }
        if first < 0 { first = found }
        at = found
    }
    if first < 0 { return 0 }
    return score + max(0, 12 - first / 8)
}
