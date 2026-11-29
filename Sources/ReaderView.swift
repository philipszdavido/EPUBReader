import SwiftUI

enum ReaderTheme: String, CaseIterable, Identifiable {
    case light, sepia, dark
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var bg: String {
        switch self { case .light: return "#ffffff"; case .sepia: return "#f4ecd8"; case .dark: return "#16181d" }
    }
    var fg: String {
        switch self { case .light: return "#1c1c1e"; case .sepia: return "#5b4636"; case .dark: return "#d6d6d6" }
    }
    var link: String {
        switch self { case .light: return "#0a60ff"; case .sepia: return "#8a4b08"; case .dark: return "#7ab7ff" }
    }
}

enum ReaderStyle {
    static func css(theme: ReaderTheme, scale: Double) -> String {
        let pct = Int((scale * 100).rounded())
        return """
        html { background: \(theme.bg) !important; -webkit-text-size-adjust: none; }
        body { background: \(theme.bg) !important; color: \(theme.fg) !important;
               font-size: \(pct)% !important; line-height: 1.6 !important;
               max-width: 40em; margin: 0 auto !important; padding: 1.2em 1.4em 3em !important;
               font-family: Georgia, 'Iowan Old Style', serif; }
        body * { color: inherit !important; background-color: transparent !important; }
        a, a * { color: \(theme.link) !important; }
        img, svg, video { max-width: 100% !important; height: auto !important; }
        pre, code { white-space: pre-wrap !important; }
        """
    }
}

@MainActor
final class ReaderModel: ObservableObject {
    @Published var chapters: [EPUBBook.Chapter] = []
    @Published var index = 0
    @Published var rootURL: URL?
    @Published var errorMessage: String?
    @Published var restoreFraction = 0.0

    private var currentFraction = 0.0
    private var bookID: UUID?
    private var store: LibraryStore?

    var currentFileURL: URL? {
        guard let root = rootURL, chapters.indices.contains(index) else { return nil }
        var u = root
        for c in chapters[index].path.split(separator: "/") { u.appendPathComponent(String(c)) }
        return u
    }

    func open(_ record: BookRecord, store: LibraryStore) async {
        self.store = store
        bookID = record.id
        let id = record.id
        do {
            let (book, root) = try await Task.detached(priority: .userInitiated) { () throws -> (EPUBBook, URL) in
                let zip = try ZipArchive(url: Paths.epub(id))
                let book = try EPUBBook.load(from: zip)
                let root = Paths.extracted(id)
                let marker = root.appendingPathComponent(".extracted")
                if !FileManager.default.fileExists(atPath: marker.path) {
                    try? FileManager.default.removeItem(at: root)
                    try zip.extractAll(to: root)
                    try Data().write(to: marker)
                }
                return (book, root)
            }.value

            chapters = book.chapters
            rootURL = root
            if let p = store.progress(for: id) {
                index = min(max(p.chapter, 0), chapters.count - 1)
                restoreFraction = p.fraction
                currentFraction = p.fraction
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func go(to i: Int) {
        guard chapters.indices.contains(i) else { return }
        index = i
        restoreFraction = 0
        currentFraction = 0
        persist()
    }
    func next() { go(to: index + 1) }
    func prev() { go(to: index - 1) }

    func scrolled(_ f: Double) {
        currentFraction = f
        persist()
    }

    func openLink(_ url: URL) {
        guard let root = rootURL?.resolvingSymlinksInPath().path else { return }
        let p = url.resolvingSymlinksInPath().path
        guard p.hasPrefix(root + "/") else { return }
        let rel = String(p.dropFirst(root.count + 1))
        if let i = chapters.firstIndex(where: { $0.path == rel }) { go(to: i) }
    }

    private func persist() {
        guard let id = bookID, !chapters.isEmpty else { return }
        let overall = (Double(index) + currentFraction) / Double(chapters.count)
        store?.saveProgress(ReadingProgress(chapter: index, fraction: currentFraction, overall: overall), for: id)
    }
}

struct ReaderView: View {
    let record: BookRecord
    @EnvironmentObject private var store: LibraryStore
    @StateObject private var model = ReaderModel()
    @AppStorage("fontScale") private var fontScale = 1.0
    @AppStorage("theme") private var themeRaw = ReaderTheme.light.rawValue
    @State private var showTOC = false

    private var theme: ReaderTheme { ReaderTheme(rawValue: themeRaw) ?? .light }

    var body: some View {
        Group {
            if let err = model.errorMessage {
                ContentUnavailableView("Couldn't open book",
                                       systemImage: "exclamationmark.triangle",
                                       description: Text(err))
            } else if let url = model.currentFileURL, let root = model.rootURL {
                EPUBWebView(
                    fileURL: url,
                    rootURL: root,
                    css: ReaderStyle.css(theme: theme, scale: fontScale),
                    initialFraction: model.restoreFraction,
                    onScroll: { model.scrolled($0) },
                    onOpenChapter: { model.openLink($0) }
                )
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            } else {
                ProgressView("Opening…")
            }
        }
        .navigationTitle(record.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showTOC = true } label: { Label("Contents", systemImage: "list.bullet") }
                Menu {
                    Button("Larger Text", systemImage: "textformat.size.larger") {
                        fontScale = min(fontScale + 0.1, 2.0)
                    }
                    Button("Smaller Text", systemImage: "textformat.size.smaller") {
                        fontScale = max(fontScale - 0.1, 0.7)
                    }
                    Picker("Theme", selection: $themeRaw) {
                        ForEach(ReaderTheme.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                } label: { Label("Appearance", systemImage: "textformat") }
            }
        }
        .sheet(isPresented: $showTOC) {
            TOCView(chapters: model.chapters, current: model.index) { model.go(to: $0) }
        }
        .task { await model.open(record, store: store) }
        .onDisappear { store.objectWillChange.send() }
        .preferredColorScheme(theme == .dark ? .dark : .light)
    }

    @ViewBuilder
    private var bottomBar: some View {
        if model.chapters.indices.contains(model.index) {
            HStack {
                Button { model.prev() } label: { Image(systemName: "chevron.left") }
                    .disabled(model.index == 0)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Spacer()
                Text("\(model.chapters[model.index].title)  ·  \(model.index + 1)/\(model.chapters.count)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button { model.next() } label: { Image(systemName: "chevron.right") }
                    .disabled(model.index >= model.chapters.count - 1)
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
            .buttonStyle(.borderless)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }
}

struct TOCView: View {
    let chapters: [EPUBBook.Chapter]
    let current: Int
    let onSelect: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(chapters) { ch in
                    Button {
                        onSelect(ch.id)
                        dismiss()
                    } label: {
                        HStack {
                            Text(ch.title).fontWeight(ch.id == current ? .semibold : .regular)
                            Spacer()
                            if ch.id == current { Image(systemName: "bookmark.fill").foregroundStyle(.tint) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onAppear { proxy.scrollTo(current, anchor: .center) }
            }
            .navigationTitle("Contents")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 480)
        #endif
    }
}
