import XCTest
@testable import FileCueCore

final class RuleReaderTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15))! }

    func read(_ text: String, folders: [String] = ["Work", "Personal", "Downloads", "Invoices"]) -> CueQuery {
        RuleReader(now: now, calendar: calendar, folderNames: folders).read(text)
    }

    func testSlidesForAPersonInAMonth() {
        let q = read("the slides I sent Maya in March")
        XCTAssertEqual(q.kinds, [.presentation])
        XCTAssertEqual(q.mentions, ["Maya"])
        XCTAssertEqual(q.after, day(2026, 3, 1))
        XCTAssertEqual(q.before, day(2026, 4, 1))
        XCTAssertTrue(q.keywords.isEmpty, "\(q.keywords)")
    }

    func testFutureMonthMeansLastYear() {
        let q = read("receipts from december")
        XCTAssertEqual(q.after, day(2026, 12, 1))
        let earlier = RuleReader(now: day(2026, 6, 10), calendar: calendar).read("photos from august")
        XCTAssertEqual(earlier.after, day(2025, 8, 1))
        XCTAssertEqual(earlier.kinds, [.image])
    }

    func testRelativeDates() {
        XCTAssertEqual(read("pdfs from yesterday").after, day(2026, 12, 10))
        let lastWeek = read("invoices last week")
        XCTAssertEqual(lastWeek.after, day(2026, 11, 30))
        XCTAssertEqual(lastWeek.before, day(2026, 12, 7))
        XCTAssertEqual(lastWeek.keywords, ["invoice"])
        let lastDays = read("screenshots from the last 3 days")
        XCTAssertEqual(lastDays.after, day(2026, 12, 8))
        XCTAssertEqual(lastDays.before, day(2026, 12, 12))
        XCTAssertEqual(read("tax return 2025").after, day(2025, 1, 1))
        XCTAssertEqual(read("tax return 2025").keywords, ["tax", "return"])
    }

    func testFolderAndKind() {
        let q = read("lease agreement pdf in Downloads")
        XCTAssertEqual(q.folder, "Downloads")
        XCTAssertEqual(q.kinds, [.pdf])
        XCTAssertEqual(q.keywords, ["lease", "agreement"])
    }

    func testVerbsAreNotNameWords() {
        let q = read("spreadsheets mentioning Lisbon that I downloaded")
        XCTAssertEqual(q.kinds, [.spreadsheet])
        XCTAssertEqual(q.mentions, ["Lisbon"])
        XCTAssertTrue(q.keywords.isEmpty, "\(q.keywords)")
    }

    func testPossessivesAndPlurals() {
        XCTAssertEqual(RuleReader.singular("taxes"), "tax")
        XCTAssertEqual(RuleReader.singular("car's"), "car")
        XCTAssertEqual(RuleReader.singular("invoices"), "invoice")
        XCTAssertEqual(RuleReader.singular("receipts"), "receipt")
        XCTAssertEqual(read("What's my car's VIN?").keywords, ["car", "vin"])
    }

    func testQuotedPhrasesAreMentions() {
        let q = read("the doc that says \"phase 2\"")
        XCTAssertEqual(q.mentions, ["phase 2"])
        XCTAssertEqual(q.kinds, [.document])
    }

    func testCapitalsAreNotNamesAndFolderNamesCountAnywhere() {
        let q = read("find me FAR LONE SAILS GAME SETUP", folders: ["CERTIFICATES", "FAR - Lone Sails"])
        XCTAssertEqual(q.folder, "FAR - Lone Sails")
        XCTAssertEqual(q.mentions, [])
        XCTAssertEqual(q.keywords, ["game", "setup"])
        XCTAssertEqual(q.kinds, [])
        let shouted = read("INVOICES FROM NORTHWIND")
        XCTAssertEqual(shouted.mentions, [])
        XCTAssertEqual(shouted.keywords, ["invoice", "northwind"])
        XCTAssertNil(read("work documents").folder, "a one-word folder needs 'in'")
    }

    func testMayIsOnlyAMonthWithContext() {
        XCTAssertNil(read("the file I may need").after)
        XCTAssertEqual(read("photos in may").after, day(2026, 5, 1))
    }

    func testFiltersAndRemoving() {
        let q = read("the slides I sent Maya in March")
        let labels = q.filters(calendar: calendar).map(\.label)
        XCTAssertEqual(labels, ["Presentation", "Mar 1–31, 2026", "Mentions “Maya”"])
        let widened = q.removing(.mention("Maya"))
        XCTAssertTrue(widened.mentions.isEmpty)
        XCTAssertEqual(widened.kinds, [.presentation])
    }
}

