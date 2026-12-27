import AppKit
import DiskLensCore
import Observation
import SwiftUI

/// One box on screen. `node == nil` is the merged "N smaller items" box.
struct Box: Identifiable {
    var id: Int32 { node?.id.raw ?? -1 }
    var node: NodeInfo?
    var rect: CGRect
    var merged: [NodeInfo] = []
    var preview: [(rect: CGRect, category: Category)] = []
    /// Rect in the previous layout, so size changes animate.
    var from: CGRect?
    var category: Category
    var rule: Rule?
}

/// One delete or quit, for the animation over the window. `result` is set when it ends.
struct Job {
    let id = UUID()
    var tab: AppTab
    var title: String
    var items: [(name: String, size: String)] = []
    let started = Date()
    var result: (ok: Bool, text: String)?
}

/// Main-window sections; everything except Files replaces the treemap instead of opening a popup.
enum AppTab: String, CaseIterable, Identifiable {
    case overview, system, files, apps, developer, projects, mobile, clutter, quarantine, growth, activity
    var id: String { rawValue }
    var title: String { self == .activity ? "Memory & CPU" : self == .system ? "System Junk" : rawValue.capitalized }
    var icon: String {
        switch self {
        case .overview: "gauge.with.dots.needle.67percent"
        case .system: "sparkles"
        case .clutter: "tray.full"
        case .apps: "square.grid.3x3"
        case .files: "square.grid.2x2"
        case .developer: "hammer"
        case .projects: "folder.badge.gearshape"
        case .mobile: "iphone.gen3"
        case .quarantine: "arrow.uturn.backward.circle"
        case .growth: "chart.xyaxis.line"
        case .activity: "memorychip"
        }
    }
}

/// Row of the "smaller items" / "other files" sheet. `node` is set for folders and files that are in the tree.
struct SheetRow: Identifiable {
    var id: String { path }
    var name: String
    var path: String
    var size: String
    var node: NodeInfo?
}

struct DevIndex: Sendable {
    var version: UInt64
    var tools: [DeveloperGroup]
    var projects: [ProjectInfo]
}

/// Zoom animation: content drawn so `bounds` maps to `from`, easing to identity.
struct Zoom {
    var from: CGRect
    var start: Date
    static let duration = 0.25
}

@MainActor @Observable
final class AppModel {
    let index: LiveIndex
    var scanner: DiskScanner { index.scanner }
    let rules: RuleSet
    let cleaner: Cleaner
    /// Folder that `~` means: the real home, or a fixture.
    let home: String
    var store: TreeStore { scanner.store }

    private(set) var current: NodeID = .root
    private(set) var backStack: [NodeID] = []
    private(set) var children: [NodeInfo] = []
    private(set) var boxes: [Box] = []
    private(set) var crumbs: [NodeInfo] = []
    private(set) var scanning = true
    private(set) var scanStarted = Date()
    private(set) var firstBoxesAt: TimeInterval?
    private(set) var layoutAt = Date.distantPast
    private(set) var restrictedCount = 0
    /// True while boxes ease between two layouts.
    var resizing = false
    var canvasSize: CGSize = .zero { didSet { if canvasSize != oldValue { relayout() } } }
    var hovered: Box?
    var hoverPoint: CGPoint = .zero
    var zoom: Zoom?
    var smallerItems: [SheetRow]?
    /// Box chosen with the arrow keys or a click.
    var selected: NodeID?
    /// Quick Look: the shown file, and the folder's other files for the panel's arrow keys.
    var previewURL: URL?
    private(set) var previewURLs: [URL] = []
    var trashCandidate: NodeInfo?
    var gitDates: [NodeID: String] = [:]
    // Cleaning
    var cleanPlan: [CleanItem]?
    var cleanRunningTools: [String] = []
    var cleanMessage: String?
    /// Long-running action shown in the message bar ("Cleaning…").
    private(set) var busy: String?
    private(set) var cleanTask: Task<Void, Never>?
    private(set) var diskAccess = DiskAccess.isGranted()
    /// Settings was opened but access is still off: macOS applies the grant after a relaunch.
    private(set) var askedForAccess = false
    /// True when the last message reports a permission failure that Full Disk Access could fix.
    var cleanNeedsPermission: Bool {
        guard !diskAccess, let m = cleanMessage?.lowercased() else { return false }
        return m.contains("permission") || m.contains("not permitted")
    }
    var tab: AppTab = UserDefaults.standard.string(forKey: "scanRoot") == nil ? .overview : .files
    let appsState = AppsState()
    let clutter = ClutterState()
    let smart = SmartScan()
    var job: Job?
    var lastFreed: UInt64?
    private(set) var devIndex: DevIndex?
    private(set) var devLoading = false
    var quarantineItems: [QuarantineItem] = []
    /// Emulators, simulator runtimes and NDKs. The Mobile tab only shows when there are some.
    var mobileItems: [MobileItem]?

