import Foundation

/// The well-formed SVG fragments the layered icons are written in, as a flat list of elements
/// in document order (the order render.js's parse() walks them in, which the motion script
/// counts by).
struct SVGDoc {
    struct Node {
        let tag: String
        var attrs: [String: String]
        var children: [Int] = []
        var text: String = ""
        let parent: Int?
    }

    var nodes: [Node] = []
    var roots: [Int] = []
    /// Elements by id (gradients, masks, clip paths, filters).
    private(set) var byID: [String: Int] = [:]

    init(_ src: String) {
        let s = Array(src.utf8)
        var i = 0, stack: [Int] = []
        func unescape(_ t: String) -> String {
            t.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
        }
        func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }
        while i < s.count {
            if s[i] != 60 { // text up to the next tag
                let start = i
                while i < s.count && s[i] != 60 { i += 1 }
                if let top = stack.last {
                    let t = unescape(String(decoding: s[start..<i], as: UTF8.self)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { nodes[top].text += t }
                }
                continue
            }
            i += 1
            if i < s.count && s[i] == 47 { // </tag>
                while i < s.count && s[i] != 62 { i += 1 }
                i += 1
                _ = stack.popLast()
                continue
            }
            let nameStart = i
            while i < s.count && !isSpace(s[i]) && s[i] != 47 && s[i] != 62 { i += 1 }
            let tag = String(decoding: s[nameStart..<i], as: UTF8.self)
            var attrs: [String: String] = [:]
            var selfClosing = false
            while i < s.count {
                while i < s.count && isSpace(s[i]) { i += 1 }
                if s[i] == 47 { selfClosing = true; i += 1; continue }
                if s[i] == 62 { i += 1; break }
                let ks = i
                while i < s.count && s[i] != 61 && !isSpace(s[i]) { i += 1 }
                let key = String(decoding: s[ks..<i], as: UTF8.self)
                while i < s.count && s[i] != 34 { i += 1 }
                i += 1
                let vs = i
                while i < s.count && s[i] != 34 { i += 1 }
                attrs[key] = unescape(String(decoding: s[vs..<i], as: UTF8.self))
                i += 1
            }
            let index = nodes.count
            nodes.append(Node(tag: tag, attrs: attrs, parent: stack.last))
            if let top = stack.last { nodes[top].children.append(index) } else { roots.append(index) }
            if let id = attrs["id"] { byID[id] = index }
            if !selfClosing { stack.append(index) }
        }
    }

    func element(id: String) -> Int? { byID[id] }

    /// The id inside url(#id).
    static func ref(_ v: String?) -> String? {
        guard let v, v.hasPrefix("url(#"), v.hasSuffix(")") else { return nil }
        return String(v.dropFirst(5).dropLast())
    }
}
