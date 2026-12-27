import DiskLensCore
import SwiftUI

/// Confirm sheet: what will be cleaned, how, and that it cannot be undone.
struct CleanSheet: View {
    @Bindable var model: AppModel
    let plan: [CleanItem]

    var total: UInt64 { plan.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Clean \(plan.count == 1 ? "“\((plan[0].path as NSString).lastPathComponent)”" : "\(plan.count) items")?")
                    .font(.system(size: 15, weight: .bold)).lineLimit(1).truncationMode(.middle)
                    .accessibilityIdentifier("clean-title")
                Spacer()
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            ForEach(model.cleanRunningTools, id: \.self) { tool in
                HStack {
                    WarningLabel(text: "\(tool) is running and may recreate or lock these files.")
                    Spacer()
                    Button("Quit \(tool)") { model.quitTool(tool) }.buttonStyle(.themed(.normal, small: true))
                }
                .padding(10)
                .background(Theme.warningTint, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.warningBorder))
                .padding([.horizontal, .top], 20)
            }
            ScrollView {
                LazyVStack(spacing: 8) { ForEach(plan) { row($0) } }.padding(.horizontal, 20).padding(.vertical, 12)
            }
            if model.cleaner.runner.dryRun {
                Text("Dry run: nothing is deleted and no commands run.").font(.caption).foregroundStyle(Theme.text2).padding(.horizontal, 20).padding(.bottom, 8)
            }
            Divider()
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Total to remove").font(.system(size: 11)).foregroundStyle(Theme.text2)
                    Text(formatBytes(total)).font(.system(size: 15, weight: .bold)).monospacedDigit().accessibilityIdentifier("clean-total")
                }
                Spacer()
                Button("Cancel") { model.cleanPlan = nil }.buttonStyle(.themed)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("clean-cancel")
                // No Return shortcut: a permanent delete needs a deliberate click.
                Button("Clean \(formatBytes(total))") { model.performClean() }.buttonStyle(.themed(.danger))
                    .accessibilityIdentifier("clean-confirm")
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(Theme.raised)
        }
        .foregroundStyle(Theme.text)
        .background(Theme.surface)
        // As tall as its rows need, then it scrolls.
        .frame(width: 560, height: min(440, 150 + CGFloat(plan.count) * 96 + CGFloat(model.cleanRunningTools.count) * 64))
    }

    func row(_ item: CleanItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text((item.path as NSString).lastPathComponent).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                SafetyBadge(safety: item.rule.safety)
                Spacer()
                Text(formatBytes(item.bytes)).fontWeight(.bold).monospacedDigit()
            }
            Text(item.path).font(.system(size: 11)).foregroundStyle(Theme.text2).lineLimit(1).truncationMode(.middle)
            Label(item.command.map { "Runs `\($0.joined(separator: " "))`. Cannot be restored." } ?? "Deleted permanently. Cannot be restored.",
                  systemImage: item.command == nil ? "exclamationmark.triangle" : "terminal")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dangerText)
            if let note = item.rule.note { Text(note).font(.system(size: 11)).foregroundStyle(Theme.text2) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(Theme.bg, radius: 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("clean-item-\((item.path as NSString).lastPathComponent)")
    }
}

struct SafetyBadge: View {
    let safety: Safety
    var body: some View {
        Text(safety.label.uppercased())
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(TreemapRenderer.badgeColor(safety), in: Capsule())
    }
}

/// Projects by reclaimable size with "last worked on"; default filter: untouched for 30+ days.
struct ProjectsView: View {
    @Bindable var model: AppModel
    @State private var lastWorked: [String: Date] = [:]
    @State private var staleOnly = true
    @State private var selection = Set<String>()

    /// Read from the shared index, so cleaned items leave this list at once.
    var projects: [ProjectInfo] { model.devIndex?.projects ?? [] }
    var shown: [ProjectInfo] {
        guard staleOnly else { return projects }
        let cutoff = Date().addingTimeInterval(-30 * 86_400)
        return projects.filter { p in lastWorked[p.path].map { $0 < cutoff } ?? false }
    }

