import Foundation

/// 发现与社交的本机逻辑：纯函数，不联网、不读单例。
///
/// 边界先说清：各平台接口里没有一句话生成、红心分类、歌曲故事、
/// 采样关系库、歌手地点、语音评论、协作歌单、口味合成与全站
/// 在听人数这些端点（评论发送只有文字，见 SongCommentsContent；
/// 一起听只有房间成员，见 MusicAPI+ListenTogether）。这里能做
/// 的都用真实已有数据在本机算：搜索结果、红心列表、百科段落、
/// 专辑年份与简介、本机最近播放。算不出来的不编，界面上明示。

// MARK: - 一句话生成歌单

/// 一句话里拆出的意图。字段为空表示没说，不猜。
struct PlaylistPromptIntent: Equatable {
    var prompt: String
    var moods: [String] = []
    var scenes: [String] = []
    var genres: [String] = []
    var eras: [String] = []
    var languages: [String] = []
    /// 「20 首」拆出的首数；没说时 20，夹在 5...50。
    var trackCount: Int = 20
    /// 「40 分钟」拆出的总时长目标（秒）；没说时 nil。
    var targetSeconds: Int?
    /// 拆完关键词剩下的自由词（歌手名之类），原样进搜索。
    var freeText: String = ""

    var summary: String {
        let parts = moods + scenes + genres + eras + languages
        return parts.isEmpty ? prompt : parts.joined(separator: " · ")
    }

    /// 搜索词：组合词在前，单个维度在后，最多四条。
    /// 一条都拆不出来时整句就是搜索词。
    var queries: [String] {
        var out: [String] = []
        let combo = (moods + scenes + genres + eras + languages).joined(separator: " ")
        if !combo.isEmpty { out.append(combo) }
        if !freeText.isEmpty, freeText != combo { out.append(freeText) }
        for word in moods + scenes + genres where out.count < 4 {
            if !out.contains(word) { out.append(word) }
        }
        if out.isEmpty { out.append(prompt) }
        return Array(out.prefix(4))
    }
}

enum PlaylistPromptParser {
    private static let moodWords: [(String, [String])] = [
        ("治愈", ["治愈", "疗愈", "放松", "舒缓", "安心"]),
        ("伤感", ["伤感", "难过", "失恋", "想哭", "emo", "忧郁", "心碎"]),
        ("快乐", ["快乐", "开心", "欢快", "元气", "好心情"]),
        ("热血", ["热血", "燃", "励志", "奋斗", "冲劲"]),
        ("浪漫", ["浪漫", "甜蜜", "恋爱", "告白"]),
        ("安静", ["安静", "平静", "宁静", "轻柔"]),
        ("孤独", ["孤独", "一个人", "寂寞"]),
    ]
    private static let sceneWords: [(String, [String])] = [
        ("夜晚", ["夜晚", "深夜", "睡前", "晚安", "夜里"]),
        ("运动", ["运动", "跑步", "健身", "锻炼"]),
        ("学习", ["学习", "看书", "写作业", "专注"]),
        ("工作", ["工作", "加班", "办公"]),
        ("驾车", ["驾车", "开车", "自驾", "公路"]),
        ("旅行", ["旅行", "旅游", "路上", "远方"]),
        ("雨天", ["雨天", "下雨", "雨声"]),
        ("清晨", ["清晨", "早上", "晨间", "起床"]),
        ("咖啡馆", ["咖啡", "咖啡馆", "下午茶"]),
    ]
    private static let genreWords: [(String, [String])] = [
        ("民谣", ["民谣"]),
        ("摇滚", ["摇滚", "rock"]),
        ("说唱", ["说唱", "嘻哈", "rap", "hiphop", "hip-hop"]),
        ("电子", ["电子", "电音", "edm"]),
        ("爵士", ["爵士", "jazz"]),
        ("古典", ["古典", "钢琴", "交响"]),
        ("古风", ["古风", "国风", "戏腔"]),
        ("轻音乐", ["轻音乐", "纯音乐", "器乐"]),
        ("影视原声", ["影视", "原声", "ost", "电影配乐"]),
        ("ACG", ["acg", "动漫", "二次元"]),
        ("R&B", ["r&b", "rnb", "节奏布鲁斯"]),
        ("流行", ["流行", "pop"]),
    ]
    private static let eraWords: [(String, [String])] = [
        ("怀旧", ["怀旧", "老歌", "经典老歌"]),
        ("80年代", ["80年代", "八十年代"]),
        ("90年代", ["90年代", "九十年代"]),
        ("00年代", ["00年代", "千禧", "两千年"]),
        ("新歌", ["新歌", "最新", "最近的歌"]),
    ]
    private static let languageWords: [(String, [String])] = [
        ("华语", ["华语", "中文歌", "国语"]),
        ("粤语", ["粤语", "广东歌"]),
        ("英文", ["英文", "英语", "欧美"]),
        ("日语", ["日语", "日文", "日本歌"]),
        ("韩语", ["韩语", "韩文", "韩国歌"]),
    ]

