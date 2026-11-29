import Foundation

struct EPUBBook: Sendable {
    struct Chapter: Identifiable, Sendable {
        let id: Int          // index in reading order
        let path: String     // path inside the archive / extraction folder
        let title: String
    }

    var title: String
    var author: String
    var chapters: [Chapter]
    var coverPath: String?

    // MARK: - Path helpers

    static func dirname(_ p: String) -> String {
        p.split(separator: "/").dropLast().joined(separator: "/")
    }

    /// Resolves an href (possibly with ../ and #fragment, percent-encoded) against a directory.
    static func resolve(_ dir: String, _ href: String) -> String {
        let noFragment = href.components(separatedBy: "#")[0]
        let clean = noFragment.removingPercentEncoding ?? noFragment
        var parts = dir.split(separator: "/").map(String.init)
        for c in clean.split(separator: "/") {
            if c == ".." { _ = parts.popLast() }
            else if c != "." { parts.append(String(c)) }
        }
        return parts.joined(separator: "/")
    }

    // MARK: - Loading

    static func load(from zip: ZipArchive) throws -> EPUBBook {
        guard let container = XMLTreeParser.parse(try zip.read("META-INF/container.xml")),
              let opfPath = container.descendants("rootfile").first?.attrs["full-path"]
        else { throw ZipError.corrupt("container.xml") }

        guard let opf = XMLTreeParser.parse(try zip.read(opfPath)) else {
            throw ZipError.corrupt("package document")
        }
        let opfDir = dirname(opfPath)

        struct Item { let path: String; let type: String; let props: [String] }
        var items: [String: Item] = [:]
        for n in opf.descendants("item") {
            guard let id = n.attrs["id"], let href = n.attrs["href"] else { continue }
            items[id] = Item(
                path: resolve(opfDir, href),
                type: n.attrs["media-type"] ?? "",
                props: n.attrs["properties"]?.split(separator: " ").map(String.init) ?? []
            )
        }

        let meta = opf.child("metadata")
        let title = meta?.child("title")?.fullText ?? "Untitled"
        let author = (meta?.descendants("creator").map { $0.fullText }.filter { !$0.isEmpty } ?? [])
            .joined(separator: ", ")

        // Table of contents -> titles keyed by chapter path
        var titles: [String: String] = [:]
        func register(_ href: String, _ text: String, _ dir: String) {
            let p = resolve(dir, href)
            if !text.isEmpty, titles[p] == nil { titles[p] = text }
        }

        if let nav = items.values.first(where: { $0.props.contains("nav") }),
           let tree = (try? zip.read(nav.path)).flatMap({ XMLTreeParser.parse($0) }) {
            let dir = dirname(nav.path)
            let navs = tree.descendants("nav")
            let toc = navs.first { $0.attrs["type"] == "toc" } ?? navs.first
            for a in toc?.descendants("a") ?? [] {
                if let href = a.attrs["href"] { register(href, a.fullText, dir) }
            }
        }
        if let ncx = items.values.first(where: { $0.type == "application/x-dtbncx+xml" }),
           let tree = (try? zip.read(ncx.path)).flatMap({ XMLTreeParser.parse($0) }) {
            let dir = dirname(ncx.path)
            for np in tree.descendants("navPoint") {
                let label = np.child("navLabel")?.child("text")?.fullText ?? ""
                if let src = np.child("content")?.attrs["src"] { register(src, label, dir) }
            }
        }

        // Spine -> chapters
        let spineIDs = opf.child("spine")?.children
            .filter { $0.name == "itemref" }
            .compactMap { $0.attrs["idref"] } ?? []

        var chapters: [Chapter] = []
        for id in spineIDs {
            guard let item = items[id], item.type.contains("html") || item.type.contains("xml") else { continue }
            if item.type.contains("svg") { continue }
            let n = chapters.count
            chapters.append(Chapter(id: n, path: item.path, title: titles[item.path] ?? "Section \(n + 1)"))
        }
        guard !chapters.isEmpty else { throw ZipError.corrupt("no readable chapters") }

        // Cover
        var coverPath = items.values.first(where: { $0.props.contains("cover-image") })?.path
        if coverPath == nil,
           let coverID = opf.descendants("meta").first(where: { $0.attrs["name"] == "cover" })?.attrs["content"] {
            coverPath = items[coverID]?.path
        }

        return EPUBBook(title: title, author: author, chapters: chapters, coverPath: coverPath)
    }
}
