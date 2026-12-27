import DiskLensCore
import SwiftUI

/// "Scan Everything": developer junk, then clutter, then apps, one stage after another.
/// Kept on the model so it goes on while other tabs are open.
@MainActor @Observable
final class SmartScan {
    static let stages: [(tab: AppTab, title: String, detail: String)] = [
        (.developer, "Looking for junk…", "Build caches, simulators, package stores"),
        (.clutter, "Sorting your clutter…", "Leftovers of removed apps and old installers"),
        (.apps, "Measuring your apps…", "Installed apps and what they take"),
    ]
    private(set) var stage: Int?
    private var task: Task<Void, Never>?

    func start(_ model: AppModel) {
        guard stage == nil else { return }
        stage = 0
        task = Task {
            await run(0) {
                await Self.wait { model.scanning }
                model.refreshDevIndex()
                await Self.wait { model.devIndex == nil || model.devLoading }
            }
            await run(1) {
                model.clutter.load(model, force: true, kind: .leftovers)
                model.clutter.load(model, force: true, kind: .installers)
                await Self.wait { !model.clutter.loading.isDisjoint(with: [.leftovers, .installers]) }
            }
            await run(2) {
                model.appsState.apps = nil
                model.appsState.load(model)
                await Self.wait { model.appsState.apps == nil }
            }
            if !Task.isCancelled { stage = nil }
        }
    }

    /// Leaves the stage; work already handed to the background finishes on its own.
    func stop() {
        task?.cancel()
        stage = nil
    }

    private func run(_ i: Int, _ work: () async -> Void) async {
        guard !Task.isCancelled else { return }
        stage = i
        let start = Date()
        await work()
        // Long enough to read the card even when the answer is cached.
        let left = 1.2 - Date().timeIntervalSince(start)
        if left > 0, !Task.isCancelled { try? await Task.sleep(for: .seconds(left)) }
    }

    private static func wait(while busy: () -> Bool) async {
        while busy(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
    }
}

extension AppModel {
    /// Size shown next to a section; 0 until it has been measured.
    func sectionBytes(_ tab: AppTab) -> UInt64 {
        switch tab {
        case .developer: junk(system: false).reduce(0) { $0 + $1.total }
        case .system: junk(system: true).reduce(0) { $0 + $1.total }
        case .projects: (devIndex?.projects ?? []).reduce(0) { $0 + $1.reclaimable }
        case .clutter: [ClutterKind.leftovers, .installers].flatMap { clutter.groups[$0] ?? [] }.flatMap(\.files).reduce(0) { $0 + $1.bytes }
        case .apps: (appsState.apps ?? []).reduce(0) { $0 + $1.bytes }
        default: 0
        }
    }
}

/// First screen: how full the disk is, what takes the space, and the way to each section.
struct OverviewView: View {
    @Bindable var model: AppModel
    @State private var volume: (total: UInt64, free: UInt64) = (0, 0)

    private var smart: SmartScan { model.smart }
    /// Where the rest of the disk goes, biggest first. Junk already counted above is left out.
    @State private var folders: [(name: String, icon: String, id: NodeID, bytes: UInt64)] = []

    private func measureFolders() {
        let store = model.store, home = model.home
        let tagged = store.ruleTaggedNodes()
        let known = [home + "/Documents": ("Documents", "doc.fill"), home + "/Desktop": ("Desktop", "menubar.dock.rectangle"),
                     home + "/Downloads": ("Downloads", "arrow.down.circle.fill"), home + "/Pictures": ("Pictures", "photo.fill"),
                     home + "/Movies": ("Movies", "film.fill"), home + "/Music": ("Music", "music.note"),
                     home + "/Library": ("App data and settings", "gearshape.2.fill"), "/Library": ("Shared Library", "books.vertical.fill"),
                     "/System": ("macOS", "apple.logo"), "/private": ("macOS temporary and system files", "clock.arrow.circlepath")]
        // Every folder of the home and of the disk, so nothing big stays unnamed. Apps have their own row once measured.
        func subfolders(_ path: String) -> [String] {
            guard let id = store.find(path: path) else { return [] }
            return store.children(of: id).filter(\.isDirectory).map { (path == "/" ? "" : path) + "/" + $0.name }
        }
        let skip = Set([home, "/Users"] + (model.appsState.apps == nil ? [] : ["/Applications"]))
        let places = (subfolders(home) + subfolders("/") + subfolders("/Users")).filter { !skip.contains($0) }
        folders = places.compactMap { path -> (name: String, icon: String, id: NodeID, bytes: UInt64)? in
            guard let id = store.find(path: path), store.node(id).totalBytes >= 100_000_000 else { return nil }
            let (name, icon) = known[path] ?? ((path as NSString).abbreviatingWithTildeInPath, "folder.fill")
            // Tagged folders can nest; count only the outermost.
            var counted: [NodeID] = []
            var junk: UInt64 = 0
            for n in tagged.sorted(by: { $0.totalBytes > $1.totalBytes })
            where store.isDescendant(n.id, of: id) && !counted.contains(where: { store.isDescendant(n.id, of: $0) }) {
                counted.append(n.id)
                junk += n.totalBytes
            }
            let total = store.node(id).totalBytes
            return total >= junk + 100_000_000 ? (name, icon, id, total - junk) : nil
        }
        .sorted { $0.bytes > $1.bytes }
    }
    private var used: UInt64 { volume.total - min(volume.free, volume.total) }

