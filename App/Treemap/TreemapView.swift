import DiskLensCore
import SwiftUI

/// Draws all boxes in one `Canvas`. Hit testing uses the model's flat `boxes` array.
struct TreemapView: View {
    @Bindable var model: AppModel
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let animating = model.zoom != nil || model.resizing || model.boxes.contains { $0.node.map { $0.state != .complete } ?? false }
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !animating)) { tl in
                // Wall-clock time, not `tl.date`: while the timeline is paused its date is stale, and a redraw
                // with it would freeze boxes mid-animation.
                let (zoom, layoutAt, resizing) = (model.zoom, model.layoutAt, model.resizing)
                Canvas(rendersAsynchronously: false) { ctx, size in
                    _ = resizing
                    TreemapRenderer.draw(&ctx, size: size, boxes: model.boxes, hovered: model.hovered?.id, selected: model.selected?.raw,
                                         zoom: reduceMotion ? nil : zoom, shimmer: !reduceMotion, now: Date(), layoutAt: layoutAt)
                }
                .onChange(of: tl.date) {
                    if let z = model.zoom, tl.date.timeIntervalSince(z.start) > Zoom.duration { model.zoom = nil }
                    if model.resizing, tl.date.timeIntervalSince(model.layoutAt) > TreemapRenderer.resizeDuration { model.resizing = false }
                }
            }
            .onAppear { model.canvasSize = geo.size }
            .onChange(of: geo.size) { model.canvasSize = geo.size }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let p):
                guard !model.sheetOpen else { model.hovered = nil; return }
                model.hoverPoint = p
                let b = model.box(at: p)
                if b?.id != model.hovered?.id {
                    model.hovered = b
                    if let n = b?.node { model.loadGitDate(n) }
                }
            case .ended:
                model.hovered = nil
            }
        }
        .onTapGesture { p in
            focused = true
            if let b = model.box(at: p) { model.activate(b) }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.space) { model.quickLookFocused(); return .handled }
        .onKeyPress(.return) { model.openSelected(); return .handled }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { k in
            guard !k.modifiers.contains(.command) else { return .ignored }
            model.moveSelection(k.key == .leftArrow || k.key == .upArrow ? -1 : 1)
            return .handled
        }
        .contextMenu { if let b = model.hovered, let n = b.node { NodeMenu(model: model, node: n, rule: b.rule) } }
        .overlay(alignment: .topLeading) { Tooltip(model: model) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("treemap")
        .accessibilityLabel("Treemap of \(model.crumbs.last?.name ?? "")")
        .accessibilityValue(model.boxes.compactMap { $0.node?.name }.prefix(20).joined(separator: ", "))
    }
}

enum TreemapRenderer {
    static let gap: CGFloat = 2
    static let radius: CGFloat = 6

