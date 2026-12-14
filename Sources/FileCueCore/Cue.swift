import Foundation
import UniformTypeIdentifiers

// MARK: - Kinds

/// The kinds of file a description can ask for ("slides", "photos", "a PDF").
public enum CueKind: String, CaseIterable, Codable, Sendable {
    case document, pdf, presentation, spreadsheet, image, video, audio, archive, code, folder

    public var label: String {
        switch self {
        case .document: return "Document"
        case .pdf: return "PDF"
        case .presentation: return "Presentation"
        case .spreadsheet: return "Spreadsheet"
        case .image: return "Image"
        case .video: return "Video"
        case .audio: return "Audio"
        case .archive: return "Archive"
        case .code: return "Code"
        case .folder: return "Folder"
        }
    }

    private static let cache = KindCache()

    /// What kinds a file with this extension counts as. A PDF is also a document.
    public static func kinds(forExtension ext: String) -> Set<CueKind> {
        let ext = ext.lowercased()
        if let cached = cache.get(ext) { return cached }
        let kinds = computeKinds(ext)
        cache.set(ext, kinds)
        return kinds
    }

    public static func kinds(of entry: IndexEntry) -> Set<CueKind> {
        entry.isDirectory ? [.folder] : kinds(forExtension: (entry.name as NSString).pathExtension)
    }

    private static let documentExtensions: Set<String> = ["doc", "docx", "pages", "rtf", "rtfd", "txt", "md", "markdown", "odt"]
    private static let spreadsheetExtensions: Set<String> = ["csv", "tsv", "numbers", "xlsx", "xls", "ods"]
    private static let presentationExtensions: Set<String> = ["key", "ppt", "pptx", "odp"]

    private static func computeKinds(_ ext: String) -> Set<CueKind> {
        guard !ext.isEmpty else { return [] }
        var kinds = Set<CueKind>()
        let type = UTType(filenameExtension: ext)
        func conforms(_ other: UTType) -> Bool { type?.conforms(to: other) ?? false }

        if conforms(.pdf) { kinds.formUnion([.pdf, .document]) }
        if conforms(.presentation) || presentationExtensions.contains(ext) { kinds.insert(.presentation) }
        if conforms(.spreadsheet) || spreadsheetExtensions.contains(ext) { kinds.insert(.spreadsheet) }
        if conforms(.image) { kinds.insert(.image) }
        if conforms(.movie) || conforms(.video) { kinds.insert(.video) }
        if conforms(.audio) { kinds.insert(.audio) }
        let isCode = conforms(.sourceCode) || conforms(.script)
        if isCode { kinds.insert(.code) }
        if documentExtensions.contains(ext) || conforms(.rtf) || (conforms(.plainText) && !isCode && !kinds.contains(.spreadsheet)) {
            kinds.insert(.document)
        }
        if conforms(.archive) && kinds.isDisjoint(with: [.document, .presentation, .spreadsheet]) {
            kinds.insert(.archive)
        }
        return kinds
    }
}

private final class KindCache: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Set<CueKind>] = [:]

    func get(_ key: String) -> Set<CueKind>? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    func set(_ key: String, _ value: Set<CueKind>) {
        lock.lock(); values[key] = value; lock.unlock()
    }
}

// MARK: - Query

/// How Ask Cue understood a description: filters the person can see and remove.
public struct CueQuery: Equatable, Sendable {
    public enum Reader: String, Sendable {
        /// The local model read it.
        case privateAI
        /// FileCue's built-in rules read it (no AI available or AI turned off).
        case rules
        /// The person's own cloud provider read it, after they agreed to send it.
        case cloud
    }

    public var text: String
    /// Words likely to be in the file's name.
    public var keywords: [String]
    /// People, places or phrases likely inside the file.
    public var mentions: [String]
    public var kinds: [CueKind]
    /// Start of the date range, inclusive.
    public var after: Date?
    /// End of the date range, exclusive.
    public var before: Date?
    /// A folder name the person said ("in Work").
    public var folder: String?
    public var reader: Reader