    nonisolated static func parse(_ raw: String) -> PlaylistPromptIntent {
        let prompt = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var intent = PlaylistPromptIntent(prompt: prompt)
        let lower = prompt.lowercased()
        intent.moods = match(moodWords, in: lower)
        intent.scenes = match(sceneWords, in: lower)
        intent.genres = match(genreWords, in: lower)
        intent.eras = match(eraWords, in: lower)
        intent.languages = match(languageWords, in: lower)
        if let count = number(before: "首", in: prompt) {
            intent.trackCount = min(50, max(5, count))
        }
        if let minutes = number(before: "分钟", in: prompt) {
            intent.targetSeconds = min(240, max(5, minutes)) * 60
        }
        intent.freeText = freeText(of: prompt, intent: intent)
        return intent
    }

    private nonisolated static func match(
        _ table: [(String, [String])], in lower: String
    ) -> [String] {
        table.compactMap { canonical, aliases in
            aliases.contains { lower.contains($0) } ? canonical : nil
        }
    }

    /// 「20 首」「40 分钟」这类数字：取标记前紧挨的整数。
    private nonisolated static func number(before marker: String, in text: String) -> Int? {
        guard let range = text.range(of: marker) else { return nil }
        var digits = ""
        var index = range.lowerBound
        while index > text.startIndex {
            let previous = text.index(before: index)
            let character = text[previous]
            if character.isNumber {
                digits = String(character) + digits
                index = previous
            } else if character == " " && digits.isEmpty {
                index = previous
            } else {
                break
            }
        }
        return Int(digits)
    }

    /// 去掉已拆出的词与句式套话，剩下的当自由词（多半是歌手名）。
    private nonisolated static func freeText(
        of prompt: String, intent: PlaylistPromptIntent
    ) -> String {
        var rest = prompt
        let known =
            intent.moods + intent.scenes + intent.genres
            + intent.eras + intent.languages
        for word in known { rest = rest.replacingOccurrences(of: word, with: " ") }
        for filler in [
            "给我", "帮我", "来一", "来点", "生成", "做一个", "做个",
            "歌单", "歌曲", "的歌", "音乐", "听听", "适合", "想要",
            "首", "分钟", "，", ",", "。", "、",
        ] {
            rest = rest.replacingOccurrences(of: filler, with: " ")
        }
        let cleaned = rest.split(separator: " ")
            .filter { Int($0) == nil }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        // 剩太长多半是整句没拆开，整句搜索反而更准。
        return cleaned.count <= 12 ? cleaned : ""
    }
}