    static let resizeDuration = 0.2

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, boxes: [Box], hovered: Int32?, selected: Int32? = nil, zoom: Zoom?, shimmer: Bool = true, now: Date,
                     layoutAt: Date = .distantPast) {
        let bounds = CGRect(origin: .zero, size: size)
        if let z = zoom {
            let t = min(1, max(0, now.timeIntervalSince(z.start) / Zoom.duration))
            let e = 1 - pow(1 - t, 3) // ease-out cubic
            let r = CGRect(x: z.from.minX * (1 - e), y: z.from.minY * (1 - e),
                           width: z.from.width + (bounds.width - z.from.width) * e,
                           height: z.from.height + (bounds.height - z.from.height) * e)
            ctx.translateBy(x: r.minX, y: r.minY)
            ctx.scaleBy(x: r.width / max(bounds.width, 1), y: r.height / max(bounds.height, 1))
            ctx.opacity = 0.35 + 0.65 * e
        }
        let phase = now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6

        // Size changes between layouts ease from the old rect to the new one.
        let k = min(1, max(0, now.timeIntervalSince(layoutAt) / resizeDuration))
        let ease = 1 - pow(1 - k, 2)

        for box in boxes {
            var full = box.rect
            if let f = box.from, ease < 1 {
                full = CGRect(x: f.minX + (full.minX - f.minX) * ease, y: f.minY + (full.minY - f.minY) * ease,
                              width: f.width + (full.width - f.width) * ease, height: f.height + (full.height - f.height) * ease)
            }
            let r = full.insetBy(dx: gap / 2, dy: gap / 2)
            guard r.width > 0.5, r.height > 0.5 else { continue }
            let corner = min(radius, min(r.width, r.height) / 3)
            let shape = Path(roundedRect: r, cornerRadius: corner)
            let color = box.node == nil ? Theme.merged : box.node?.kind == .restricted ? Theme.restricted : box.category.color
            ctx.fill(shape, with: .color(color))
            if box.node?.kind == .restricted {
                ctx.stroke(shape, with: .color(Theme.restrictedLine), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }

            // Faint second level.
            // Previews use the final layout, so skip them while the box is still easing.
            for p in (box.from != nil && ease < 1 ? [] : box.preview) {
                let pr = Path(roundedRect: p.rect.insetBy(dx: 1, dy: 1), cornerRadius: 3)
                if p.category != box.category { ctx.fill(pr, with: .color(p.category.color.opacity(0.45))) }
                ctx.stroke(pr, with: .color(Theme.preview), lineWidth: 1)
            }

            // Shimmer while the size is partial.
            if shimmer, let n = box.node, n.state != .complete, n.isDirectory {
                let x = r.minX - r.width + CGFloat(phase) * r.width * 3
                ctx.drawLayer { l in
                    l.clip(to: shape)
                    l.fill(Path(r), with: .linearGradient(
                        Gradient(colors: [.clear, Theme.shimmer, .clear]),
                        startPoint: CGPoint(x: x, y: r.minY), endPoint: CGPoint(x: x + r.width, y: r.maxY)))
                }
            }

            // Cleanable: accent outline plus a safety badge.
            if let rule = box.rule {
                ctx.stroke(shape, with: .color(Theme.outlineCleanable), lineWidth: 2)
                // ponytail: text scales with the zoom transform and blurs mid-animation; skip it
                // while zooming instead of shipping a blurry badge, draw once the zoom settles.
                if zoom == nil { drawBadge(&ctx, rule.safety, in: r) }
            }

            if box.id == hovered {
                ctx.stroke(shape, with: .color(Theme.outlineHover), lineWidth: 2)
            }
            if let selected, box.id == selected { ctx.stroke(shape, with: .color(Theme.outlineSelected), lineWidth: 2.5) }
            if zoom == nil { drawLabel(&ctx, box: box, rect: r) }
        }
    }

    static func badgeColor(_ s: Safety) -> Color {
        switch s {
        case .safe: Theme.badgeSafe
        case .rebuildable: Theme.badgeRebuildable
        case .caution: Theme.badgeCaution
        }
    }

    static func drawBadge(_ ctx: inout GraphicsContext, _ safety: Safety, in r: CGRect) {
        guard r.width >= 140, r.height >= 40 else { return }
        let text = ctx.resolve(Text(safety.label.uppercased()).font(.system(size: 9, weight: .bold)).foregroundStyle(.white))
        let size = text.measure(in: CGSize(width: 200, height: 20))
        let pill = CGRect(x: r.maxX - size.width - 14, y: r.minY + 5, width: size.width + 10, height: size.height + 4)
        ctx.fill(Path(roundedRect: pill, cornerRadius: pill.height / 2), with: .color(badgeColor(safety)))
        ctx.draw(text, at: CGPoint(x: pill.midX, y: pill.midY))
    }

    static func drawLabel(_ ctx: inout GraphicsContext, box: Box, rect r: CGRect) {
        guard r.width >= 46, r.height >= 18 else { return }
        let name = box.node?.name ?? "\(box.merged.count) smaller items"
        let size = box.node.map(sizeLabel) ?? formatBytes(box.merged.reduce(0) { $0 + $1.totalBytes })
        var inner = r.insetBy(dx: 6, dy: 3)
        if box.rule != nil, r.width >= 140, r.height >= 40 { inner.size.width = max(20, inner.width - 80) }
        ctx.drawLayer { l in
            l.clip(to: Path(r))
            if r.height >= 36 {
                let title = l.resolve(Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.boxLabel))
                let sub = l.resolve(Text(size).font(.system(size: 11)).foregroundStyle(Theme.boxLabel.opacity(0.82)))
                l.draw(title, in: CGRect(x: inner.minX, y: inner.minY + 2, width: inner.width, height: 16))
                l.draw(sub, in: CGRect(x: inner.minX, y: inner.minY + 18, width: inner.width, height: 15))
            } else {
                let t = l.resolve(Text("\(name) · \(size)").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.boxLabel))
                l.draw(t, in: CGRect(x: inner.minX, y: r.midY - 7, width: inner.width, height: 14))
            }
        }
    }
}

