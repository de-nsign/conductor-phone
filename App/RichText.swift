import SwiftUI
import UIKit

struct RichText: UIViewRepresentable {
    var text: AttributedString
    var size: CGFloat = 16.5
    var color: Color = Theme.body
    var weight: UIFont.Weight = .regular
    var mono = false
    var lineSpacing: CGFloat = 3
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var scheme

    func makeCoordinator() -> Coord { Coord() }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.isSelectable = true
        v.isScrollEnabled = false
        v.backgroundColor = .clear
        v.textContainerInset = .zero
        v.textContainer.lineFragmentPadding = 0
        v.dataDetectorTypes = []
        v.tintColor = UIColor(Theme.link)
        v.linkTextAttributes = [.foregroundColor: UIColor(Theme.link)]
        v.delegate = context.coordinator
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentHuggingPriority(.defaultHigh, for: .vertical)
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        context.coordinator.open = openURL
        var h = Hasher()
        h.combine(text); h.combine(size); h.combine(mono); h.combine(weight.rawValue); h.combine(lineSpacing)
        h.combine(UIColor(color).description); h.combine(scheme)
        let key = h.finalize()
        if context.coordinator.key != key {
            context.coordinator.key = key
            v.attributedText = Self.ns(text, size: size, color: UIColor(color), weight: weight, mono: mono, lineSpacing: lineSpacing)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let w = max(1, proposal.width ?? (uiView.window?.bounds.width ?? 390) - 40)
        let c = context.coordinator
        if c.sized.key == c.key, c.sized.w == w { return CGSize(width: w, height: c.sized.h) }
        let s = uiView.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude))
        c.sized = (c.key, w, ceil(s.height))
        return CGSize(width: w, height: ceil(s.height))
    }

    static func font(_ size: CGFloat, _ w: UIFont.Weight, mono: Bool) -> UIFont {
        if mono { return UIFont(name: Fonts.mono, size: size) ?? .monospacedSystemFont(ofSize: size, weight: w) }
        guard Fonts.hasInter else { return .systemFont(ofSize: size, weight: w) }
        let name = w >= .bold ? "Inter-Bold" : w >= .semibold ? "Inter-SemiBold" : w >= .medium ? "Inter-Medium" : "Inter-Regular"
        return UIFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: w)
    }

    static func ns(_ a: AttributedString, size: CGFloat, color: UIColor, weight: UIFont.Weight, mono: Bool, lineSpacing: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let para = NSMutableParagraphStyle()
        para.lineSpacing = lineSpacing
        para.lineBreakMode = .byWordWrapping
        for run in a.runs {
            let s = String(a[run.range].characters)
            var bold = false, italic = false
            if let i = run.inlinePresentationIntent {
                if i.contains(.stronglyEmphasized) { bold = true }
                if i.contains(.emphasized) { italic = true }
            }
            let code = run[AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] != nil
            let f = code ? font(size * 0.88, .regular, mono: true) : font(size, bold ? max(weight, .semibold) : weight, mono: mono)
            var attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color, .paragraphStyle: para]
            if italic { attrs[.obliqueness] = 0.14 }
            if code {
                attrs[.backgroundColor] = UIColor(Theme.codeBg)
                attrs[.foregroundColor] = UIColor(Theme.text)
            }
            if run[AttributeScopes.SwiftUIAttributes.StrikethroughStyleAttribute.self] != nil { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let l = run.link { attrs[.link] = l }
            out.append(NSAttributedString(string: s, attributes: attrs))
        }
        return out
    }

    static func plain(_ url: URL) -> String {
        guard url.scheme == "cphone" else { return url.absoluteString }
        let c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        func v(_ n: String) -> String { c?.queryItems?.first { $0.name == n }?.value ?? "" }
        switch url.host {
        case "file": return v("path")
        case "image": return v("src")
        case "chat": return "conductor://workspace?id=\(v("ws"))&session=\(v("sid"))"
        default: return url.absoluteString
        }
    }

    final class Coord: NSObject, UITextViewDelegate {
        var open: OpenURLAction?
        var key = 0
        var sized: (key: Int, w: CGFloat, h: CGFloat) = (0, 0, 0)

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            return UIAction { [weak self] _ in self?.open?(url) }
        }

        func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
            guard case .link(let url) = textItem.content else { return .init(menu: defaultMenu) }
            let open = UIAction(title: "Открыть", image: UIImage(systemName: "arrow.up.forward.square")) { [weak self] _ in self?.open?(url) }
            let copy = UIAction(title: "Скопировать ссылку", image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = RichText.plain(url)
            }
            return .init(menu: UIMenu(children: [open, copy]))
        }

        func textViewDidEndEditing(_ textView: UITextView) { textView.selectedTextRange = nil }
    }
}