    var body: some View {
        let shown = self.shown
        let picked = shown.filter { selection.contains($0.path) }
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(title: "Projects", subtitle: "\(shown.count) projects · \(formatBytes(shown.reduce(0) { $0 + $1.reclaimable })) reclaimable") {
                Toggle("Untouched for 30+ days", isOn: $staleOnly).toggleStyle(.checkbox)
                    .accessibilityIdentifier("stale-filter")
            }
            if model.devIndex == nil || (shown.isEmpty && projects.contains { lastWorked[$0.path] == nil }) {
                VStack(spacing: 12) { IconLoader(size: 56); Text("Checking your projects…").foregroundStyle(Theme.text2) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if shown.isEmpty {
                EmptyState(icon: "folder", title: "No reclaimable projects",
                           detail: staleOnly && !projects.isEmpty ? "Everything here was touched in the last 30 days." : "All detected projects are clean.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, p in card(p).entrance(min(i, 8)) }
                    }
                }
                HStack {
                    Text("Selected: \(formatBytes(picked.reduce(0) { $0 + $1.reclaimable }))").monospacedDigit().foregroundStyle(Theme.text2)
                    Spacer()
                    Button("Clean Selected…") { clean(picked.flatMap(\.artifacts)) }
                        .buttonStyle(.themed(.primary))
                        .disabled(picked.isEmpty)
                }
            }
        }
        .screen()
        .task(id: projects.map(\.path)) {
            let rules = model.rules
            for path in projects.map(\.path) where lastWorked[path] == nil && !Task.isCancelled {
                lastWorked[path] = await Task.detached { Projects.lastWorkedOn(path, rules: rules) }.value ?? .distantPast
            }
        }
        .onAppear { model.refreshDevIndex() }
    }

    private func clean(_ artifacts: [ProjectArtifact]) { model.requestClean(artifacts.map { model.store.node($0.id) }) }

    private func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }

    /// One project: where it is, and every folder that would be deleted, each removable on its own.
    private func card(_ p: ProjectInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Toggle("Select \(p.name)", isOn: Binding(get: { selection.contains(p.path) },
                                                        set: { if $0 { selection.insert(p.path) } else { selection.remove(p.path) } }))
                    .toggleStyle(.checkbox).labelsHidden()
                Image(nsImage: NSWorkspace.shared.icon(forFile: p.path)).resizable().frame(width: 36, height: 36).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    Button { reveal(p.path) } label: {
                        Text((p.path as NSString).abbreviatingWithTildeInPath).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.text2).help("Show in Finder")
                    if let d = lastWorked[p.path], d != .distantPast {
                        Text("Last worked on \(d.formatted(.relative(presentation: .named)))").font(.system(size: 11)).foregroundStyle(Theme.text2)
                    }
                }
                Spacer()
                Text(formatBytes(p.reclaimable)).font(.system(size: 15, weight: .bold)).monospacedDigit()
                Button("Delete All…") { clean(p.artifacts) }.buttonStyle(.themed(.normal, small: true))
            }
            Divider()
            Text("Will be deleted").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.text2)
            ForEach(p.artifacts.sorted { $0.bytes > $1.bytes }) { a in
                let folder = String(a.path.dropFirst(p.path.count + 1))
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill").foregroundStyle(AppTab.projects.tint[0]).accessibilityHidden(true)
                    Text(folder).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle).help(a.path)
                    if let rule = model.rules.rule(id: model.store.node(a.id).ruleID) { SafetyBadge(safety: rule.safety) }
                    Spacer()
                    Text(formatBytes(a.bytes)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.text2)
                    Button { reveal(a.path) } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.themed(.ghost, small: true)).help("Show in Finder").accessibilityLabel("Show \(folder) in Finder")
                    Button { clean([a]) } label: { Image(systemName: "trash") }
                        .buttonStyle(.themed(.ghost, small: true)).help("Delete just this one").accessibilityLabel("Delete \(folder)")
                }
            }
        }
        .padding(14)
        .card(radius: 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project-\(p.name)")
    }
}

