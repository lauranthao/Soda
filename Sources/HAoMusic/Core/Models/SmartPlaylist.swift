import Foundation

/// Smart Playlist (Phase 5, 0.2.0): a local-only dynamic playlist.
///
/// A smart playlist is a saved set of rules, not a saved list of songs:
/// the matching tracks are re-evaluated against the data on the device
/// every time the library changes. Nothing here talks to a platform —
/// there is no remote smart-playlist API to assume, and the five
/// platforms do not share one. The candidate pool is assembled by
/// `SmartPlaylistStore` from local music, downloads, the liked-songs
/// snapshot (when one is cached on disk) and the recently-played list
/// (when it has been loaded).
///
/// Rules only use data that really exists on the device (see
/// `SmartPlaylistField`). The play-count field is backed by the local
/// `PlayCountStore` (Phase 4, 0.3.0): every in-app track start adds
/// one count, so a rule can test real plays without inventing data.
/// `PlayRecordItem.playCount` stays platform ranking data, and
/// `PlaybackHistoryReporter` only reports plays to the platform —
/// neither feeds this field.
enum SmartPlaylistMatchMode: String, Codable, CaseIterable {
    /// Every rule must match.
    case all
    /// Any one rule matching is enough.
    case any

    var displayName: String {
        switch self {
        case .all: return String(localized: "全部满足")
        case .any: return String(localized: "任一满足")
        }
    }
}

/// Order of the smart-playlist list (Phase 7, 0.2.0). `.created` is the
/// save order — the Phase 5 behaviour, and the default.
enum SmartPlaylistSortOrder: String, Codable, CaseIterable, Identifiable {
    /// Saved order (creation order).
    case created
    /// By localized name.
    case name
    /// By live match count, most first.
    case matchCount

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .created: return String(localized: "创建时间")
        case .name: return String(localized: "名称")
        case .matchCount: return String(localized: "匹配数")
        }
    }
}

/// A rule field. Only fields with a real on-device source are listed.
enum SmartPlaylistField: String, Codable, CaseIterable {
    /// `Track.name`.
    case title
    /// `Track.artistNames`.
    case artist
    /// `Track.album.name`.
    case album
    /// `Track.durationMS`, in whole minutes in the rule value.
    case duration
    /// When the song entered the local library (`LocalMusicEntry.dateAdded`).
    /// Only local songs carry one; every other candidate has nil.
    case addedDate
    /// When the song was last played in-app (local `recent.json`,
    /// download `lastPlayed`, or the loaded 最近播放 list).
    /// Nil means "never played in-app that we know of".
    case lastPlayed
    /// Local per-track play count (`PlayCountStore`, Phase 4, 0.3.0):
    /// how many times the song started playing in-app. 0 means
    /// "never played in-app that we know of".
    case playCount

    var displayName: String {
        switch self {
        case .title: return String(localized: "歌名")
        case .artist: return String(localized: "歌手")
        case .album: return String(localized: "专辑")
        case .duration: return String(localized: "时长")
        case .addedDate: return String(localized: "添加时间")
        case .lastPlayed: return String(localized: "最近播放")
        case .playCount: return String(localized: "播放次数")
        }
    }

    /// Operators this field accepts. The editor only offers these.
    var operators: [SmartPlaylistOperator] {
        switch self {
        case .title, .artist, .album: return [.contains, .equals]
        case .duration: return [.longerThan, .shorterThan]
        case .addedDate, .lastPlayed: return [.withinLastDays]
        case .playCount: return [.atLeast, .atMost]
        }
    }

    var isText: Bool {
        switch self {
        case .title, .artist, .album: return true
        case .duration, .addedDate, .lastPlayed, .playCount: return false
        }
    }
}

/// One rule operator. `text` holds the value for text operators,
/// `number` holds minutes (duration) or days (dates).
enum SmartPlaylistOperator: String, Codable {
    /// Text contains (case-insensitive).
    case contains
    /// Text equals (case-insensitive, whole string).
    case equals
    /// Duration strictly longer than `number` minutes.
    case longerThan
    /// Duration strictly shorter than `number` minutes.
    case shorterThan
    /// The date is within the last `number` days.
    case withinLastDays
    /// The play count is at least `number` (`playCount` field).
    case atLeast
    /// The play count is at most `number` (`playCount` field).
    case atMost

    var displayName: String {
        switch self {
        case .contains: return String(localized: "包含")
        case .equals: return String(localized: "等于")
        case .longerThan: return String(localized: "长于")
        case .shorterThan: return String(localized: "短于")
        case .withinLastDays: return String(localized: "最近")
        case .atLeast: return String(localized: "至少")
        case .atMost: return String(localized: "至多")
        }
    }

    var needsText: Bool {
        switch self {
        case .contains, .equals: return true
        case .longerThan, .shorterThan, .withinLastDays, .atLeast, .atMost: return false
        }
    }

    var needsNumber: Bool { !needsText }
}

/// One rule of a smart playlist. Kept flat (`text` / `number`) so the
/// JSON stays stable across versions; a rule that fails `isValid` never
/// matches anything (see `SmartPlaylistEvaluator`).
struct SmartPlaylistRule: Codable, Hashable, Identifiable {
    var id: UUID
    var field: SmartPlaylistField
    var op: SmartPlaylistOperator
    /// Text value for `.contains` / `.equals`.
    var text: String?
    /// Minutes for duration rules, days for date rules, times for
    /// play-count rules.
    var number: Int?

