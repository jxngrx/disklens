import DiskLensCore
import SwiftUI

/// State of the Apps tab: installed apps, the selected app's leftovers, and the uninstall run.
@MainActor @Observable
final class AppsState {
    var apps: [InstalledApp]?
    var selected: InstalledApp?
    var leftovers: [Leftover]?
    var picked = Set<String>()
    var search = ""
    var bySize = true
    var working = false
    var message: String?

    func load(_ model: AppModel, force: Bool = false) {
        guard force || apps == nil else { return }
        let store = model.store
        Task.detached(priority: .userInitiated) {
            // The scanned tree already knows bundle sizes; only measure on disk when it does not.
            let list = Apps.installed(size: { p in
                if let id = store.find(path: p) { let n = store.node(id); if n.state == .complete, n.totalBytes > 0 { return n.totalBytes } }
                return Apps.diskSize(p)
            })
            await MainActor.run {
                self.apps = list
                if let s = self.selected { self.selected = list.first { $0.id == s.id } }
            }
        }
    }

    func select(_ app: InstalledApp, model: AppModel) {
        selected = app
        leftovers = nil
        picked = []
        message = nil
        let store = model.store
        Task.detached(priority: .userInitiated) {
            // Wider search: any folder or file on the disk index named after the bundle ID.
            var extra: [String] = []
            if let b = app.bundleID?.lowercased(), b.contains("."), b.count >= 8 {
                extra = store.paths(nameMatching: { n in let l = n.lowercased(); return l == b || l.hasPrefix(b + ".") })
            }
            let left = Apps.leftovers(for: app, extra: extra)
            await MainActor.run {
                guard self.selected?.id == app.id else { return }
                self.leftovers = left
                self.picked = Set(left.map(\.path).filter { Protect.reason($0) == nil })
            }
        }
    }

    var pickedBytes: UInt64 { (selected?.bytes ?? 0) + (leftovers ?? []).filter { picked.contains($0.path) }.reduce(0) { $0 + $1.bytes } }

    func uninstall(_ model: AppModel) {
        guard let app = selected, let left = leftovers, !working else { return }
        working = true
        message = nil
        let paths = [app.path] + left.map(\.path).filter { picked.contains($0) }
        let sizes = Dictionary([(app.path, app.bytes)] + left.map { ($0.path, $0.bytes) }, uniquingKeysWith: { a, _ in a })
        if let b = app.bundleID { NSRunningApplication.runningApplications(withBundleIdentifier: b).forEach { $0.terminate() } }
        let store = model.store
        Task.detached(priority: .userInitiated) {
            try? await Task.sleep(nanoseconds: 800_000_000)
            let out = Uninstaller.remove(paths)
            await MainActor.run {
                for p in out.removed { if let id = store.find(path: p) { store.remove(id) } }
                self.working = false
                let freed = out.removed.reduce(UInt64(0)) { $0 + (sizes[$1] ?? 0) }
                self.leftovers?.removeAll { out.removed.contains($0.path) }
                self.picked.subtract(out.removed)
                if out.removed.contains(app.path) {
                    self.apps?.removeAll { $0.id == app.id }
                    self.selected = nil
                    self.leftovers = nil
                }
                self.message = out.failed.isEmpty
                    ? "Uninstalled \(app.name): \(out.removed.count) items, \(formatBytes(freed)) freed."
                    : "Removed \(out.removed.count) items. \(out.failed.count) could not be removed (permission or protected): "
                      + out.failed.prefix(2).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
                model.treeChanged()
            }
        }
    }
}

struct AppsView: View {
    @Bindable var model: AppModel
    @State private var confirm = false
    var state: AppsState { model.appsState }

    var body: some View {
        HSplitView {
            listPane.frame(minWidth: 360, idealWidth: 600)
            detailPane.frame(minWidth: 300, idealWidth: 440, maxHeight: .infinity).background(Theme.surface)
        }
        .task { state.load(model) }
        .accessibilityIdentifier("apps-view")
    }

    // MARK: Left: grid of apps

