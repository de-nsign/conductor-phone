import SwiftUI

struct MDItem: Hashable { var sub: Bool; var marker: String; var text: AttributedString }

enum MDBlock: Hashable {
    case para(AttributedString)
    case heading(Int, AttributedString)
    case code(String)
    case table([AttributedString], [[AttributedString]])
    case rule
    case quote([MDBlock])
    case list([MDItem])
    case image(alt: String, src: String)
}

struct Hold { var text: String; var url: URL? }

enum Markdown {
    static func rx(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: o) }

    static let fence = rx(#"^\s*```"#)
    static let tableRow = rx(#"^\s*\|.*\|\s*$"#)
    static let tableSep = rx(#"^\s*\|[\s:|-]+\|\s*$"#)
    static let head = rx(#"^(#{1,6})\s+(.*?)\s*#*\s*$"#)
    static let hr = rx(#"^\s*([-*_])(\s*\1){2,}\s*$"#)
    static let quoteLine = rx(#"^\s*>\s?"#)
    static let listLine = rx(#"^(\s*)([-*•+]|\d+[.)])\s+"#)
    static let cont = rx(#"^\s{2,}\S"#)
    static let brk = rx(#"^\s*```|^#{1,6}\s|^\s*([-*•+]|\d+[.)])\s+|^\s*>|^\s*([-*_])(\s*\2){2,}\s*$"#)
    static let box = rx(#"^\[([ xX])\]\s+"#)
    static let img = rx(#"!\[([^\]]*)\]\((<[^>]+>|[^)\s]+)\)"#)

    static func has(_ r: NSRegularExpression, _ s: String) -> Bool { r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    static func groups(_ r: NSRegularExpression, _ s: String) -> [String]? {
        guard let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }

    static func parse(_ src: String, text: Bool = true) -> [MDBlock] {
        let lines = src.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        var out: [MDBlock] = []
        var i = 0
        while i < lines.count {
            let l = lines[i]
            if has(fence, l) {
                var buf: [String] = []; i += 1
                while i < lines.count, !has(fence, lines[i]) { buf.append(lines[i]); i += 1 }
                i += 1; out.append(.code(buf.joined(separator: "\n"))); continue
            }
            if has(tableRow, l), i + 1 < lines.count, has(tableSep, lines[i + 1]) {
                func cells(_ r: String) -> [AttributedString] {
                    var t = r.trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("|") { t.removeFirst() }
                    if t.hasSuffix("|") { t.removeLast() }
                    return t.components(separatedBy: "|").map { inline($0.trimmingCharacters(in: .whitespaces)) }
                }
                let h = cells(l); var rows: [[AttributedString]] = []; i += 2
                while i < lines.count, has(tableRow, lines[i]) { rows.append(cells(lines[i])); i += 1 }
                out.append(.table(h, rows)); continue
            }
            if let g = groups(head, l) { out.append(.heading(min(g[1].count, 4), inline(g[2]))); i += 1; continue }
            if has(hr, l) { out.append(.rule); i += 1; continue }
            if has(quoteLine, l) {
                var buf: [String] = []
                while i < lines.count, has(quoteLine, lines[i]) {
                    let s = lines[i]
                    buf.append(quoteLine.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")); i += 1
                }
                out.append(.quote(parse(buf.joined(separator: "\n")))); continue
            }
            if has(listLine, l) {
                var items: [MDItem] = []
                var n = 0
                while i < lines.count, let g = groups(listLine, lines[i]) {
                    let sub = g[1].replacingOccurrences(of: "\t", with: "  ").count >= 2
                    var it = String(lines[i].dropFirst(g[0].count)); i += 1
                    while i < lines.count, has(cont, lines[i]), !has(listLine, lines[i]) { it += " " + lines[i].trimmingCharacters(in: .whitespaces); i += 1 }
                    if let b = groups(box, it) { it = (b[1] == " " ? "☐ " : "☑ ") + it.dropFirst(b[0].count) }
                    let ordered = g[2].first?.isNumber == true
                    if !sub { n += 1 }
                    items.append(MDItem(sub: sub, marker: ordered ? g[2].replacingOccurrences(of: ")", with: ".") : "•", text: inline(it)))
                }
                out.append(.list(items)); continue
            }
            if l.trimmingCharacters(in: .whitespaces).isEmpty { i += 1; continue }
            var buf: [String] = []
            while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty, !has(brk, lines[i]) { buf.append(lines[i]); i += 1 }
            if buf.isEmpty { buf.append(lines[i]); i += 1 }

            var keep: [String] = []
            var images: [MDBlock] = []
            for line in buf {
                var rest = line
                for m in img.matches(in: line, range: NSRange(line.startIndex..., in: line)).reversed() {
                    guard let a = Range(m.range(at: 1), in: line), let s = Range(m.range(at: 2), in: line), let whole = Range(m.range, in: line) else { continue }
                    var src = String(line[s]).trimmingCharacters(in: CharacterSet(charactersIn: "<>")).trimmingCharacters(in: .whitespaces)
                    guard src.hasPrefix("/") || src.hasPrefix("http://") || src.hasPrefix("https://") else { continue }
                    if src.hasPrefix("/") { src = src.removingPercentEncoding ?? src }
                    images.insert(.image(alt: String(line[a]), src: src), at: 0)
                    rest.replaceSubrange(whole, with: "")
                }
                if !rest.trimmingCharacters(in: .whitespaces).isEmpty { keep.append(rest) }
            }
            if !keep.isEmpty {
                var a = AttributedString()
                for (k, line) in keep.enumerated() { if k > 0 { a += AttributedString("\n") }; a += inline(line) }
                out.append(.para(a))
            }
            out += images
        }
        return out
    }

    static let codeRx = rx(#"`([^`]+)`"#)
    static let mentionRx = rx(#"@⟦([^⟧]*)⟧\(([^)]*)\)"#)
    static let mdLinkRx = rx(#"\[([^\]\n]+)\]\((<[^>\n]+>|(?:[^()\s]|\([^()\s]*\))+)\)"#)
    static let angleRx = rx(#"<((?:https?|conductor)://[^\s<>]+|(?:~|/Users|/tmp|/private|/opt|/Applications|/Volumes)/[^<>\n]+)>"#, [.caseInsensitive])
    static let bareUrlRx = rx(#"(^|[^A-Za-z0-9_\x{1}/])((?:https?|conductor)://[^\s<>\x{0}\x{1}"«»]+)"#, [.caseInsensitive])
    static let barePathRx = rx(#"(^|[\s(«"'`\[:=])((?:~|/Users|/tmp|/private|/opt|/Applications|/Volumes|/etc|/var)/[^\s<>\x{0}\x{1}"'`«»]*)"#)
    static let relFileRx = rx(#"(^|[\s(«])((?:\.{1,2}/)?[A-Za-z0-9_.\-]+/[A-Za-z0-9_.\-/]+\.(?:md|txt|py|json|jsonl|sh|js|ts|yml|yaml|plist|csv|log|html|css|png|jpg|jpeg)(?::\d+(?:[-:]\d+)*)?)(?=$|[\s.,;:)»])"#, [.caseInsensitive])
    static let fileRx = rx(#"^(~/|/|\.{1,2}/)?[A-Za-z0-9_.@\-\x{400}-\x{4ff}]+(/[A-Za-z0-9_.@\-\x{400}-\x{4ff}]+)*\.(md|markdown|txt|py|js|mjs|ts|tsx|jsx|json|jsonl|css|html|sh|zsh|yml|yaml|toml|plist|log|csv|sql|swift|kt|ini|cfg|conf)(:\d+([-:]\d+)*)?$"#, [.caseInsensitive])
    static let shortFileRx = rx(#"^[A-Za-z0-9_.\-]+\.(md|txt|json|py|sh|js)$"#, [.caseInsensitive])
    static let looseRx = rx(#"^[A-Za-z0-9_.\-\x{400}-\x{4ff}]+/\S+$"#)
    static let httpRx = rx(#"^https?://[^\s]+$"#, [.caseInsensitive])
    static let schemeRx = rx(#"^[a-z][A-Za-z0-9_+.\-]*:"#, [.caseInsensitive])
    static let idRx = rx(#"^[A-Za-z0-9_\-]{6,64}$"#)
    static let trailRx = rx(#"[.,;:!?…»”"')\]]+$"#)
    static let tokenRx = rx(#"\x{1}(\d+)\x{1}|\x{0}(\d+)\x{0}|\*\*([^*]+)\*\*|~~([^~]+)~~|(?<![*A-Za-z0-9_])\*([^*\n]+)\*"#)
    static let codeLinkRx = rx(#"^((https?|conductor)://\S+|(~|/Users|/tmp)/\S+)$"#, [.caseInsensitive])

    static func isFile(_ s: String) -> Bool { has(fileRx, s) && (s.contains("/") || has(shortFileRx, s)) }
    static func isPath(_ p: String, loose: Bool) -> Bool {
        if p.hasPrefix("~/") || p.hasPrefix("/") || p.hasPrefix("./") || p.hasPrefix("../") { return true }
        return isFile(p) || (loose && has(looseRx, p))
    }
    static func fileURL(_ path: String) -> URL? { URL(string: "cphone://file?path=" + q(path)) }
    static func webURL(_ s: String) -> URL? {
        URL(string: s) ?? URL(string: s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "")
    }

    static func link(_ target: String) -> URL? {
        var t = target.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "<>")).trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t.contains("\u{0}") || t.contains("\u{1}") { return nil }
        if has(httpRx, t) { return webURL(t) }
        if t.lowercased().hasPrefix("conductor://") {
            let c = URLComponents(string: t) ?? URLComponents(string: t.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "")
            func v(_ n: String) -> String { c?.queryItems?.first { $0.name == n }?.value ?? "" }
            let sid = v("session"); var ws = v("id"); if ws.isEmpty { ws = v("workspace") }
            if !has(idRx, sid) && !has(idRx, ws) { return nil }
            return URL(string: "cphone://chat?sid=\(q(has(idRx, sid) ? sid : ""))&ws=\(q(has(idRx, ws) ? ws : ""))")
        }
        if has(schemeRx, t) { return nil }
        if let h = t.firstIndex(of: "#") { t = String(t[..<h]) }
        if t.contains("%") { t = t.removingPercentEncoding ?? t }
        return isPath(t, loose: true) ? fileURL(t) : nil
    }

    static func replace(_ r: NSRegularExpression, _ s: String, _ f: ([String]) -> String?) -> String {
        let ms = r.matches(in: s, range: NSRange(s.startIndex..., in: s))
        if ms.isEmpty { return s }
        var out = ""; var at = s.startIndex
        for m in ms {
            guard let whole = Range(m.range, in: s) else { continue }
            let g = (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
            out += s[at..<whole.lowerBound]
            out += f(g) ?? g[0]
            at = whole.upperBound
        }
        out += s[at...]
        return out
    }

    static func bare(_ m: String) -> (String, String) {
        guard let g = groups(trailRx, m) else { return (m, "") }
        var u = String(m.dropLast(g[0].count)); var tail = g[0]
        if tail.hasPrefix(")"), u.filter({ $0 == "(" }).count > u.filter({ $0 == ")" }).count { u += ")"; tail.removeFirst() }
        return (u, tail)
    }

    static func links(_ s: String, _ holds: inout [Hold]) -> String {
        var h = holds
        func put(_ text: String, _ url: URL?) -> String { h.append(Hold(text: text, url: url)); return "\u{1}\(h.count - 1)\u{1}" }
        var s = replace(mentionRx, s) { g in
            let name = g[1].removingPercentEncoding ?? g[1], path = g[2].removingPercentEncoding ?? g[2]
            if path.isEmpty { return nil }
            return put("@" + (name.isEmpty ? (path.split(separator: "/").last.map(String.init) ?? path) : name), fileURL(path))
        }
        s = replace(mdLinkRx, s) { g in link(g[2]).map { put(g[1], $0) } }
        s = replace(angleRx, s) { g in link(g[1]).map { put(g[1], $0) } }
        s = replace(bareUrlRx, s) { g in
            let (u, tail) = bare(g[2])
            return link(u).map { g[1] + put(u, $0) + tail }
        }
        s = replace(barePathRx, s) { g in
            let (u, tail) = bare(g[2])
            if u.count < 3 { return nil }
            return g[1] + put(u, fileURL(u)) + tail
        }
        s = replace(relFileRx, s) { g in g[1] + put(g[2], fileURL(g[2])) }
        holds = h
        return s
    }

    static func inline(_ src: String, plain: Bool = false) -> AttributedString {
        var codes: [String] = []
        var holds: [Hold] = []
        var s = src
        if !plain {
            s = replace(codeRx, s) { g in codes.append(g[1]); return "\u{0}\(codes.count - 1)\u{0}" }
        }
        s = links(s, &holds)
        return build(s, codes, holds, plain: plain, link: nil)
    }

    private static func build(_ s: String, _ codes: [String], _ holds: [Hold], plain: Bool, link: URL?,
                              bold: Bool = false, italic: Bool = false, strike: Bool = false) -> AttributedString {
        var out = AttributedString()
        func piece(_ t: String) -> AttributedString {
            var a = AttributedString(t)
            if bold { a.inlinePresentationIntent = italic ? [.stronglyEmphasized, .emphasized] : .stronglyEmphasized }
            else if italic { a.inlinePresentationIntent = .emphasized }
            if strike { a.strikethroughStyle = .single }
            if let link { a.link = link; a.foregroundColor = Theme.link }
            return a
        }
        var at = s.startIndex
        for m in tokenRx.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let whole = Range(m.range, in: s) else { continue }
            func g(_ i: Int) -> String? { Range(m.range(at: i), in: s).map { String(s[$0]) } }
            if plain, g(1) == nil { continue }
            out += piece(String(s[at..<whole.lowerBound]))
            at = whole.upperBound
            if let i = g(1).flatMap({ Int($0) }), i < holds.count {
                out += build(holds[i].text, codes, holds, plain: plain, link: holds[i].url ?? link, bold: bold, italic: italic, strike: strike)
            } else if let i = g(2).flatMap({ Int($0) }), i < codes.count {
                let c = codes[i], t = c.trimmingCharacters(in: .whitespaces)
                var a = AttributedString(c)
                a.font = Font.mono(14.5)
                a.backgroundColor = Theme.codeBg
                let url = link ?? ((has(codeLinkRx, t) || isFile(t)) ? Markdown.link(t) : nil)
                if let url { a.link = url; a.foregroundColor = Theme.link } else { a.foregroundColor = Theme.text }
                out += a
            } else if let t = g(3) { out += build(t, codes, holds, plain: plain, link: link, bold: true, italic: italic, strike: strike) }
            else if let t = g(4) { out += build(t, codes, holds, plain: plain, link: link, bold: bold, italic: italic, strike: true) }
            else if let t = g(5) { out += build(t, codes, holds, plain: plain, link: link, bold: bold, italic: true, strike: strike) }
        }
        out += piece(String(s[at...]))
        return out
    }
}
