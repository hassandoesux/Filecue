import XCTest
@testable import FileCueCore

final class TidyTests: XCTestCase {
    var temp: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        temp = fm.temporaryDirectory.appendingPathComponent("filecue-tidy-\(UUID().uuidString)")
        for folder in ["Work/Invoices", "Downloads", "Left/Sub", "Right/Sub"] {
            try fm.createDirectory(at: temp.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let invoice = Data(repeating: 7, count: 50_000)
        try invoice.write(to: temp.appendingPathComponent("Work/Invoices/Invoice 1041.pdf"))
        try invoice.write(to: temp.appendingPathComponent("Work/Invoices/Invoice 1041 (1).pdf"))
        try invoice.write(to: temp.appendingPathComponent("Downloads/Invoice 1041.pdf"))
        // Same size, different bytes: not a duplicate.
        var other = invoice
        other[49_999] = 8
        try other.write(to: temp.appendingPathComponent("Work/Invoices/Invoice 1042.pdf"))
        try Data("hello".utf8).write(to: temp.appendingPathComponent("Left/a.txt"))
        try Data("hello".utf8).write(to: temp.appendingPathComponent("Right/a.txt"))
        try Data("left only".utf8).write(to: temp.appendingPathComponent("Left/Sub/b.txt"))
        try Data("right only".utf8).write(to: temp.appendingPathComponent("Right/Sub/c.txt"))
        try Data("one".utf8).write(to: temp.appendingPathComponent("Left/d.txt"))
        try Data("two!".utf8).write(to: temp.appendingPathComponent("Right/d.txt"))
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: temp)
    }

    func testFindsExactDuplicatesAndKeepsTheOriginal() {
        let index = NameIndex.build(roots: [Place(url: temp, color: .mist)])
        let groups = DuplicateFinder.find(in: index, minimumSize: 1_000)
        XCTAssertEqual(groups.count, 1)
        let group = groups[0]
        XCTAssertEqual(group.files.count, 3)
        XCTAssertEqual(group.keep.name, "Invoice 1041.pdf")
        XCTAssertFalse(group.keep.path.contains("Downloads"))
        XCTAssertEqual(group.wasted, 100_000)
        XCTAssertTrue(group.extras.allSatisfy { DuplicateFinder.isSafeToRemoveAutomatically($0, keeping: group.keep) })
    }

    func testCopyNames() {
        XCTAssertTrue(DuplicateFinder.looksLikeCopy("Invoice (1).pdf"))
        XCTAssertTrue(DuplicateFinder.looksLikeCopy("Report copy.pdf"))
        XCTAssertTrue(DuplicateFinder.looksLikeCopy("Report copy 2.pdf"))
        XCTAssertFalse(DuplicateFinder.looksLikeCopy("Lisbon day 3.png"))
        XCTAssertFalse(DuplicateFinder.looksLikeCopy("Copywriting notes.txt"))
    }

    func testFolderSizesAddUp() {
        let index = NameIndex.build(roots: [Place(url: temp, color: .mist)])
        let tree = SizeTree(index: index)
        let root = temp.canonicalPath
        XCTAssertEqual(tree.bytes(in: root + "/Work"), 150_000)
        XCTAssertEqual(tree.items(in: root).first?.name, "Work")
        XCTAssertEqual(tree.largestFiles(under: root, in: index, limit: 1).first?.size, 50_000)
    }

    func testCompareTwoFolders() {
        let rows = FolderComparer.compare(temp.appendingPathComponent("Left"), temp.appendingPathComponent("Right"))
        let status = Dictionary(uniqueKeysWithValues: rows.map { ($0.relativePath, $0.status) })
        XCTAssertEqual(status["a.txt"], .same)
        XCTAssertEqual(status["Sub/b.txt"], .onlyLeft)
        XCTAssertEqual(status["Sub/c.txt"], .onlyRight)
        XCTAssertEqual(status["d.txt"], .different)
    }

    func testUnclearNames() {
        for name in ["IMG_3310.jpg", "Scan 9.pdf", "Untitled.docx", "Screenshot 2026-12-01 at 10.22.11.png",
                     "8f3a2c91d0.pdf", "PXL_20261103_101122.jpg", "document (3).pdf", "20261103_101122.jpg"] {
            XCTAssertTrue(UnclearName.isUnclear(name), name)
        }
        for name in ["Invoice 1041.pdf", "Lisbon day 3.png", "Lease agreement.pdf", "Resume.docx"] {
            XCTAssertFalse(UnclearName.isUnclear(name), name)
        }
    }

    func testRenameDestinationKeepsExtensionAndAvoidsClashes() {
        let url = URL(fileURLWithPath: "/x/IMG_1.jpg")
        let taken: Set<String> = ["/x/Receipt.jpg"]
        XCTAssertEqual(UnclearName.destination(for: url, newStem: "Receipt", exists: taken.contains).lastPathComponent,
                       "Receipt 2.jpg")
        XCTAssertEqual(UnclearName.clean("  Invoice: Northwind/1041. "), "Invoice- Northwind-1041")
    }

    func testRenameFromTextWithoutAI() {
        let extract = FileExtract(text: "\n123\nNorthwind Traders Invoice 1041\nTotal 400")
        XCTAssertEqual(RenameSuggester.heuristic(for: "Scan 9.pdf", extract: extract, date: nil),
                       "Northwind Traders Invoice 1041")
        let picture = FileExtract(text: "", labels: ["beach", "sky"])
        XCTAssertEqual(RenameSuggester.heuristic(for: "IMG_1.jpg", extract: picture, date: nil), "Beach")
        XCTAssertEqual(RenameSuggester.parse(Data(#"{"name":"Health Insurance Card"}"#.utf8)), "Health Insurance Card")
        XCTAssertNil(RenameSuggester.parse(Data(#"{"name":""}"#.utf8)))
        XCTAssertEqual(RenameSuggester.tidy("20261209_Moon_Celestial_Outdoor"), "Moon Celestial Outdoor")
        XCTAssertNil(RenameSuggester.tidy("FileCue Scan 9", currentName: "Scan 9.pdf"))
        XCTAssertEqual(RenameSuggester.tidy("2026-12-09 Outdoor Moon Shot"), "Outdoor Moon Shot")
    }

    func testReadsPlainText() throws {
        let file = temp.appendingPathComponent("notes.txt")
        try Data("Kyoto trip plan".utf8).write(to: file)
        XCTAssertEqual(TextExtractor.extract(file).text, "Kyoto trip plan")
    }
}
