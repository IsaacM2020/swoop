import Foundation

/// One control the brain can point at by number.
struct Element: Equatable {
    var id: Int
    var node: SnapNode
    static let roles: [String: String] = [
        "AXButton": "button", "AXMenuButton": "menu button", "AXPopUpButton": "pop-up", "AXCheckBox": "checkbox", "AXRadioButton": "radio",
        "AXTextField": "text field", "AXTextArea": "text area", "AXSearchField": "search field", "AXComboBox": "combo box", "AXLink": "link",
        "AXStaticText": "text", "AXRow": "row", "AXWebArea": "web page", "AXDisclosureTriangle": "disclosure", "AXIncrementor": "stepper", "AXMenuItem": "menu item"]
    static let window = ["AXCloseButton": "close window", "AXMinimizeButton": "minimise window", "AXZoomButton": "full screen", "AXFullScreenButton": "full screen"]

    var name: String { Self.name(node) }
    static func name(_ n: SnapNode) -> String {
        if let w = window[n.subrole] { return w }
        return [n.label, n.desc, n.help, n.ident].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty && !$0.hasPrefix("_NS:") } ?? ""
    }
    var line: String {
        let clean = { (s: String) in String(s.replacingOccurrences(of: "\n", with: " ").prefix(90)) }
        var s = "[\(id)] " + (Self.roles[node.role] ?? node.role.replacingOccurrences(of: "AX", with: "").lowercased())
        if !name.isEmpty { s += " \"\(clean(name))\"" }
        if node.secure { s += " (password field)" } else if !node.value.isEmpty, node.value != name { s += " = \"\(clean(node.value))\"" }
        let flags = [node.focused ? "focused" : nil, node.selected ? "selected" : nil, node.rows > 0 ? "\(node.rows) rows" : nil].compactMap { $0 }
        return flags.isEmpty ? s : s + " (\(flags.joined(separator: ", ")))"
    }
}

/// The front app as a short numbered list.
struct Screen: Equatable {
    var app: HandsAppInfo
    var elements: [Element] = []
    var more = 0
    var hidden = false
    var at = Date()
    static let shown = 130

    subscript(_ n: Int) -> Element? { n >= 1 && n <= elements.count ? elements[n - 1] : nil }

    var text: String {
        if hidden { return "App: \(app.name). Private: its window is not read. You can still open other apps." }
        if elements.isEmpty { return "App: \(app.name)\n(no controls readable; use look, open or keys)" }
        return "App: \(app.name)\n" + elements.map(\.line).joined(separator: "\n") + (more > 0 ? "\n(+\(more) more not shown)" : "")
    }
    /// What is on it, to tell whether an action changed anything.
    var print: Set<String> { Set(elements.map { "\($0.node.role)|\($0.name)|\($0.node.secure ? "" : $0.node.value)|\($0.node.selected)" } + [app.bundleId]) }

    static func build(_ app: HandsAppInfo, _ nodes: [SnapNode]) -> Screen {
        let quiet: Set = ["AXGroup", "AXToolbar", "AXList", "AXTable", "AXOutline", "AXSplitGroup", "AXScrollArea", "AXLayoutArea", "AXCell", "AXImage", "AXSplitter", "AXRadioGroup", "AXWindow"]
        var kept: [SnapNode] = []
        for n in mergeRows(nodes) {
            let nm = Element.name(n)
            if n.frame.count < 4 || n.frame[2] <= 0 || n.frame[3] <= 0 { continue }
            if quiet.contains(n.role), nm.isEmpty { continue }
            if n.role == "AXStaticText", nm.isEmpty && n.value.isEmpty || (!nm.isEmpty && kept.last.map(Element.name) == nm) { continue }
            if n.role == "AXImage", nm.count < 3 || nm.lowercased().contains("favicon") { continue }
            kept.append(n)
        }
        // the box he types in is often the last thing in a window: a long list never pushes it out
        if kept.count > shown {
            let box: Set = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]
            let late = kept.indices.dropFirst(shown).filter { box.contains(kept[$0].role) || kept[$0].focused }.prefix(10)
            let total = kept.count
            kept = Array(kept.prefix(shown - late.count)) + late.map { kept[$0] }
            return Screen(app: app, elements: kept.enumerated().map { Element(id: $0.offset + 1, node: $0.element) }, more: total - kept.count)
        }
        return Screen(app: app, elements: kept.prefix(shown).enumerated().map { Element(id: $0.offset + 1, node: $0.element) }, more: max(0, kept.count - shown))
    }

    /// A table row arrives as row > cell > text: show it as one row named by the texts inside its box.
    private static func mergeRows(_ nodes: [SnapNode]) -> [SnapNode] {
        var out = nodes, used = Set<Int>()
        for (i, r) in nodes.enumerated() where r.role == "AXRow" && Element.name(r).isEmpty && r.frame.count == 4 && r.frame[2] > 0 {
            var texts: [String] = []
            for (j, c) in nodes.enumerated() where j != i && !used.contains(j) && ["AXCell", "AXStaticText", "AXImage", "AXTextField"].contains(c.role) && c.frame.count == 4 {
                let x = c.frame[0] + c.frame[2] / 2, y = c.frame[1] + c.frame[3] / 2
                guard x >= r.frame[0], x <= r.frame[0] + r.frame[2], y >= r.frame[1], y <= r.frame[1] + r.frame[3] else { continue }
                used.insert(j)
                let t = Element.name(c).isEmpty ? c.value : Element.name(c)
                if !t.isEmpty, !texts.contains(t) { texts.append(t) }
            }
            if !texts.isEmpty { out[i].label = texts.prefix(4).joined(separator: " | ") }
        }
        return out.enumerated().filter { !used.contains($0.offset) }.map(\.element)
    }
}
