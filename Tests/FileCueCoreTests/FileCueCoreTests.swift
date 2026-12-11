import XCTest
@testable import FileCueCore

final class NameMatcherTests: XCTestCase {
    func score(_ query: String, _ name: String) -> Int? {
        NameMatcher.score(tokens: NameMatcher.tokens(query), key: NameMatcher.fold(name))
    }

    func testExactBeatsPrefixBeatsWordBeatsInside() throws {
        let exact = try XCTUnwrap(score("invoice", "Invoice.pdf"))
        let prefix = try XCTUnwrap(score("inv", "invoice-001.pdf"))
        let word = try XCTUnwrap(score("inv", "my invoice.pdf"))
        let inside = try XCTUnwrap(score("inv", "reinvest.txt"))
        XCTAssertGreaterThan(exact, prefix)
        XCTAssertGreaterThan(prefix, word)
        XCTAssertGreaterThan(word, inside)
    }

    func testEveryWordMustMatch() {
        XCTAssertNotNil(score("nov invoice", "Invoice Nov 2026.pdf"))
        XCTAssertNil(score("nov invoice", "Invoice.pdf"))
        XCTAssertNil(score("xyz", "Invoice.pdf"))
    }

    func testAccentsAndCaseAreIgnored() {
        XCTAssertNotNil(score("resume", "Résumé 2026.pages"))
        XCTAssertNotNil(score("BUDGET", "budget.xlsx"))
    }

    func testLettersInOrderMatchLoosely() {
        XCTAssertNotNil(score("ivc", "invoice.pdf"))
        XCTAssertNil(score("cvi", "invoice.pdf"))
        XCTAssertNil(score("iv", "invoice.pdf"))
    }

    func testLaterWordStartCounts() {
        // "port" is inside "report" but also starts "port-plan"
        XCTAssertEqual(NameMatcher.substringMatch("port", in: "report port-plan"), true)
        XCTAssertEqual(NameMatcher.substringMatch("port", in: "report"), false)
        XCTAssertNil(NameMatcher.substringMatch("zzz", in: "report"))
    }
}

