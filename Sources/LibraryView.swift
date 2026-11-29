import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

private enum LibraryFilter: String {
    case all, recent, finished
}

private enum LibrarySort: String {
    case recent, title, author
}

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }
}

struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @Binding var showAbout: Bool
    @State private var path: [UUID] = []
    @State private var importing = false
    @State private var errorMessage: String?
    @State private var privateFilter = LibraryFilter.all
    @State private var sort = LibrarySort.recent
    @State private var searchText = ""

    private let columns = [GridItem(.adaptive(minimum: 144, maximum: 176), spacing: 34, alignment: .top)]

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.books.isEmpty { emptyState } else { grid }
            }
            .navigationTitle("Library")
            .searchable(text: $searchText, prompt: "Search Your Library")
            .toolbar {
                ToolbarItem(placement: .secondaryAction) {
                    Button {
                        showAbout = true
                    } label: {
                        Label("About EPUB Reader", systemImage: "info.circle")
                    }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Menu {
                        Picker("View", selection: $privateFilter) {
                            Text("All Books").tag(LibraryFilter.all)
                            Text("Recently Added").tag(LibraryFilter.recent)
                            Text("Finished").tag(LibraryFilter.finished)
                        }
                        Divider()
                        Picker("Sort", selection: $sort) {
                            Text("Recently Opened").tag(LibrarySort.recent)
                            Text("Title").tag(LibrarySort.title)
                            Text("Author").tag(LibrarySort.author)
                        }
                    } label: {
                        Label("View Options", systemImage: "slider.horizontal.3")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { importing = true } label: { Image(systemName: "plus").fontWeight(.semibold) }
                        .accessibilityLabel("Add Book")
                        .help("Add Book")
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let rec = store.books.first(where: { $0.id == id }) { ReaderView(record: rec) }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.epub], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importFiles(urls, openLast: false)
            case .failure(let e): errorMessage = e.localizedDescription
            }
        }
        .onOpenURL { importFiles([$0], openLast: true) }
        .dropDestination(for: URL.self) { urls, _ in
            let epubs = urls.filter { $0.pathExtension.lowercased() == "epub" }
            importFiles(epubs, openLast: false)
            return !epubs.isEmpty
        }
        .alert("Couldn't Add Book",
               isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
               actions: { Button("OK") {} },
               message: { Text(errorMessage ?? "") })
        .sheet(isPresented: $showAbout) {
            AboutView()
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 420)
        #endif
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(sectionTitle)
                        .font(.title3.weight(.semibold))
                    Text("\(visibleBooks.count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 4)

                LazyVGrid(columns: columns, spacing: 34) {
                    ForEach(visibleBooks) { book in
                    NavigationLink(value: book.id) {
                        BookCell(book: book, progress: store.progress(for: book.id)?.overall ?? 0)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(book.title)
                    .help(book.title)
                    .contextMenu {
                        Button("Remove", systemImage: "trash", role: .destructive) { store.delete(book) }
                    }
                }
            }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
        }
    }

    private var visibleBooks: [BookRecord] {
        var books = store.books

        switch privateFilter {
        case .all:
            break
        case .recent:
            books = Array(books.prefix(20))
        case .finished:
            books = books.filter { (store.progress(for: $0.id)?.overall ?? 0) >= 0.98 }
        }

        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).localizedLowercase
        if !needle.isEmpty {
            books = books.filter {
                $0.title.localizedLowercase.contains(needle) ||
                $0.author.localizedLowercase.contains(needle)
            }
        }

        switch sort {
        case .recent:
            return books
        case .title:
            return books.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .author:
            return books.sorted { $0.author.localizedCaseInsensitiveCompare($1.author) == .orderedAscending }
        }
    }

    private var sectionTitle: String {
        if !searchText.isEmpty { return "Search Results" }
        switch privateFilter {
        case .all: return "All Books"
        case .recent: return "Recently Added"
        case .finished: return "Finished"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text("Your Library Is Empty").font(.title3.weight(.semibold))
            Text("Add an EPUB to start reading.").foregroundStyle(.secondary)
            Button("Add Book") { importing = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func importFiles(_ urls: [URL], openLast: Bool) {
        var last: BookRecord?
        for u in urls {
            do { last = try store.importBook(from: u) }
            catch { errorMessage = "\(u.lastPathComponent): \(error.localizedDescription)" }
        }
        if openLast, let last { path = [last.id] }
    }
}

struct BookCell: View {
    let book: BookRecord
    let progress: Double

    private var caption: String {
        if progress <= 0 { return "NEW" }
        if progress >= 0.98 { return "Finished" }
        return "\(Int(progress * 100))%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CoverView(book: book)
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !book.author.isEmpty {
                    Text(book.author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if progress > 0 && progress < 0.98 {
                ProgressView(value: progress)
                    .tint(.secondary)
                    .frame(height: 3)
                    .padding(.top, 2)
            } else if progress >= 0.98 {
                Text(caption)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CoverView: View {
    let book: BookRecord

    var body: some View {
        ZStack {
            if let img = loadImage() {
                Color.gray.opacity(0.15)
                img.resizable().scaledToFill()
            } else {
                GeneratedCover(title: book.title, author: book.author)
            }
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.22), radius: 6, x: 0, y: 3)
    }

    private func loadImage() -> Image? {
        guard book.hasCover, let data = try? Data(contentsOf: Paths.cover(book.id)) else { return nil }
        #if os(macOS)
        guard let i = NSImage(data: data) else { return nil }
        return Image(nsImage: i)
        #else
        guard let i = UIImage(data: data) else { return nil }
        return Image(uiImage: i)
        #endif
    }
}

/// Typographic cover for books that don't ship one.
struct GeneratedCover: View {
    let title: String
    let author: String

    private static let palettes: [[Color]] = [
        [Color(hex: "#2f4858"), Color(hex: "#33658a")],
        [Color(hex: "#5b2a4e"), Color(hex: "#a4508b")],
        [Color(hex: "#1f4d3a"), Color(hex: "#3f8f6b")],
        [Color(hex: "#6b3a1e"), Color(hex: "#c0773a")],
        [Color(hex: "#2b2d42"), Color(hex: "#5c5f8a")],
        [Color(hex: "#7a1f2b"), Color(hex: "#c04a5a")],
    ]

    private var colors: [Color] {
        var h: UInt = 5381
        for s in title.unicodeScalars { h = h &* 33 &+ UInt(s.value) }
        return Self.palettes[Int(h % UInt(Self.palettes.count))]
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 8) {
                Spacer(minLength: 0)
                Text(title)
                    .font(.system(.callout, design: .serif).weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(5)
                    .minimumScaleFactor(0.7)
                if !author.isEmpty {
                    Rectangle().frame(width: 24, height: 1).opacity(0.6)
                    Text(author)
                        .font(.system(.caption2, design: .serif))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .opacity(0.9)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(12)
        }
    }
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    private var version: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let build, build != version { return "\(version ?? "1.0") (\(build))" }
        return version ?? "1.0"
    }

    var body: some View {
        VStack(spacing: 0) {
            #if os(macOS)
            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.secondary.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.trailing, 16)
            .padding(.top, 12)
            #endif

            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "#F8FAFC"), Color(hex: "#E8EEF4")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(Color.secondary.opacity(0.16), lineWidth: 1)
                        )
                    Image(systemName: "books.vertical")
                        .font(.system(size: 42, weight: .light))
                        .foregroundStyle(.primary)
                }
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.12), radius: 12, y: 6)

                Text("EPUB Reader")
                    .font(.title2.weight(.semibold))
                Text("Version \(version)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Divider()
                    .frame(width: 220)
                    .padding(.vertical, 8)

                VStack(spacing: 5) {
                    Text("Created by")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Nnamdi Chidume")
                        .font(.headline)
                    Link(destination: URL(string: "https://github.com/philipszdavido/")!) {
                        HStack(spacing: 5) {
                            Text("github.com/philipszdavido")
                            Image(systemName: "arrow.up.right")
                                .font(.caption2)
                        }
                        .font(.subheadline)
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        #if os(macOS)
        .frame(width: 360, height: 390)
        #else
        .presentationDetents([.height(390)])
        #endif
    }
}