enum PlaylistPromptRanker {
    /// 多条搜索结果合并排序：先出现的搜索词权重高，标题/歌手/
    /// 专辑命中意图词再加分；同歌手最多三首，避免一页全是同一人。
    /// 总时长目标给了就按目标截断（至少留五首）。
    nonisolated static func rank(
        batches: [[Track]], intent: PlaylistPromptIntent
    ) -> [Track] {
        let words =
            intent.moods + intent.scenes + intent.genres
            + intent.eras + intent.languages
        var scored: [(track: Track, score: Int, order: Int)] = []
        var seen: Set<Int> = []
        var order = 0
        for (batchIndex, batch) in batches.enumerated() {
            for track in batch {
                order += 1
                guard seen.insert(track.id).inserted else { continue }
                var score = (batches.count - batchIndex) * 10
                let haystack = "\(track.name) \(track.artistNames) \(track.album.name)"
                for word in words where haystack.contains(word) { score += 6 }
                if !intent.freeText.isEmpty, haystack.contains(intent.freeText) {
                    score += 12
                }
                scored.append((track, score, order))
            }
        }
        let sorted = scored.sorted {
            $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order
        }
        var picked: [Track] = []
        var perArtist: [String: Int] = [:]
        var seconds = 0
        for entry in sorted {
            if picked.count >= intent.trackCount { break }
            let artist = entry.track.artistNames
            if (perArtist[artist] ?? 0) >= 3, sorted.count > intent.trackCount {
                continue
            }
            if let target = intent.targetSeconds,
                picked.count >= 5,
                seconds + Int(entry.track.duration) > target
            {
                continue
            }
            picked.append(entry.track)
            perArtist[artist, default: 0] += 1
            seconds += Int(entry.track.duration)
        }
        return picked
    }
}

// MARK: - 红心分类

/// 红心歌曲的本机分类。平台不给红心歌单的风格标签，所以只用
/// 歌名/专辑/歌手里的真实词与文字系统判断，并把理由带出来；
/// 判断不了就进「其他」，不硬塞。
enum LikedCategory: String, CaseIterable, Identifiable {
    case night = "夜晚慢歌"
    case healing = "治愈放松"
    case sad = "伤感"
    case energy = "热血运动"
    case nostalgic = "怀旧"
    case rapElectronic = "说唱电子"
    case english = "英文"
    case japaneseKorean = "日韩"
    case longInstrumental = "长曲纯音"
    case other = "其他"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .night: return "moon.stars"
        case .healing: return "leaf"
        case .sad: return "cloud.rain"
        case .energy: return "flame"
        case .nostalgic: return "clock.arrow.circlepath"
        case .rapElectronic: return "waveform"
        case .english: return "textformat.abc"
        case .japaneseKorean: return "character.book.closed"
        case .longInstrumental: return "pianokeys"
        case .other: return "music.note"
        }
    }
}

struct LikedClassification: Equatable {
    var category: LikedCategory
    /// 命中的真实词或规则说明，界面上能看到为什么分到这一类。
    var reason: String
}

enum LikedClassifier {
    private static let keywordRules: [(LikedCategory, [String])] = [
        (.night, ["夜", "晚安", "月光", "星空", "梦里", "深夜", "凌晨"]),
        (.healing, ["治愈", "温暖", "阳光", "微风", "晴天", "春天", "花开", "小幸运"]),
        (.sad, ["伤", "泪", "哭", "痛", "离别", "再见", "遗憾", "心碎", "孤单", "寂寞"]),
        (.energy, ["燃", "热血", "奔跑", "梦想", "奋斗", "勇敢", "飞翔", "光芒"]),
        (.nostalgic, ["怀旧", "老歌", "当年", "青春", "回忆", "往事", "旧时光"]),
        (.rapElectronic, ["说唱", "嘻哈", "remix", "混音", "电音", "rap", "dj"]),
        (.longInstrumental, ["纯音乐", "钢琴曲", "伴奏", "instrumental", "ost"]),
    ]