final class LibraryTests: XCTestCase {
    var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("filecue-\(UUID().uuidString)")
        for sub in ["Work/Invoices", "Work/Decks", "Personal"] {
            try FileManager.default.createDirectory(at: temp.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    func testAddingFoldersSpreadsColoursAndSkipsDuplicates() {
        var library = Library()
        guard case .added(let work) = library.addRoot(temp.appendingPathComponent("Work")) else { return XCTFail() }
        guard case .added(let personal) = library.addRoot(temp.appendingPathComponent("Personal")) else { return XCTFail() }
        XCTAssertNotEqual(work.color, personal.color)
        XCTAssertEqual(library.addRoot(temp.appendingPathComponent("Work")), .alreadyIncluded(work))
        XCTAssertEqual(library.addRoot(temp.appendingPathComponent("Work/Invoices")), .alreadyIncluded(work))
        XCTAssertEqual(library.roots.count, 2)
    }

    func testAddingAParentReplacesRootsInsideIt() {
        var library = Library()
        library.addRoot(temp.appendingPathComponent("Work"))
        library.addRoot(temp.appendingPathComponent("Personal"))
        library.addRoot(temp)
        XCTAssertEqual(library.roots.count, 1)
        XCTAssertEqual(library.roots.first?.path, temp.canonicalPath)
    }

    func testRemovingARootRemovesItsSavedFolders() {
        var library = Library()
        guard case .added(let work) = library.addRoot(temp.appendingPathComponent("Work")) else { return XCTFail() }
        let invoices = URL.folder(path: work.path + "/Invoices")
        library.toggleSaved(invoices)
        XCTAssertTrue(library.isSaved(invoices))
        XCTAssertEqual(library.color(forPath: invoices.plainPath), work.color)
        library.removeRoot(id: work.id)
        XCTAssertTrue(library.saved.isEmpty)
    }

    func testStoreRoundTrip() throws {
        var library = Library()
        library.addRoot(temp.appendingPathComponent("Work"))
        let store = LibraryStore(fileURL: temp.appendingPathComponent("support/library.json"))
        try store.save(library)
        XCTAssertEqual(store.load(), library)
    }

    func testUnreadableStoreStartsFresh() throws {
        let file = temp.appendingPathComponent("library.json")
        try Data("not json".utf8).write(to: file)
        XCTAssertEqual(LibraryStore(fileURL: file).load(), Library())
    }
}

final class ListingAndIndexTests: XCTestCase {
    var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("filecue-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: temp.appendingPathComponent("Invoices"), withIntermediateDirectories: true)
        try fm.createDirectory(at: temp.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
        for name in ["b.txt", "a.txt", "Invoices/Invoice 10.pdf", "Invoices/Invoice 9.pdf", ".hidden", "node_modules/pkg/index.js"] {
            try Data("x".utf8).write(to: temp.appendingPathComponent(name))
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    func testListingSkipsHiddenFilesAndSortsLikeFinder() throws {
        let items = try DirectoryLister.list(temp.appendingPathComponent("Invoices"))
        XCTAssertEqual(items.map(\.name), ["Invoice 9.pdf", "Invoice 10.pdf"])
        let top = try DirectoryLister.list(temp)
        XCTAssertFalse(top.contains { $0.name == ".hidden" })
        XCTAssertTrue(top.first { $0.name == "Invoices" }?.isDirectory == true)
    }

    func testListingAMissingFolderSaysSo() {
        XCTAssertThrowsError(try DirectoryLister.list(temp.appendingPathComponent("Gone"))) { error in
            XCTAssertEqual(error as? ListingError, .missing)
        }
    }

    func testSummaryCountsOneLevel() {
        let summary = DirectoryLister.summary(of: temp)
        XCTAssertEqual(summary.folders, 2)
        XCTAssertEqual(summary.total, 4)
    }

    func testIndexSkipsHiddenAndDependencyFolders() {
        let root = Place(url: temp, color: .mist)
        let index = NameIndex.build(roots: [root])
        let names = Set(index.entries.map(\.name))
        XCTAssertTrue(names.contains("Invoice 10.pdf"))
        XCTAssertFalse(names.contains(".hidden"))
        XCTAssertFalse(names.contains("index.js"))
        XCTAssertEqual(index.fileCount, 4)
        XCTAssertEqual(index.fileCount(in: root.id), 4)
        XCTAssertEqual(index.search("invoice 10").first?.entry.name, "Invoice 10.pdf")
    }

    func testHiddenFilesAndDependencyFoldersCanBeIncluded() throws {
        XCTAssertTrue(try DirectoryLister.list(temp, includeHidden: true).contains { $0.name == ".hidden" })
        let index = NameIndex.build(roots: [Place(url: temp, color: .mist)], includeHidden: true, skipping: [])
        let names = Set(index.entries.map(\.name))
        XCTAssertTrue(names.contains(".hidden"))
        XCTAssertTrue(names.contains("index.js"))
    }

    func testCancelledBuildStopsEarly() {
        let token = CancelToken()
        token.cancel()
        XCTAssertTrue(NameIndex.build(roots: [Place(url: temp, color: .mist)], cancel: token).entries.isEmpty)
    }
}

final class ActivityTests: XCTestCase {
    func testBusyFoldersRankByChanges() {
        let root = UUID()
        let now = Date()
        let day: TimeInterval = 86_400
        func file(_ path: String, modifiedDaysAgo: Double, createdDaysAgo: Double) -> IndexEntry {
            IndexEntry(path: path, name: (path as NSString).lastPathComponent, isDirectory: false,
                       modified: now.addingTimeInterval(-modifiedDaysAgo * day),
                       created: now.addingTimeInterval(-createdDaysAgo * day), rootID: root)
        }
        let index = NameIndex(entries: [
            file("/r/Offsite/1.jpg", modifiedDaysAgo: 1, createdDaysAgo: 1),
            file("/r/Offsite/2.jpg", modifiedDaysAgo: 2, createdDaysAgo: 2),
            file("/r/Offsite/3.jpg", modifiedDaysAgo: 3, createdDaysAgo: 3),
            file("/r/Decks/a.key", modifiedDaysAgo: 1.5, createdDaysAgo: 200),
            file("/r/Old/x.txt", modifiedDaysAgo: 90, createdDaysAgo: 90),
        ])
        let busy = Activity.busyFolders(in: index, now: now)
        XCTAssertEqual(busy.map(\.name), ["Offsite", "Decks"])
        XCTAssertEqual(busy.first?.label, "3 new")
        XCTAssertEqual(busy.last?.label, "1 changed")
        XCTAssertEqual(busy.first?.recentFiles.first?.name, "1.jpg")
        XCTAssertEqual(Activity.recentFiles(in: index, limit: 2).map(\.name), ["1.jpg", "a.key"])
    }

    func testGreetingFollowsTheClock() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func at(_ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: hour))!
        }
        XCTAssertEqual(Greeting.text(for: at(8), calendar: calendar), "Good morning")
        XCTAssertEqual(Greeting.text(for: at(14), calendar: calendar), "Good afternoon")
        XCTAssertEqual(Greeting.text(for: at(21), calendar: calendar), "Good evening")
        XCTAssertEqual(Greeting.text(for: at(2), calendar: calendar), "Good evening")
    }

    func testItemCounts() {
        XCTAssertEqual(Formatters.items(1), "1 item")
        XCTAssertEqual(FolderSummary().description, "Empty")
    }
}