/// Every known dev-tool cache (DerivedData, Gradle, npm, CocoaPods, Homebrew, Docker, …) on one
/// screen, grouped by tool, so a developer doesn't have to hunt each one down by hand.
struct DeveloperGroup: Identifiable, Sendable {
    var rule: Rule
    var nodes: [NodeInfo]
    var id: UInt16 { rule.id }
    var total: UInt64 { nodes.reduce(0) { $0 + $1.totalBytes } }
}

struct DeveloperView: View {
    @Bindable var model: AppModel
    /// The System Junk tab: the same list, for caches, logs, temp files and Trash.
    var system = false
    @State private var expanded = Set<String>()
    @AppStorage("boxesMode") private var boxesMode = true

    var boxItems: [BoxItem] {
        let projects = projectGroups.map { p in
            BoxItem(id: "p:" + p.path, title: p.name, subtitle: "\(p.artifacts.count) cleanable", bytes: p.reclaimable,
                    color: Category.folder.color, path: p.path,
                    clean: { model.requestClean(p.artifacts.map { model.store.node($0.id) }) })
        }
        let tools = toolGroups.map { g in
            BoxItem(id: "t:\(g.id)", title: g.rule.name, subtitle: "\(g.nodes.count) \(g.nodes.count == 1 ? "item" : "items")", bytes: g.total,
                    color: (Category(rawValue: g.rule.ecosystem) ?? .folder).color, path: g.nodes.first.map { model.path($0) },
                    clean: { model.requestClean(g.nodes) })
        }
        return projects + tools
    }

    var toolGroups: [DeveloperGroup] { model.junk(system: system) }
    var projectGroups: [ProjectInfo] { system ? [] : model.devIndex?.projects ?? [] }