    private static let rows: [(tab: AppTab, title: String, detail: String, review: Bool)] = [
        (.system, "System junk", "App caches, logs, temp files, Trash", false),
        (.developer, "Developer junk", "Xcode, simulators, caches, Docker", false),
        (.projects, "Project builds", "node_modules, Pods, build folders", false),
        (.clutter, "Clutter", "Leftovers, copies, old installers", true),
        (.apps, "Installed apps", "Remove an app and its files", true),
        (.files, "Disk map", "See every folder as a box", false),
        (.activity, "Memory & CPU", "What is slowing this Mac down", false),
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            if let stage = smart.stage {
                scanStage(stage)
            } else {
                dashboard
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: smart.stage)
        .accessibilityIdentifier("overview")
        .onAppear { measure(); measureFolders(); model.refreshDevIndex() }
        .onChange(of: model.store.version) { measure() }
        // Heavier than `measure`, so only when the index is rebuilt.
        .onChange(of: model.devIndex?.version) { measureFolders() }
    }

    private func measure() {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        if let v { volume = (UInt64(v.volumeTotalCapacity ?? 0), UInt64(max(0, v.volumeAvailableCapacity ?? 0))) }
    }

    private var header: some View {
        let safe = model.safeNodes
        return ScreenHeader(title: "Overview", subtitle: model.statusText) {
            Button { smart.start(model) } label: { Label("Scan Everything", systemImage: "arrow.clockwise") }
                .buttonStyle(.themed)
                .disabled(smart.stage != nil || model.busy != nil)
            Button { model.requestCleanSafe() } label: { Label("Clean Safe Items", systemImage: "trash") }
                .buttonStyle(.themed(.primary))
                .disabled(safe.isEmpty || smart.stage != nil || model.busy != nil)
                .help("Review and delete \(formatBytes(safe.reduce(0) { $0 + $1.totalBytes })) of safe items")
        }
        .padding(.horizontal, 20).padding(.top, 16)
    }

    // MARK: Dashboard

    private var dashboard: some View {
        let sized = Self.rows.filter { model.sectionBytes($0.tab) > 0 }
        let other = used - min(used, sized.reduce(0) { $0 + model.sectionBytes($1.tab) })
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let freed = model.lastFreed {
                    Label("Well done! \(formatBytes(freed)) freed.", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.successText)
                        .entrance(0)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("\(formatBytes(used)) used").font(.system(size: 30, weight: .bold)).contentTransition(.numericText())
                    Text("of \(formatBytes(volume.total))").foregroundStyle(Theme.text2)
                    Spacer()
                    Text("\(formatBytes(volume.free)) free").foregroundStyle(Theme.text2)
                }
                .monospacedDigit()
                .accessibilityElement(children: .combine)
                usageBar(sized.map { ($0.tab, model.sectionBytes($0.tab)) }, other: other)
                VStack(spacing: 0) {
                    ForEach(Array(Self.rows.enumerated()), id: \.element.tab) { i, r in
                        if i > 0 { Divider().padding(.leading, 58) }
                        OverviewRow(tab: r.tab, title: r.title, detail: r.detail, review: r.review,
                                    bytes: model.sectionBytes(r.tab), total: volume.total) { model.tab = r.tab }
                            .entrance(i + 1)
                    }
                }
                .card(radius: 14)
                everythingElse(other)
                    .entrance(Self.rows.count + 1)
            }
            .padding(20)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
    }

