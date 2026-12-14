import XCTest
@testable import FileCueCore

final class ContentStoreTests: XCTestCase {
    var temp: URL!
    var store: ContentStore!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("filecue-content-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        store = try ContentStore(url: temp.appendingPathComponent("content.sqlite"))
    }

    override func tearDownWithError() throws {
        store = nil
        try? FileManager.default.removeItem(at: temp)
    }

    func testStoresSearchesAndForgets() {
        let date = Date(timeIntervalSince1970: 1_000)
        store.replace(path: "/a/Lease.pdf", modified: date, size: 10, chunks: [
            ContentChunk(path: "/a/Lease.pdf", page: 1, text: "Residential lease between Maya and Northwind Homes."),
            ContentChunk(path: "/a/Lease.pdf", page: 4, text: "Pets: one cat is allowed with a deposit of $300."),
        ])
        store.replace(path: "/a/IMG_3310.png", modified: date, size: 10, chunks: [
            ContentChunk(path: "/a/IMG_3310.png", page: nil, text: "BLUE CROSS Health Insurance Card\nMember ID XJH4471"),
        ])
        XCTAssertFalse(store.needsIndexing(path: "/a/Lease.pdf", modified: date))
        XCTAssertTrue(store.needsIndexing(path: "/a/Lease.pdf", modified: date.addingTimeInterval(60)))
        XCTAssertTrue(store.needsIndexing(path: "/a/New.pdf", modified: date))

        let hits = store.search(["pets", "deposit"])
        XCTAssertEqual(hits.first?.path, "/a/Lease.pdf")
        XCTAssertEqual(hits.first?.page, 4)
        XCTAssertEqual(store.paths(mentioning: "insurance card"), ["/a/IMG_3310.png"])
        XCTAssertEqual(store.paths(mentioning: "insurance"), ["/a/IMG_3310.png"])
        XCTAssertEqual(store.chunks(matching: ["member"]).first?.text.contains("XJH4471"), true)
        XCTAssertEqual(store.counts().read, 2)

        store.prune(keeping: ["/a/Lease.pdf"])
        XCTAssertTrue(store.paths(mentioning: "insurance").isEmpty)
        XCTAssertEqual(store.counts().read, 1)

        store.setSummary("A lease.", path: "/a/Lease.pdf", modified: date)
        XCTAssertEqual(store.summary(path: "/a/Lease.pdf", modified: date), "A lease.")
        XCTAssertNil(store.summary(path: "/a/Lease.pdf", modified: date.addingTimeInterval(60)))
    }

    func testSearchWordsCannotBreakTheQuery() {
        XCTAssertTrue(store.search(["\"", "*", ")"]).isEmpty)
        XCTAssertEqual(ContentStore.clean("car's \"VIN\"*"), "car s VIN")
    }

    func testIndexerReadsTextFiles() throws {
        let file = temp.appendingPathComponent("Kyoto trip.txt")
        try Data("Day 1: Fushimi Inari at sunrise.\nDay 2: Arashiyama bamboo grove.".utf8).write(to: file)
        let index = NameIndex.build(roots: [Place(url: temp, color: .mist)])
        XCTAssertEqual(ContentIndexer.run(index: index, store: store, includeImages: false), 1)
        XCTAssertFalse(store.paths(mentioning: "arashiyama").isEmpty)
        XCTAssertEqual(ContentIndexer.run(index: index, store: store, includeImages: false), 0, "unchanged files are skipped")
    }

    func testSplitKeepsPiecesSmall() {
        let text = (1...100).map { "Line \($0) with some words in it." }.joined(separator: "\n")
        let pieces = TextExtractor.split(text, size: 200)
        XCTAssertTrue(pieces.count > 10)
        XCTAssertTrue(pieces.allSatisfy { $0.count <= 200 })
        XCTAssertTrue(TextExtractor.split("   ").isEmpty)
    }
}

final class AnsweringTests: XCTestCase {
    struct FakeBackend: AIBackend {
        let reply: String
        var isLocal: Bool { true }
        var providerName: String { "Test" }
        func json(system: String, user: String, schemaJSON: String) async throws -> Data { Data(reply.utf8) }
    }