struct Tooltip: View {
    let model: AppModel

    var body: some View {
        if let box = model.hovered, model.zoom == nil, !model.sheetOpen {
            let p = model.hoverPoint
            let w: CGFloat = 300
            let x = min(max(8, p.x + 16), max(8, model.canvasSize.width - w - 8))
            let y = p.y + 170 > model.canvasSize.height ? max(8, p.y - 170) : p.y + 18
            VStack(alignment: .leading, spacing: 4) {
                if let n = box.node {
                    HStack {
                        Text(n.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        if let rule = box.rule { SafetyBadge(safety: rule.safety) }
                    }
                    Text(model.path(n)).font(.system(size: 11)).foregroundStyle(Theme.text2).lineLimit(2).truncationMode(.middle).padding(.bottom, 4)
                    line("Size", n.state == .complete || n.kind == .restricted ? sizeLabel(n) : "at least " + formatBytes(n.totalBytes))
                    if n.isDirectory || n.kind == .otherFiles { line("Items", "\(n.fileCount.formatted()) \(n.fileCount == 1 ? "file" : "files")") }
                    if n.modified > 0 {
                        line("Modified", Date(timeIntervalSince1970: TimeInterval(n.modified)).formatted(date: .abbreviated, time: .shortened))
                    }
                    if let g = model.gitDates[n.id], !g.isEmpty { line("Last commit", g) }
                    if let rule = box.rule { line("Cleanable", rule.name) }
                    if n.kind == .file { hint("Click or press Space to preview") }
                    if n.kind == .otherFiles { hint("Click to list them") }
                    if n.kind == .restricted {
                        Text(model.diskAccess ? "macOS keeps this folder private, so it cannot be sized." : "Needs Full Disk Access to be sized.")
                            .font(.system(size: 11)).foregroundStyle(Theme.warningText)
                    }
                } else {
                    Text("\(box.merged.count) smaller items").font(.system(size: 13, weight: .semibold))
                    line("Size", formatBytes(box.merged.reduce(0) { $0 + $1.totalBytes }))
                    hint("Click to list them")
                }
            }
            .foregroundStyle(Theme.text)
            .padding(12)
            .frame(width: w, alignment: .leading)
            .card()
            .shadow(color: .black.opacity(0.22), radius: 12, y: 6)
            .offset(x: x, y: y)
            .allowsHitTesting(false)
        }
    }

    func line(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(Theme.text2)
            Spacer(minLength: 12)
            Text(v).fontWeight(.medium).monospacedDigit().lineLimit(1)
        }
        .font(.system(size: 11))
    }

    func hint(_ s: String) -> some View { Text(s).font(.system(size: 11)).foregroundStyle(Theme.accentText) }
}

/// Right-click menu shared by the treemap and the sidebar list.
struct NodeMenu: View {
    let model: AppModel
    let node: NodeInfo
    let rule: Rule?

    var body: some View {
        if node.kind != .systemOther, node.kind != .otherFiles {
            if node.kind == .file { Button("Preview") { model.quickLook(node) } }
            if let rule { Button("Clean \(rule.name)…") { model.requestClean([node]) } }
            Divider()
            if node.kind != .file { Button("Quick Look") { model.quickLook(node) } }
            Button("Reveal in Finder") { model.reveal(node) }
            Button("Copy Path") { model.copyPath(node) }
            Divider()
            Button("Move to Trash…") { model.trashCandidate = node }
        }
    }
}