    private func everythingElse(_ other: UInt64) -> some View {
        let rest = other - min(other, folders.reduce(0) { $0 + $1.bytes })
        return VStack(spacing: 0) {
            HStack {
                Text("Everything else").fontWeight(.semibold)
                Spacer()
                Text(formatBytes(other)).fontWeight(.semibold).monospacedDigit()
            }
            .padding(14)
            ForEach(folders, id: \.id) { f in
                Divider().padding(.leading, 58)
                Button { model.tab = .files; model.jump(to: f.id) } label: {
                    elseRow(f.name, f.icon, f.bytes, chevron: true)
                }
                .buttonStyle(.plain)
                .help("Show in the disk map")
            }
            if rest > 0 {
                Divider().padding(.leading, 58)
                elseRow(folders.isEmpty ? "macOS, your files and what DiskLens does not sort" : "Small folders, snapshots and unreadable space", "ellipsis", rest, chevron: false)
            }
            Text("Copies that share space on disk (app clones in temporary files) are counted each time, so folders can read bigger than what deleting them frees.")
                .font(.system(size: 10)).foregroundStyle(Theme.text2).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.bottom, 10)
        }
        .card(radius: 14)
    }

    private func elseRow(_ name: String, _ icon: String, _ bytes: UInt64, chevron: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).frame(width: 30, height: 30).background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
            Text(name)
            Spacer()
            Text(formatBytes(bytes)).monospacedDigit()
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.text2).opacity(chevron ? 1 : 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func usageBar(_ parts: [(AppTab, UInt64)], other: UInt64) -> some View {
        GeometryReader { geo in
            let total = Double(max(volume.total, 1))
            HStack(spacing: 2) {
                ForEach(parts, id: \.0) { tab, bytes in
                    Rectangle().fill(tab.gradient).frame(width: max(3, geo.size.width * Double(bytes) / total))
                }
                Rectangle().fill(Theme.text2.opacity(0.6)).frame(width: geo.size.width * Double(other) / total)
                Spacer(minLength: 0)
            }
            .animation(.easeOut(duration: 0.7), value: parts.map(\.1))
        }
        .frame(height: 12)
        .background(Theme.raised)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    // MARK: Running stages

    private func scanStage(_ active: Int) -> some View {
        VStack(spacing: 12) {
            GeometryReader { geo in
                let gap: CGFloat = 12
                let wide = (geo.size.width - gap * 2) * 0.56
                let narrow = (geo.size.width - gap * 2 - wide) / 2
                HStack(spacing: gap) {
                    ForEach(Array(SmartScan.stages.enumerated()), id: \.element.tab) { i, s in
                        VStack(spacing: 16) {
                            if i == active {
                                Text(s.title).font(.system(size: 20, weight: .semibold))
                                Spacer()
                                Orb(tab: s.tab, size: 130)
                                Spacer()
                                Text(s.detail).font(.system(size: 12)).foregroundStyle(Theme.text2)
                            } else {
                                Text(s.tab.title).font(.system(size: 13, weight: .semibold))
                                Spacer()
                                Orb(tab: s.tab, size: 64, active: false).opacity(i < active ? 1 : 0.4)
                                Spacer()
                                Text(i < active ? formatBytes(model.sectionBytes(s.tab)) : "waiting…")
                                    .font(.system(size: 15, weight: .bold)).monospacedDigit()
                            }
                        }
                        .multilineTextAlignment(.center)
                        .padding(18)
                        .frame(width: max(0, i == active ? wide : narrow), height: geo.size.height)
                        .background(LinearGradient(colors: [.clear, s.tab.tint[0].opacity(i == active ? 0.4 : 0.1)], startPoint: .top, endPoint: .bottom),
                                    in: RoundedRectangle(cornerRadius: 16))
                        .card(radius: 16)
                    }
                }
            }
            RingButton(title: "Stop", progress: Double(active + 1) / Double(SmartScan.stages.count)) { smart.stop() }
        }
        .padding(20)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}

private struct OverviewRow: View {
    let tab: AppTab
    let title: String
    let detail: String
    let review: Bool
    let bytes: UInt64
    let total: UInt64
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                IconTile(tab: tab, size: 30).scaleEffect(hovering ? 1.12 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(title).fontWeight(.semibold)
                        if review {
                            Text("Review first").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.warningText)
                                .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.warningTint, in: Capsule())
                        }
                    }
                    Text(detail).font(.system(size: 11)).foregroundStyle(Theme.text2).lineLimit(1)
                }
                Spacer()
                if bytes > 0 {
                    Text(String(format: "%.1f%%", Double(bytes) / Double(max(total, 1)) * 100)).font(.system(size: 11)).foregroundStyle(Theme.text2)
                    Text(formatBytes(bytes)).fontWeight(.semibold).frame(minWidth: 76, alignment: .trailing)
                }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.text2)
                    .offset(x: hovering ? 3 : 0)
            }
            .monospacedDigit()
            .padding(14)
            .background(hovering ? Theme.hover.opacity(0.6) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovering)
        .accessibilityIdentifier("open-\(tab.rawValue)")
    }
}

