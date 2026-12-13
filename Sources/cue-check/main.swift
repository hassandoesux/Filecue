// cue-check: runs Ask Cue from the command line against the folders saved in
// FileCue's library, printing how each description was read and the top matches.
//
//   swift run cue-check "invoices from last month" "the slides I sent Maya in March"
//   swift run cue-check --require-ai --model qwen2.5:3b --host http://127.0.0.1:11435 "…"
import FileCueCore
import Foundation

var arguments = Array(CommandLine.arguments.dropFirst())
var requireAI = false
var tidy = false
var questions: [String] = []
var model = OllamaClient.defaultModel
var host = "http://127.0.0.1:11434"
var queries: [String] = []
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--require-ai": requireAI = true
    case "--tidy": tidy = true
    case "--ask": if !arguments.isEmpty { questions.append(arguments.removeFirst()) }
    case "--model": model = arguments.isEmpty ? model : arguments.removeFirst()
    case "--host": host = arguments.isEmpty ? host : arguments.removeFirst()
    default: queries.append(argument)
    }
}

let library = LibraryStore.standard.load()
guard !library.roots.isEmpty else {
    print("No folders in FileCue's library yet. Add some in the app first.")
    exit(1)
}
let index = NameIndex.build(roots: library.roots)
let folders = CueMatcher.folderNames(index: index, library: library)
print("Folders: \(library.roots.map(\.name).joined(separator: ", ")), \(index.fileCount) files")

let client = OllamaClient(baseURL: URL(string: host)!)
let installed = await client.models()
let aiReady = installed?.contains { OllamaClient.matches($0.name, model) } ?? false
print(aiReady ? "Private AI: \(model) ready" : "Private AI: not ready, using rules only")
if requireAI && !aiReady { exit(2) }

var failures = 0
for text in queries {
    print("\n“\(text)”")
    let rules = RuleReader(folderNames: folders).read(text)
    var query = rules
    if aiReady {
        let started = Date()
        do {
            query = try await client.interpret(text, model: model, folders: folders, rules: rules)
            print(String(format: "  read by private AI in %.1fs", Date().timeIntervalSince(started)))
        } catch {
            print("  private AI failed: \(error.localizedDescription); using rules")
            if requireAI { failures += 1 }
        }
    } else {
        print("  read by rules")
    }
    print("  filters: " + query.filters().map(\.label).joined(separator: " · "))
    let content = SpotlightSearch.hits(for: query, roots: library.roots.map(\.path))
    let results = CueMatcher.match(query, in: index, library: library, content: content)
    print("  \(results.count) results")
    for result in results.prefix(5) {
        print("   - \(result.entry.name)  [\(result.reasons.joined(separator: "; "))]")
    }
    if results.isEmpty, let relax = CueMatcher.relaxation(for: query, in: index, library: library, content: content) {
        print("  without \(relax.filter.label): \(relax.count) results")
    }
}
if !questions.isEmpty {
    print("\nReading inside files")
    let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("cue-check-\(UUID().uuidString).sqlite")
    let store = try ContentStore(url: dbURL)
    let started = Date()
    let read = ContentIndexer.run(index: index, store: store, includeImages: true)
    let counts = store.counts()
    print(String(format: "  read %d files (%d with text) in %.1fs", read, counts.withText, Date().timeIntervalSince(started)))
    let backend = LocalBackend(client: client, model: model)
    for question in questions {
        print("\nQ: \(question)")
        let rules = RuleReader(folderNames: folders).read(question)
        var reading = rules
        if aiReady, let q = try? await CueReading.interpret(question, backend: backend, folders: folders, rules: rules) { reading = q }
        let terms = CueAnswering.searchTerms(for: question, reading: reading)
        let excerpts = store.chunks(matching: terms, limit: 6)
        print("  looked for: \(terms.joined(separator: ", ")); \(excerpts.count) excerpts from \(Set(excerpts.map(\.name)).sorted().joined(separator: ", "))")
        guard aiReady, !excerpts.isEmpty else { continue }
        let t0 = Date()
        if let data = try? await backend.json(system: CueAnswering.system(), user: CueAnswering.user(question: question, excerpts: excerpts),
                                               schemaJSON: CueAnswering.schemaJSON),
           let answer = CueAnswering.parse(data, excerpts: excerpts) {
            let page = answer.source?.page.map { ", page \($0)" } ?? ""
            print(String(format: "  A (%.1fs): ", Date().timeIntervalSince(t0)) + answer.text)
            print("     from \(answer.source?.name ?? "?")\(page); quote: \(answer.quote ?? "-")")
        } else {
            print("  A: (no answer)")
            if requireAI { failures += 1 }
        }
    }
    try? FileManager.default.removeItem(at: dbURL)
}

if tidy {
    print("\nTidy")
    let groups = DuplicateFinder.find(in: index)
    print("  \(groups.count) sets of copies")
    for group in groups.prefix(5) {
        let safe = group.extras.filter { DuplicateFinder.isSafeToRemoveAutomatically($0, keeping: group.keep) }
        print("   - keep \(group.keep.name); extras: \(group.extras.map(\.name).joined(separator: ", ")); safe on its own: \(safe.count)")
    }
    let tree = SizeTree(index: index)
    for root in library.roots {
        print("  \(root.name): \(ByteCountFormatter.string(fromByteCount: tree.bytes(in: root.path), countStyle: .file))")
    }
    let unclear = index.entries.filter { !$0.isDirectory && UnclearName.isUnclear($0.name) }
    print("  \(unclear.count) unclear names")
    for entry in unclear.prefix(5) {
        let extract = TextExtractor.extract(entry.url)
        var suggestion = RenameSuggester.heuristic(for: entry.name, extract: extract, date: entry.created)
        var source = "rules"
        if aiReady, let data = try? await client.json(system: RenameSuggester.system(),
                                                      user: RenameSuggester.user(name: entry.name, extract: extract, date: entry.created),
                                                      schemaJSON: RenameSuggester.schemaJSON, model: model),
           let name = RenameSuggester.parse(data, currentName: entry.name) {
            suggestion = name
            source = "private AI"
        }
        print("   - \(entry.name) → \(suggestion ?? "(no suggestion)") [\(source); read \(extract.text.count) characters, labels: \(extract.labels.joined(separator: ", "))]")
    }
}
exit(failures == 0 ? 0 : 3)
