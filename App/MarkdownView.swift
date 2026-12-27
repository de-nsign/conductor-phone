import SwiftUI
import UIKit

struct MarkdownView: View {
    var blocks: [MDBlock]
    var size: CGFloat = 16.5
    var color: Color = Theme.body
    var body: some View {
        MessageText(blocks: blocks, size: size, color: color).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BlockView: View {
    var block: MDBlock
    var color: Color
    var body: some View {
        switch block {
        case .code(let s): CodeBlock(text: s)
        case .rule: Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 2)
        case .table(let head, let rows):
            TableBlock(head: head, rows: rows, color: color)
        case .image(let alt, let src): FeedImage(src: src, alt: alt)
        case .para, .heading, .quote, .list: EmptyView()
        }
    }
}

struct TableBlock: View {
    var head: [AttributedString]
    var rows: [[AttributedString]]
    var color: Color
    @ScaledMetric(relativeTo: .body) private var narrow: CGFloat = 45

    var body: some View {
        let n = max(1, head.count, rows.map(\.count).max() ?? 0)
        ViewThatFits(in: .horizontal) {
            TableColumns(count: n, narrow: narrow) {
                ForEach(0..<n, id: \.self) { i in cell(i < head.count ? head[i] : "", head: true) }
                ForEach(0..<rows.count * n, id: \.self) { k in
                    let r = rows[k / n], i = k % n
                    cell(i < r.count ? r[i] : "", head: false)
                }
                Rectangle().fill(Theme.line)
            }
            list
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func cell(_ t: AttributedString, head: Bool) -> some View {
        Text(t).font(.ui(14, head ? .semibold : .regular)).foregroundStyle(head ? Theme.text : color)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            if rows.isEmpty { ForEach(Array(head.enumerated()), id: \.offset) { _, h in cell(h, head: true) } }
            ForEach(Array(rows.enumerated()), id: \.offset) { k, r in
                if k > 0 { Rectangle().fill(Theme.line).frame(height: 1) }
                ForEach(Array(r.enumerated()), id: \.offset) { i, c in
                    if !c.characters.isEmpty {
                        VStack(alignment: .leading, spacing: 1) {
                            if i < head.count, !head[i].characters.isEmpty {
                                Text(head[i]).font(.ui(12.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                            }
                            cell(c, head: false)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TableColumns: Layout {
    var count: Int
    var narrow: CGFloat
    private let gap: CGFloat = 12, between: CGFloat = 8

    struct Cache { var ideal: [CGFloat]?; var width: CGFloat = -1; var cols: [CGFloat] = []; var rows: [CGFloat] = [] }
    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ c: inout Cache, subviews: Subviews) { c = Cache() }

    private func fit(_ w: CGFloat, _ v: Subviews, _ c: inout Cache) {
        if c.width == w { return }
        let cells = v.count - 1
        let ideal = c.ideal ?? (0..<count).map { i in
            stride(from: i, to: cells, by: count).map { ceil(v[$0].sizeThatFits(.unspecified).width) + 1 }.max() ?? 0
        }
        var cols = [CGFloat](repeating: 0, count: count), left = max(CGFloat(count), w - gap * CGFloat(count - 1))
        let order = ideal.indices.sorted { ideal[$0] < ideal[$1] }
        for (k, i) in order.enumerated() {
            cols[i] = min(max(ideal[i], narrow), left / CGFloat(count - k))
            left -= cols[i]
        }
        for i in cols.indices { cols[i] += max(0, left) / CGFloat(count) }
        c.rows = stride(from: 0, to: cells, by: count).map { r in
            (0..<count).map { i in ceil(v[r + i].sizeThatFits(ProposedViewSize(width: cols[i], height: nil)).height) }.max() ?? 0
        }
        c.ideal = ideal; c.width = w; c.cols = cols
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let least = narrow * CGFloat(count) + gap * CGFloat(count - 1)
        let w: CGFloat = if let p = proposal.width, p.isFinite { max(1, p) } else { least }
        fit(w, subviews, &cache)
        return CGSize(width: w, height: cache.rows.reduce(0, +) + between * CGFloat(cache.rows.count) + 1)
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        fit(b.width, subviews, &cache)
        var y = b.minY
        for (r, h) in cache.rows.enumerated() {
            var x = b.minX
            for i in 0..<count {
                subviews[r * count + i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: cache.cols[i], height: nil))
                x += cache.cols[i] + gap
            }
            y += h + between
            if r == 0, let line = subviews.last {
                line.place(at: CGPoint(x: b.minX, y: y), proposal: ProposedViewSize(width: b.width, height: 1))
                y += 1 + between
            }
        }
    }
}

struct CodeBlock: View {
    var text: String
    var body: some View {
        ZStack(alignment: .topTrailing) {
            RichText(text: AttributedString(text), size: 13.5, color: Theme.body, mono: true, lineSpacing: 2)
                .padding(.leading, 14).padding(.trailing, 40).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(text: text).padding(6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct CopyButton: View {
    var text: String
    var small = false
    @State private var done = false
    var body: some View {
        Button {
            UIPasteboard.general.string = text
            done = true
            Task { try? await Task.sleep(for: .seconds(2)); done = false }
        } label: {
            Image(systemName: done ? "checkmark" : "square.on.square").font(.system(size: small ? 12 : 13, weight: .medium))
                .foregroundStyle(done ? Theme.green : Theme.dim).frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Скопировать")
    }
}

@MainActor
enum ImageStore {
    static let cache = NSCache<NSString, UIImage>()
    static func load(_ api: API, src: String, width: Int?) async -> UIImage? {
        let key = "\(api.base?.absoluteString ?? "")|\(src)|\(width ?? 0)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let data: Data?
        if src.hasPrefix("http://") || src.hasPrefix("https://") {
            guard let u = Markdown.webURL(src) else { return nil }
            data = try? await URLSession.shared.data(from: u).0
        } else {
            let path = src.hasPrefix("/api/") ? src : "/api/image?path=\(q(src))"
            data = try? await api.data(path + (width.map { "&w=\($0)" } ?? ""))
        }
        guard let data, let img = UIImage(data: data) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }
}

struct FeedImage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.chatComputer) private var pc
    var src: String
    var alt: String
    var width = 1200
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                let tall = image.size.height > image.size.width * 2
                Button { model.image = ImageRef(src: src, alt: alt, pc: pc) } label: {
                    if tall {
                        Color.clear.frame(height: 320).overlay(alignment: .top) {
                            Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                        }.clipped()
                    } else {
                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 420)
                    }
                }
                .buttonStyle(.plain)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel(alt.isEmpty ? "Картинка" : alt).accessibilityIdentifier("feedImage")
            } else if failed {
                Text("Картинка не открылась" + (alt.isEmpty ? "" : ": \(alt)")).font(.ui(14)).foregroundStyle(Theme.dim)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card).frame(height: 160)
                    .overlay { ProgressView() }
            }
        }
        .task(id: src) {
            image = await ImageStore.load(model.api(pc: pc), src: src, width: width)
            failed = image == nil
        }
    }
}

struct ImageViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var ref: ImageRef
    @State private var image: UIImage?
    @State private var note = "Загружаю…"

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.94).ignoresSafeArea()
            if let image { ZoomView(image: image, onClose: { dismiss() }).ignoresSafeArea().accessibilityIdentifier("fullImage") }
            else { Text(note).font(.ui(15)).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, maxHeight: .infinity) }
            GlassCircle(icon: "xmark") { dismiss() }.padding(.trailing, 16).padding(.top, 8)
                .accessibilityLabel("Закрыть")
            if let local = ref.local {
                ShareLink(item: local) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.text).frame(width: 44, height: 44)
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Поделиться").accessibilityIdentifier("shareImage")
                .padding(.trailing, 16).padding(.bottom, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .presentationBackground(.clear)
        .environment(\.colorScheme, .dark)
        .task {
            if let local = ref.local { image = UIImage(contentsOfFile: local.path) }
            else { image = await ImageStore.load(model.api(pc: ref.pc), src: ref.src, width: nil) }
            if image == nil { note = "Картинка не открылась" }
        }
    }
}

final class ZoomScroll: UIScrollView {
    var laidOut: ((UIScrollView) -> Void)?
    override func layoutSubviews() { super.layoutSubviews(); laidOut?(self) }
}

struct ZoomView: UIViewRepresentable {
    var image: UIImage
    var onClose: () -> Void

    func makeCoordinator() -> Coord { Coord(self) }
    func makeUIView(context: Context) -> UIScrollView {
        let sv = ZoomScroll()
        sv.laidOut = { [weak c = context.coordinator] in c?.layout($0) }
        sv.delegate = context.coordinator
        sv.minimumZoomScale = 1; sv.maximumZoomScale = 6
        sv.showsVerticalScrollIndicator = false; sv.showsHorizontalScrollIndicator = false
        sv.contentInsetAdjustmentBehavior = .never
        sv.alwaysBounceVertical = true
        let iv = UIImageView(image: image)
        iv.contentMode = .scaleAspectFit
        sv.addSubview(iv)
        context.coordinator.iv = iv
        let dbl = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coord.double(_:)))
        dbl.numberOfTapsRequired = 2
        sv.addGestureRecognizer(dbl)
        return sv
    }
    func updateUIView(_ sv: UIScrollView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coord: NSObject, UIScrollViewDelegate {
        var parent: ZoomView
        weak var iv: UIImageView?
        private var laid = CGSize.zero
        init(_ p: ZoomView) { parent = p }

        func layout(_ sv: UIScrollView) {
            guard let iv, sv.bounds.size != laid, sv.bounds.width > 24, sv.bounds.height > 24 else { return }
            laid = sv.bounds.size
            let s = parent.image.size
            let pad: CGFloat = 12
            let k = min((sv.bounds.width - 2 * pad) / s.width, (sv.bounds.height - 2 * pad) / s.height)
            sv.zoomScale = 1
            iv.frame = CGRect(x: 0, y: 0, width: s.width * k, height: s.height * k)
            sv.contentSize = iv.frame.size
            let fitW = (sv.bounds.width - 2 * pad) / iv.frame.width
            sv.maximumZoomScale = max(4, s.width / iv.frame.width * 2, fitW * 2)
            center(sv)
            sv.contentOffset = CGPoint(x: -sv.contentInset.left, y: -sv.contentInset.top)
        }
        func center(_ sv: UIScrollView) {
            guard let iv else { return }
            let x = max(0, (sv.bounds.width - iv.frame.width) / 2), y = max(0, (sv.bounds.height - iv.frame.height) / 2)
            sv.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        }
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { iv }
        func scrollViewDidZoom(_ sv: UIScrollView) { center(sv) }
        func scrollViewDidEndDragging(_ sv: UIScrollView, willDecelerate decelerate: Bool) {

            if sv.zoomScale <= 1.01, sv.contentOffset.y + sv.contentInset.top < -90 { parent.onClose() }
        }
        @objc func double(_ g: UITapGestureRecognizer) {
            guard let sv = g.view as? UIScrollView, let iv else { return }
            if sv.zoomScale > 1.05 { sv.setZoomScale(1, animated: true); return }
            let p = g.location(in: iv)
            let k = max(2.5, (sv.bounds.width - 24) / iv.bounds.width)
            let w = sv.bounds.width / k, h = sv.bounds.height / k
            sv.zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
        }
    }
}