/// The cleaning animation every delete and quit shares: junk spirals into the section's badge,
/// then a tick (or a warning) once the work is really over. Purely a view of `model.job`.
struct JobOverlay: View {
    @Bindable var model: AppModel
    /// The result, held back until the animation has had time to be seen.
    @State private var result: (ok: Bool, text: String)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let job = model.job {
                stage(job)
                    .allowsHitTesting(result == nil)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: model.job?.id)
        .onChange(of: model.job?.id) { result = nil }
        .task(id: "\(model.job?.id.uuidString ?? "")\(model.job?.result != nil)") {
            guard let job = model.job, let done = job.result else { return }
            try? await Task.sleep(for: .seconds(max(0, 1.2 - Date().timeIntervalSince(job.started))))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { result = done }
            try? await Task.sleep(for: .seconds(done.ok ? 1.4 : 2.5))
            if !Task.isCancelled, model.job?.id == job.id { model.job = nil }
        }
    }

    private func stage(_ job: Job) -> some View {
        VStack(spacing: 18) {
            Text(result.map { $0.ok ? "Well done!" : "Not everything went" } ?? job.title)
                .font(.system(size: 22, weight: .semibold)).lineLimit(1)
            ZStack {
                if result == nil, !reduceMotion { JunkVortex(colors: job.tab.tint) }
                if let result {
                    Image(systemName: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 110))
                        .foregroundStyle(result.ok ? Theme.successText : Theme.warningText)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                } else {
                    Orb(tab: job.tab, size: 120)
                }
            }
            .frame(width: 300, height: 240)
            if let result {
                Text(result.text).font(.system(size: 13)).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                    .lineLimit(3).frame(maxWidth: 440)
            } else if !job.items.isEmpty {
                VStack(spacing: 8) {
                    ForEach(Array(job.items.prefix(5).enumerated()), id: \.offset) { i, item in
                        HStack {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(item.size).monospacedDigit().foregroundStyle(Theme.text2)
                            ProgressView().controlSize(.mini)
                        }
                        .entrance(i)
                    }
                    if job.items.count > 5 { Text("and \(job.items.count - 5) more").foregroundStyle(Theme.text2) }
                }
                .font(.system(size: 12))
                .frame(maxWidth: 420)
                .padding(16)
                .card(radius: 14)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Backdrop().opacity(0.96) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("job-overlay")
    }
}

/// Bits of junk circling inward and vanishing.
private struct JunkVortex: View {
    let colors: [Color]

    var body: some View {
        TimelineView(.animation) { context in
            Canvas { ctx, size in
                let t = context.date.timeIntervalSinceReferenceDate
                for i in 0..<28 {
                    // 0 at the rim, 1 swallowed; each bit starts at its own point in the cycle.
                    let p = (t * 0.55 + Double(i) * 0.137).truncatingRemainder(dividingBy: 1)
                    let angle = Double(i) * 2.4 + p * 4
                    let radius = (1 - p * p) * min(size.width, size.height) * 0.62
                    let side = 9 * (1 - p) + 3
                    var bit = ctx
                    bit.translateBy(x: size.width / 2 + cos(angle) * radius, y: size.height / 2 + sin(angle) * radius * 0.8)
                    bit.rotate(by: .radians(angle * 2))
                    bit.opacity = min(1, p * 5)
                    bit.fill(Path(roundedRect: CGRect(x: -side / 2, y: -side / 2, width: side, height: side), cornerRadius: 2.5),
                             with: .color(colors[i % colors.count]))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
