import Foundation

/// Tiny XML tree used to read container.xml, the OPF package and the TOC.
/// Namespace prefixes are stripped ("dc:title" -> "title").
final class XMLNode {
    let name: String
    let attrs: [String: String]
    var children: [XMLNode] = []
    var text = ""

    init(name: String, attrs: [String: String]) {
        self.name = name
        self.attrs = attrs
    }

    private var raw: String { text + children.map { $0.raw }.joined() }

    var fullText: String {
        raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    func child(_ n: String) -> XMLNode? { children.first { $0.name == n } }

    func descendants(_ n: String) -> [XMLNode] {
        var result: [XMLNode] = []
        for c in children {
            if c.name == n { result.append(c) }
            result += c.descendants(n)
        }
        return result
    }
}

final class XMLTreeParser: NSObject, XMLParserDelegate {
    private var stack: [XMLNode] = []
    private var root: XMLNode?

    static func parse(_ data: Data) -> XMLNode? {
        let handler = XMLTreeParser()
        let parser = XMLParser(data: data)
        parser.delegate = handler
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        _ = parser.parse()
        return handler.root
    }

    private static func local(_ s: String) -> String {
        s.split(separator: ":").last.map(String.init) ?? s
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        var attrs: [String: String] = [:]
        for (k, v) in attributeDict { attrs[XMLTreeParser.local(k)] = v }
        let node = XMLNode(name: XMLTreeParser.local(elementName), attrs: attrs)
        if let top = stack.last { top.children.append(node) } else { root = node }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        if !stack.isEmpty { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }
}