    nonisolated static func classify(_ track: Track) -> LikedClassification {
        let text = "\(track.name) \(track.album.name)".lowercased()
        for (category, words) in keywordRules {
            if let hit = words.first(where: { text.contains($0) }) {
                return LikedClassification(
                    category: category, reason: "歌名或专辑里有「\(hit)」")
            }
        }
        if track.duration >= 420 {
            return LikedClassification(
                category: .longInstrumental,
                reason: "时长 \(Int(track.duration / 60)) 分钟以上")
        }
        let title = track.name
        if title.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) {
            return LikedClassification(category: .japaneseKorean, reason: "歌名是日文假名")
        }
        if title.unicodeScalars.contains(where: { (0xAC00...0xD7AF).contains($0.value) }) {
            return LikedClassification(category: .japaneseKorean, reason: "歌名是韩文")
        }
        let letters = title.filter { $0.isLetter }
        if !letters.isEmpty,
            letters.allSatisfy({ $0.isASCII }),
            !title.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) })
        {
            return LikedClassification(category: .english, reason: "歌名是英文")
        }
        return LikedClassification(category: .other, reason: "没有明显风格词")
    }

    /// 分类计数，只留有歌的类，按数量降序。
    nonisolated static func summary(
        of tracks: [Track]
    ) -> [(category: LikedCategory, count: Int)] {
        var counts: [LikedCategory: Int] = [:]
        for track in tracks {
            counts[classify(track).category, default: 0] += 1
        }
        return
            counts
            .map { (category: $0.key, count: $0.value) }
            .sorted { $0.count > $1.count }
    }

    nonisolated static func filter(
        _ tracks: [Track], category: LikedCategory?
    ) -> [Track] {
        guard let category else { return tracks }
        return tracks.filter { classify($0).category == category }
    }
}

// MARK: - 锐评红心歌单

/// 锐评只算真实统计：歌手集中度、分类构成、时长、语言构成。
/// 每句都带数字，数字不对就不会出现那句。
enum LikedRoast {
    nonisolated static func lines(for tracks: [Track]) -> [String] {
        guard !tracks.isEmpty else {
            return ["红心歌单还是空的——先点亮几颗心，再来挨评。"]
        }
        var out: [String] = []
        let total = tracks.count
        out.append("一共 \(total) 首红心，\(Set(tracks.map(\.artistNames)).count) 位歌手。")

        var artistCounts: [String: Int] = [:]
        for track in tracks { artistCounts[track.artistNames, default: 0] += 1 }
        if let top = artistCounts.max(by: { $0.value < $1.value }), !top.key.isEmpty {
            let share = top.value * 100 / total
            if share >= 30 {
                out.append("「\(top.key)」一个人占了 \(share)%——这不是歌单，这是粉丝站。")
            } else if top.value >= 5 {
                out.append("最偏心「\(top.key)」，收了 \(top.value) 首，嘴上说博爱，心里有本命。")
            }
        }

        let summary = LikedClassifier.summary(of: tracks)
        if let first = summary.first {
            let share = first.count * 100 / total
            switch first.category {
            case .sad:
                out.append("伤感类占 \(share)%（\(first.count) 首），你的红心是用来emo的。")
            case .night:
                out.append("夜晚慢歌占 \(share)%（\(first.count) 首），作息我就不问了。")
            case .energy:
                out.append("热血类占 \(share)%（\(first.count) 首），听歌像在给自己打气。")
            case .nostalgic:
                out.append("怀旧类占 \(share)%（\(first.count) 首），年纪不大，回忆不少。")
            case .english:
                out.append("英文歌占 \(share)%（\(first.count) 首），歌词听懂多少另说，品味先拉满。")
            default:
                out.append("最多的是「\(first.category.rawValue)」，\(first.count) 首，占 \(share)%。")
            }
        }
        if summary.count <= 3, total >= 20 {
            out.append("翻来覆去就 \(summary.count) 个风格，专一是好事，耳朵也想换换口味。")
        } else if summary.count >= 7 {
            out.append("风格横跨 \(summary.count) 类，算法看了都摇头：这人到底喜欢什么？")
        }

        let minutes = tracks.reduce(0) { $0 + Int($1.duration) } / 60
        if minutes >= 600 {
            out.append("全部听完要 \(minutes / 60) 小时 \(minutes % 60) 分钟，红心点得比听得快。")
        }
        let longCount = tracks.filter { $0.duration >= 360 }.count
        if longCount >= 5 {
            out.append("六分钟以上的长歌有 \(longCount) 首，耐心是真好。")
        }
        let explicitCount = tracks.filter(\.isExplicit).count
        if explicitCount > 0 {
            out.append("带 explicit 标记的 \(explicitCount) 首，表面乖巧，耳机里很野。")
        }
        let albums = Set(tracks.map { $0.album.name }.filter { !$0.isEmpty })
        if total >= 30, albums.count * 2 < total {
            out.append("\(total) 首歌只来自 \(albums.count) 张专辑，整张整张地爱。")
        }
        return out
    }
}

