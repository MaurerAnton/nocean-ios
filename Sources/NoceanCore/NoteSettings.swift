// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Card date formats, matching upstream `CardDate`.
public enum CardDate: String, Codable, CaseIterable, Sendable {
    case smart = "SMART"
    case day = "DAY"
    case month = "MONTH"
    case iso = "ISO"

    public var label: String {
        switch self {
        case .smart: return "Smart"
        case .day: return "DD/MM/YYYY"
        case .month: return "MM/DD/YYYY"
        case .iso: return "YYYY-MM-DD"
        }
    }

    public var pattern: String? {
        switch self {
        case .smart: return nil
        case .day: return "dd/MM/yyyy"
        case .month: return "MM/dd/yyyy"
        case .iso: return "yyyy-MM-dd"
        }
    }

    public func format(timeMillis: Int64, locale: Locale = Locale(identifier: "en_US_POSIX"), timeZone: TimeZone = .current) -> String {
        guard let pattern = pattern else {
            return formatNoceanTime(timeMillis: timeMillis, locale: locale, timeZone: timeZone)
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        let date = Date(timeIntervalSince1970: Double(timeMillis) / 1000.0)
        return formatter.string(from: date).uppercased(with: locale)
    }
}

/// Sort orders for the main notes list; pinned notes always remain first.
public enum NoteOrder: String, Codable, CaseIterable, Sendable {
    case edited = "EDITED"
    case created = "CREATED"
    case oldest = "OLDEST"
    case title = "TITLE"

    public var label: String {
        switch self {
        case .edited: return "Recently edited"
        case .created: return "Newest created"
        case .oldest: return "Oldest created"
        case .title: return "Title A–Z"
        }
    }

    /// Sorts notes with pinned notes first, then by the selected order comparator.
    public func compare(_ lhs: Note, _ rhs: Note) -> Bool {
        if lhs.pinned != rhs.pinned {
            return lhs.pinned && !rhs.pinned
        }
        switch self {
        case .edited:
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id < rhs.id
        case .created:
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id < rhs.id
        case .oldest:
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id < rhs.id
        case .title:
            let lt = lhs.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let rt = rhs.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let a = lt.lowercased()
            let b = rt.lowercased()
            if a != b { return a < b }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id < rhs.id
        }
    }

    public func sort(_ notes: [Note]) -> [Note] {
        notes.sorted { compare($0, $1) }
    }
}

/// User display preferences, matching all 7 fields of upstream `NoteSettings`.
public struct NoteSettings: Equatable, Codable, Sendable {
    public var list: Bool
    public var textSize: Int
    public var date: CardDate
    public var prompt: Bool
    public var order: NoteOrder
    public var titleLines: Int
    public var previewLines: Int

    public init(
        list: Bool = false,
        textSize: Int = 17,
        date: CardDate = .smart,
        prompt: Bool = false,
        order: NoteOrder = .edited,
        titleLines: Int = 2,
        previewLines: Int = 7
    ) {
        self.list = list
        self.textSize = textSize
        self.date = date
        self.prompt = prompt
        self.order = order
        self.titleLines = titleLines
        self.previewLines = previewLines
    }

    public static let textSizeRange = 13...25
    public static let titleLinesRange = 1...5
    public static let previewLinesRange = 1...15

    public func clamped() -> NoteSettings {
        var copy = self
        copy.textSize = min(max(textSize, Self.textSizeRange.lowerBound), Self.textSizeRange.upperBound)
        copy.titleLines = min(max(titleLines, Self.titleLinesRange.lowerBound), Self.titleLinesRange.upperBound)
        copy.previewLines = min(max(previewLines, Self.previewLinesRange.lowerBound), Self.previewLinesRange.upperBound)
        return copy
    }
}

/// Persistence helper for `NoteSettings` backed by `UserDefaults`.
public final class SettingsStore {
    private let defaults: UserDefaults
    private let prefix: String