    public init(text: String, keywords: [String] = [], mentions: [String] = [], kinds: [CueKind] = [],
                after: Date? = nil, before: Date? = nil, folder: String? = nil, reader: Reader = .rules) {
        self.text = text
        self.keywords = keywords
        self.mentions = mentions
        self.kinds = kinds
        self.after = after
        self.before = before
        self.folder = folder
        self.reader = reader
    }

    public var hasDate: Bool { after != nil || before != nil }

    public var isEmpty: Bool {
        keywords.isEmpty && mentions.isEmpty && kinds.isEmpty && !hasDate && folder == nil
    }

    /// The chips shown above the results, in reading order.
    public func filters(calendar: Calendar = .current) -> [CueFilter] {
        var filters: [CueFilter] = kinds.map { CueFilter(part: .kind($0), label: $0.label) }
        if hasDate {
            filters.append(CueFilter(part: .date, label: CueDates.label(after: after, before: before, calendar: calendar)))
        }
        filters += mentions.map { CueFilter(part: .mention($0), label: "Mentions “\($0)”") }
        filters += keywords.map { CueFilter(part: .keyword($0), label: "Named like “\($0)”") }
        if let folder { filters.append(CueFilter(part: .folder, label: "In: \(folder)")) }
        return filters
    }

    public func removing(_ part: CueFilter.Part) -> CueQuery {
        var copy = self
        switch part {
        case .kind(let kind): copy.kinds.removeAll { $0 == kind }
        case .date: copy.after = nil; copy.before = nil
        case .mention(let text): copy.mentions.removeAll { $0 == text }
        case .keyword(let word): copy.keywords.removeAll { $0 == word }
        case .folder: copy.folder = nil
        }
        return copy
    }
}

public struct CueFilter: Identifiable, Hashable, Sendable {
    public enum Part: Hashable, Sendable {
        case kind(CueKind)
        case date
        case mention(String)
        case keyword(String)
        case folder
    }

    public let part: Part
    public let label: String
    public var id: Part { part }

    public init(part: Part, label: String) {
        self.part = part
        self.label = label
    }
}

public enum CueDates {
    /// "Mar 1–31, 2026", "Mar 28 – Apr 3, 2026", "Since Mar 1, 2026"
    public static func label(after: Date?, before: Date?, calendar: Calendar = .current) -> String {
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted, calendar: calendar, timeZone: calendar.timeZone)
        func full(_ d: Date) -> String { d.formatted(style) }
        switch (after, before) {
        case let (start?, end?):
            let last = calendar.date(byAdding: .day, value: -1, to: end) ?? end
            if calendar.isDate(start, inSameDayAs: last) { return full(start) }
            let sy = calendar.component(.year, from: start), ly = calendar.component(.year, from: last)
            let sm = calendar.component(.month, from: start), lm = calendar.component(.month, from: last)
            let month = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated)
            let monthDay = month.day()
            if sy == ly && sm == lm {
                return "\(start.formatted(monthDay))–\(calendar.component(.day, from: last)), \(sy)"
            }
            if sy == ly {
                return "\(start.formatted(monthDay)) – \(last.formatted(monthDay)), \(sy)"
            }
            return "\(full(start)) – \(full(last))"
        case let (start?, nil): return "Since \(full(start))"
        case let (nil, end?): return "Before \(full(end))"
        default: return "Any time"
        }
    }
}

// MARK: - Rule reader

/// Reads a description without AI: dates, kinds, a folder, names and quoted
/// phrases. Used when private AI isn't ready, and to keep dates exact.
public struct RuleReader: Sendable {
    public var now: Date
    public var calendar: Calendar
    public var folderNames: [String]

    public init(now: Date = Date(), calendar: Calendar = .current, folderNames: [String] = []) {
        self.now = now
        self.calendar = calendar
        self.folderNames = folderNames
    }

