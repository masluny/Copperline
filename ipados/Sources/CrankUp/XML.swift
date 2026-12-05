import Foundation

/// A small element tree read with XMLParser. iPadOS has no XMLDocument, and the
/// catalogue and presets only need elements, attributes and text.
final class XMLItem {
    let name: String
    let attributes: [String: String]
    private(set) var children: [XMLItem] = []
    private(set) var text = ""

    init(name: String, attributes: [String: String] = [:]) {
        self.name = name
        self.attributes = attributes
    }

    subscript(_ attribute: String) -> String? { attributes[attribute] }
    func elements(_ name: String) -> [XMLItem] { children.filter { $0.name == name } }
    func first(_ name: String) -> XMLItem? { children.first { $0.name == name } }

    /// Parses a whole document. External entities are never resolved.
    static func parse(_ data: Data) -> XMLItem? {
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        let builder = Builder()
        parser.delegate = builder
        guard parser.parse() else { return nil }
        return builder.root
    }

    /// Escapes text for an attribute value or element content.
    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default: out.append(ch)
            }
        }
        return out
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLItem?
        private var stack: [XMLItem] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            let item = XMLItem(name: name, attributes: attributes)
            if let parent = stack.last { parent.children.append(item) } else if root == nil { root = item }
            stack.append(item)
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            _ = stack.popLast()
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }
        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            stack.last?.text += String(decoding: data, as: UTF8.self)
        }
    }
}
