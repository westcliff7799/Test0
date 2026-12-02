import Foundation

/// Saved texts, stored as JSON in Application Support.
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var documents: [ReadoutDocument] = []

    private let fileURL: URL
    private var saveWork: DispatchWorkItem?

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("library.json")
        if let data = try? Data(contentsOf: fileURL),
           let docs = try? JSONDecoder().decode([ReadoutDocument].self, from: data) {
            documents = docs
        }
    }

    var sorted: [ReadoutDocument] { documents.sorted { $0.lastOpened > $1.lastOpened } }

    func document(_ id: UUID) -> ReadoutDocument? { documents.first { $0.id == id } }

    @discardableResult
    func add(title: String, text: String, source: URL? = nil) -> ReadoutDocument {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let doc = ReadoutDocument(title: t.isEmpty ? ReadoutDocument.makeTitle(from: text) : t, text: text, sourceURL: source)
        documents.append(doc)
        scheduleSave()
        return doc
    }

    func update(_ doc: ReadoutDocument) {
        guard let i = documents.firstIndex(where: { $0.id == doc.id }) else { return }
        documents[i] = doc
        scheduleSave()
    }

    func touch(_ id: UUID) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[i].lastOpened = Date()
        scheduleSave()
    }

    func updatePosition(_ id: UUID, position: ReadingPosition, progress: Double, finished: Bool) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[i].position = position
        documents[i].progress = progress
        documents[i].finished = finished
        scheduleSave()
    }

    func delete(_ id: UUID) {
        documents.removeAll { $0.id == id }
        scheduleSave()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        guard let data = try? JSONEncoder().encode(documents) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