    static let kindWords: [String: CueKind] = [
        "slides": .presentation, "slide": .presentation, "deck": .presentation, "decks": .presentation,
        "presentation": .presentation, "presentations": .presentation, "keynote": .presentation,
        "keynotes": .presentation, "ppt": .presentation, "pptx": .presentation, "powerpoint": .presentation,
        "pdf": .pdf, "pdfs": .pdf,
        "doc": .document, "docs": .document, "document": .document, "documents": .document,
        "word": .document, "notes": .document, "note": .document, "essay": .document,
        "spreadsheet": .spreadsheet, "spreadsheets": .spreadsheet, "sheet": .spreadsheet, "sheets": .spreadsheet,
        "excel": .spreadsheet, "xlsx": .spreadsheet, "csv": .spreadsheet,
        "photo": .image, "photos": .image, "picture": .image, "pictures": .image, "image": .image,
        "images": .image, "screenshot": .image, "screenshots": .image, "pic": .image, "pics": .image,
        "jpg": .image, "jpeg": .image, "png": .image,
        "video": .video, "videos": .video, "movie": .video, "movies": .video, "recording": .video,
        "recordings": .video, "clip": .video, "clips": .video,
        "audio": .audio, "song": .audio, "songs": .audio, "music": .audio, "podcast": .audio, "mp3": .audio,
        "zip": .archive, "archive": .archive, "archives": .archive,
        "code": .code, "script": .code, "scripts": .code,
        "folder": .folder, "folders": .folder,
    ]

    static let stopwords: Set<String> = [
        "a", "an", "the", "i", "me", "my", "mine", "we", "us", "our", "you", "your", "it", "its", "they", "them",
        "their", "he", "she", "him", "her", "his", "is", "was", "were", "are", "be", "been", "being", "am",
        "do", "did", "does", "done", "had", "have", "has", "and", "or", "but", "nor", "so", "of", "in", "on",
        "at", "by", "for", "from", "to", "with", "without", "about", "into", "onto", "over", "under", "after",
        "before", "during", "since", "until", "around", "between", "that", "this", "these", "those", "which",
        "what", "where", "when", "who", "whom", "whose", "how", "why", "some", "any", "all", "every", "each",
        "file", "files", "thing", "things", "one", "ones", "stuff", "find", "show", "get", "open", "look",
        "looking", "search", "need", "want", "please", "can", "could", "would", "should", "will", "may",
        "might", "must", "sent", "send", "made", "make", "wrote", "write", "written", "got", "saved", "save",
        "put", "edited", "worked", "working", "remember", "think", "like", "kind", "sort", "ago", "new", "old",
        "latest", "recent", "recently", "lately", "there", "here", "just", "also", "very", "really", "then",
        "than", "too", "not", "no", "yes", "only", "maybe", "gave", "shared", "share", "used", "use",
        "called", "named", "name", "anything", "something", "somewhere", "last", "past", "next", "first",
        "says", "say", "said", "mentions", "mention", "mentioned", "contains", "containing",
        "mentioning", "downloaded", "download", "uploaded", "upload", "received", "created", "opened",
        "regarding", "related", "titled", "edit", "changed", "updated", "signed", "printed", "scanned",
    ]

    static let months: [String: Int] = [
        "january": 1, "jan": 1, "february": 2, "feb": 2, "march": 3, "mar": 3, "april": 4, "apr": 4,
        "may": 5, "june": 6, "jun": 6, "july": 7, "jul": 7, "august": 8, "aug": 8, "september": 9,
        "sep": 9, "sept": 9, "october": 10, "oct": 10, "november": 11, "nov": 11, "december": 12, "dec": 12,
    ]

