import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    var onOpen: () -> Void

    @State private var showAdd = false
    @State private var editing: ReadoutDocument?

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.sorted) { doc in
                    Button {
                        player.open(doc, autoplay: true)
                        onOpen()
                    } label: {
                        DocumentRow(doc: doc, isCurrent: doc.id == player.currentDocID)
                    }
                    .foregroundStyle(.primary)
                    .swipeActions {
                        Button(role: .destructive) { player.deleteDocument(doc.id) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        Button { editing = doc } label: { Label("Edit", systemImage: "pencil") }
                            .tint(.blue)
                    }
                    .contextMenu {
                        Button { editing = doc } label: { Label("Edit text", systemImage: "pencil") }
                        Button { player.restartDocument(doc.id) } label: { Label("Start over", systemImage: "arrow.counterclockwise") }
                        if let url = doc.sourceURL {
                            Link(destination: url) { Label("Open original page", systemImage: "safari") }
                        }
                        Button(role: .destructive) { player.deleteDocument(doc.id) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
            .overlay {
                if library.documents.isEmpty {
                    ContentUnavailableView {
                        Label("Your library is empty", systemImage: "books.vertical")
                    } description: {
                        Text("Paste text, add a web link or open a text file.")
                    } actions: {
                        Button("Add something to read") { showAdd = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add")
                }
            }
            .sheet(isPresented: $showAdd) {
                AddTextView(existing: nil) { doc in
                    player.open(doc, autoplay: true)
                    onOpen()
                }
            }
            .sheet(item: $editing) { doc in
                AddTextView(existing: doc) { updated in
                    if updated.id == player.currentDocID { player.reloadCurrent() }
                }
            }
        }
    }
}

struct DocumentRow: View {
    let doc: ReadoutDocument
    let isCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if isCurrent { Image(systemName: "speaker.wave.2.fill").foregroundStyle(Color.accentColor) }
                Text(doc.title).font(.headline).lineLimit(2)
            }
            HStack(spacing: 6) {
                Text(doc.finished ? "Finished" : "\(Int((doc.progress * 100).rounded()))%")
                if let host = doc.sourceURL?.host { Text("· \(host)") }
                Spacer()
                Text(doc.lastOpened, style: .relative)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ProgressView(value: doc.finished ? 1 : doc.progress)
                .tint(isCurrent ? Color.accentColor : Color.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// Add a new text (paste, web link, file) or edit an existing one.
struct AddTextView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore

    let existing: ReadoutDocument?
    var onSave: (ReadoutDocument) -> Void

    @State private var title = ""
    @State private var text = ""
    @State private var link = ""
    @State private var source: URL?
    @State private var loading = false
    @State private var error: String?
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                if existing == nil {
                    Section {
                        HStack {
                            TextField("https://…", text: $link)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .onSubmit { Task { await fetch() } }
                            if loading {
                                ProgressView()
                            } else {
                                Button("Get text") { Task { await fetch() } }
                                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }
                        if let error {
                            Text(error).font(.footnote).foregroundStyle(.red)
                        }
                    } header: {
                        Text("From a web link")
                    } footer: {
                        Text("Works for most articles and blog posts. Pages behind a login or paywall may not work.")
                    }
                }

                Section("Title") {
                    TextField("Optional", text: $title)
                }

                Section {
                    HStack {
                        PasteButton(payloadType: String.self) { strings in
                            let pasted = strings.joined(separator: "\n\n")
                            Task { @MainActor in
                                if existing == nil, WebImporter.looksLikeURL(pasted) {
                                    link = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                                    await fetch()
                                } else {
                                    text = text.isEmpty ? pasted : text + "\n\n" + pasted
                                }
                            }
                        }
                        .labelStyle(.titleAndIcon)
                        Spacer()
                        Button { showImporter = true } label: { Label("Open file", systemImage: "doc") }
                    }
                    .buttonStyle(.borderless)
                    TextEditor(text: $text)
                        .frame(minHeight: 280)
                } header: {
                    Text("Text")
                } footer: {
                    Text(stats)
                }
            }
            .navigationTitle(existing == nil ? "Add text" : "Edit text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? "Read" : "Save") { save() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .text, .html]) { result in
                importFile(result)
            }
            .onAppear {
                if let doc = existing {
                    title = doc.title
                    text = doc.text
                    source = doc.sourceURL
                }
            }
        }
    }

    private var stats: String {
        let words = text.split(whereSeparator: \.isWhitespace).count
        guard words > 0 else { return "Leave a blank line between paragraphs." }
        let minutes = max(1, Int((Double(words) / 165).rounded()))
        return "\(words) words · about \(minutes) min at 1×"
    }

    @MainActor
    private func fetch() async {
        let input = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let page = try await WebImporter.fetch(input)
            text = page.text
            if title.isEmpty { title = page.title }
            source = page.url
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let err):
            error = err.localizedDescription
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                error = "Couldn't open that file."
                return
            }
            let raw = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            if url.pathExtension.lowercased().hasPrefix("htm"), let extracted = try? WebImporter.extract(html: raw) {
                text = extracted.text
                if title.isEmpty { title = extracted.title ?? url.deletingPathExtension().lastPathComponent }
            } else {
                text = raw
                if title.isEmpty { title = url.deletingPathExtension().lastPathComponent }
            }
        }
    }

    private func save() {
        if var doc = existing {
            doc.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? ReadoutDocument.makeTitle(from: text) : title
            doc.text = text
            library.update(doc)
            onSave(doc)
        } else {
            let doc = library.add(title: title, text: text, source: source)
            onSave(doc)
        }
        dismiss()
    }
}