final class CuePromptTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    func testModelAnswerIsCheckedAndMerged() throws {
        let rules = CueQuery(text: "x", kinds: [.presentation])
        let json = """
        {"keywords":["Roadmap","slides","the"],"mentions":["Maya","maya"],"kinds":["presentation","bogus","pdf"],
         "after":"2026-03-01","before":"2026-03-31","folder":"work"}
        """
        let q = try XCTUnwrap(CuePrompt.parse(Data(json.utf8), text: "the roadmap slides Maya sent, in work", rules: rules,
                                              folders: ["Work"], calendar: calendar))
        XCTAssertEqual(q.reader, .privateAI)
        XCTAssertEqual(q.keywords, ["roadmap"])
        XCTAssertEqual(q.mentions, ["Maya"])
        XCTAssertEqual(q.kinds, [.presentation], "kinds come only from words the person used")
        XCTAssertEqual(q.folder, "Work")
        XCTAssertEqual(q.after, calendar.date(from: DateComponents(year: 2026, month: 3, day: 1)))
        XCTAssertEqual(q.before, calendar.date(from: DateComponents(year: 2026, month: 4, day: 1)))
    }

    func testInventedMentionsAndFoldersAreDropped() throws {
        let rules = CueQuery(text: "x", keywords: ["offsite"], mentions: ["Lisbon"], kinds: [.image])
        let json = #"{"keywords":["photo"],"mentions":["Lisbon","London"],"kinds":["image"],"after":"","before":"","folder":"Invoices"}"#
        let q = try XCTUnwrap(CuePrompt.parse(Data(json.utf8), text: "photos from the Lisbon offsite", rules: rules,
                                              folders: ["Invoices", "Offsite"], calendar: calendar))
        XCTAssertEqual(q.mentions, ["Lisbon"])
        XCTAssertNil(q.folder)
        XCTAssertEqual(q.keywords, ["offsite"])
    }

    func testLowercaseMentionsBecomeNameWords() throws {
        let json = #"{"keywords":[],"mentions":["hiring"],"kinds":["document"],"after":"","before":"","folder":"Work"}"#
        let q = try XCTUnwrap(CuePrompt.parse(Data(json.utf8), text: "hiring documents in Work",
                                              rules: CueQuery(text: "x"), folders: ["Work"], calendar: calendar))
        XCTAssertEqual(q.mentions, [])
        XCTAssertEqual(q.keywords, ["hiring"])
        XCTAssertEqual(q.folder, "Work")
    }

    func testModelGuessesDontAddKindsOrRepeatTheFolder() throws {
        let rules = RuleReader(folderNames: ["FAR - Lone Sails"]).read("find me FAR LONE SAILS GAME SETUP")
        let json = #"{"keywords":["setup"],"mentions":["FAR","LONE SAILS","GAME","SETUP"],"kinds":["code"],"after":"","before":"","folder":""}"#
        let q = try XCTUnwrap(CuePrompt.parse(Data(json.utf8), text: "find me FAR LONE SAILS GAME SETUP", rules: rules,
                                              folders: ["FAR - Lone Sails"], calendar: calendar))
        XCTAssertEqual(q.kinds, [])
        XCTAssertEqual(q.mentions, [])
        XCTAssertEqual(q.folder, "FAR - Lone Sails")
        XCTAssertEqual(Set(q.keywords), ["setup", "game"])
    }

    func testRuleDatesWinAndBadAnswersAreIgnored() throws {
        let start = Date(timeIntervalSince1970: 0)
        let rules = CueQuery(text: "x", after: start, before: start.addingTimeInterval(86_400))
        let json = #"{"keywords":[],"mentions":[],"kinds":[],"after":"2020-01-01","before":"2019-01-01","folder":"Nowhere"}"#
        let q = try XCTUnwrap(CuePrompt.parse(Data(json.utf8), text: "x", rules: rules, folders: ["Work"], calendar: calendar))
        XCTAssertEqual(q.after, start)
        XCTAssertNil(q.folder)
        XCTAssertNil(CuePrompt.parse(Data("not json".utf8), text: "x", rules: rules, folders: [], calendar: calendar))
    }

    func testSchemaIsValidJSON() throws {
        let object = try JSONSerialization.jsonObject(with: Data(CuePrompt.schemaJSON().utf8))
        XCTAssertNotNil(object as? [String: Any])
    }
}

final class CueMatcherTests: XCTestCase {
    let root = Place(url: URL(fileURLWithPath: "/r/Work"), color: .mist)
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func entry(_ relative: String, daysAgo: Double, folder: Bool = false) -> IndexEntry {
        IndexEntry(path: root.path + "/" + relative, name: (relative as NSString).lastPathComponent,
                   isDirectory: folder, modified: now.addingTimeInterval(-daysAgo * 86_400), created: nil, rootID: root.id)
    }