    static let weekdays: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    ]

    private struct Token {
        let original: String
        let lower: String
    }

    public func read(_ text: String) -> CueQuery {
        var query = CueQuery(text: text)

        // Quoted phrases are things inside the file.
        var remaining = text
        for pattern in ["“([^”]+)”", "\"([^\"]+)\"", "‘([^’]+)’"] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = remaining as NSString
            for match in regex.matches(in: remaining, range: NSRange(location: 0, length: ns.length)) {
                let phrase = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if !phrase.isEmpty && !query.mentions.contains(phrase) { query.mentions.append(phrase) }
            }
            remaining = regex.stringByReplacingMatches(
                in: remaining, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
        }

        let tokens = Self.words(remaining).map { Token(original: $0, lower: NameMatcher.fold($0)) }
        // Text typed in capitals: capitals don't mean names then.
        let letters = remaining.filter(\.isLetter)
        let shouting = letters.count >= 4 && Double(letters.filter(\.isUppercase).count) / Double(letters.count) > 0.6
        var used = Array(repeating: false, count: tokens.count)

        readDates(tokens, &used, into: &query)
        readFolder(tokens, &used, into: &query)

        for (i, token) in tokens.enumerated() where !used[i] {
            if let kind = Self.kindWords[token.lower] {
                used[i] = true
                if !query.kinds.contains(kind) { query.kinds.append(kind) }
            }
        }

        for (i, token) in tokens.enumerated() where !used[i] {
            let lower = token.lower
            guard !Self.stopwords.contains(lower), !Self.stopwords.contains(Self.singular(lower)), lower.count >= 2,
                  Self.months[lower] == nil, !Self.weekdays.contains(lower) else { continue }
            let first = token.original.first!
            let rest = token.original.dropFirst()
            // "Maya" is a name; "FAR" or "PDF" is a word typed in capitals.
            let titleCase = first.isUppercase && rest.contains(where: \.isLowercase)
            let looksLikeName = !shouting && titleCase && i > 0
            if looksLikeName {
                if !query.mentions.contains(token.original) { query.mentions.append(token.original) }
            } else {
                let word = Self.singular(lower)
                if !query.keywords.contains(word) { query.keywords.append(word) }
            }
        }
        query.reader = .rules
        return query
    }

    /// Words of a description or a folder name: "FAR - Lone Sails" → FAR, Lone, Sails.
    static func words(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-'’.")).inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".-'’")) }
            .filter { !$0.isEmpty }
    }

    /// "invoices" → "invoice". Name matching also takes prefixes, so this only widens.
    static func singular(_ word: String) -> String {
        var word = word
        // Possessives: "car's" → "car", "what's" → "what".
        if word.hasSuffix("'s") || word.hasSuffix("’s") { word = String(word.dropLast(2)) }
        word = word.trimmingCharacters(in: CharacterSet(charactersIn: "'’"))
        guard word.count > 4, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") else { return word }
        if word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        // "taxes" → "tax", "boxes", "matches", "wishes", "classes"
        if word.hasSuffix("xes") || word.hasSuffix("ches") || word.hasSuffix("shes") || word.hasSuffix("sses") {
            return String(word.dropLast(2))
        }
        return String(word.dropLast())
    }

    private func readFolder(_ tokens: [Token], _ used: inout [Bool], into query: inout CueQuery) {
        let prepositions: Set<String> = ["in", "from", "inside", "under"]
        let names = folderNames
            .map { (name: $0, parts: Self.words($0).map(NameMatcher.fold)) }
            .filter { !$0.parts.isEmpty }
            .sorted { $0.parts.count > $1.parts.count }
        let lower = tokens.map(\.lower)
        for folder in names {
            let width = folder.parts.count
            guard width <= tokens.count else { continue }
            for start in 0...(tokens.count - width) {
                let end = start + width
                guard !used[start..<end].contains(true), Array(lower[start..<end]) == folder.parts else { continue }
                let afterPreposition = start > 0 && prepositions.contains(lower[start - 1]) && !used[start - 1]
                // A one-word folder ("Work") needs "in Work"; a longer name ("Lone Sails") counts anywhere.
                guard width >= 2 || afterPreposition else { continue }
                query.folder = folder.name
                for j in (afterPreposition ? start - 1 : start)..<end { used[j] = true }
                return
            }
        }
    }

    private func readDates(_ tokens: [Token], _ used: inout [Bool], into query: inout CueQuery) {
        let words = tokens.map(\.lower)
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!

        func set(_ start: Date?, _ end: Date?, _ range: Range<Int>) {
            guard !query.hasDate else { return }
            query.after = start
            query.before = end
            var lower = range.lowerBound
            if lower > 0, ["in", "from", "during", "since", "of", "on", "this", "last", "past"].contains(words[lower - 1]),
               !used[lower - 1] { lower -= 1 }
            for j in lower..<range.upperBound { used[j] = true }
        }

        func interval(_ unit: Calendar.Component, containing date: Date) -> DateInterval? {
            calendar.dateInterval(of: unit, for: date)
        }

        var i = 0
        while i < words.count {
            let w = words[i]
            let next = i + 1 < words.count ? words[i + 1] : ""
            let afterNext = i + 2 < words.count ? words[i + 2] : ""
            let since = i > 0 && words[i - 1] == "since"

            switch w {
            case "today":
                set(today, tomorrow, i..<(i + 1))
            case "yesterday":
                set(calendar.date(byAdding: .day, value: -1, to: today), today, i..<(i + 1))
            case "recent", "recently", "lately":
                set(calendar.date(byAdding: .day, value: -30, to: today), tomorrow, i..<(i + 1))
            case "this", "last", "past":
                let back = w == "this" ? 0 : -1
                if let count = Int(next), ["day", "days", "week", "weeks", "month", "months", "year", "years"].contains(afterNext) {
                    let unit: Calendar.Component = afterNext.hasPrefix("day") ? .day : afterNext.hasPrefix("week") ? .weekOfYear
                        : afterNext.hasPrefix("month") ? .month : .year
                    set(calendar.date(byAdding: unit, value: -count, to: today), tomorrow, i..<(i + 3))
                } else if w == "past" && ["week", "month", "year"].contains(next) {
                    let unit: Calendar.Component = next == "week" ? .weekOfYear : next == "month" ? .month : .year
                    set(calendar.date(byAdding: unit, value: -1, to: today), tomorrow, i..<(i + 2))
                } else if ["week", "month", "year"].contains(next) {
                    let unit: Calendar.Component = next == "week" ? .weekOfYear : next == "month" ? .month : .year
                    if let shifted = calendar.date(byAdding: unit, value: back, to: today),
                       let range = interval(unit, containing: shifted) {
                        set(range.start, min(range.end, tomorrow), i..<(i + 2))
                    }
                }
            default:
                if let month = Self.months[w], w != "may" || Int(next) != nil || (i > 0 && ["in", "since", "during"].contains(words[i - 1])) {
                    var year = calendar.component(.year, from: now)
                    var width = 1
                    if let y = Int(next), (1900...2100).contains(y) {
                        year = y
                        width = 2
                    } else if month > calendar.component(.month, from: now) {
                        year -= 1
                    }
                    if let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                       let range = interval(.month, containing: start) {
                        set(range.start, since ? nil : range.end, i..<(i + width))
                    }
                } else if let y = Int(w), (1990...2100).contains(y), w.count == 4,
                          let start = calendar.date(from: DateComponents(year: y, month: 1, day: 1)),
                          let range = interval(.year, containing: start) {
                    set(range.start, since ? nil : range.end, i..<(i + 1))
                }
            }
            i += 1
        }
    }
}

