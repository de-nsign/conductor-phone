import SwiftUI
import UIKit

struct MessageText: View {
    var blocks: [MDBlock]
    var size: CGFloat
    var color: Color
    @State private var box = Box()

    var body: some View {
        let parts = box.set(blocks, size: size, color: color)
        Stack(box: box, version: box.key) {
            Field(box: box, version: box.key)
            ForEach(parts) { p in
                if let b = p.block { BlockView(block: b, color: color) }
                else { RoundedRectangle(cornerRadius: 1.5).fill(Theme.ink(0.25)).allowsHitTesting(false) }
            }
        }
    }

    struct Part: Identifiable {
        var id: Int
        var block: MDBlock?
        var range: NSRange
        var indent: CGFloat
        var hole: Hole?
    }
    final class Hole: NSTextAttachment {
        var room = CGSize(width: 1, height: 1)
        override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect, glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
            CGRect(origin: .zero, size: room)
        }
        override func image(forBounds imageBounds: CGRect, textContainer: NSTextContainer?, characterIndex charIndex: Int) -> UIImage? { nil }
    }
    static let copyKey = NSAttributedString.Key("phone.copy")

    final class Box: @unchecked Sendable {
        let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 353, height: CGFloat.greatestFiniteMagnitude))
        private(set) var parts: [Part] = []
        private(set) var key = 0
        private var last: (w: CGFloat, rooms: [CGFloat], h: CGFloat, rects: [CGRect])?

        init() {
            container.lineFragmentPadding = 0
            container.widthTracksTextView = false; container.heightTracksTextView = false
            layout.addTextContainer(container); storage.addLayoutManager(layout)
        }

        func set(_ blocks: [MDBlock], size: CGFloat, color: Color) -> [Part] {
            var h = Hasher(); h.combine(blocks); h.combine(size); h.combine(color)
            let k = h.finalize()
            if k != key || storage.length == 0 {
                key = k; last = nil
                let b = Builder(size: size); b.add(blocks, color: color, indent: 0)
                let (text, made) = b.done()
                parts = made
                storage.setAttributedString(text)
            }
            return parts
        }

        func fit(_ w: CGFloat, _ rooms: [CGFloat]) -> (h: CGFloat, rects: [CGRect]) {
            if let l = last, l.w == w, l.rooms == rooms { return (l.h, l.rects) }
            for (p, h) in zip(parts, rooms) { p.hole?.room = CGSize(width: max(1, w - p.indent), height: h) }
            container.size = CGSize(width: w, height: .greatestFiniteMagnitude)
            layout.invalidateLayout(forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil)
            layout.ensureLayout(for: container)
            let rects = zip(parts, rooms).map { p, h -> CGRect in
                let g = layout.glyphRange(forCharacterRange: p.range, actualCharacterRange: nil)
                let r = layout.boundingRect(forGlyphRange: g, in: container)
                return p.hole == nil ? CGRect(x: p.indent, y: r.minY, width: 3, height: r.height)
                    : CGRect(x: p.indent, y: r.minY, width: max(1, w - p.indent), height: h)
            }
            let h = ceil(layout.usedRect(for: container).height)
            last = (w, rooms, h, rects)
            return (h, rects)
        }
    }

    struct Stack: Layout {
        let box: Box
        var version: Int
        private func measure(_ w: CGFloat, _ subviews: Subviews) -> (h: CGFloat, rects: [CGRect]) {
            let rooms = zip(box.parts, subviews.dropFirst()).map { p, v in
                p.hole == nil ? 0 : ceil(v.sizeThatFits(ProposedViewSize(width: max(1, w - p.indent), height: nil)).height)
            }
            return box.fit(w, rooms)
        }
        private func width(_ p: ProposedViewSize) -> CGFloat { if let w = p.width, w.isFinite { max(1, w) } else { 353 } }
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let w = width(proposal)
            return CGSize(width: w, height: measure(w, subviews).h)
        }
        func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let m = measure(b.width, subviews)
            subviews.first?.place(at: b.origin, proposal: ProposedViewSize(width: b.width, height: m.h))
            for ((v, r), p) in zip(zip(subviews.dropFirst(), m.rects), box.parts) {

                v.place(at: CGPoint(x: b.minX + r.minX, y: b.minY + r.minY), proposal: ProposedViewSize(width: r.width, height: p.hole == nil ? r.height : nil))
            }
        }
    }

    struct Field: UIViewRepresentable {
        let box: Box
        var version: Int
        @Environment(\.openURL) private var openURL
        @Environment(\.colorScheme) private var scheme
        func makeCoordinator() -> RichText.Coord { RichText.Coord() }
        func makeUIView(context: Context) -> TextField {
            let v = TextField(frame: .zero, textContainer: box.container)
            v.isEditable = false; v.isSelectable = true; v.isScrollEnabled = false
            v.backgroundColor = .clear; v.textContainerInset = .zero; v.dataDetectorTypes = []
            v.tintColor = UIColor(Theme.link); v.linkTextAttributes = [.foregroundColor: UIColor(Theme.link)]
            v.delegate = context.coordinator
            v.accessibilityIdentifier = "message"
            return v
        }
        func updateUIView(_ v: TextField, context: Context) {
            context.coordinator.open = openURL
            v.setNeedsDisplay()
        }
        func sizeThatFits(_ p: ProposedViewSize, uiView: TextField, context: Context) -> CGSize? {
            CGSize(width: p.width ?? 353, height: p.height ?? 0)
        }
    }

    final class TextField: UITextView {
        private var selected: String { MessageText.plain(textStorage.attributedSubstring(from: selectedRange)) }
        override func copy(_ sender: Any?) { UIPasteboard.general.string = selected }

        private static let uiTest = ProcessInfo.processInfo.arguments.contains("-uitest")
        override var accessibilityLabel: String? {
            get {
                guard Self.uiTest, selectedRange.length > 0, let r = selectedTextRange else { return super.accessibilityLabel }
                let c = convert(caretRect(for: r.end), to: nil)
                return "\(Int(c.midX)) \(Int(c.maxY)) \(selected)"
            }
            set { super.accessibilityLabel = newValue }
        }
    }

    static func plain(_ a: NSAttributedString) -> String {
        var out = ""
        a.enumerateAttribute(copyKey, in: NSRange(location: 0, length: a.length)) { v, r, _ in
            out += (v as? String) ?? a.attributedSubstring(from: r).string.replacingOccurrences(of: "\u{2028}", with: "\n")
        }
        return out
    }

    private final class Builder {
        private struct Para { var text: NSMutableAttributedString; var style: NSMutableParagraphStyle; var after: CGFloat; var gap: String }
        let size: CGFloat
        private var paras: [Para] = []
        private var parts: [(part: Part, from: Int, to: Int)] = []
        init(size: CGFloat) { self.size = size }

        private func put(_ a: NSAttributedString, head: CGFloat, first: CGFloat? = nil, before: CGFloat = 0, after: CGFloat = 10, gap: String = "\n\n", tabs: [NSTextTab] = [], line: CGFloat = 3) {
            let t = NSMutableAttributedString(attributedString: a)
            t.mutableString.replaceOccurrences(of: "\n", with: "\u{2028}", range: NSRange(location: 0, length: t.length))
            let s = NSMutableParagraphStyle()
            s.lineSpacing = line; s.lineBreakMode = .byWordWrapping
            s.headIndent = head; s.firstLineHeadIndent = first ?? head
            s.paragraphSpacingBefore = before; s.tabStops = tabs
            paras.append(Para(text: t, style: s, after: after, gap: gap))
        }
        private func ns(_ a: AttributedString, _ size: CGFloat, _ color: Color, _ w: UIFont.Weight = .regular) -> NSAttributedString {
            RichText.ns(a, size: size, color: UIColor(color), weight: w, mono: false, lineSpacing: 3)
        }

        func add(_ blocks: [MDBlock], color: Color, indent: CGFloat) {
            for b in blocks {
                switch b {
                case .para(let a): put(ns(a, size, color), head: indent)
                case .heading(let n, let a): put(ns(a, [0, 23, 20, 18, 17][n], Theme.text, .semibold), head: indent, before: 4)
                case .list(let items):
                    for (i, it) in items.enumerated() {
                        let mark = NSMutableAttributedString(attributedString: ns(AttributedString(it.marker), size, Theme.dim))
                        let x = indent + (it.sub ? 26 : 4), w = max(14, ceil(mark.size().width))
                        mark.insert(NSAttributedString(string: "\t"), at: 0); mark.append(NSAttributedString(string: "\t"))
                        mark.addAttribute(MessageText.copyKey, value: (it.sub ? "  " : "") + it.marker + " ", range: NSRange(location: 0, length: mark.length))
                        mark.append(ns(it.text, size, color))
                        let end = i == items.count - 1
                        put(mark, head: x + w + 8, first: indent, after: end ? 10 : 5, gap: end ? "\n\n" : "\n",
                            tabs: [NSTextTab(textAlignment: .right, location: x + w), NSTextTab(textAlignment: .left, location: x + w + 8)])
                    }
                case .quote(let inner):
                    let from = paras.count
                    add(inner, color: Theme.dim, indent: indent + 13)
                    if paras.count > from { parts.append((Part(id: parts.count, block: nil, range: NSRange(), indent: indent, hole: nil), from, paras.count - 1)) }
                case .code, .table, .image, .rule:
                    let hole = Hole()
                    let a = NSMutableAttributedString(attachment: hole)
                    a.addAttributes([.font: UIFont.systemFont(ofSize: 1), MessageText.copyKey: Self.text(b)], range: NSRange(location: 0, length: a.length))
                    put(a, head: indent, line: 0)
                    parts.append((Part(id: parts.count, block: b, range: NSRange(), indent: indent, hole: hole), paras.count - 1, paras.count - 1))
                }
            }
        }

        private static func text(_ b: MDBlock) -> String {
            switch b {
            case .code(let s): s
            case .table(let head, let rows): ([head] + rows).map { $0.map { String($0.characters) }.joined(separator: "\t") }.joined(separator: "\n")
            case .image(let alt, let src): alt.isEmpty ? src : "\(alt): \(src)"
            default: "---"
            }
        }

        func done() -> (NSAttributedString, [Part]) {
            let out = NSMutableAttributedString()
            var at: [NSRange] = []
            for (i, p) in paras.enumerated() {
                let start = out.length, end = i == paras.count - 1
                out.append(p.text)
                at.append(NSRange(location: start, length: p.text.length))
                p.style.paragraphSpacing = end ? 0 : p.after
                if !end { out.append(NSAttributedString(string: "\n", attributes: [.font: UIFont.systemFont(ofSize: 1), MessageText.copyKey: p.gap])) }
                out.addAttribute(.paragraphStyle, value: p.style, range: NSRange(location: start, length: out.length - start))
            }
            return (out, parts.map { x in
                var p = x.part
                p.range = NSRange(location: at[x.from].location, length: NSMaxRange(at[x.to]) - at[x.from].location)
                return p
            })
        }
    }
}
