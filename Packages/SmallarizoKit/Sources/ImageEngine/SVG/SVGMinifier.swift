import Foundation

public enum SVGMinifier {
    static let editorNamespaces = [
        "http://www.inkscape.org/namespaces/inkscape",
        "http://sodipodi.sourceforge.net/DTD/sodipodi-0.dtd",
        "http://ns.adobe.com/AdobeIllustrator/10.0/",
        "http://ns.adobe.com/Extensibility/1.0/",
        "http://ns.adobe.com/Graphs/1.0/",
        "http://ns.adobe.com/AdobeSVGViewerExtensions/3.0/",
        "http://ns.adobe.com/Variables/1.0/",
        "http://ns.adobe.com/SaveForWeb/1.0/",
        "http://ns.adobe.com/ImageReplacement/1.0/",
        "http://ns.adobe.com/GenericCustomNamespace/1.0/",
        "http://ns.adobe.com/XPath/1.0/",
        "http://www.bohemiancoding.com/sketch/ns",
        "http://www.figma.com/figma/ns",
    ]
    static let editorPrefixes: Set<String> = ["inkscape", "sodipodi", "i", "x", "graph", "sketch", "figma", "a"]
    static let numericAttributes: Set<String> = [
        "x", "y", "x1", "y1", "x2", "y2", "cx", "cy", "r", "rx", "ry", "width", "height", "fx", "fy",
        "stroke-width", "stroke-miterlimit", "stroke-dashoffset", "opacity", "fill-opacity", "stroke-opacity",
        "stop-opacity", "offset",
    ]
    static let listAttributes: Set<String> = ["d", "points", "viewBox"]
    static let textElements: Set<String> = ["text", "tspan", "textPath", "style", "script", "title", "desc"]

    public static func minify(_ data: Data) -> Data? {
        guard let document = try? XMLDocument(data: data, options: [.nodePreserveCDATA]),
            let root = document.rootElement(), root.localName == "svg"
        else { return nil }
        if document.dtd != nil { return nil }
        let decimals = Self.decimals(for: root)
        clean(root, decimals: decimals)
        document.characterEncoding = "UTF-8"
        document.documentContentKind = .xml
        let output = root.xmlString(options: [.nodeCompactEmptyElement])
        guard let result = output.data(using: .utf8), (try? XMLDocument(data: result)) != nil else { return nil }
        return result
    }

    static func decimals(for root: XMLElement) -> Int {
        var extent = 100.0
        if let viewBox = root.attribute(forName: "viewBox")?.stringValue {
            let values = numbers(in: viewBox)
            if values.count == 4 { extent = max(abs(values[2]), abs(values[3]), 1) }
        } else if let width = root.attribute(forName: "width")?.stringValue.flatMap({ numbers(in: $0).first }) {
            extent = max(width, 1)
        }
        return min(6, max(1, Int(ceil(-log10(extent / 10_000)))))
    }

    static func clean(_ element: XMLElement, decimals: Int) {
        for namespace in element.namespaces ?? [] where isEditor(namespace) {
            if let name = namespace.name { element.removeNamespace(forPrefix: name) }
        }
        for attribute in element.attributes ?? [] {
            guard let name = attribute.name else { continue }
            if let prefix = name.split(separator: ":").first, name.contains(":"), editorPrefixes.contains(String(prefix)) {
                element.removeAttribute(forName: name)
            } else if numericAttributes.contains(name) || listAttributes.contains(name), let value = attribute.stringValue {
                if name == "d" && value.contains(where: { $0 == "a" || $0 == "A" }) { continue }
                let relative = name == "d" && value.contains(where: { "mlhvcsqt".contains($0) })
                attribute.stringValue = shorten(value, decimals: relative ? min(decimals + 3, 6) : decimals)
            }
        }
        let keepsText = textElements.contains(element.localName ?? "")
        for child in Array(element.children ?? []).reversed() {
            switch child.kind {
            case .comment, .processingInstruction:
                child.detach()
            case .text where !keepsText:
                if (child.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { child.detach() }
            case .element:
                guard let childElement = child as? XMLElement else { continue }
                if isEditorElement(childElement) || childElement.localName == "metadata" {
                    childElement.detach()
                } else {
                    clean(childElement, decimals: decimals)
                }
            default:
                break
            }
        }
    }

    static func isEditor(_ namespace: XMLNode) -> Bool {
        guard let value = namespace.stringValue else { return false }
        return editorNamespaces.contains(value) || value.hasPrefix("&ns_")
    }

    static func isEditorElement(_ element: XMLElement) -> Bool {
        guard let name = element.name, name.contains(":"), let prefix = name.split(separator: ":").first else { return false }
        return editorPrefixes.contains(String(prefix))
    }

    static let numberPattern = try? NSRegularExpression(pattern: "[-+]?(?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][-+]?\\d+)?")

    static func numbers(in text: String) -> [Double] {
        guard let numberPattern else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return numberPattern.matches(in: text, range: range).compactMap { Range($0.range, in: text).flatMap { Double(text[$0]) } }
    }

    public static func shorten(_ text: String, decimals: Int) -> String {
        guard let numberPattern else { return text }
        let range = NSRange(text.startIndex..., in: text)
        var result = ""
        var last = text.startIndex
        for match in numberPattern.matches(in: text, range: range) {
            guard let swiftRange = Range(match.range, in: text), let value = Double(text[swiftRange]) else { continue }
            result += text[last..<swiftRange.lowerBound]
            result += format(value, decimals: decimals)
            last = swiftRange.upperBound
        }
        result += text[last...]
        return result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func format(_ value: Double, decimals: Int) -> String {
        let factor = pow(10, Double(decimals))
        let rounded = (value * factor).rounded() / factor
        if rounded == 0 { return "0" }
        var text = String(format: "%.\(decimals)f", rounded)
        while text.contains("."), text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        if text.hasPrefix("0.") { text.removeFirst() }
        if text.hasPrefix("-0.") { text.remove(at: text.index(after: text.startIndex)) }
        return text
    }
}
