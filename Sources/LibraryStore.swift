import Foundation
import SwiftUI

enum Paths {
    static let base: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EPUBReader", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static var index: URL { base.appendingPathComponent("library.json") }
    static func epub(_ id: UUID) -> URL { base.appendingPathComponent("\(id.uuidString).epub") }
    static func cover(_ id: UUID) -> URL { base.appendingPathComponent("\(id.uuidString).cover") }
    /// Extracted chapters live in Caches so the OS may reclaim them; they're rebuilt on demand.
    static func extracted(_ id: UUID) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EPUBReader", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
    }
}

struct BookRecord: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var author: String
    var hasCover: Bool
    var addedAt: Date
}

struct ReadingProgress: Codable {
    var chapter: Int
    var fraction: Double   // scroll position inside the chapter, 0...1
    var overall: Double    // rough whole-book progress, 0...1
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var books: [BookRecord] = []
    private let fm = FileManager.default

    init() {
        if let d = try? Data(contentsOf: Paths.index),
           let b = try? JSONDecoder().decode([BookRecord].self, from: d) {
            books = b
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(books) { try? d.write(to: Paths.index, options: .atomic) }
    }

    @discardableResult
    func importBook(from url: URL) throws -> BookRecord {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let id = UUID()
        let dest = Paths.epub(id)
        try fm.copyItem(at: url, to: dest)
        do {
            let zip = try ZipArchive(url: dest)
            let book = try EPUBBook.load(from: zip)

            if let existing = books.first(where: { $0.title == book.title && $0.author == book.author }) {
                try? fm.removeItem(at: dest)
                return existing
            }

            var hasCover = false
            if let cp = book.coverPath, let d = try? zip.read(cp) {
                try? d.write(to: Paths.cover(id))
                hasCover = true
            }
            let record = BookRecord(id: id, title: book.title, author: book.author,
                                    hasCover: hasCover, addedAt: Date())
            books.insert(record, at: 0)
            save()
            return record
        } catch {
            try? fm.removeItem(at: dest)
            throw error
        }
    }

    func delete(_ book: BookRecord) {
        try? fm.removeItem(at: Paths.epub(book.id))
        try? fm.removeItem(at: Paths.cover(book.id))
        try? fm.removeItem(at: Paths.extracted(book.id))
        UserDefaults.standard.removeObject(forKey: "progress.\(book.id.uuidString)")
        books.removeAll { $0.id == book.id }
        save()
    }

    /// Moves the book to the front so the most recently read book comes first.
    func markOpened(_ id: UUID) {
        guard let i = books.firstIndex(where: { $0.id == id }), i != 0 else { return }
        let b = books.remove(at: i)
        books.insert(b, at: 0)
        save()
    }

    func progress(for id: UUID) -> ReadingProgress? {
        guard let d = UserDefaults.standard.data(forKey: "progress.\(id.uuidString)") else { return nil }
        return try? JSONDecoder().decode(ReadingProgress.self, from: d)
    }

    func saveProgress(_ p: ReadingProgress, for id: UUID) {
        if let d = try? JSONEncoder().encode(p) {
            UserDefaults.standard.set(d, forKey: "progress.\(id.uuidString)")
        }
    }
}