    init(id: UUID = UUID(), field: SmartPlaylistField = .title,
         op: SmartPlaylistOperator = .contains, text: String? = nil, number: Int? = nil) {
        self.id = id
        self.field = field
        self.op = op
        self.text = text
        self.number = number
    }

    private enum CodingKeys: String, CodingKey {
        case id, field, op, text, number
    }

    /// Tolerant decode: old / hand-edited JSON missing a key still loads
    /// with a safe default instead of dropping the whole playlist.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        field = (try? c.decode(SmartPlaylistField.self, forKey: .field)) ?? .title
        op = (try? c.decode(SmartPlaylistOperator.self, forKey: .op)) ?? .contains
        // An operator that does not belong to the field is reset to the
        // field's first operator instead of keeping a meaningless pair.
        if !field.operators.contains(op) { op = field.operators[0] }
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        number = try? c.decodeIfPresent(Int.self, forKey: .number)
    }

    /// A rule with no usable value matches nothing — notably, an empty
    /// text must not fall through to `contains("")`, which would match
    /// every song.
    var isValid: Bool {
        guard field.operators.contains(op) else { return false }
        if op.needsText {
            guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        } else {
            guard let number, number > 0 else { return false }
        }
        return true
    }

    /// One-line rule description for list rows and the detail page.
    /// Plain interpolation of localized pieces (the codebase's pattern
    /// for counts — see `Text("\(count) 首")` elsewhere).
    var summary: String {
        switch field {
        case .title, .artist, .album:
            let value = (text ?? "").trimmingCharacters(in: .whitespaces)
            return "\(field.displayName)\(op.displayName)「\(value)」"
        case .duration:
            return "\(field.displayName)\(op.displayName)\(number ?? 0) 分钟"
        case .addedDate, .lastPlayed:
            return "\(field.displayName)\(op.displayName)\(number ?? 0) 天"
        case .playCount:
            return "\(field.displayName)\(op.displayName)\(number ?? 0) 次"
        }
    }
}

/// A saved smart playlist: a name plus rules. The matching tracks are
/// NOT stored — they are re-evaluated on every refresh, so a rule edit
/// or a library change updates the result without any migration.
struct SmartPlaylist: Codable, Hashable, Identifiable {
    var id: UUID
    var name: String
    var matchMode: SmartPlaylistMatchMode
    var rules: [SmartPlaylistRule]
    var createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(), name: String, matchMode: SmartPlaylistMatchMode = .all,
         rules: [SmartPlaylistRule] = [], createdAt: Date = .now, updatedAt: Date = .now) {
        self.id = id
        self.name = name
        self.matchMode = matchMode
        self.rules = rules
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// The playlists in display order (Phase 7, 0.2.0). Pure: the stored
    /// order is untouched, this is a display order only. `.created` keeps
    /// the saved order; `.name` sorts by localized name; `.matchCount`
    /// sorts by live match count, most first, ties broken by name so the
    /// order never shuffles between refreshes. A playlist with no matches
    /// entry counts as zero.
    static func sorted(_ playlists: [SmartPlaylist], by order: SmartPlaylistSortOrder, matches: [UUID: [Track]]) -> [SmartPlaylist] {
        switch order {
        case .created:
            return playlists
        case .name:
            return playlists.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .matchCount:
            return playlists.sorted {
                let lhsCount = matches[$0.id]?.count ?? 0
                let rhsCount = matches[$1.id]?.count ?? 0
                if lhsCount != rhsCount { return lhsCount > rhsCount }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, matchMode, rules, createdAt, updatedAt
    }

    /// Tolerant decode: a playlist saved by an older version (or with a
    /// missing key) still loads; `matchMode` defaults to "all".
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        matchMode = (try? c.decode(SmartPlaylistMatchMode.self, forKey: .matchMode)) ?? .all
        rules = (try? c.decode([SmartPlaylistRule].self, forKey: .rules)) ?? []
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? .now
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? .now
    }

    /// "全部满足 · 2 条规则" — shown under the name in list rows.
    var summary: String {
        "\(matchMode.displayName) · \(rules.count) 条规则"
    }
}

/// Where a candidate came from. Priority on merge is
/// local > downloaded > liked > recent (a song that is both local and
/// liked is a local song, and the library shows it as one).
enum SmartPlaylistSource: String, Codable {
    case local
    case downloaded
    case liked
    case recent
}

/// One song the evaluator can test, plus the optional metadata its rules
/// may need. Missing metadata is honest: a date rule on a candidate
/// without that date simply does not match (see `SmartPlaylistEvaluator`).
struct SmartPlaylistCandidate: Hashable {
    let track: Track
    /// Local library import date. Only local songs carry one.
    let addedDate: Date?
    /// Last in-app play. Local songs read `recent.json`, downloads read
    /// `lastPlayed`, the rest come from the loaded 最近播放 list.
    let lastPlayedAt: Date?
    /// Local per-track play count (`PlayCountStore`, Phase 4, 0.3.0).
    /// 0 means never played in-app that we know of.
    let playCount: Int
    let source: SmartPlaylistSource
}