    public static let shared = SettingsStore()

    public init(defaults: UserDefaults = .standard, prefix: String = "nocean.settings.") {
        self.defaults = defaults
        self.prefix = prefix
    }

    public func loadSettings() -> NoteSettings {
        let list = defaults.object(forKey: prefix + "list") != nil
            ? defaults.bool(forKey: prefix + "list")
            : false
        let textSize = defaults.object(forKey: prefix + "textSize") != nil
            ? defaults.integer(forKey: prefix + "textSize")
            : 17
        let dateName = defaults.string(forKey: prefix + "date")
        let date = dateName.flatMap(CardDate.init(rawValue:)) ?? .smart
        let prompt = defaults.object(forKey: prefix + "prompt") != nil
            ? defaults.bool(forKey: prefix + "prompt")
            : false
        let orderName = defaults.string(forKey: prefix + "order")
        let order = orderName.flatMap(NoteOrder.init(rawValue:)) ?? .edited
        let titleLines = defaults.object(forKey: prefix + "titleLines") != nil
            ? defaults.integer(forKey: prefix + "titleLines")
            : 2
        let previewLines = defaults.object(forKey: prefix + "previewLines") != nil
            ? defaults.integer(forKey: prefix + "previewLines")
            : 7
        return NoteSettings(
            list: list,
            textSize: textSize,
            date: date,
            prompt: prompt,
            order: order,
            titleLines: titleLines,
            previewLines: previewLines
        ).clamped()
    }

    public func saveSettings(_ settings: NoteSettings) {
        let s = settings.clamped()
        defaults.set(s.list, forKey: prefix + "list")
        defaults.set(s.textSize, forKey: prefix + "textSize")
        defaults.set(s.date.rawValue, forKey: prefix + "date")
        defaults.set(s.prompt, forKey: prefix + "prompt")
        defaults.set(s.order.rawValue, forKey: prefix + "order")
        defaults.set(s.titleLines, forKey: prefix + "titleLines")
        defaults.set(s.previewLines, forKey: prefix + "previewLines")
    }
}

/// Checks whether draft content differs from stored note content, matching upstream `hasChanges`.
public func hasChanges(saved: Note?, title: String, body: RichBody) -> Bool {
    if let saved = saved {
        return saved.title != title || saved.body != body
    }
    return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || !body.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

/// Smart date formatting matching upstream `formatTime` (`TODAY HH:mm`, `MMM d`, `MMM d, yyyy`).
public func formatNoceanTime(
    timeMillis: Int64,
    nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0),
    locale: Locale = Locale(identifier: "en_US_POSIX"),
    timeZone: TimeZone = .current
) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let date = Date(timeIntervalSince1970: Double(timeMillis) / 1000.0)
    let now = Date(timeIntervalSince1970: Double(nowMillis) / 1000.0)
    let dateComps = calendar.dateComponents([.year, .day], from: date)
    let nowComps = calendar.dateComponents([.year, .day], from: now)

    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.timeZone = timeZone

    if dateComps.year == nowComps.year && dateComps.day == nowComps.day {
        formatter.dateFormat = "HH:mm"
        return "TODAY \(formatter.string(from: date))"
    }
    if dateComps.year == nowComps.year {
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date).uppercased(with: locale)
    }
    formatter.dateFormat = "MMM d, yyyy"
    return formatter.string(from: date).uppercased(with: locale)
}

/// Full date formatting matching `MMM d, yyyy · HH:mm` used on the note Info screen.
public func formatNoceanFullDate(
    timeMillis: Int64,
    locale: Locale = Locale(identifier: "en_US_POSIX"),
    timeZone: TimeZone = .current
) -> String {
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.timeZone = timeZone
    formatter.dateFormat = "MMM d, yyyy · HH:mm"
    let date = Date(timeIntervalSince1970: Double(timeMillis) / 1000.0)
    return formatter.string(from: date)
}