// MARK: - Reading with the model

/// The prompt and answer format for the local model, and how its answer is checked.
public enum CuePrompt {
    public static func system(today: Date, calendar: Calendar = .current, folders: [String]) -> String {
        let day = today.formatted(Date.FormatStyle(date: .complete, time: .omitted, calendar: calendar, timeZone: calendar.timeZone))
        let iso = isoDay(today, calendar: calendar)
        let folderList = folders.isEmpty ? "(none)" : folders.prefix(80).joined(separator: ", ")
        return """
        You turn a person's description of a file on their Mac into search filters. Reply with JSON only.
        Today is \(day) (\(iso)).
        Their folders: \(folderList).

        Fields:
        - keywords: 0 to 4 lowercase words likely to appear in the file's NAME (topics like "invoice", "lease", "roadmap"). Never kind words like "slides" or "photo", and never dates.
        - mentions: names of people, places, companies or exact phrases likely INSIDE the file. Keep their capitals.
        - kinds: any of \(CueKind.allCases.map(\.rawValue).joined(separator: ", ")). Slides or a deck means presentation; photos mean image.
        - after: first day of the time they mean, as YYYY-MM-DD, or "" if they gave no time.
        - before: last day of that time, as YYYY-MM-DD, or "".
        - folder: one folder name from their folders if they said where the file is, else "".

        Example: "the slides I sent Maya in March" → {"keywords":[],"mentions":["Maya"],"kinds":["presentation"],"after":"YYYY-03-01","before":"YYYY-03-31","folder":""}, using the most recent March up to today.
        Example: "lease agreement pdf from downloads" → {"keywords":["lease","agreement"],"mentions":[],"kinds":["pdf"],"after":"","before":"","folder":"Downloads"}
        """
    }

