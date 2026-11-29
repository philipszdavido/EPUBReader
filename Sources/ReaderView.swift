import SwiftUI

// MARK: - Themes & typography

enum ReaderTheme: String, CaseIterable, Identifiable {
    case light, sepia, dark
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var bg: String {
        switch self { case .light: return "#ffffff"; case .sepia: return "#f6eedc"; case .dark: return "#121214" }
    }
    var fg: String {
        switch self { case .light: return "#1d1d1f"; case .sepia: return "#4a3b2c"; case .dark: return "#d4d4d8" }
    }
    var link: String {
        switch self { case .light: return "#0a66e0"; case .sepia: return "#8a4b08"; case .dark: return "#6cb2ff" }
    }
    var bgColor: Color { Color(hex: bg) }
    var fgColor: Color { Color(hex: fg) }
}

enum ReaderStyle {
    static func css(theme: ReaderTheme, scale: Double, serif: Bool) -> String {
        let pct = Int((scale * 100).rounded())
        #if os(iOS)
        let top = 64, bottom = 72
        #else
        let top = 28, bottom = 56
        #endif
        let family = serif
            ? "'New York', ui-serif, 'Iowan Old Style', Georgia, serif"
            : "-apple-system, 'SF Pro Text', 'Helvetica Neue', sans-serif"
        return """
        html { background: \(theme.bg) !important; -webkit-text-size-adjust: none; -webkit-tap-highlight-color: transparent; }
        body { background: \(theme.bg) !important; color: \(theme.fg) !important;
               font-family: \(family) !important; font-size: \(pct)% !important;
               line-height: 1.65 !important; max-width: 38em; margin: 0 auto !important;
               padding: \(top)px 1.6em \(bottom)px !important;
               text-align: left; -webkit-hyphens: auto; hyphens: auto;
               font-kerning: normal; text-rendering: optimizeLegibility; }
        body * { color: inherit !important; background-color: transparent !important; }
        p, li, div, span, blockquote, td { font-family: inherit !important; }
        p { margin: 0 0 0.85em; }
        h1, h2, h3, h4 { text-align: left !important; line-height: 1.25 !important; font-weight: 600 !important;
                         margin: 1.4em 0 0.6em !important; -webkit-hyphens: manual; hyphens: manual; }
        a, a * { color: \(theme.link) !important; text-decoration: none !important; }
        img, svg, video { max-width: 100% !important; height: auto !important; }
        pre, code { white-space: pre-wrap !important; font-family: ui-monospace, Menlo, monospace !important; }
        ::selection { background: rgba(10,132,255,0.30); }
        """
    }
}

// MARK: - Model

@MainActor
final class ReaderModel: ObservableObject {
    @Published var chapters: [EPUBBook.Chapter] = []
    @Published var index = 0
    @Published var rootURL: URL?
    @Published var errorMessage: String?
    @Published var restoreFraction = 0.0
    @Published private(set) var fraction = 0.0

    private var bookID: UUID?
    private var store: LibraryStore?

    var overall: Double {
        chapters.isEmpty ? 0 : min(1, (Double(index) + fraction) / Double(chapters.count))
    }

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
                fraction = p.fraction
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func go(to i: Int) {
        guard chapters.indices.contains(i) else { return }
        index = i
        restoreFraction = 0
        fraction = 0
        persist()
    }
    func next() { go(to: index + 1) }
    func prev() { go(to: index - 1) }

    func scrolled(_ f: Double) {
        fraction = f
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
        store?.saveProgress(ReadingProgress(chapter: index, fraction: fraction, overall: overall), for: id)
    }
}

// MARK: - Reader

struct ReaderView: View {
    let record: BookRecord
    @EnvironmentObject private var store: LibraryStore
    @StateObject private var model = ReaderModel()
    @AppStorage("fontScale") private var fontScale = 1.0
    @AppStorage("theme") private var themeRaw = ReaderTheme.light.rawValue
    @AppStorage("fontStyle") private var fontStyle = "serif"
    @State private var showTOC = false
    @State private var showAppearance = false
    @State private var chromeVisible = true

    private var theme: ReaderTheme { ReaderTheme(rawValue: themeRaw) ?? .light }

    /// On iOS a tap on the page hides/shows the bars, like Apple Books. On macOS they stay visible.
    private var showChrome: Bool {
        #if os(iOS)
        return chromeVisible
        #else
        return true
        #endif
    }