    var index: NameIndex {
        NameIndex(entries: [
            entry("Decks", daysAgo: 1, folder: true),
            entry("Decks/Maya-Q1-Review.key", daysAgo: 10),
            entry("Decks/Hiring plan.key", daysAgo: 12),
            entry("Decks/Board.key", daysAgo: 200),
            entry("Invoices", daysAgo: 1, folder: true),
            entry("Invoices/Invoice 1041.pdf", daysAgo: 2),
            entry("Invoices/Summary.numbers", daysAgo: 3),
            entry("Notes.txt", daysAgo: 5),
            entry("Hiring/Candidate notes.rtf", daysAgo: 8),
        ])
    }

    var library: Library { Library(roots: [root]) }

    func testKindsDatesAndMentions() {
        var q = CueQuery(text: "", mentions: ["Maya"], kinds: [.presentation],
                         after: now.addingTimeInterval(-30 * 86_400), before: now)
        let hiring = root.path + "/Decks/Hiring plan.key"
        let results = CueMatcher.match(q, in: index, library: library, content: ["Maya": [hiring]], now: now)
        XCTAssertEqual(results.map(\.entry.name), ["Maya-Q1-Review.key", "Hiring plan.key"])
        XCTAssertEqual(results.first?.reasons, ["Name has “Maya”"])
        XCTAssertEqual(results.last?.reasons, ["“Maya” inside the file"])

        q.after = nil
        q.before = nil
        q.mentions = []
        XCTAssertEqual(CueMatcher.match(q, in: index, library: library, now: now).count, 3)
    }

    func testKeywordsNeedAHitAndFolderLimits() {
        let q = CueQuery(text: "", keywords: ["invoice"], folder: "Invoices")
        XCTAssertEqual(CueMatcher.match(q, in: index, library: library, now: now).map(\.entry.name), ["Invoice 1041.pdf"])
        let elsewhere = CueQuery(text: "", keywords: ["invoice"], folder: "Decks")
        XCTAssertTrue(CueMatcher.match(elsewhere, in: index, library: library, now: now).isEmpty)
    }

    func testWordsMatchTheFolderAFileIsIn() {
        let q = CueQuery(text: "", keywords: ["hiring"], kinds: [.document])
        let results = CueMatcher.match(q, in: index, library: library, now: now)
        XCTAssertEqual(results.map(\.entry.name), ["Candidate notes.rtf"])
        XCTAssertEqual(results.first?.reasons, ["In “Hiring”"])
    }

    func testWordsMustAppearWhole() {
        XCTAssertFalse(CueMatcher.nameHas(["lease"], "far lone sails setup.dmg"))
        XCTAssertTrue(CueMatcher.nameHas(["lease"], "lease agreement.pdf"))
    }

    func testLooseMatchFindsFilesWithSomeOfTheWords() {
        let q = CueQuery(text: "", mentions: ["Maya", "Lisbon"], kinds: [.code])
        XCTAssertTrue(CueMatcher.match(q, in: index, library: library, now: now).isEmpty)
        let loose = CueMatcher.matchLoosely(q, in: index, library: library, now: now)
        XCTAssertEqual(loose.map(\.entry.name), ["Maya-Q1-Review.key"])
    }

    func testSpreadsheetKindAndRelaxation() {
        let q = CueQuery(text: "", mentions: ["Lisbon"], kinds: [.spreadsheet])
        XCTAssertTrue(CueMatcher.match(q, in: index, library: library, now: now).isEmpty)
        let relax = CueMatcher.relaxation(for: q, in: index, library: library)
        XCTAssertEqual(relax?.filter.part, .mention("Lisbon"))
        XCTAssertEqual(relax?.count, 1)
    }

    func testKindsByExtension() {
        XCTAssertEqual(CueKind.kinds(forExtension: "pdf"), [.pdf, .document])
        XCTAssertTrue(CueKind.kinds(forExtension: "key").contains(.presentation))
        XCTAssertTrue(CueKind.kinds(forExtension: "PNG").contains(.image))
        XCTAssertTrue(CueKind.kinds(forExtension: "docx").contains(.document))
        XCTAssertFalse(CueKind.kinds(forExtension: "docx").contains(.archive))
        XCTAssertTrue(CueKind.kinds(forExtension: "zip").contains(.archive))
        XCTAssertTrue(CueKind.kinds(forExtension: "csv").contains(.spreadsheet))
    }

    func testFolderNamesForThePrompt() {
        XCTAssertEqual(CueMatcher.folderNames(index: index, library: library), ["Work", "Decks", "Invoices"])
    }
}