    var filtered: [InstalledApp] {
        let q = state.search.lowercased()
        let list = (state.apps ?? []).filter { q.isEmpty || $0.name.lowercased().contains(q) }
        return state.bySize ? list.sorted { $0.bytes > $1.bytes }
                            : list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var listPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScreenHeader(title: "Applications", subtitle: state.apps.map { "\($0.count) apps · \(formatBytes($0.reduce(0) { $0 + $1.bytes })) total" } ?? "Looking for apps…") {
                Picker("Sort", selection: Binding(get: { state.bySize }, set: { state.bySize = $0 })) {
                    Text("Size").tag(true)
                    Text("Name").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 110)
            }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.text2)
                TextField("Search applications…", text: Binding(get: { state.search }, set: { state.search = $0 })).textFieldStyle(.plain)
                if !state.search.isEmpty {
                    Button { state.search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(Theme.text2)
                        .accessibilityLabel("Clear search")
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.borderStrong))

            if state.apps == nil {
                VStack(spacing: 12) {
                    IconLoader(size: 56)
                    Text("Finding your apps…").foregroundStyle(Theme.text2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                EmptyState(icon: "square.grid.3x3", title: "No applications found")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        section("User", filtered.filter(\.isUser))
                        section("Applications", filtered.filter { !$0.isUser })
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .padding(16)
    }

    @ViewBuilder func section(_ title: String, _ apps: [InstalledApp]) -> some View {
        if !apps.isEmpty {
            let maxBytes = max(1, (state.apps ?? []).map(\.bytes).max() ?? 1)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text2)
                    CountPill(count: apps.count)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 10)], spacing: 10) {
                    ForEach(apps) { app in
                        AppTile(app: app, maxBytes: maxBytes, selected: state.selected?.id == app.id)
                            .onTapGesture { state.select(app, model: model) }
                            .accessibilityIdentifier("app-\(app.name)")
                    }
                }
            }
        }
    }

    // MARK: Right: disk card or selected app

    @ViewBuilder var detailPane: some View {
        if let app = state.selected {
            appDetail(app)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                DiskCard()
                if let m = state.message { Label(m, systemImage: "checkmark.circle").font(.callout).foregroundStyle(Theme.successText) }
                Spacer()
            }
            .padding(16)
            .frame(maxWidth: .infinity)
        }
    }

    func appDetail(_ app: InstalledApp) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.system(size: 16, weight: .bold)).lineLimit(2)
                    Text([app.version.map { "v\($0)" }, app.bundleID].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(Theme.text2)
                    Text((app.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(Theme.text2)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Text(formatBytes(app.bytes)).font(.system(size: 15, weight: .bold)).monospacedDigit()
                Button("Close") { state.selected = nil; state.message = nil }.buttonStyle(.themed(.ghost, small: true)).disabled(state.working)
            }
            Divider()
            if let left = state.leftovers {
                HStack {
                    Text("App and \(left.count) related \(left.count == 1 ? "item" : "items")").font(.headline)
                    Spacer()
                    if !left.isEmpty {
                        let allowed = Set(left.map(\.path).filter { Protect.reason($0) == nil })
                        Button(state.picked == allowed ? "Deselect all" : "Select all") {
                            state.picked = state.picked == allowed ? [] : allowed
                        }.buttonStyle(.themed(.ghost, small: true))
                    }
                }
                List {
                    HStack {
                        Image(systemName: "app.fill").foregroundStyle(Theme.accentText)
                        VStack(alignment: .leading) { Text("\(app.name).app").fontWeight(.medium); Text("The app itself").font(.caption).foregroundStyle(Theme.text2) }
                        Spacer()
                        Text(formatBytes(app.bytes)).monospacedDigit().foregroundStyle(Theme.text2)
                    }
                    ForEach(left) { l in
                        HStack {
                            Toggle("", isOn: Binding(get: { state.picked.contains(l.path) },
                                                     set: { if $0 { state.picked.insert(l.path) } else { state.picked.remove(l.path) } }))
                                .labelsHidden().disabled(Protect.reason(l.path) != nil)
                            VStack(alignment: .leading, spacing: 1) {
                                Text((l.path as NSString).lastPathComponent).fontWeight(.medium).lineLimit(1)
                                Text((l.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(Theme.text2)
                                    .lineLimit(1).truncationMode(.middle)
                                if let why = Protect.reason(l.path) {
                                    Label("Kept: \(why.lowercased())", systemImage: "lock.shield").font(.caption).foregroundStyle(Theme.warningText)
                                }
                            }
                            Spacer()
                            Text(formatBytes(l.bytes)).monospacedDigit().foregroundStyle(Theme.text2)
                        }
                    }
                }
                .listStyle(.inset)
                .themedList()
            } else {
                VStack(spacing: 12) {
                    IconLoader(size: 48)
                    Text("Searching everywhere for \(app.name) files…").foregroundStyle(Theme.text2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let m = state.message { Text(m).font(.callout).foregroundStyle(Theme.warningText) }
            HStack {
                Text("\(formatBytes(state.pickedBytes)) will be freed").fontWeight(.bold).monospacedDigit().foregroundStyle(Theme.accentText)
                Spacer()
                if state.working { ProgressView().controlSize(.small) }
                Button("Uninstall Completely…", role: .destructive) { confirm = true }
                    .buttonStyle(.themed(.danger))
                    .disabled(state.leftovers == nil || state.working)
                    .accessibilityIdentifier("uninstall")
            }
        }
        .padding(16)
        .confirmationDialog("Uninstall \(app.name)?", isPresented: $confirm) {
            Button("Uninstall and delete \(state.picked.count + 1) items (\(formatBytes(state.pickedBytes)))", role: .destructive) {
                state.uninstall(model)
            }
        } message: {
            Text("The app and the selected files are permanently deleted. Protected items will ask for your admin password.")
        }
    }
}

struct AppTile: View {
    let app: InstalledApp
    let maxBytes: UInt64
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 48, height: 48)
            Text(app.name).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.tail).padding(.top, 4)
            Text(formatBytes(app.bytes)).font(.system(size: 11)).foregroundStyle(Theme.text2).monospacedDigit()
            GeometryReader { g in
                Capsule().fill(Theme.raised)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Theme.bar).frame(width: max(4, g.size.width * CGFloat(Double(app.bytes) / Double(maxBytes))))
                    }
            }
            .frame(height: 4).padding(.top, 4)
        }
        .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(selected ? Theme.accentTint : hovering ? Theme.raised : Theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Theme.accentText : hovering ? Theme.borderStrong : Theme.border, lineWidth: 1.5))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { hovering = $0 }
        .help(app.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(app.name), \(formatBytes(app.bytes))")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Startup volume summary: how full it is, free and purgeable space.
struct DiskCard: View {
    @State private var info: (name: String, total: Int, avail: Int, important: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let i = info {
                let used = Double(i.total - i.avail) / Double(max(i.total, 1))
                HStack(spacing: 14) {
                    Image(systemName: "internaldrive").font(.system(size: 32, weight: .light)).foregroundStyle(Theme.accentText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.name).font(.system(size: 16, weight: .bold))
                        Text("\(Int(used * 100))% full · \(formatBytes(UInt64(i.total)))").font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.text2)
                    }
                }
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: 6).fill(Theme.raised)
                        .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 6).fill(Theme.bar).frame(width: g.size.width * used) }
                }
                .frame(height: 12)
                .accessibilityHidden(true)
                HStack(spacing: 12) {
                    stat("Available", i.avail)
                    stat("Purgeable", max(0, i.important - i.avail))
                }
            }
            Text("Select an app to see everything it leaves on your Mac.").font(.system(size: 12)).foregroundStyle(Theme.text2)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(Theme.bg)
        .onAppear {
            let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey,
                .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
            if let v { info = (v.volumeName ?? "Macintosh HD", v.volumeTotalCapacity ?? 0, v.volumeAvailableCapacity ?? 0,
                               Int(v.volumeAvailableCapacityForImportantUsage ?? 0)) }
        }
    }

    func stat(_ label: String, _ bytes: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11)).foregroundStyle(Theme.text2)
            Text(formatBytes(UInt64(bytes))).font(.system(size: 16, weight: .bold)).monospacedDigit()
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 8)
    }
}
