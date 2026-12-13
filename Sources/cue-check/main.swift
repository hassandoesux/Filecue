// cue-check: runs Ask Cue from the command line against the folders saved in
// FileCue's library, printing how each description was read and the top matches.
//
//   swift run cue-check "invoices from last month" "the slides I sent Maya in March"
//   swift run cue-check --require-ai --model qwen2.5:3b --host http://127.0.0.1:11435 "…"
import FileCueCore
import Foundation

var arguments = Array(CommandLine.arguments.dropFirst())
var requireAI = false
var model = OllamaClient.defaultModel
var host = "http://127.0.0.1:11434"
var queries: [String] = []
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--require-ai": requireAI = true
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
exit(failures == 0 ? 0 : 3)