    func loadMobile() async {
        let (store, rules) = (self.store, self.rules)
        mobileItems = await Task.detached(priority: .utility) {
            MobilePack(projectPaths: Projects.collect(store: store, rules: rules).map(\.path)).items()
        }.value
    }

    private var seenVersion: UInt64 = .max
    private var order: [NodeID: Int] = [:]
    private var timer: Timer?
    private var started = false

    /// Launch arguments for tests and screenshots: `-rulesHome` points `~` in rules at a fixture,
    /// `-quarantineRoot` moves the quarantine, `-dryRun YES` only logs tool commands.
    init(rootPath: String) {
        let d = UserDefaults.standard
        home = d.string(forKey: "rulesHome") ?? NSHomeDirectory()
        rules = (try? RuleSet(home: home)) ?? .default
        let qRoot = d.string(forKey: "quarantineRoot").map { URL(fileURLWithPath: $0) } ?? Quarantine.defaultRoot
        let days = d.integer(forKey: "retentionDays")
        cleaner = Cleaner(rules: rules, quarantine: Quarantine(root: qRoot, retentionDays: days > 0 ? days : 7),
                          runner: CommandRunner(dryRun: d.bool(forKey: "dryRun") || ProcessInfo.processInfo.environment["DISKLENS_DRY_RUN"] == "1"))
        // Fixture scans keep their index next to the fixtures instead of in Application Support.
        let indexURL: URL? = d.string(forKey: "indexDir").map { URL(fileURLWithPath: $0).appendingPathComponent("index.bin") }
            ?? (rootPath.contains("/disklens-fixtures/")
                ? Fixtures.base.appendingPathComponent(".indexes/\(LiveIndex.defaultSnapshotURL(for: rootPath).lastPathComponent)") : nil)
        index = LiveIndex(rootPath: rootPath, options: rootPath == "/" ? .startupVolume : ScanOptions(), hook: rules.listingHook(),
                          snapshotURL: indexURL, ignore: [qRoot.path])
    }

    /// "Index from 2 h ago · catching up…", "Up to date", "Scanning…", "Scan complete".
    var statusText: String {
        if refreshing { return "Refreshing…" }
        if let meta = index.loaded {
            let age = meta.savedAt.formatted(.relative(presentation: .named))
            return caughtUp ? "Up to date · saved \(age)" : "Index from \(age) · catching up…"
        }
        if refreshing { return "Refreshing…" }
        return scanning ? "Scanning…" : "Scan complete"
    }
    private(set) var caughtUp = false
    private var lastSave = Date()

