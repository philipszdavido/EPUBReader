import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var path: [UUID] = []
    @State private var importing = false
    @State private var errorMessage: String?

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: 20)]

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.books.isEmpty {
                    ContentUnavailableView {
                        Label("No Books Yet", systemImage: "books.vertical")
                    } description: {
                        Text("Add an .epub file to start reading.")
                    } actions: {
                        Button("Add Book") { importing = true }.buttonStyle(.borderedProminent)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 24) {
                            ForEach(store.books) { book in
                                NavigationLink(value: book.id) {
                                    BookCell(book: book, progress: store.progress(for: book.id)?.overall ?? 0)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("Remove", systemImage: "trash", role: .destructive) { store.delete(book) }
                                }
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { importing = true } label: { Label("Add Book", systemImage: "plus") }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let rec = store.books.first(where: { $0.id == id }) { ReaderView(record: rec) }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.epub], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { importFiles(urls, openLast: false) }
            else if case .failure(let e) = result { errorMessage = e.localizedDescription }
        }
        .onOpenURL { importFiles([$0], openLast: true) }
        .dropDestination(for: URL.self) { urls, _ in
            let epubs = urls.filter { $0.pathExtension.lowercased() == "epub" }
            importFiles(epubs, openLast: false)
            return !epubs.isEmpty
        }
        .alert("Couldn't add book",
               isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
               actions: { Button("OK") {} },
               message: { Text(errorMessage ?? "") })
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 420)
        #endif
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverView(book: book)
            Text(book.title).font(.subheadline.weight(.semibold)).lineLimit(2)
            if !book.author.isEmpty {
                Text(book.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if progress > 0 {
                ProgressView(value: min(progress, 1))
                Text("\(Int(min(progress, 1) * 100))%").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct CoverView: View {
    let book: BookRecord

    var body: some View {
        ZStack {
            Rectangle().fill(Color.gray.opacity(0.2))
            if let img = loadImage() {
                img.resizable().scaledToFill()
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "book.closed").font(.largeTitle)
                    Text(book.title).font(.caption).multilineTextAlignment(.center).lineLimit(3).padding(.horizontal, 6)
                }
                .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .shadow(radius: 3, y: 2)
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
