import DiskLensCore
import QuickLook
import SwiftUI

struct BreadcrumbBar: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(model.crumbs.enumerated()), id: \.element.id) { i, c in
                if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.text2) }
                Button(c.name) { model.jump(to: c.id) }
                    .buttonStyle(.plain)
                    .fontWeight(i == model.crumbs.count - 1 ? .semibold : .regular)
                    .foregroundStyle(i == model.crumbs.count - 1 ? Theme.text : Theme.text2)
                    .accessibilityIdentifier("crumb-\(c.name)")
            }
            Spacer()
            if let n = model.crumbs.last {
                Text(sizeLabel(n)).fontWeight(.semibold).monospacedDigit()
                    .accessibilityIdentifier("current-size")
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

/// Tabs, plus (on Files) the same children as the treemap, sorted by size, for keyboard and accessibility users.
struct SidebarList: View {
    @Bindable var model: AppModel

    private static let groups: [(String, [AppTab])] = [
        ("", [.overview]),
        ("Clean", [.system, .developer, .projects, .mobile]),
        ("Review", [.files, .clutter, .apps]),
        ("This Mac", [.activity, .growth, .quarantine]),
    ]

    var body: some View {
        List {
            ForEach(Self.groups, id: \.0) { title, tabs in
                Section(title) { ForEach(tabs.filter { $0 != .mobile || model.tab == .mobile || model.mobileItems?.isEmpty == false }) { tabRow($0) } }
            }
            if model.tab == .files {
                Section("Folders") {
                    ForEach(model.children.filter { $0.totalBytes > 0 || $0.kind == .restricted }) { row($0) }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Backdrop())
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: model.tab)
        .onAppear { model.reloadQuarantine() }
    }

    func tabRow(_ t: AppTab) -> some View {
        let on = model.tab == t
        let bytes = model.sectionBytes(t)
        return Button { model.tab = t; if t == .quarantine { model.reloadQuarantine() } } label: {
            HStack(spacing: 10) {
                IconTile(tab: t)
                Text(t.title).fontWeight(on ? .semibold : .medium).foregroundStyle(Theme.text)
                Spacer()
                if t == .quarantine, !model.quarantineItems.isEmpty { CountPill(count: model.quarantineItems.count) }
                if bytes > 0 { Text(formatBytes(bytes)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.text2) }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(highlight(on ? Theme.accentTint : .clear))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("tab-\(t.rawValue)")
    }

    func highlight(_ c: Color) -> some View { RoundedRectangle(cornerRadius: 6).fill(c).padding(.horizontal, 10) }

    func row(_ n: NodeInfo) -> some View {
        let rule = n.ruleID == 0 ? nil : model.rules.rule(id: n.ruleID)
        return Button { model.activate(Box(node: n, rect: .zero, category: .file)) } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3).fill(Category.of(n, ruleEcosystem: rule?.ecosystem).color).frame(width: 10, height: 10)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.preview))
                Text(n.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                if n.kind == .file { Image(systemName: "eye").font(.system(size: 10)).foregroundStyle(Theme.text2).accessibilityLabel("Preview") }
                Text(sizeLabel(n)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.text2)
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.text)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { NodeMenu(model: model, node: n, rule: rule) }
        .help(n.kind == .file ? "Preview \(n.name)" : n.name)
        .listRowBackground(highlight(model.hovered?.node?.id == n.id || model.selected == n.id ? Theme.hover : .clear))
        .accessibilityIdentifier("row-\(n.name)")
    }
}

/// Items without a box of their own: small folders and files, or the files folded into "N other files".
struct SmallerItemsSheet: View {
    let model: AppModel
    let items: [SheetRow]
    @State private var preview: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(items.count) smaller items").font(.system(size: 15, weight: .bold)).padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            if items.isEmpty {
                EmptyState(icon: "doc", title: "No files left here")
            } else {
                List(items) { r in
                    let isFolder = r.node?.isDirectory == true
                    Button {
                        if isFolder, let n = r.node { model.smallerItems = nil; model.open(n.id) } else { preview = URL(fileURLWithPath: r.path) }
                    } label: {
                        HStack {
                            Image(systemName: isFolder ? "folder" : "eye").frame(width: 18).foregroundStyle(Theme.text2)
                            Text(r.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(r.size).monospacedDigit().foregroundStyle(Theme.text2)
                        }
                        .font(.system(size: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isFolder ? "Open folder" : "Preview")
                }
                .scrollContentBackground(.hidden)
            }
            Divider()
            HStack { Spacer(); Button("Done") { model.smallerItems = nil }.buttonStyle(.themed(.primary)).keyboardShortcut(.cancelAction) }
                .padding(.horizontal, 20).padding(.vertical, 12).background(Theme.raised)
        }
        .foregroundStyle(Theme.text)
        .background(Theme.surface)
        .frame(width: 460, height: 420)
        .quickLookPreview($preview, in: items.filter { $0.node?.isDirectory != true }.map { URL(fileURLWithPath: $0.path) })
    }
}

struct LegendBar: View {
    static let shown: [Category] = [.node, .apple, .android, .rust, .otherDev, .media, .apps, .system, .folder]

    var body: some View {
        // Full labels when they fit, colour dots with tooltips otherwise.
        ViewThatFits(in: .horizontal) {
            row(labels: true)
            row(labels: false)
        }
        .font(.caption)
        .foregroundStyle(Theme.text2)
    }

    func row(labels: Bool) -> some View {
        HStack(spacing: labels ? 12 : 6) {
            ForEach(Self.shown, id: \.self) { c in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3).fill(c.color).frame(width: 9, height: 9)
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.preview))
                    if labels { Text(c.label).fixedSize() }
                }
                .help(c.label)
            }
        }
    }
}