    var grandTotal: UInt64 {
        toolGroups.reduce(0) { $0 + $1.total } + projectGroups.reduce(0) { $0 + $1.reclaimable }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let itemCount = toolGroups.reduce(0) { $0 + $1.nodes.count } + projectGroups.reduce(0) { $0 + $1.artifacts.count }
            ScreenHeader(title: system ? AppTab.system.title : "Developer",
                         subtitle: system ? "Caches, logs, temporary files and Trash · \(itemCount) items"
                             : "\(itemCount) items · \(projectGroups.count) projects · \(toolGroups.count) tools") {
                ViewModePicker()
                HeroNumber(value: formatBytes(grandTotal), label: "reclaimable")
                if system {
                    // Trash is Caution and stays out; it has its own row.
                    let junk = toolGroups.filter { $0.rule.safety != .caution }.flatMap(\.nodes)
                    Button("Clean All…") { model.requestClean(junk) }.buttonStyle(.themed(.primary))
                        .disabled(junk.isEmpty || model.busy != nil)
                }
            }
            if model.devIndex == nil {
                VStack(spacing: 12) {
                    IconLoader(size: 56)
                    Text("Tracing developer caches…").foregroundStyle(Theme.text2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("developer-loading")
            } else if toolGroups.isEmpty, projectGroups.isEmpty {
                EmptyState(icon: system ? "sparkles" : "hammer", title: system ? "No system junk found" : "No developer caches found",
                           detail: model.scanning ? "The scan is still running." : "Your build and package caches are clean.")
            } else if boxesMode {
                BoxesView(items: boxItems)
            } else {
                List {
                    if !projectGroups.isEmpty {
                        Section("Projects") {
                            treeRows(PathNode.build(projectGroups.map { ($0.path, $0, nil) }), scope: "proj")
                        }
                    }
                    Section(system ? "System" : "Tools & caches") {
                        ForEach(toolGroups) { g in toolRow(g) }
                    }
                }
                .listStyle(.inset)
                .themedList()
            }
        }
        .screen()
        .accessibilityIdentifier("developer-view")
        .task { model.refreshDevIndex() }
    }

    func open(_ id: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) },
                set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }

    func treeRows(_ ns: [PathNode], scope: String) -> AnyView {
        AnyView(ForEach(ns) { n in treeRow(n, scope: scope) })
    }

    func cleanables(_ n: PathNode) -> [NodeInfo] {
        (n.node.map { [$0] } ?? []) + (n.project?.artifacts.map { model.store.node($0.id) } ?? [])
            + n.children.flatMap(cleanables)
    }

    func treeRow(_ n: PathNode, scope: String) -> AnyView {
        if n.children.isEmpty {
            if let p = n.project { return AnyView(projectRow(p, title: n.name)) }
            if let node = n.node { return AnyView(row(node, title: n.name)) }
        }
        let all = cleanables(n)
        let total = all.reduce(0) { $0 + $1.totalBytes }
        let key = scope + ":" + n.path
        return AnyView(DisclosureGroup(isExpanded: open(key)) {
            if let p = n.project { projectArtifacts(p) }
            if let node = n.node { row(node, title: node.name) }
            treeRows(n.children, scope: scope)
        } label: {
            HStack {
                Image(systemName: n.project == nil ? "folder" : "folder.fill")
                    .foregroundStyle(n.project == nil ? Theme.text2 : Theme.accentText)
                Text(n.name).fontWeight(n.project == nil ? .regular : .semibold).lineLimit(1).truncationMode(.middle)
                Text("\(all.count) cleanable").font(.caption).foregroundStyle(Theme.text2)
                Spacer()
                Text(formatBytes(total)).monospacedDigit()
                Button("Clean All") { model.requestClean(all) }.buttonStyle(.themed(.normal, small: true))
            }
        })
    }

    func toolRow(_ g: DeveloperGroup) -> some View {
        DisclosureGroup(isExpanded: open("tool:\(g.id)")) {
            treeRows(PathNode.build(g.nodes.map { (model.path($0), nil, $0) }), scope: "tool:\(g.id)")
        } label: {
            HStack {
                Image(systemName: Self.icon(for: g.rule.ecosystem)).foregroundStyle(Theme.accentText)
                Text(g.rule.name).fontWeight(.semibold)
                SafetyBadge(safety: g.rule.safety)
                if let note = g.rule.note { Text(note).font(.caption).foregroundStyle(Theme.text2).lineLimit(1) }
                Spacer()
                Text("\(g.nodes.count) · \(formatBytes(g.total))").monospacedDigit()
                Button("Clean All") { model.requestClean(g.nodes) }.buttonStyle(.themed(.normal, small: true))
            }
        }
    }

    func projectArtifacts(_ p: ProjectInfo) -> some View {
        ForEach(p.artifacts) { a in
            HStack {
                Text(String(a.path.dropFirst(p.path.count + 1))).font(.callout)
                Spacer()
                Text(formatBytes(a.bytes)).monospacedDigit().foregroundStyle(Theme.text2)
                Button { model.requestClean([model.store.node(a.id)]) } label: { Image(systemName: "trash") }
                    .buttonStyle(.themed(.ghost, small: true))
                    .accessibilityLabel("Clean \((a.path as NSString).lastPathComponent)")
                    .help("Clean just this one")
            }
        }
    }

    func projectRow(_ p: ProjectInfo, title: String) -> some View {
        DisclosureGroup(isExpanded: open("projrow:" + p.path)) {
            projectArtifacts(p)
        } label: {
            HStack {
                Image(systemName: "folder.fill").foregroundStyle(Theme.accentText)
                Text(title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text("\(p.artifacts.count) cleanable").font(.caption).foregroundStyle(Theme.text2)
                Spacer()
                Text(formatBytes(p.reclaimable)).monospacedDigit()
                Button("Clean All") { model.requestClean(p.artifacts.map { model.store.node($0.id) }) }
                    .buttonStyle(.themed(.normal, small: true))
            }
        }
        .accessibilityIdentifier("developer-project-\(p.name)")
    }

    func row(_ n: NodeInfo, title: String) -> some View {
        HStack {
            Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(sizeLabel(n)).monospacedDigit().foregroundStyle(Theme.text2)
            Button { model.requestClean([n]) } label: { Image(systemName: "trash") }
                .buttonStyle(.themed(.ghost, small: true))
                .accessibilityLabel("Clean \(title)")
                .help("Clean just this one")
        }
    }

    static func icon(for ecosystem: String) -> String {
        switch ecosystem {
        case "apple": "hammer.fill"
        case "android": "shippingbox.fill"
        case "node": "cube.fill"
        case "otherDev": "wrench.and.screwdriver.fill"
        default: "folder.fill"
        }
    }
}

