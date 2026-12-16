import Foundation

/// A server receipt and its feed row describe a single record. Prefer the
/// locally confirmed complete text over the server's 40-scalar preview.
public enum PhoneRecord: Identifiable, Sendable {
    case local(LocalNote)
    case submitted(OutboxItem, FeedItem?)
    case preview(FeedItem)

    public var id: String {
        switch self {
        case .local(let note): return note.id.uuidString
        case .submitted(let item, _): return item.id.uuidString
        case .preview(let row): return row.id
        }
    }
    public var text: String {
        switch self {
        case .local(let note): return note.text
        case .submitted(let item, _): return item.payload.text
        case .preview(let row): return row.title
        }
    }
    public var jobID: String? {
        switch self {
        case .local: return nil
        case .submitted(let item, _): return isQuestion ? item.serverResourceID : nil
        case .preview(let row): return isQuestion ? row.id : nil
        }
    }
    public var isQuestion: Bool {
        switch self {
        case .local: return false
        case .submitted(let item, _): return item.operation == "ask"
        case .preview(let row): return row.type == "ask"
        }
    }
    public var isPending: Bool {
        if case .submitted(let item, _) = self { return item.state != .acknowledged }
        return false
    }
    public var date: Date {
        switch self {
        case .local(let note): return note.createdAt
        case .submitted(let item, let row): return Self.parse(row?.acceptedAt ?? item.payload.createdAtClient)
        case .preview(let row): return Self.parse(row.acceptedAt)
        }
    }
    private static func parse(_ stamp: String) -> Date {
        (try? Date(stamp, strategy: .iso8601.time(includingFractionalSeconds: true))) ??
            (try? Date(stamp, strategy: .iso8601)) ?? .distantPast
    }

    public static func records(local: [LocalNote], submissions: [OutboxItem], feed: [FeedItem],
                               identity: BackendIdentity?, workspaceID: String?) -> [Self] {
        var result = local.map(Self.local)
        if let identity, let workspaceID {
            let rows = feed.filter { $0.workspaceID == workspaceID }
            var byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for item in submissions where item.identity == identity && item.payload.workspaceID == workspaceID {
                let row = item.serverResourceID.flatMap { byID.removeValue(forKey: $0) }
                result.append(.submitted(item, row))
            }
            result.append(contentsOf: byID.values.map(Self.preview))
        }
        var dated: [(record: PhoneRecord, time: Date)] = result.map { ($0, $0.date) }
        dated.sort { lhs, rhs in
            if lhs.time == rhs.time { return lhs.record.id > rhs.record.id }
            return lhs.time > rhs.time
        }
        return dated.map { $0.record }
    }
}

/// Offline search only quotes text actually saved on this phone. Titles from
/// other devices, questions and generated answers are not evidence.
public struct NoteMatch: Identifiable, Sendable {
    public var id: String { record.id }
    public let record: PhoneRecord
    public let excerpt: String

    public static func search(_ input: String, in records: [PhoneRecord]) -> [Self] {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.unicodeScalars.count <= 1000 else { return [] }
        let ignore: Set<String> = ["哪里", "哪个", "怎么", "多少", "什么", "哪些", "如何", "是否", "时候", "为何", "为什么", "可以", "请问", "一个", "我们", "the", "and", "what", "when", "how"]
        var words = Set<String>()
        query.enumerateSubstrings(in: query.startIndex..., options: .byWords) { word, _, _, stop in
            if let word = word?.lowercased(), word.count > 1, !ignore.contains(word) { words.insert(word) }
            stop = words.count >= 16
        }
        var matches: [(Int, Self)] = []
        for record in records where !record.isQuestion {
            if Task.isCancelled { return [] }
            if case .preview = record { continue }
            let text = record.text
            let exact = text.localizedStandardRange(of: query)
            let hits = words.compactMap { text.localizedStandardRange(of: $0) }
            guard let hit = exact ?? hits.min(by: { $0.lowerBound < $1.lowerBound }) else { continue }
            let start = text.index(hit.lowerBound, offsetBy: -50, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(hit.upperBound, offsetBy: 130, limitedBy: text.endIndex) ?? text.endIndex
            let score = exact == nil ? hits.count : 100
            matches.append((score, Self(record: record, excerpt: String(text[start..<end]))))
        }
        return matches.sorted { $0.0 > $1.0 }.prefix(30).map(\.1)
    }
}