// MARK: - 歌曲故事卡

/// 故事卡只拼真实材料：歌名、歌手、专辑、时长、百科标签与
/// 引言。没有百科就只写专辑信息，并注明材料来源，不编故事。
enum SongStoryCard {
    nonisolated static func text(
        track: Track, wikiSections: [SongWikiSection]
    ) -> String {
        var lines: [String] = []
        lines.append("《\(track.name)》")
        if !track.artistNames.isEmpty { lines.append(track.artistNames) }
        var meta: [String] = []
        if !track.album.name.isEmpty { meta.append("专辑《\(track.album.name)》") }
        if track.duration > 0 {
            meta.append("\(Int(track.duration) / 60):\(String(format: "%02d", Int(track.duration) % 60))")
        }
        if track.trackNo > 0 { meta.append("专辑第 \(track.trackNo) 首") }
        if !meta.isEmpty { lines.append(meta.joined(separator: " · ")) }

        var tags: [String] = []
        var quote: String?
        var body: String?
        for section in wikiSections {
            for row in section.rows {
                switch row {
                case .tags(_, let values):
                    tags.append(contentsOf: values)
                case .quote(let text, _):
                    if quote == nil { quote = text }
                case .text(_, let text):
                    if body == nil, !text.isEmpty { body = text }
                }
            }
        }
        if !tags.isEmpty {
            lines.append(
                "标签："
                    + Array(NSOrderedSet(array: tags)).prefix(6)
                    .compactMap { $0 as? String }.joined(separator: " / "))
        }
        if let body {
            lines.append(String(body.prefix(160)))
        }
        if let quote {
            lines.append("「\(quote)」")
        }
        if tags.isEmpty, body == nil, quote == nil {
            lines.append("这首歌暂时没有百科材料，卡片只写了专辑信息。")
        }
        lines.append("—— HAo Music 歌曲故事卡")
        return lines.joined(separator: "\n")
    }
}

// MARK: - SongDNA 关系

/// 采样/翻唱关系没有平台数据库可查，所以这里只给可核对的
/// 线索：同名不同歌手、标题里的版本标记、同歌手其他版本、
/// 平台相似推荐。全部标「线索」，不冒充已证实的关系。
enum SongDNARelation: String, CaseIterable {
    case coverClue = "疑似翻唱或同名"
    case versionMark = "版本标记"
    case sameArtist = "同歌手版本"
    case similar = "平台相似推荐"

    var icon: String {
        switch self {
        case .coverClue: return "person.2.wave.2"
        case .versionMark: return "tag"
        case .sameArtist: return "person.wave.2"
        case .similar: return "sparkles"
        }
    }
}

struct SongDNARow: Identifiable {
    var track: Track
    var relation: SongDNARelation
    var note: String
    var id: Int { track.id }
}

enum SongDNA {
    private static let versionMarks = [
        "remix", "混音", "live", "现场", "伴奏", "翻唱", "cover",
        "acoustic", "不插电", "钢琴版", "吉他版", "remake", "重制",
        "采样", "sample", "sped up", "slowed",
    ]

    /// 标题去掉括号与版本词后的核心名，同名判断用它。
    nonisolated static func coreTitle(_ name: String) -> String {
        var text = name.lowercased()
        for mark in versionMarks {
            text = text.replacingOccurrences(of: mark, with: " ")
        }
        let stripped = text.filter {
            !$0.isWhitespace && !"()（）[]-—·.,，。:：'\"".contains($0)
        }
        return stripped
    }