struct QuarantineView: View {
    @Bindable var model: AppModel
    @AppStorage("boxesMode") private var boxesMode = true
    @State private var confirmEmpty = false

    var body: some View {
        let items = model.quarantineItems
        let total = formatBytes(items.reduce(0) { $0 + $1.bytes })
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(title: "Quarantine", subtitle: items.isEmpty ? "Items held before permanent deletion"
                            : "\(items.count) items · \(total) · deleted for good after \(model.cleaner.quarantine.retentionDays) days") {
                if !items.isEmpty {
                    ViewModePicker()
                    Button("Empty Now…") { confirmEmpty = true }.buttonStyle(.themed(.danger)).disabled(model.busy != nil)
                }
            }
            if items.isEmpty {
                EmptyState(icon: AppTab.quarantine.icon, title: "Nothing in quarantine.")
            } else if boxesMode {
                BoxesView(items: items.map { i in
                    BoxItem(id: i.id.uuidString, title: (i.originalPath as NSString).lastPathComponent, subtitle: "", bytes: i.bytes,
                            color: Category.system.color, path: i.storedPath, clean: nil)
                })
            } else {
                List(items) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text((item.originalPath as NSString).lastPathComponent).fontWeight(.semibold)
                            Text("\(item.originalPath) · \(item.date.formatted(.relative(presentation: .named)))")
                                .font(.system(size: 11)).foregroundStyle(Theme.text2).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Text(formatBytes(item.bytes)).fontWeight(.semibold).monospacedDigit()
                        // One-button reinstall from the project's lockfile.
                        if item.ruleID == model.rules.artifactRule.id,
                           let project = model.rules.projectOwning(artifact: item.originalPath) ?? Optional((item.originalPath as NSString).deletingLastPathComponent),
                           let cmd = Projects.restoreCommand(project) {
                            Button(cmd.joined(separator: " ")) { model.reinstall(project: project) }.buttonStyle(.themed(.normal, small: true))
                                .help("Reinstall dependencies from the lockfile instead of restoring the old copy")
                                .disabled(model.busy != nil)
                        }
                        Button("Restore") { model.restore(item) }.buttonStyle(.themed(.normal, small: true))
                            .accessibilityIdentifier("restore-\((item.originalPath as NSString).lastPathComponent)")
                    }
                    .padding(.vertical, 4)
                }
                .themedList()
            }
        }
        .screen()
        .onAppear { model.reloadQuarantine() }
        .confirmationDialog("Empty quarantine now?", isPresented: $confirmEmpty) {
            Button("Delete \(items.count) items (\(total))", role: .destructive) { model.emptyQuarantine() }
        } message: {
            Text("They are deleted permanently. This cannot be undone.")
        }
    }
}