    /// JSON schema passed to Ollama's `format`, so the answer always has this shape.
    public static func schemaJSON() -> String {
        """
        {"type":"object","properties":{
        "keywords":{"type":"array","items":{"type":"string"}},
        "mentions":{"type":"array","items":{"type":"string"}},
        "kinds":{"type":"array","items":{"type":"string","enum":[\(CueKind.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ","))]}},
        "after":{"type":"string"},
        "before":{"type":"string"},
        "folder":{"type":"string"}},
        "required":["keywords","mentions","kinds","after","before","folder"]}
        """
    }

    struct Answer: Decodable {
        var keywords: [String]?
        var mentions: [String]?
        var kinds: [String]?
        var after: String?
        var before: String?
        var folder: String?
    }

    /// Checks the model's JSON and merges it with the rule reader's result.
    /// Dates from the rules win when the rules found one, since they're exact.
    public static func parse(_ data: Data, text: String, rules: CueQuery, folders: [String],
                             calendar: Calendar = .current) -> CueQuery? {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        var query = CueQuery(text: text, reader: .privateAI)

        // Kinds only when the person named one ("slides", "photos", "pdf"); the model
        // tends to guess a kind from the topic, which hides the file.
        query.kinds = rules.kinds

        if rules.hasDate {
            query.after = rules.after
            query.before = rules.before
        } else {
            let start = answer.after.flatMap { parseDay($0, calendar: calendar) }
            let last = answer.before.flatMap { parseDay($0, calendar: calendar) }
            let end = last.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
            if let start, let end, start >= end {
                // Ignore a backwards range.
            } else {
                query.after = start
                query.before = end
            }
        }

        // Folders and mentions must come from the person's own words; the model
        // sometimes borrows them from the examples or the folder list.
        let said = NameMatcher.fold(text)
        func grounded(_ phrase: String) -> Bool {
            let folded = NameMatcher.fold(phrase)
            return !folded.isEmpty && (said.contains(folded) || said.contains(RuleReader.singular(folded)))
        }
        let folderAnswer = (answer.folder ?? "").trimmingCharacters(in: .whitespaces)
        let modelFolder = folders.first { $0.caseInsensitiveCompare(folderAnswer) == .orderedSame }
        query.folder = rules.folder ?? modelFolder.flatMap { grounded($0) ? $0 : nil }

        let folderWords = Set(query.folder.map { RuleReader.words($0).map(NameMatcher.fold) } ?? [])
        var mentions = rules.mentions
        var lowercaseMentions: [String] = []
        for raw in answer.mentions ?? [] {
            let mention = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))
            guard !mention.isEmpty, mention.count <= 60, grounded(mention),
                  !mentions.contains(where: { $0.caseInsensitiveCompare(mention) == .orderedSame }),
                  query.folder.map({ $0.caseInsensitiveCompare(mention) != .orderedSame }) ?? true
            else { continue }
            // Part of the folder's name: the folder filter already covers it.
            let parts = RuleReader.words(mention).map(NameMatcher.fold)
            if !folderWords.isEmpty && Set(parts).isSubset(of: folderWords) { continue }
            // A plain lowercase word ("hiring") or one in capitals ("SETUP") is a topic, not a name.
            if mention == mention.uppercased() && mention.count > 1 && mention.contains(where: \.isLetter) {
                lowercaseMentions.append(contentsOf: parts)
                continue
            }
            if mention == mention.lowercased() && !mention.contains(" ") {
                lowercaseMentions.append(mention)
                continue
            }
            mentions.append(mention)
        }
        query.mentions = mentions

        let mentionWords = Set(mentions.flatMap { NameMatcher.tokens($0) })
        var keywords: [String] = []
        for raw in (answer.keywords ?? []) + lowercaseMentions + rules.keywords {
            for token in NameMatcher.tokens(raw) {
                let word = RuleReader.singular(token)
                guard word.count >= 2, !RuleReader.stopwords.contains(word), RuleReader.kindWords[word] == nil,
                      RuleReader.months[word] == nil, Int(word) == nil, !mentionWords.contains(word),
                      !folderWords.contains(word),
                      query.folder.map({ NameMatcher.fold($0) != word }) ?? true,
                      !keywords.contains(word) else { continue }
                keywords.append(word)
            }
        }
        query.keywords = Array(keywords.prefix(6))
        return query
    }

    static func isoDay(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func parseDay(_ text: String, calendar: Calendar) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1900...2100).contains(parts[0]), (1...12).contains(parts[1]), (1...31).contains(parts[2]) else {
            return nil
        }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