    /// `openPath` (launch argument `-openPath`) drills into that folder once it has been listed.
    func start(openPath: String? = nil) {
        // A reopened window appears again; the scan is already running.
        guard !started else { return }
        started = true
        let index = self.index
        scanStarted = Date()
        if index.loaded != nil { scanning = false }
        let quarantine = cleaner.quarantine
        Task.detached(priority: .utility) {
            // Items past the retention window are deleted for real (only inside the quarantine folder).
            quarantine.purge()
        }
        Task.detached(priority: .userInitiated) {
            // ponytail: no continuous FSEvents live-watch (it's what kept the whole-disk tree churning
            // in memory). Refresh instead happens on user actions (navigate/clean) or the manual button.
            await index.start(watch: false)
            // Growth timeline sample for the startup volume (at most hourly).
            if index.store.rootPath == "/" { History.record(store: index.store) }
            await MainActor.run {
                self.scanning = false
                self.caughtUp = true
                self.timer?.invalidate()
                self.timer = nil
                self.resync()
                let (rules, store) = (self.rules, self.store)
                Task.detached(priority: .utility) {
                    rules.retag(store)
                    await MainActor.run { self.refreshDevIndex() }
                }
                Task { await self.loadMobile() }
                if let p = openPath, let id = self.store.find(path: p) { self.jump(to: id) }
                self.refresh(force: true)
                // Screenshot helper: `-hoverName <child name>` shows that box's tooltip.
                if let c = UserDefaults.standard.string(forKey: "cleanName"), let n = self.children.first(where: { $0.name == c }) {
                    self.requestClean([n])
                }
                for t in AppTab.allCases where t != .files && UserDefaults.standard.bool(forKey: "show" + t.rawValue.capitalized) {
                    self.tab = t
                    if t == .quarantine { self.reloadQuarantine() }
                }
                if let h = UserDefaults.standard.string(forKey: "hoverName"), let b = self.boxes.first(where: { $0.node?.name == h }) {
                    self.hovered = b
                    self.hoverPoint = CGPoint(x: b.rect.midX, y: b.rect.midY)
                    if let n = b.node { self.loadGitDate(n) }
                }
            }
        }
        // ponytail: 10 Hz poll of the store version instead of change notifications from workers.
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated {
                self.refresh()
                if !self.caughtUp, self.index.caughtUp { self.caughtUp = true }
                // Keep the saved index fresh while live (cheap: a few hundred ms for a million nodes).
                if !self.scanning, Date().timeIntervalSince(self.lastSave) > 300 {
                    self.lastSave = Date()
                    let index = self.index
                    Task.detached(priority: .background) { try? index.save() }
                }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            try? index.save()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.checkDiskAccess(); self.resync() }
        }
    }

    // MARK: - Full Disk Access

    func openDiskAccessSettings() {
        askedForAccess = true
        NSWorkspace.shared.open(FullDiskAccessBanner.settingsURL)
    }

    /// Runs when the app comes back to the front, e.g. from System Settings.
    private func checkDiskAccess() {
        let granted = DiskAccess.isGranted()
        guard granted != diskAccess else { return }
        if granted, cleanNeedsPermission { cleanMessage = nil }
        diskAccess = granted
        guard granted, !scanning else { return }
        let index = self.index
        Task {
            await Task.detached { await index.retryRestricted() }.value
            self.refresh(force: true)
            self.refreshDevIndex()
        }
    }

    func relaunch() {
        try? index.save()
        let c = NSWorkspace.OpenConfiguration()
        c.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { app, _ in
            guard app != nil else { return }
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    // MARK: - Staying in step with the disk

    private var lastResync = Date.distantPast

    /// Picks up changes made outside the app: relists the open folder and the folders that hold cleanable items.
    /// Single listings, not subtrees, so it is cheap; the Refresh button does the deep version.
    private func resync() {
        guard !scanning, !refreshing, busy == nil, Date().timeIntervalSince(lastResync) > 5 else { return refreshDevIndex() }
        lastResync = Date()
        let (store, scanner, current) = (self.store, self.scanner, self.current)
        Task {
            await Task.detached(priority: .userInitiated) {
                await scanner.rescan(Array(Set([current] + store.ruleTaggedNodes().compactMap { store.parent(of: $0.id) })))
            }.value
            self.treeChanged()
        }
    }

    /// After any change to the tree: redraw, rebuild the cleanable lists and save, so removed items stay removed after a relaunch.
    func treeChanged() {
        while store.path(of: current).isEmpty, let p = backStack.popLast() { current = p } // the open folder was deleted
        if store.path(of: current).isEmpty { current = .root }
        refresh(force: true)
        refreshDevIndex()
        let index = self.index
        Task.detached(priority: .background) { try? index.save() }
    }

    // MARK: - Navigation

    func activate(_ box: Box, rect: CGRect? = nil) {
        if let n = box.node {
            selected = n.id
            if n.isDirectory { open(n.id, from: rect ?? box.rect) } else if n.kind == .otherFiles { listOtherFiles() } else { quickLook(n) }
        } else {
            smallerItems = box.merged.map { SheetRow(name: $0.name, path: path($0), size: sizeLabel($0), node: $0) }
        }
    }

    func open(_ id: NodeID, from rect: CGRect? = nil) {
        guard id != current else { return }
        let n = store.node(id)
        guard n.isDirectory else { return }
        backStack.append(current)
        navigate(to: id, zoomFrom: rect)
    }

    func back() {
        guard let prev = backStack.popLast() else { return }
        navigate(to: prev, zoomFrom: nil, previous: current)
    }

    func up() {
        guard let p = store.parent(of: current) else { return }
        backStack.append(current)
        navigate(to: p, zoomFrom: nil, previous: current)
    }

    func jump(to id: NodeID) {
        guard id != current else { return }
        backStack.append(current)
        navigate(to: id, zoomFrom: nil, previous: current)
    }

    private func navigate(to id: NodeID, zoomFrom: CGRect?, previous: NodeID? = nil) {
        current = id
        order = [:]
        hovered = nil
        selected = nil
        let scanner = self.scanner
        let relist = !scanning && !refreshing
        Task {
            await scanner.setFocus(id)
            guard relist else { return }
            await scanner.rescan([id])
            if self.store.path(of: id).isEmpty { self.treeChanged() } else if self.current == id { self.refresh() }
        }
        refresh(force: true)
        let bounds = CGRect(origin: .zero, size: canvasSize)
        if let r = zoomFrom {
            zoom = Zoom(from: r, start: Date())
        } else if let prev = previous, let child = boxes.first(where: { b in b.node.map { store.isDescendant(prev, of: $0.id) } ?? false }),
                  child.rect.width > 0, child.rect.height > 0 {
            // Zooming out: start with the previous folder filling the screen.
            let sx = bounds.width / child.rect.width, sy = bounds.height / child.rect.height
            zoom = Zoom(from: CGRect(x: -child.rect.minX * sx, y: -child.rect.minY * sy,
                                     width: bounds.width * sx, height: bounds.height * sy), start: Date())
        }
    }

    var refreshing = false

    /// Developer tab data. Built off the main thread and cached against `store.version`; cleaning patches it in
    /// place, so reopening the tab is instant and only a real tree change (rescan) triggers a rebuild.
    func refreshDevIndex() {
        let store = self.store, rules = self.rules
        guard !devLoading, devIndex?.version != store.version else { return }
        devLoading = true
        Task.detached(priority: .userInitiated) {
            let v = store.version
            let artifactID = rules.artifactRule.id
            let tagged = store.ruleTaggedNodes().filter { $0.ruleID != artifactID }
            let tools = Dictionary(grouping: tagged, by: \.ruleID).compactMap { id, nodes in
                rules.rule(id: id).map { DeveloperGroup(rule: $0, nodes: nodes.sorted { $0.totalBytes > $1.totalBytes }) }
            }.sorted { $0.total > $1.total }
            let projects = Projects.collect(store: store, rules: rules)
            await MainActor.run {
                // A result from before the latest change would bring deleted items back for a moment.
                if v == store.version || self.devIndex == nil { self.devIndex = DevIndex(version: v, tools: tools, projects: projects) }
                self.devLoading = false
                if v != store.version { self.refreshDevIndex() }
            }
        }
    }

    /// Deletion half of the index: drop cleaned nodes without rescanning the tree.
    private func dropFromDevIndex(_ ids: Set<NodeID>) {
        guard var d = devIndex, !ids.isEmpty else { return }
        d.tools = d.tools.compactMap { g in
            var g = g; g.nodes.removeAll { ids.contains($0.id) }
            return g.nodes.isEmpty ? nil : g
        }
        d.projects = d.projects.compactMap { p in
            var p = p; p.artifacts.removeAll { ids.contains($0.id) }
            return p.artifacts.isEmpty ? nil : p
        }
        devIndex = d
    }

    /// Manual refresh button: relist every folder in scope in place (sizes stay on screen, only real differences
    /// apply). Files tab: the folder you are looking at and everything below it. Other tabs: every cleanable
    /// item and the folder holding it, so deletions and new caches show up. No FSEvents watching, so this is the
    /// only way outside changes get picked up.
    func manualRefresh() {
        if tab == .apps {
            appsState.load(self, force: true)
            if let a = appsState.selected { appsState.select(a, model: self) }
            return
        }
        if tab == .clutter { return clutter.load(self, force: true) }
        guard !refreshing else { return }
        refreshing = true
        let (scanner, index) = (self.scanner, self.index)
        let roots: [NodeID]
        if tab == .files {
            roots = [current]
        } else {
            let tagged = store.ruleTaggedNodes().map(\.id)
            roots = tagged + tagged.compactMap { store.parent(of: $0) }
        }
        let ownsTimer = timer == nil
        if ownsTimer { timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in MainActor.assumeIsolated { self.refresh() } } }
        Task.detached(priority: .userInitiated) {
            await scanner.relist(roots)
            scanner.updateSystemOther()
            try? index.save()
            await MainActor.run {
                if ownsTimer { self.timer?.invalidate(); self.timer = nil }
                self.refreshing = false
                self.treeChanged()
                if self.tab == .quarantine { self.reloadQuarantine() }
            }
        }
    }

    // MARK: - Data

    func refresh(force: Bool = false) {
        let v = store.version
        guard force || v != seenVersion else { return }
        seenVersion = v
        var kids = store.children(of: current)
        let currentInfo = store.node(current)
        // Keep box order stable while sizes are still growing so boxes don't jump around: items only
        // swap when one grows past the other by a size bucket (~41%), otherwise the previous order wins.
        if currentInfo.state != .complete, !order.isEmpty {
            func bucket(_ n: NodeInfo) -> Int { n.totalBytes == 0 ? -1 : Int(log2(Double(n.totalBytes)) * 2) }
            kids.sort { a, b in
                let (ba, bb) = (bucket(a), bucket(b))
                if ba != bb { return ba > bb }
                switch (order[a.id], order[b.id]) {
                case let (x?, y?): return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.totalBytes > b.totalBytes
                }
            }
        }
        order = Dictionary(uniqueKeysWithValues: kids.enumerated().map { ($1.id, $0) })
        children = kids
        crumbs = store.ancestry(of: current).map { store.node($0) }
        if firstBoxesAt == nil, !kids.isEmpty {
            firstBoxesAt = Date().timeIntervalSince(scanStarted)
            NSLog("DiskLens first boxes after %.3f s (%d boxes, %.3f s since process start, from snapshot: %@)",
                  firstBoxesAt!, kids.count, Date().timeIntervalSince(processStart), index.loaded == nil ? "no" : "yes")
        }
        restrictedCount = store.restrictedCount
        relayout(animated: true)
    }

    func relayout(animated: Bool = false) {
        let bounds = CGRect(origin: .zero, size: canvasSize)
        let old = animated && zoom == nil ? Dictionary(boxes.map { ($0.id, $0.rect) }, uniquingKeysWith: { a, _ in a }) : [:]
        let kids = children.filter { $0.totalBytes > 0 }
        let rects = Squarify.layout(sizes: kids.map { Double($0.totalBytes) }, in: bounds)
        boxes = rects.map { r in
            guard let i = r.index else {
                return Box(node: nil, rect: r.rect, merged: r.merged.map { kids[$0] }, category: .file)
            }
            let n = kids[i]
            let rule = n.ruleID == 0 ? nil : rules.rule(id: n.ruleID)
            var box = Box(node: n, rect: r.rect, category: Category.of(n, ruleEcosystem: rule?.ecosystem), rule: rule)
            // Faint second level: the folder's biggest children, once known.
            if n.isDirectory, r.rect.width > 80, r.rect.height > 90 {
                // Below the two-line label.
                let inside = CGRect(x: r.rect.minX + 5, y: r.rect.minY + 40, width: r.rect.width - 10, height: r.rect.height - 45)
                let sub = store.children(of: n.id).prefix(12).filter { $0.totalBytes > 0 }
                box.preview = Squarify.layout(sizes: sub.map { Double($0.totalBytes) }, in: inside, minSide: 8)
                    .compactMap { p in p.index.map { (p.rect, Category.of(sub[$0])) } }
            }
            return box
        }
        for i in boxes.indices { if let r = old[boxes[i].id], r != boxes[i].rect { boxes[i].from = r; resizing = true } }
        layoutAt = Date()
        if let h = hovered { hovered = boxes.first { $0.id == h.id } }
    }

    var sheetOpen: Bool {
        cleanPlan != nil || smallerItems != nil || trashCandidate != nil
    }

    func box(at p: CGPoint) -> Box? { boxes.first { $0.rect.contains(p) } }

    func path(_ n: NodeInfo) -> String { store.path(of: n.id) }

    // MARK: - Hover extras

    func loadGitDate(_ n: NodeInfo) {
        guard n.isDirectory, gitDates[n.id] == nil else { return }
        let path = store.path(of: n.id)
        guard FileManager.default.fileExists(atPath: path + "/.git") else { return }
        gitDates[n.id] = "…"
        Task.detached {
            let date = Shell.output("/usr/bin/git", ["-C", path, "log", "-1", "--format=%cr"])?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            await MainActor.run { self.gitDates[n.id] = date ?? "" }
        }
    }

    // MARK: - Context actions

    func reveal(_ n: NodeInfo) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path(n))]) }

    /// Opens the file in Quick Look. Arrow keys in the panel step through the other files of the open folder.
    func quickLook(_ n: NodeInfo) {
        let p = path(n)
        guard !p.isEmpty, FileManager.default.fileExists(atPath: p) else {
            cleanMessage = "“\(n.name)” is no longer on disk."
            store.remove(n.id)
            return treeChanged()
        }
        let url = URL(fileURLWithPath: p)
        let siblings = children.filter { $0.kind == .file }.map { URL(fileURLWithPath: path($0)) }
        previewURLs = siblings.contains(url) ? siblings : [url]
        previewURL = url
    }

    /// Space bar: preview what is under the pointer, else the selected box.
    func quickLookFocused() {
        let n = hovered?.node ?? children.first { $0.id == selected }
        if let n, n.kind != .systemOther, n.kind != .otherFiles, n.kind != .restricted { quickLook(n) }
    }

    func moveSelection(_ step: Int) {
        guard !boxes.isEmpty else { return }
        let i = boxes.firstIndex { $0.node?.id == selected && selected != nil }
        selected = boxes[((i ?? (step > 0 ? -1 : 0)) + step + boxes.count) % boxes.count].node?.id ?? boxes[0].node?.id
    }

    func openSelected() {
        if let b = boxes.first(where: { $0.node != nil && $0.node?.id == selected }) { activate(b) }
    }

    /// Files too small for their own box are only counted in the tree, so read their names from disk.
    private func listOtherFiles() {
        let dir = store.path(of: current)
        let shown = Set(children.filter { $0.kind == .file }.map(\.name))
        Task {
            smallerItems = await Task.detached(priority: .userInitiated) { () -> [SheetRow] in
                guard case .success(let entries) = DirectoryReader.read(dir) else { return [] }
                // ponytail: biggest 1,000 only; page the list if someone needs the rest.
                return entries.filter { !$0.isDir && !shown.contains($0.name) }.sorted { $0.allocatedBytes > $1.allocatedBytes }.prefix(1000)
                    .map { SheetRow(name: $0.name, path: dir + "/" + $0.name, size: formatBytes($0.allocatedBytes)) }
            }.value
        }
    }

    func copyPath(_ n: NodeInfo) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path(n), forType: .string)
    }

    // MARK: - Cleaning

    func requestClean(_ nodes: [NodeInfo]) {
        var plan: [CleanItem] = []
        var gone = Set<NodeID>()
        var skipped: [String] = []
        for n in nodes {
            let p = store.path(of: n.id)
            if p.isEmpty || !FileManager.default.fileExists(atPath: p) { gone.insert(n.id); continue }
            if let item = (try? cleaner.plan([(p, n.totalBytes)]))?.first { plan.append(item) } else { skipped.append(n.name) }
        }
        // Items that vanished outside the app (or were already cleaned): drop them from the tree and Developer index.
        for id in gone { store.remove(id) }
        if !gone.isEmpty { dropFromDevIndex(gone); treeChanged() }
        var notes: [String] = []
        if !gone.isEmpty { notes.append("\(gone.count) already gone") }
        if !skipped.isEmpty { notes.append("skipped \(skipped.count) not cleanable (\(skipped.prefix(3).joined(separator: ", "))\(skipped.count > 3 ? "…" : ""))") }
        guard !plan.isEmpty else {
            cleanMessage = notes.isEmpty ? "Nothing to clean." : "Nothing to clean: " + notes.joined(separator: ", ") + "."
            return
        }
        cleanRunningTools = RunningTools.running(Array(Set(plan.flatMap { $0.rule.runningTools ?? [] })).sorted())
        cleanMessage = notes.isEmpty ? nil : notes.joined(separator: ", ").prefix(1).uppercased() + notes.joined(separator: ", ").dropFirst() + "."
        cleanPlan = plan
    }

    /// Developer tool groups, or the system's own junk (caches, logs, temp files, Trash).
    func junk(system: Bool) -> [DeveloperGroup] { (devIndex?.tools ?? []).filter { ($0.rule.ecosystem == "system") == system } }

    /// What "Clean Safe Items" offers, from the index. Cheap enough to read while drawing.
    var safeNodes: [NodeInfo] { (devIndex?.tools ?? []).filter { $0.rule.safety == .safe }.flatMap(\.nodes) }

    /// Opens the confirm sheet for the safe items. The rule is matched again from disk first:
    /// the tree's `ruleID` is not trusted.
    func requestCleanSafe() {
        requestClean(safeNodes.filter { rules.match(store.path(of: $0.id))?.rule.safety == .safe })
    }

    /// Runs the plan off the main thread, then brings the tree in line with what is really on disk.
    func performClean() {
        guard let plan = cleanPlan, busy == nil else { return }
        cleanPlan = nil
        cleanMessage = nil
        lastFreed = nil
        job = Job(tab: [.system, .projects, .files, .mobile].contains(tab) ? tab : .developer, title: tab == .projects ? "Cleaning builds…" : "Cleaning junk…",
                  items: plan.map { (($0.path as NSString).lastPathComponent, formatBytes($0.bytes)) })
        busy = "Cleaning \(plan.count == 1 ? (plan[0].path as NSString).lastPathComponent : "\(plan.count) items")…"
        cleanTask = Task {
            let (cleaner, store, scanner) = (self.cleaner, self.store, self.scanner)
            let (results, freed) = await Task.detached(priority: .userInitiated) { () -> ([CleanResult], UInt64) in
                let results = cleaner.execute(plan)
                guard !cleaner.runner.dryRun else { return (results, plan.reduce(0) { $0 + $1.bytes }) }
                var freed: UInt64 = 0
                for r in results {
                    guard let id = store.find(path: r.item.path) else { continue }
                    let before = store.node(id).totalBytes
                    if r.removed { store.remove(id); freed += before; continue }
                    // Tool commands and failed deletes can leave part of the folder: measure what is left.
                    await scanner.relist([id])
                    let after = store.path(of: id).isEmpty ? 0 : store.node(id).totalBytes
                    freed += before > after ? before - after : 0
                }
                return (results, freed)
            }.value
            let failed = results.compactMap { r in r.error.map { "\((r.item.path as NSString).lastPathComponent): \($0.message)" } }
            busy = nil
            lastFreed = freed
            // Fixture and dry runs stay out of the real history.
            if !cleaner.runner.dryRun, store.rootPath == "/" { CleanLog.add(results, freed: freed) }
            cleanMessage = "Cleaned \(formatBytes(freed))." + (failed.isEmpty ? "" : " Failed: " + failed.joined(separator: "; "))
            if cleaner.runner.dryRun { cleanMessage? += " (dry run, nothing deleted)" }
            job?.result = (failed.isEmpty, cleanMessage ?? "")
            treeChanged()
        }
    }

    /// Runs one tool command off the main thread and shows it in the message bar.
    @discardableResult
    func runTool(_ cmd: [String], in dir: String? = nil) async -> Bool {
        guard busy == nil else { return false }
        busy = "Running \(cmd.joined(separator: " "))…"
        job = Job(tab: tab, title: tab == .mobile ? "Removing…" : "Running task…", items: [(cmd.joined(separator: " "), "")])
        let runner = cleaner.runner
        let r = await Task.detached(priority: .userInitiated) { runner.run(cmd, in: dir) }.value
        busy = nil
        let line = cmd.joined(separator: " ") + (dir.map { " in " + ($0 as NSString).lastPathComponent } ?? "")
        cleanMessage = r.ok ? "Ran \(line)" + (runner.dryRun ? " (dry run)" : "") : "Failed: \(line). \(r.output.suffix(160))"
        job?.result = (r.ok, cleanMessage ?? "")
        return r.ok && !runner.dryRun
    }

    /// Quits an app or process from the Memory & CPU tab and reports whether it really went.
    func quit(_ g: ProcessGroup, force: Bool) {
        guard busy == nil else { return }
        guard !cleaner.runner.dryRun else { cleanMessage = "Dry run: “\(g.name)” was not quit."; return }
        cleanMessage = nil
        busy = "Quitting \(g.name)…"
        job = Job(tab: .activity, title: "Freeing memory…", items: [(g.name, "")])
        Task {
            // Normal quit goes to the app itself, so it can ask about unsaved work and close its own helpers.
            let apps = force ? [] : Processes.alive(g.quittable).compactMap { NSRunningApplication(processIdentifier: $0.pid) }.filter { $0.bundleURL?.path == g.path }
            if apps.isEmpty { Processes.stop(g.quittable, force: force) } else { apps.forEach { $0.terminate() } }
            var left = g.quittable
            for _ in 0..<20 where !left.isEmpty {
                try? await Task.sleep(for: .milliseconds(250))
                left = Processes.alive(left)
            }
            busy = nil
            cleanMessage = left.isEmpty ? "Quit \(g.name)."
                : "“\(g.name)” is still running. It may be asking about unsaved work\(force ? "." : "; use Force Quit if it is stuck.")"
            job?.result = (left.isEmpty, cleanMessage ?? "")
        }
    }

    func quitTool(_ name: String) {
        if let cmd = RunningTools.stopCommands[name] {
            Task { await runTool(cmd) }
        } else {
            let ids = ["Xcode": "com.apple.dt.Xcode", "Simulator": "com.apple.iphonesimulator", "Docker": "com.docker.docker"]
            if let id = ids[name] { NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() } }
        }
        cleanRunningTools.removeAll { $0 == name }
    }

    /// Removes one emulator, image or runtime with its own tool. True when it is gone.
    func removeMobile(_ item: MobileItem) async -> Bool {
        guard await runTool(item.command) else { return false }
        if let p = item.path, let id = store.find(path: p) {
            let scanner = self.scanner
            await Task.detached { await scanner.relist([id]) }.value
        }
        treeChanged()
        return true
    }

    func reloadQuarantine() { quarantineItems = cleaner.quarantine.items() }

    func restore(_ item: QuarantineItem) {
        do {
            try cleaner.quarantine.restore(item)
            cleanMessage = "Restored \((item.originalPath as NSString).lastPathComponent)."
            // Rescan the parent so the box comes back.
            let parent = (item.originalPath as NSString).deletingLastPathComponent
            if let id = store.find(path: parent) {
                let scanner = self.scanner
                Task.detached { await scanner.rescan([id]); await MainActor.run { self.refresh(force: true) } }
            }
        } catch {
            cleanMessage = "Restore failed: \(error)"
        }
        reloadQuarantine()
    }

    /// Pro: reinstall a cleaned project's dependencies from its lockfile.
    func reinstall(project: String) {
        guard let cmd = Projects.restoreCommand(project) else { return }
        Task { await runTool(cmd, in: project) }
    }

    func emptyQuarantine() {
        guard busy == nil else { return }
        busy = "Emptying quarantine…"
        job = Job(tab: .quarantine, title: "Emptying quarantine…")
        let q = cleaner.quarantine
        Task {
            await Task.detached(priority: .userInitiated) { _ = q.purge(everything: true) }.value
            busy = nil
            reloadQuarantine()
            job?.result = quarantineItems.isEmpty ? (true, "Quarantine emptied.") : (false, "\(quarantineItems.count) items could not be deleted.")
        }
    }

    /// Moves files picked on the Clutter tab to the Trash. `Clutter.trash` checks each one again first.
    func trashClutter(_ picked: Set<String>, from groups: [ClutterGroup], bytes: UInt64) async {
        guard busy == nil, !picked.isEmpty else { return }
        guard !cleaner.runner.dryRun else { cleanMessage = "Dry run: \(picked.count) items were not moved."; return }
        cleanMessage = nil
        busy = "Moving \(picked.count) items to the Trash…"
        job = Job(tab: .clutter, title: "Decluttering…", items: picked.sorted().map { (($0 as NSString).lastPathComponent, "") })
        let home = self.home
        let out = await Task.detached(priority: .userInitiated) { Clutter.trash(picked, from: groups, home: home) }.value
        for p in out.removed { if let id = store.find(path: p) { store.remove(id) } }
        busy = nil
        cleanMessage = out.failed.isEmpty
            ? "Moved \(out.removed.count) items to the Trash. Empty it to free up to \(formatBytes(bytes))."
            : "Moved \(out.removed.count) items to the Trash. Failed: \(out.failed.count) (changed, protected or no permission)."
        job?.result = (out.failed.isEmpty, cleanMessage ?? "")
        treeChanged()
    }

    func moveToTrash(_ n: NodeInfo) {
        let url = URL(fileURLWithPath: path(n))
        job = Job(tab: .files, title: "Moving to Trash…", items: [(n.name, sizeLabel(n))])
        defer { job?.result = (cleanMessage?.hasPrefix("Moved") == true, cleanMessage ?? "") }
        cleanMessage = nil
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            store.remove(n.id)
            dropFromDevIndex([n.id])
            treeChanged()
            cleanMessage = "Moved “\(n.name)” to the Trash."
        } catch {
            cleanMessage = "Could not move “\(n.name)” to the Trash: \(error.localizedDescription)"
        }
    }
}

enum Shell {
    /// Runs a tool and returns stdout, or nil on failure. Read-only uses only.
    static func output(_ tool: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}

/// Process start time (for launch-to-first-boxes measurements).
let processStart: Date = {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.size
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    sysctl(&mib, 4, &info, &size, nil, 0)
    let t = info.kp_proc.p_starttime
    return Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1e6)
}()
