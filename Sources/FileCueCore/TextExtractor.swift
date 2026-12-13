import AppKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// What FileCue can read from a file on this Mac: its text (from PDFs, documents,
/// or text recognition in photos and scans) and, for pictures, a few labels.
public struct FileExtract: Equatable, Sendable {
    public var text: String
    /// Image labels from Apple's on-device classifier, like "document" or "beach".
    public var labels: [String]
    public var pageCount: Int?

    public init(text: String = "", labels: [String] = [], pageCount: Int? = nil) {
        self.text = text
        self.labels = labels
        self.pageCount = pageCount
    }

    public var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && labels.isEmpty }
}

public enum TextExtractor {
    /// Reads up to `maxCharacters` of text. Runs on this Mac only (PDFKit, Vision).
    public static func extract(_ url: URL, maxCharacters: Int = 4_000) -> FileExtract {
        let ext = url.pathExtension.lowercased()
        let type = UTType(filenameExtension: ext)
        func conforms(_ other: UTType) -> Bool { type?.conforms(to: other) ?? false }

        if conforms(.pdf) { return pdf(url, maxCharacters: maxCharacters) }
        if conforms(.image) { return image(url, maxCharacters: maxCharacters) }
        if ["rtf", "rtfd", "doc", "docx", "odt", "html", "htm", "webarchive"].contains(ext) {
            let text = (try? NSAttributedString(url: url, options: [:], documentAttributes: nil))?.string ?? ""
            return FileExtract(text: String(text.prefix(maxCharacters)))
        }
        if conforms(.plainText) || conforms(.sourceCode) || ["md", "csv", "tsv", "json", "log"].contains(ext) {
            return FileExtract(text: readText(url, maxCharacters: maxCharacters))
        }
        return FileExtract()
    }

    static func readText(_ url: URL, maxCharacters: Int) -> String {
        guard let handle = FileHandle(forReadingAtPath: url.path) else { return "" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: maxCharacters * 4)) ?? Data()
        return String(String(decoding: data, as: UTF8.self).prefix(maxCharacters))
    }

    static func pdf(_ url: URL, maxCharacters: Int) -> FileExtract {
        guard let document = PDFDocument(url: url) else { return FileExtract() }
        var text = ""
        for index in 0..<min(document.pageCount, 5) {
            text += (document.page(at: index)?.string ?? "") + "\n"
            if text.count >= maxCharacters { break }
        }
        // A scanned PDF has no text layer: read the first page with text recognition.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 20, let page = document.page(at: 0) {
            let thumbnail = page.thumbnail(of: CGSize(width: 1600, height: 1600), for: .mediaBox)
            if let cgImage = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                text = recognizeText(in: cgImage)
            }
        }
        return FileExtract(text: String(text.prefix(maxCharacters)), pageCount: document.pageCount)
    }

    static func image(_ url: URL, maxCharacters: Int) -> FileExtract {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return FileExtract() }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 2000,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return FileExtract()
        }
        return FileExtract(text: String(recognizeText(in: cgImage).prefix(maxCharacters)), labels: labels(for: cgImage))
    }

    static func recognizeText(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    static func labels(for image: CGImage) -> [String] {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        return (request.results ?? [])
            .filter { $0.confidence > 0.3 }
            .prefix(5)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
    }
}

/// Suggests a clear name for a file with an unclear one, from what's inside it.
public enum RenameSuggester {
    /// Without AI: the document's first real line, or the picture's label, plus the date.
    public static func heuristic(for name: String, extract: FileExtract, date: Date?,
                                 calendar: Calendar = .current) -> String? {
        let day = date.map { CuePrompt.isoDay($0, calendar: calendar) }
        let lines = extract.text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        for line in lines.prefix(12) {
            let words = line.split(separator: " ")
            guard words.filter({ $0.contains(where: \.isLetter) }).count >= 2, line.count <= 70,
                  line.filter(\.isLetter).count >= 6 else { continue }
            let title = words.prefix(7).joined(separator: " ")
            let stem = UnclearName.clean(title)
            guard !stem.isEmpty, !UnclearName.isUnclear(stem) else { continue }
            return stem
        }
        if let label = extract.labels.first {
            let stem = label.prefix(1).uppercased() + label.dropFirst()
            return UnclearName.clean(day.map { "\(stem) \($0)" } ?? stem)
        }
        return nil
    }

    public static func system() -> String {
        """
        You name files on a Mac. Given what is inside a file, reply with JSON only: {"name": "..."}.
        The name is 2 to 6 words that tell a person what the file is, like "Northwind Invoice 1041" or "Health Insurance Card" or "Lisbon Offsite Agenda".
        Use the most specific facts: who it's from, what it is, a number or month if it identifies it.
        Write words with spaces, in Title Case. No underscores, no file extension, no slashes, no quotes, no date stamp at the start, and never repeat the current name.
        If you can't tell what it is, reply {"name": ""}.
        """
    }

    public static func user(name: String, extract: FileExtract, date: Date?, calendar: Calendar = .current) -> String {
        var parts = ["Current name: \(name)"]
        if let date { parts.append("Date: \(CuePrompt.isoDay(date, calendar: calendar))") }
        if !extract.labels.isEmpty { parts.append("Picture shows: \(extract.labels.joined(separator: ", "))") }
        let text = extract.text.trimmingCharacters(in: .whitespacesAndNewlines)
        parts.append(text.isEmpty ? "No readable text." : "Text inside:\n\(text.prefix(1_500))")
        return parts.joined(separator: "\n")
    }

    public static let schemaJSON = #"{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}"#

    public static func parse(_ data: Data, currentName: String = "") -> String? {
        struct Answer: Decodable { let name: String }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        return tidy(answer.name, currentName: currentName)
    }

    /// Cleans a suggested name: spaces for underscores, no leading date stamp, not the old name again.
    public static func tidy(_ suggestion: String, currentName: String = "") -> String? {
        var text = suggestion.replacingOccurrences(of: "_", with: " ")
        text = text.replacingOccurrences(of: #"^\d{4}[-. ]?\d{2}[-. ]?\d{2}[\s\-]*"#, with: "", options: .regularExpression)
        let stem = UnclearName.clean(text)
        guard stem.count >= 3, !UnclearName.isUnclear(stem) else { return nil }
        let old = NameMatcher.fold((currentName as NSString).deletingPathExtension)
        if !old.isEmpty && NameMatcher.fold(stem).contains(old) { return nil }
        if NameMatcher.fold(stem).contains("filecue") { return nil }
        return stem
    }
}

extension OllamaClient {
    /// One JSON answer from the model, shaped by a JSON schema.
    public func json(system: String, user: String, schemaJSON: String, model: String,
                     timeout: TimeInterval = 120) async throws -> Data {
        let schema = try JSONSerialization.jsonObject(with: Data(schemaJSON.utf8))
        let body: [String: Any] = [
            "model": model, "stream": false, "format": schema, "keep_alive": "15m",
            "options": ["temperature": 0],
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        var request = URLRequest(url: baseURL.appendingPathComponent("api/chat"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError where error.code == .cannotConnectToHost {
            throw Failure.notRunning
        }
        struct Reply: Decodable {
            struct Message: Decodable { let content: String }
            let message: Message?
            let error: String?
        }
        let reply = try? JSONDecoder().decode(Reply.self, from: result.0)
        if let error = reply?.error { throw Failure.server(error) }
        guard let content = reply?.message?.content else { throw Failure.badAnswer }
        return Data(content.utf8)
    }
}