    nonisolated static func relate(
        seed: Track, candidates: [Track], similar: [Track]
    ) -> [SongDNARow] {
        var rows: [SongDNARow] = []
        var seen: Set<Int> = [seed.id]
        let seedCore = coreTitle(seed.name)
        let seedArtists = Set(seed.artists.map(\.name).filter { !$0.isEmpty })

        for candidate in candidates {
            guard seen.insert(candidate.id).inserted else { continue }
            let lower = candidate.name.lowercased()
            let mark = versionMarks.first { lower.contains($0) }
            let sameCore = !seedCore.isEmpty && coreTitle(candidate.name) == seedCore
            let candidateArtists = Set(
                candidate.artists.map(\.name).filter { !$0.isEmpty })
            let sharesArtist = !seedArtists.intersection(candidateArtists).isEmpty
            if let mark, sameCore || lower.contains(seedCore) {
                rows.append(
                    SongDNARow(
                        track: candidate, relation: .versionMark,
                        note: "标题带「\(mark)」标记"))
            } else if sameCore, !sharesArtist {
                rows.append(
                    SongDNARow(
                        track: candidate, relation: .coverClue,
                        note: "同名、不同歌手，可能是翻唱，也可能只是同名"))
            } else if sameCore, sharesArtist {
                rows.append(
                    SongDNARow(
                        track: candidate, relation: .sameArtist,
                        note: "同歌手的其他版本"))
            }
        }
        for track in similar where seen.insert(track.id).inserted {
            rows.append(
                SongDNARow(
                    track: track, relation: .similar,
                    note: "平台按这首歌推荐的相似歌曲"))
        }
        let order: [SongDNARelation] = [.coverClue, .versionMark, .sameArtist, .similar]
        return rows.sorted {
            (order.firstIndex(of: $0.relation) ?? 9)
                < (order.firstIndex(of: $1.relation) ?? 9)
        }
    }
}

// MARK: - 歌手音乐足迹

/// 足迹点：只来自简介里真实出现的地名，或用户本机补记。
struct ArtistFootprintPoint: Identifiable, Equatable {
    var place: String
    /// 地图上的相对位置（0...1），已知城市用近似坐标。
    var x: Double
    var y: Double
    var source: String
    var id: String { place }
}

enum ArtistFootprint {
    /// 常见音乐城市的近似相对坐标（世界图粗略位置）。
    private static let knownPlaces: [(String, Double, Double)] = [
        ("北京", 0.78, 0.34), ("上海", 0.80, 0.42), ("广州", 0.78, 0.50),
        ("深圳", 0.78, 0.52), ("成都", 0.74, 0.44), ("重庆", 0.75, 0.45),
        ("武汉", 0.77, 0.43), ("西安", 0.75, 0.39), ("南京", 0.79, 0.41),
        ("杭州", 0.80, 0.43), ("长沙", 0.76, 0.46), ("台北", 0.82, 0.48),
        ("香港", 0.79, 0.52), ("澳门", 0.78, 0.53), ("新加坡", 0.74, 0.62),
        ("东京", 0.86, 0.38), ("首尔", 0.83, 0.37), ("曼谷", 0.73, 0.55),
        ("伦敦", 0.47, 0.28), ("巴黎", 0.48, 0.31), ("柏林", 0.51, 0.28),
        ("纽约", 0.24, 0.35), ("洛杉矶", 0.14, 0.40), ("纳什维尔", 0.21, 0.39),
        ("多伦多", 0.23, 0.32), ("悉尼", 0.88, 0.82),
        ("中国", 0.77, 0.41), ("日本", 0.85, 0.39), ("韩国", 0.83, 0.38),
        ("美国", 0.19, 0.37), ("英国", 0.46, 0.27), ("法国", 0.48, 0.32),
    ]

    /// 简介里出现的地名。简介没提就不出现，绝不按歌手名猜籍贯。
    nonisolated static func points(fromBrief brief: String?) -> [ArtistFootprintPoint] {
        guard let brief, !brief.isEmpty else { return [] }
        var found: [ArtistFootprintPoint] = []
        var names: Set<String> = []
        // 长地名优先，避免「中国」盖住同句的城市。
        for (place, x, y) in knownPlaces.sorted(by: { $0.0.count > $1.0.count }) {
            guard brief.contains(place), names.insert(place).inserted else { continue }
            found.append(
                ArtistFootprintPoint(
                    place: place, x: x, y: y, source: "歌手简介提及"))
            if found.count >= 6 { break }
        }
        return found
    }

    nonisolated static func point(
        forPlace place: String, source: String
    ) -> ArtistFootprintPoint {
        if let known = knownPlaces.first(where: { $0.0 == place }) {
            return ArtistFootprintPoint(
                place: place, x: known.1, y: known.2, source: source)
        }
        // 不认识的地名放地图边缘并注明，位置只是示意。
        return ArtistFootprintPoint(place: place, x: 0.5, y: 0.88, source: source)
    }