// MARK: - Matching

public struct CueResult: Identifiable, Hashable, Sendable {
    public let entry: IndexEntry
    /// Why it matched, shown under the name: "“Maya” inside the file".
    public let reasons: [String]
    public let score: Int
    public var id: URL { entry.url }

    public init(entry: IndexEntry, reasons: [String], score: Int) {
        self.entry = entry
        self.reasons = reasons
        self.score = score
    }
}

public struct CueRelaxation: Equatable, Sendable {
    public let filter: CueFilter
    public let count: Int
}

public enum CueMatcher {
    /// Words to look for inside files with Spotlight.
    public static func contentTerms(for query: CueQuery) -> [String] {
        query.mentions + query.keywords
    }

    /// Files that pass every filter, best first. `content` maps each term to
    /// the paths whose contents mention it (from Spotlight).
    public static func match(_ query: CueQuery, in index: NameIndex, library: Library,
                             content: [String: Set<String>] = [:], now: Date = Date(), limit: Int = 300) -> [CueResult] {
        guard !query.isEmpty else { return [] }
        let scope: [String]? = query.folder.map { CueMatcher.folderPaths(named: $0, index: index, library: library) }
        if let scope, scope.isEmpty { return [] }
        let kinds = Set(query.kinds)
        let mentionTokens = query.mentions.map { NameMatcher.tokens($0) }
        let keywordTokens = query.keywords.map { [NameMatcher.fold($0)] }
        let onlyStructural = query.keywords.isEmpty && query.mentions.isEmpty
        var rootPaths: [UUID: String] = [:]
        for root in library.roots { rootPaths[root.id] = root.path }

        var results: [CueResult] = []
        for entry in index.entries {
            if kinds.isEmpty {
                if entry.isDirectory && onlyStructural { continue }
            } else if CueKind.kinds(of: entry).isDisjoint(with: kinds) {
                continue
            }
            if query.hasDate {
                guard let modified = entry.modified else { continue }
                if let after = query.after, modified < after { continue }
                if let before = query.before, modified >= before { continue }
            }
            if let scope {
                // Inside the folder, not the folder itself.
                if scope.contains(entry.path) || !scope.contains(where: { isPath(entry.path, within: $0) }) { continue }
            }

            var score = 0
            var reasons: [String] = []
            var rejected = false
            for (i, mention) in query.mentions.enumerated() {
                if nameHas(mentionTokens[i], entry.key) {
                    score += 300
                    reasons.append("Name has “\(mention)”")
                } else if content[mention]?.contains(entry.path) == true {
                    score += 220
                    reasons.append("“\(mention)” inside the file")
                } else {
                    rejected = true
                    break
                }
            }
            if rejected { continue }

            var keywordHits = 0
            for (i, keyword) in query.keywords.enumerated() {
                if nameHas(keywordTokens[i], entry.key) {
                    keywordHits += 1
                    score += 250
                    reasons.append("Name has “\(keyword)”")
                } else if content[keyword]?.contains(entry.path) == true {
                    keywordHits += 1
                    score += 110
                    reasons.append("“\(keyword)” inside the file")
                } else if let folderName = enclosingFolder(of: entry, matching: keywordTokens[i], rootPath: rootPaths[entry.rootID]),
                          query.folder.map({ NameMatcher.fold($0) != NameMatcher.fold(folderName) }) ?? true {
                    keywordHits += 1
                    score += 150
                    reasons.append("In “\(folderName)”")
                }
            }
            if !query.keywords.isEmpty && keywordHits == 0 { continue }

            if let modified = entry.modified {
                let days = max(0, now.timeIntervalSince(modified) / 86_400)
                score += Int(max(0, 60 - days))
            }
            results.append(CueResult(entry: entry, reasons: reasons, score: score))
        }
        results.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.entry.sortModified > $1.entry.sortModified
        }
        return Array(results.prefix(limit))
    }

    /// Every word appears whole in the name (no letter-skipping, unlike typing a name).
    static func nameHas(_ tokens: [String], _ key: String) -> Bool {
        !tokens.isEmpty && tokens.allSatisfy { key.contains($0) }
    }

    /// The nearest folder between the root and the entry whose name matches, if any.
    static func enclosingFolder(of entry: IndexEntry, matching tokens: [String], rootPath: String?) -> String? {
        guard let rootPath, entry.path.hasPrefix(rootPath + "/") else { return nil }
        let inside = entry.parentPath.dropFirst(rootPath.count).split(separator: "/")
        for part in inside.reversed() {
            let name = String(part)
            if nameHas(tokens, NameMatcher.fold(name)) { return name }
        }
        return nil
    }

    /// When nothing matches every filter: files matching any of the words, in the
    /// same folder and time, with no kind. Ranked by how many words they share.
    public static func matchLoosely(_ query: CueQuery, in index: NameIndex, library: Library,
                                    content: [String: Set<String>] = [:], now: Date = Date(), limit: Int = 300) -> [CueResult] {
        var loose = query
        var words: [String] = []
        for phrase in query.keywords + query.mentions {
            for word in RuleReader.words(phrase).map(NameMatcher.fold).map(RuleReader.singular)
            where word.count >= 2 && !RuleReader.stopwords.contains(word) && !words.contains(word) {
                words.append(word)
            }
        }
        guard !words.isEmpty || query.kinds.isEmpty == false else { return [] }
        loose.keywords = words
        loose.mentions = []
        if !words.isEmpty { loose.kinds = [] }
        var looseContent = content
        for phrase in query.keywords + query.mentions {
            for word in RuleReader.words(phrase).map(NameMatcher.fold) {
                looseContent[RuleReader.singular(word)] = (looseContent[RuleReader.singular(word)] ?? []).union(content[phrase] ?? [])
            }
        }
        return match(loose, in: index, library: library, content: looseContent, now: now, limit: limit)
    }

    /// When nothing matches: the one filter whose removal finds the most files.
    public static func relaxation(for query: CueQuery, in index: NameIndex, library: Library,
                                  content: [String: Set<String>] = [:], calendar: Calendar = .current) -> CueRelaxation? {
        var best: CueRelaxation?
        for filter in query.filters(calendar: calendar) {
            let widened = query.removing(filter.part)
            guard !widened.isEmpty else { continue }
            let count = match(widened, in: index, library: library, content: content, limit: 1_000).count
            if count > 0 && count > (best?.count ?? 0) {
                best = CueRelaxation(filter: filter, count: count)
            }
        }
        return best
    }

    /// Added folders and subfolders with this name.
    static func folderPaths(named name: String, index: NameIndex, library: Library) -> [String] {
        let key = NameMatcher.fold(name)
        var paths = library.roots.filter { NameMatcher.fold($0.name) == key }.map(\.path)
        paths += index.entries.filter { $0.isDirectory && $0.key == key }.map(\.path)
        return paths
    }

    /// Names FileCue tells the model about: added folders and their subfolders, shallowest first.
    public static func folderNames(index: NameIndex, library: Library, limit: Int = 80) -> [String] {
        var names: [String] = library.roots.map(\.name)
        var rootDepths: [UUID: Int] = [:]
        for root in library.roots {
            rootDepths[root.id] = root.path.split(separator: "/").count
        }
        var subfolders: [(name: String, depth: Int)] = []
        for entry in index.entries where entry.isDirectory {
            let depth = entry.path.split(separator: "/").count - (rootDepths[entry.rootID] ?? 0)
            subfolders.append((name: entry.name, depth: depth))
        }
        subfolders.sort { a, b in
            if a.depth != b.depth { return a.depth < b.depth }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        for (name, _) in subfolders where !names.contains(name) {
            names.append(name)
            if names.count >= limit { break }
        }
        return names
    }
}
