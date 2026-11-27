import CoreGraphics
import Foundation

// MARK: - Layout Inspector Models (UIAutomator XML Hierarchy)

nonisolated struct UILayoutNode: Identifiable, Hashable, Sendable {
    let id: UUID
    let index: String
    let text: String
    let resourceId: String
    let className: String
    let packageName: String
    let contentDesc: String
    let checkable: Bool
    let checked: Bool
    let clickable: Bool
    let enabled: Bool
    let focusable: Bool
    let focused: Bool
    let scrollable: Bool
    let longClickable: Bool
    let selected: Bool
    let boundsString: String
    let boundsRect: CGRect?
    var children: [UILayoutNode]?

    var shortClassName: String {
        className.components(separatedBy: ".").last ?? className
    }

    var displayTitle: String {
        var title = shortClassName.isEmpty ? String(localized: "Node") : shortClassName
        if !resourceId.isEmpty {
            let shortId = resourceId.components(separatedBy: "/").last ?? resourceId
            title += " (#\(shortId))"
        }
        if !text.isEmpty {
            let snippet = text.count > 26 ? String(text.prefix(26)) + "…" : text
            title += " \"\(snippet)\""
        } else if !contentDesc.isEmpty {
            let snippet = contentDesc.count > 26 ? String(contentDesc.prefix(26)) + "…" : contentDesc
            title += " [\(snippet)]"
        }
        return title
    }

    func flattened() -> [UILayoutNode] {
        var list = [self]
        if let children {
            for child in children {
                list.append(contentsOf: child.flattened())
            }
        }
        return list
    }

    func smallestNode(containing point: CGPoint) -> UILayoutNode? {
        let candidates = flattened().filter { node in
            guard let rect = node.boundsRect, rect.width > 0, rect.height > 0 else { return false }
            return rect.contains(point)
        }
        return candidates.min { a, b in
            let areaA = (a.boundsRect?.width ?? .greatestFiniteMagnitude) * (a.boundsRect?.height ?? .greatestFiniteMagnitude)
            let areaB = (b.boundsRect?.width ?? .greatestFiniteMagnitude) * (b.boundsRect?.height ?? .greatestFiniteMagnitude)
            return areaA < areaB
        }
    }

    static func parseBounds(_ raw: String) -> CGRect? {
        // Format: [x1,y1][x2,y2]
        let cleaned = raw
            .replacingOccurrences(of: "][", with: ",")
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
        let parts = cleaned.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 4 else { return nil }
        let x1 = parts[0], y1 = parts[1], x2 = parts[2], y2 = parts[3]
        return CGRect(x: x1, y: y1, width: max(0, x2 - x1), height: max(0, y2 - y1))
    }

    static func parseHierarchyXML(_ xmlString: String) -> [UILayoutNode] {
        guard let startIdx = xmlString.range(of: "<hierarchy")?.lowerBound else {
            return []
        }
        let cleanXML = String(xmlString[startIdx...])
        guard let data = cleanXML.data(using: .utf8) else { return [] }
        let delegate = UIAutomatorXMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.rootNodes
    }
}

private nonisolated final class UIAutomatorXMLParserDelegate: NSObject, XMLParserDelegate {
    var rootNodes: [UILayoutNode] = []
    private var stack: [UILayoutNode] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        guard elementName == "node" else { return }
        let boundsRaw = attributeDict["bounds"] ?? ""
        let node = UILayoutNode(
            id: UUID(),
            index: attributeDict["index"] ?? "0",
            text: attributeDict["text"] ?? "",
            resourceId: attributeDict["resource-id"] ?? "",
            className: attributeDict["class"] ?? "android.view.View",
            packageName: attributeDict["package"] ?? "",
            contentDesc: attributeDict["content-desc"] ?? "",
            checkable: attributeDict["checkable"] == "true",
            checked: attributeDict["checked"] == "true",
            clickable: attributeDict["clickable"] == "true",
            enabled: attributeDict["enabled"] == "true",
            focusable: attributeDict["focusable"] == "true",
            focused: attributeDict["focused"] == "true",
            scrollable: attributeDict["scrollable"] == "true",
            longClickable: attributeDict["long-clickable"] == "true",
            selected: attributeDict["selected"] == "true",
            boundsString: boundsRaw,
            boundsRect: UILayoutNode.parseBounds(boundsRaw),
            children: nil
        )
        stack.append(node)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard elementName == "node", let completed = stack.popLast() else { return }
        if !stack.isEmpty {
            var parent = stack.removeLast()
            var children = parent.children ?? []
            children.append(completed)
            parent.children = children
            stack.append(parent)
        } else {
            rootNodes.append(completed)
        }
    }
}

// MARK: - Screencast Models

nonisolated struct ScrcpyLaunchOptions: Codable, Equatable, Sendable {
    var maxSize: Int = 1920 // 0 = original
    var bitRateMbps: Int = 16
    var maxFPS: Int = 60
    var stayAwake: Bool = true
    var turnScreenOff: Bool = false
    var alwaysOnTop: Bool = true
    var showTouches: Bool = false
    var forwardAudio: Bool = true
    /// scrcpy --video-buffer: trades a fixed delay for absorbing Wi-Fi jitter spikes. 0 = lowest latency.
    var videoBufferMs: Int = 0

    /// One-click preset: Wi-Fi gets a lighter stream to keep latency low, USB gets full quality.
    static func recommended(wireless: Bool) -> ScrcpyLaunchOptions {
        var options = ScrcpyLaunchOptions()
        if wireless {
            options.maxSize = 1280
            options.bitRateMbps = 8
        }
        return options
    }
}

// MARK: - Bugreport Models

nonisolated struct BugreportSection: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let symbol: String
    let content: String
}
