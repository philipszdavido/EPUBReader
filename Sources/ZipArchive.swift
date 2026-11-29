import Foundation
import Compression

enum ZipError: Error, LocalizedError {
    case notAZip
    case unsupported(String)
    case corrupt(String)
    case missing(String)

    var errorDescription: String? {
        switch self {
        case .notAZip: return "This file isn't a valid EPUB (ZIP) archive."
        case .unsupported(let s): return "Unsupported ZIP feature: \(s)"
        case .corrupt(let s): return "The book looks corrupt (\(s))."
        case .missing(let s): return "A required file is missing from the book: \(s)"
        }
    }
}

/// Minimal read-only ZIP reader (stored + deflate). No third-party dependencies,
/// works on both macOS and iOS (uses Apple's Compression framework).
final class ZipArchive {
    struct Entry {
        let name: String
        let method: Int
        let compressedSize: Int
        let size: Int
        let offset: Int
    }

    private let data: Data
    private(set) var entries: [String: Entry] = [:]
    private(set) var names: [String] = []

    init(url: URL) throws {
        data = try Data(contentsOf: url, options: .mappedIfSafe)
        try readDirectory()
    }

    private func u16(_ o: Int) -> Int { Int(data[o]) | (Int(data[o + 1]) << 8) }
    private func u32(_ o: Int) -> Int { u16(o) | (u16(o + 2) << 16) }

    private func readDirectory() throws {
        guard data.count >= 22 else { throw ZipError.notAZip }
        var eocd = -1
        var i = data.count - 22
        let lowest = max(0, data.count - 22 - 65535)
        while i >= lowest {
            if u32(i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }

        let count = u16(eocd + 10)
        var p = u32(eocd + 16)

        for _ in 0..<count {
            guard p + 46 <= data.count, u32(p) == 0x02014b50 else { throw ZipError.corrupt("central directory") }
            let method = u16(p + 10)
            let csize = u32(p + 20)
            let size = u32(p + 24)
            let nameLen = u16(p + 28)
            let extraLen = u16(p + 30)
            let commentLen = u16(p + 32)
            let offset = u32(p + 42)
            guard p + 46 + nameLen <= data.count else { throw ZipError.corrupt("entry name") }
            if csize == 0xFFFF_FFFF || size == 0xFFFF_FFFF || offset == 0xFFFF_FFFF {
                throw ZipError.unsupported("ZIP64")
            }
            let nameData = data.subdata(in: (p + 46)..<(p + 46 + nameLen))
            let name = String(decoding: nameData, as: UTF8.self)
            entries[name] = Entry(name: name, method: method, compressedSize: csize, size: size, offset: offset)
            names.append(name)
            p += 46 + nameLen + extraLen + commentLen
        }
    }

    func has(_ name: String) -> Bool { entries[name] != nil }

    func read(_ name: String) throws -> Data {
        guard let e = entries[name] else { throw ZipError.missing(name) }
        let h = e.offset
        guard h + 30 <= data.count, u32(h) == 0x04034b50 else { throw ZipError.corrupt(name) }
        let start = h + 30 + u16(h + 26) + u16(h + 28)
        guard start + e.compressedSize <= data.count else { throw ZipError.corrupt(name) }
        let raw = data.subdata(in: start..<(start + e.compressedSize))
        switch e.method {
        case 0: return raw
        case 8: return try inflate(raw, size: e.size, name: name)
        default: throw ZipError.unsupported("compression method \(e.method)")
        }
    }

    private func inflate(_ src: Data, size: Int, name: String) throws -> Data {
        if size == 0 { return Data() }
        var out = Data(count: size)
        let written: Int = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            src.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let sp = s.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, size, sp, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw ZipError.corrupt(name) }
        return out
    }

    /// Extracts everything so a WKWebView can load chapters with their CSS/images/fonts.
    func extractAll(to dir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in names where !name.hasSuffix("/") {
            let comps = name.split(separator: "/").map(String.init)
            if comps.contains("..") || comps.isEmpty { continue }
            var dest = dir
            for c in comps { dest.appendPathComponent(c) }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try read(name).write(to: dest, options: .atomic)
        }
    }
}