    let excerpts = [
        ContentChunk(path: "/a/Tax 2025.pdf", page: 2, text: "Estimated tax payments made in 2025: $4,800.00 total."),
        ContentChunk(path: "/a/Lease.pdf", page: 4, text: "Pets: one cat is allowed."),
    ]

    func testQuestionsAreRecognised() {
        XCTAssertTrue(CueAnswering.isQuestion("How much did I pay in estimated taxes last year?"))
        XCTAssertTrue(CueAnswering.isQuestion("what's my car's VIN"))
        XCTAssertFalse(CueAnswering.isQuestion("invoices from Northwind"))
        XCTAssertFalse(CueAnswering.isQuestion("is"))
    }

    func testAnswersKeepTheirSourceAndRealQuotesOnly() throws {
        let good = #"{"answer":"You paid $4,800 in estimated taxes in 2025.","source":1,"quote":"Estimated tax payments made in 2025: $4,800.00"}"#
        let answer = try XCTUnwrap(CueAnswering.parse(Data(good.utf8), excerpts: excerpts))
        XCTAssertEqual(answer.source?.page, 2)
        XCTAssertNotNil(answer.quote)
        let madeUp = #"{"answer":"One cat.","source":2,"quote":"dogs are welcome"}"#
        XCTAssertNil(try XCTUnwrap(CueAnswering.parse(Data(madeUp.utf8), excerpts: excerpts)).quote)
        XCTAssertNil(CueAnswering.parse(Data(#"{"answer":"","source":0,"quote":""}"#.utf8), excerpts: excerpts))
        XCTAssertNil(CueAnswering.parse(Data(#"{"answer":"x","source":9,"quote":""}"#.utf8), excerpts: excerpts))
    }

    func testSearchTermsComeFromTheQuestion() {
        let reading = CueQuery(text: "", keywords: ["tax"])
        let terms = CueAnswering.searchTerms(for: "How much did I pay in estimated taxes last year?", reading: reading)
        XCTAssertTrue(terms.contains("estimated"))
        XCTAssertTrue(terms.contains("tax"))
        XCTAssertFalse(terms.contains("how"))
        XCTAssertFalse(terms.contains("much"))
        XCTAssertFalse(terms.contains("pay"))
        XCTAssertEqual(CueAnswering.searchTerms(for: "How much was invoice 1041?", reading: CueQuery(text: "")), ["invoice", "1041"])
    }

    func testPicksTheNewestGeminiFlash() {
        let models: [(name: String, methods: [String])] = [
            ("models/gemini-3.5-flash", ["generateContent"]),
            ("models/gemini-3.8-flash", ["generateContent"]),
            ("models/gemini-3.8-flash-lite", ["generateContent"]),
            ("models/gemini-3.9-flash-preview-05", ["generateContent"]),
            ("models/gemini-3.8-pro", ["generateContent"]),
            ("models/text-embedding-004", ["embedContent"]),
        ]
        XCTAssertEqual(CloudBackend.newestFlash(models), "gemini-3.8-flash")
        XCTAssertNil(CloudBackend.newestFlash([]))
    }

    func testJSONInsideWords() {
        let data = JSONText.firstObject(in: "Sure! {\"name\": \"A {b}\"} Hope that helps.")
        XCTAssertEqual(data.flatMap { String(data: $0, encoding: .utf8) }, "{\"name\": \"A {b}\"}")
        XCTAssertNil(JSONText.firstObject(in: "no json here"))
    }

    func testReadingWithAnyBackend() async throws {
        let backend = FakeBackend(reply: #"{"keywords":["lease"],"mentions":[],"kinds":["pdf"],"after":"","before":"","folder":""}"#)
        let rules = RuleReader().read("my lease pdf")
        let query = try await CueReading.interpret("my lease pdf", backend: backend, folders: [], rules: rules)
        XCTAssertEqual(query.keywords, ["lease"])
        XCTAssertEqual(query.reader, .privateAI)
    }
}