    var body: some View {
        ZStack {
            theme.bgColor.ignoresSafeArea()
            content
        }
        #if os(macOS)
        .navigationTitle(record.title)
        #else
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(chromeVisible ? .visible : .hidden, for: .navigationBar)
        .toolbarBackground(theme.bgColor, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .statusBarHidden(!chromeVisible)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showTOC = true } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel("Contents")
                    .help("Contents")
                Button { showAppearance.toggle() } label: { Image(systemName: "textformat.size") }
                    .accessibilityLabel("Appearance")
                    .help("Appearance")
                    .popover(isPresented: $showAppearance, arrowEdge: .top) {
                        AppearancePanel(fontScale: $fontScale, themeRaw: $themeRaw, fontStyle: $fontStyle)
                        #if os(iOS)
                            .presentationCompactAdaptation(.popover)
                        #endif
                    }
            }
        }
        .sheet(isPresented: $showTOC) {
            TOCView(chapters: model.chapters, current: model.index) { model.go(to: $0) }
        }
        .task {
            store.markOpened(record.id)
            await model.open(record, store: store)
        }
        .onDisappear { store.objectWillChange.send() }
        .preferredColorScheme(theme == .dark ? .dark : .light)
        .animation(.easeInOut(duration: 0.2), value: chromeVisible)
    }

    @ViewBuilder
    private var content: some View {
        if let err = model.errorMessage {
            ContentUnavailableView("Couldn't Open Book",
                                   systemImage: "exclamationmark.triangle",
                                   description: Text(err))
        } else if model.currentFileURL != nil {
            page.overlay(alignment: .bottom) { footer }
        } else {
            ProgressView().controlSize(.large)
        }
    }

    @ViewBuilder
    private var page: some View {
        if let url = model.currentFileURL, let root = model.rootURL {
            let web = EPUBWebView(
                fileURL: url,
                rootURL: root,
                css: ReaderStyle.css(theme: theme, scale: fontScale, serif: fontStyle == "serif"),
                initialFraction: model.restoreFraction,
                onScroll: { model.scrolled($0) },
                onOpenChapter: { model.openLink($0) },
                onTap: { chromeVisible.toggle() }
            )
            #if os(iOS)
            web.ignoresSafeArea()
            #else
            web
            #endif
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if showChrome {
                Button { model.prev() } label: { Image(systemName: "chevron.left") }
                    .disabled(model.index == 0)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .accessibilityLabel("Previous Chapter")
            }
            Spacer(minLength: 0)
            if model.chapters.indices.contains(model.index) {
                Text("\(model.chapters[model.index].title)  ·  \(Int(model.overall * 100))%")
                    .font(.caption)
                    .foregroundStyle(theme.fgColor.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if showChrome {
                Button { model.next() } label: { Image(systemName: "chevron.right") }
                    .disabled(model.index >= model.chapters.count - 1)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .accessibilityLabel("Next Chapter")
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 20)
        .frame(height: 32)
        .background(theme.bgColor.opacity(0.96))
    }
}

// MARK: - Appearance popover

struct AppearancePanel: View {
    @Binding var fontScale: Double
    @Binding var themeRaw: String
    @Binding var fontStyle: String

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 0) {
                Button { fontScale = max(0.7, fontScale - 0.1) } label: {
                    Text("A").font(.system(size: 14)).frame(maxWidth: .infinity, minHeight: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Smaller Text")
                Divider().frame(height: 22)
                Button { fontScale = min(2.0, fontScale + 0.1) } label: {
                    Text("A").font(.system(size: 24)).frame(maxWidth: .infinity, minHeight: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Larger Text")
            }
            .buttonStyle(.plain)
            .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary))

            HStack(spacing: 16) {
                ForEach(ReaderTheme.allCases) { t in
                    let selected = themeRaw == t.rawValue
                    Button { themeRaw = t.rawValue } label: {
                        Circle()
                            .fill(t.bgColor)
                            .overlay(Circle().strokeBorder(selected ? Color.accentColor : Color.gray.opacity(0.35),
                                                           lineWidth: selected ? 3 : 1))
                            .overlay(Text("Aa").font(.system(size: 15, design: .serif)).foregroundColor(t.fgColor))
                            .frame(width: 52, height: 52)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t.label)
                }
            }

            Picker("Font", selection: $fontStyle) {
                Text("Serif").tag("serif")
                Text("Sans").tag("sans")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(16)
        .frame(width: 280)
    }
}

// MARK: - Contents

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
                        Text(ch.title)
                            .foregroundStyle(ch.id == current ? Color.accentColor : Color.primary)
                            .fontWeight(ch.id == current ? .semibold : .regular)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
                .onAppear { proxy.scrollTo(current, anchor: .center) }
            }
            .navigationTitle("Contents")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 480)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }
}