    /// 专辑年份时间线：年份 → 张数，只用真实 publishTime。
    nonisolated static func timeline(
        albums: [AlbumSummary]
    ) -> [(year: Int, count: Int)] {
        var counts: [Int: Int] = [:]
        for album in albums where album.publishTime > 0 {
            let year = Calendar.current.component(
                .year,
                from: Date(timeIntervalSince1970: TimeInterval(album.publishTime) / 1000))
            counts[year, default: 0] += 1
        }
        return counts.map { (year: $0.key, count: $0.value) }
            .sorted { $0.year < $1.year }
    }
}

// MARK: - 每日推荐语与歌词彩蛋

enum DailyPhrase {
    private static let templates = [
        "今天先听《%@》，%@ 的声音适合把一天慢慢打开。",
        "给今天留一首《%@》——%@ 唱的，听完再忙。",
        "今日推荐语：别急，《%@》放完，好事才开始排队。",
        "把《%@》放在今天的第一首，%@ 负责开场。",
        "今天的耳朵交给 %@，从《%@》开始。",
        "日历翻到新的一页，耳机里先响《%@》。",
    ]

    /// 按日期定种子：同一天同一首歌，推荐语不变；换天或换歌才换。
    nonisolated static func phrase(date: Date, track: Track?) -> String {
        guard let track else {
            return "今天的推荐还在路上，先挑一首喜欢的热热身。"
        }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0
        let seed = abs(day &* 31 &+ track.id)
        let template = templates[seed % templates.count]
        // 模板里 %@ 的顺序不一：含歌手名的按「歌名、歌手」或
        // 「歌手、歌名」两种写法，靠模板首个占位前是否有「交给」
        // 区分太脆——这里统一先歌名后歌手，模板已按此写好，
        // 只有「交给」那条是歌手在前，单独处理。
        if template.contains("交给") {
            return String(format: template, track.artistNames, track.name)
        }
        if template.contains("%@ 唱的") || template.contains("%@ 的声音")
            || template.contains("%@ 负责")
        {
            return String(format: template, track.name, track.artistNames)
        }
        return String(format: template, track.name)
    }

    /// 从 LRC 文本里按日期挑一行彩蛋歌词。时间戳行才算，
    /// 作词作曲等元信息行跳过；没有可用行返回 nil。
    nonisolated static func lyricEgg(lrc: String, date: Date) -> String? {
        var lines: [String] = []
        for raw in lrc.split(separator: "\n") {
            let line = String(raw)
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]")
            else { continue }
            let stamp = line[line.index(after: line.startIndex)..<close]
            guard stamp.first?.isNumber == true else { continue }
            let text = line[line.index(after: close)...]
                .trimmingCharacters(in: .whitespaces)
            if text.count >= 4 { lines.append(text) }
        }
        guard !lines.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0
        return lines[abs(day) % lines.count]
    }
}

// MARK: - 协作歌单与口味合成

/// 协作歌单的一首歌：谁加的、表情计数、我点过的表情。
struct CollabTrack: Codable, Hashable, Identifiable {
    var track: Track
    var addedBy: String
    var addedAt: Date
    /// 表情 → 计数。
    var reactions: [String: Int] = [:]
    /// 本机用户点过的表情（再点一次取消）。
    var myReactions: [String] = []
    var id: Int { track.id }
}

struct CollabPlaylist: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var ownerName: String
    var members: [String] = []
    var tracks: [CollabTrack] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
}

enum CollabCode {
    /// 协作码：歌单 JSON 的 base64，带前缀防误粘贴。
    /// 朋友粘贴导入即合并——没有实时服务器，这是离线协作。
    static let prefix = "HAO-COLLAB-1:"