/// App-icon-shaped spinner: the ring with a rotating wedge.
struct IconLoader: View {
    var size: CGFloat = 44
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22)
                .fill(Theme.loader)
            Circle().stroke(.white.opacity(0.95), lineWidth: size * 0.075).frame(width: size * 0.6, height: size * 0.6)
            Wedge().fill(.white).frame(width: size * 0.6, height: size * 0.6)
                .rotationEffect(.degrees(spin ? 360 : 0))
        }
        .frame(width: size, height: size)
        .onAppear { if !reduceMotion { withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { spin = true } } }
    }
}

private struct Wedge: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY)
        p.move(to: c)
        p.addArc(center: c, radius: r.width / 2, startAngle: .degrees(-70), endAngle: .degrees(5), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// One tile in a `BoxesView`.
struct BoxItem: Identifiable {
    var id: String
    var title: String
    var subtitle: String
    var bytes: UInt64
    var color: Color
    var path: String?
    var clean: (() -> Void)?
}

/// Treemap-style boxes for any list of sized items (Projects, Developer, Mobile, Quarantine), same
/// squarified layout as the main map. Click opens the clean sheet, or reveals in Finder when there is nothing to clean.
struct BoxesView: View {
    let items: [BoxItem]
    @State private var hovered: String?

    var body: some View {
        GeometryReader { geo in
            let sorted = items.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
            let rects = Squarify.layout(sizes: sorted.map { Double($0.bytes) }, in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(rects.enumerated()), id: \.offset) { _, r in
                    let box = r.rect.insetBy(dx: 1.5, dy: 1.5)
                    if let i = r.index { tile(sorted[i], box) } else { merged(r, sorted, box) }
                }
            }
        }
        .overlay { if items.allSatisfy({ $0.bytes == 0 }) { Text("Nothing to show.").foregroundStyle(Theme.text2) } }
    }

    func tile(_ item: BoxItem, _ r: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6)
                .fill(item.color)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(hovered == item.id ? Theme.outlineHover : Theme.preview, lineWidth: hovered == item.id ? 2 : 1))
            if r.width > 46, r.height > 18 {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if r.height > 36 { Text("\(formatBytes(item.bytes))\(item.subtitle.isEmpty ? "" : " · " + item.subtitle)").font(.system(size: 11)).opacity(0.85).lineLimit(1) }
                }
                .foregroundStyle(Theme.boxLabel).padding(6)
            }
        }
        .frame(width: max(r.width, 0), height: max(r.height, 0))
        .offset(x: r.minX, y: r.minY)
        .contentShape(Rectangle())
        .onHover { if $0 { hovered = item.id } else if hovered == item.id { hovered = nil } }
        .onTapGesture { activate(item) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(formatBytes(item.bytes))")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { activate(item) }
        .contextMenu {
            if let c = item.clean { Button("Clean…", action: c) }
            if let p = item.path { Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) } }
        }
        .help("\(item.title) · \(formatBytes(item.bytes))\(item.path.map { "\n" + ($0 as NSString).abbreviatingWithTildeInPath } ?? "")")
    }

    func activate(_ item: BoxItem) {
        if let c = item.clean { c() } else if let p = item.path { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
    }

    func merged(_ r: TreemapRect, _ sorted: [BoxItem], _ box: CGRect) -> some View {
        let total = r.merged.reduce(UInt64(0)) { $0 + sorted[$1].bytes }
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(Theme.merged)
            if box.width > 46, box.height > 18 {
                Text("\(r.merged.count) smaller · \(formatBytes(total))").font(.system(size: 11)).foregroundStyle(Theme.boxLabel).padding(6).lineLimit(1)
            }
        }
        .frame(width: max(box.width, 0), height: max(box.height, 0))
        .offset(x: box.minX, y: box.minY)
    }
}

/// List | Boxes switch shared by every tab (remembered).
struct ViewModePicker: View {
    @AppStorage("boxesMode") private var boxes = true
    var body: some View {
        Picker("View", selection: $boxes) {
            Label("List", systemImage: "list.bullet").tag(false)
            Label("Boxes", systemImage: "square.grid.2x2").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 120)
        .help("Show as a list or as boxes")
    }
}