    nonisolated static func encode(_ playlist: CollabPlaylist) -> String? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(playlist) else { return nil }
        return prefix + data.base64EncodedString()
    }

    nonisolated static func decode(_ text: String) -> CollabPlaylist? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(prefix),
            let data = Data(base64Encoded: String(trimmed.dropFirst(prefix.count)))
        else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CollabPlaylist.self, from: data)
    }

    /// 导入合并：同 id 歌单按歌合并（表情计数取大、保留先加的人），
    /// 新歌单直接收下。返回合并后的歌单与新增首数。
    nonisolated static func merge(
        incoming: CollabPlaylist, into existing: CollabPlaylist?
    ) -> (playlist: CollabPlaylist, added: Int) {
        guard var base = existing else { return (incoming, incoming.tracks.count) }
        var added = 0
        for entry in incoming.tracks {
            if let index = base.tracks.firstIndex(where: { $0.id == entry.id }) {
                for (emoji, count) in entry.reactions {
                    base.tracks[index].reactions[emoji] = max(
                        base.tracks[index].reactions[emoji] ?? 0, count)
                }
            } else {
                base.tracks.append(entry)
                added += 1
            }
        }
        for member in incoming.members where !base.members.contains(member) {
            base.members.append(member)
        }
        base.updatedAt = Date()
        return (base, added)
    }
}

/// 口味码：把一组歌（最近播放前列）打包给朋友做 Blend。
struct TasteProfile: Codable, Hashable {
    var name: String
    var tracks: [Track]
}

enum TasteCode {
    static let prefix = "HAO-TASTE-1:"

    nonisolated static func encode(_ profile: TasteProfile) -> String? {
        guard let data = try? JSONEncoder().encode(profile) else { return nil }
        return prefix + data.base64EncodedString()
    }

    nonisolated static func decode(_ text: String) -> TasteProfile? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(prefix),
            let data = Data(base64Encoded: String(trimmed.dropFirst(prefix.count)))
        else { return nil }
        return try? JSONDecoder().decode(TasteProfile.self, from: data)
    }
}

struct BlendResult {
    var tracks: [Track]
    /// 0...100：共同歌手与共同分类的真实重合度。
    var compatibility: Int
    var sharedArtists: [String]
    var sharedCategories: [LikedCategory]
}

enum TasteBlend {
    /// 合成：共同歌手的歌优先，其余两边轮流穿插，去重。
    nonisolated static func blend(
        mine: [Track], theirs: [Track], limit: Int = 30
    ) -> BlendResult {
        let myArtists = Set(mine.map(\.artistNames).filter { !$0.isEmpty })
        let theirArtists = Set(theirs.map(\.artistNames).filter { !$0.isEmpty })
        let sharedArtists = myArtists.intersection(theirArtists).sorted()
        let myCategories = Set(mine.map { LikedClassifier.classify($0).category })
        let theirCategories = Set(theirs.map { LikedClassifier.classify($0).category })
        let sharedCategories = myCategories.intersection(theirCategories)
            .sorted { $0.rawValue < $1.rawValue }

        let artistScore: Double = {
            let union = myArtists.union(theirArtists).count
            guard union > 0 else { return 0 }
            return Double(sharedArtists.count) / Double(union)
        }()
        let categoryScore: Double = {
            let union = myCategories.union(theirCategories).count
            guard union > 0 else { return 0 }
            return Double(sharedCategories.count) / Double(union)
        }()
        let compatibility = Int(((artistScore * 0.7 + categoryScore * 0.3) * 100).rounded())

        var picked: [Track] = []
        var seen: Set<Int> = []
        func take(_ track: Track) {
            guard picked.count < limit, seen.insert(track.id).inserted else { return }
            picked.append(track)
        }
        // 共同歌手的歌先上桌，两边各取。
        for track in mine where sharedArtists.contains(track.artistNames) { take(track) }
        for track in theirs where sharedArtists.contains(track.artistNames) { take(track) }
        var myIndex = 0
        var theirIndex = 0
        while picked.count < limit, myIndex < mine.count || theirIndex < theirs.count {
            if myIndex < mine.count {
                take(mine[myIndex])
                myIndex += 1
            }
            if theirIndex < theirs.count {
                take(theirs[theirIndex])
                theirIndex += 1
            }
        }
        return BlendResult(
            tracks: picked, compatibility: compatibility,
            sharedArtists: sharedArtists, sharedCategories: sharedCategories)
    }
}
