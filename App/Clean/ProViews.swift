import Charts
import DiskLensCore
import ServiceManagement
import SwiftUI
import UserNotifications

/// Mobile pack: AVDs, system images, NDKs, simulator runtimes, unavailable simulators.
struct MobilePackView: View {
    @Bindable var model: AppModel
    @State private var confirm: MobileItem?
    @AppStorage("boxesMode") private var boxesMode = true

    private var items: [MobileItem]? { model.mobileItems }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(title: "Mobile", subtitle: "Emulators, system images, NDKs and simulator runtimes. Items in use are protected.") {
                ViewModePicker()
                HeroNumber(value: formatBytes((items ?? []).reduce(0) { $0 + $1.bytes }), label: "total")
            }
            if let items, items.isEmpty {
                EmptyState(icon: AppTab.mobile.icon, title: "No mobile runtimes found", detail: "No simulators, Android emulators or NDKs detected.")
            } else if let items, boxesMode {
                BoxesView(items: items.map { i in
                    BoxItem(id: i.id, title: i.name, subtitle: i.inUse ? "in use" : "", bytes: i.bytes,
                            color: (i.kind == .simRuntime || i.kind == .unavailableSimulators ? Category.apple : .android).color,
                            path: i.path, clean: i.inUse ? nil : { confirm = i })
                })
            } else if let items {
                List {
                    ForEach([MobileItem.Kind.avd, .systemImage, .ndk, .simRuntime, .unavailableSimulators], id: \.self) { kind in
                        let group = items.filter { $0.kind == kind }
                        if !group.isEmpty {
                            Section(Self.title(kind)) {
                                ForEach(group) { i in row(i) }
                            }
                        }
                    }
                }
                .themedList()
            } else {
                VStack(spacing: 12) { IconLoader(size: 56); Text("Reading Android SDK and simulators…").foregroundStyle(Theme.text2) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .screen()
        .task { await model.loadMobile() }
        .alert("Run \(confirm?.command.joined(separator: " ") ?? "")?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("Run", role: .destructive) {
                if let c = confirm {
                    Task { if await model.removeMobile(c) { model.mobileItems?.removeAll { $0.id == c.id } } }
                }
            }
        } message: {
            Text("This uses the tool's own command. It cannot be undone.")
        }
    }

    static func title(_ k: MobileItem.Kind) -> String {
        switch k {
        case .avd: "Android emulators (AVDs)"
        case .systemImage: "Android system images"
        case .ndk: "Android NDKs"
        case .simRuntime: "Simulator runtimes"
        case .unavailableSimulators: "Unavailable simulators"
        }
    }

    func row(_ i: MobileItem) -> some View {
        HStack {
            VStack(alignment: .leading) {
                HStack { Text(i.name).fontWeight(.medium); SafetyBadge(safety: i.safety) }
                Text(i.inUse ? "In use by \(i.usedBy.joined(separator: ", "))"
                     : i.kind == .avd ? "Emulator disk and its data" : "No AVD, project or simulator uses it")
                    .font(.caption).foregroundStyle(i.inUse ? Theme.warningText : Theme.text2)
            }
            Spacer()
            Text(formatBytes(i.bytes)).fontWeight(.semibold).monospacedDigit()
            Button("Remove…") { confirm = i }.buttonStyle(.themed(.normal, small: true)).disabled(i.inUse || model.busy != nil)
        }
        .padding(.vertical, 4)
    }
}

/// Disk growth timeline from `history.jsonl`.
struct GrowthView: View {
    @Bindable var model: AppModel
    // `-historyFile` points at another file (screenshots, fixtures).
    let samples = History.load(from: UserDefaults.standard.string(forKey: "historyFile").map { URL(fileURLWithPath: $0) } ?? History.defaultURL)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(title: "Growth", subtitle: "Used and free space on this Mac over time") {}
            if samples.count < 2 {
                EmptyState(icon: AppTab.growth.icon, title: "Not enough history yet",
                           detail: "DiskLens records used space after each scan, at most hourly. The chart fills in over time.")
            } else {
                Chart(samples) { s in
                    LineMark(x: .value("Date", s.date), y: .value("Used GB", Double(s.usedBytes) / 1e9))
                        .foregroundStyle(by: .value("Series", "Used"))
                    LineMark(x: .value("Date", s.date), y: .value("Free GB", Double(s.freeBytes) / 1e9))
                        .foregroundStyle(by: .value("Series", "Free"))
                }
                .chartForegroundStyleScale(["Used": Theme.chartUsed, "Free": Theme.chartFree])
                .chartYAxisLabel("GB")
                .padding(16)
                .card()
            }
        }
        .screen()
    }
}

/// Menu bar free-space display with a low-disk alert.
@MainActor @Observable
final class DiskStatus {
    var freeBytes: UInt64 = 0
    var alerted = false
    @ObservationIgnored @AppStorage("lowDiskGB") var lowDiskGB = 10.0
    private var timer: Timer?

    init() {
        update()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in MainActor.assumeIsolated { self.update() } }
    }

    func update() {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        freeBytes = UInt64(max(0, v?.volumeAvailableCapacityForImportantUsage ?? 0))
        let low = Double(freeBytes) < lowDiskGB * 1e9
        if low && !alerted { notifyLowDisk() }
        alerted = low
    }

    func notifyLowDisk() {
        let center = UNUserNotificationCenter.current()
        let free = formatBytes(freeBytes)
        // async API: the callback form ran a @MainActor-inferred closure on the notification queue and trapped.
        Task {
            guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
            let c = UNMutableNotificationContent()
            c.title = "Disk almost full"
            c.body = "\(free) free. Open DiskLens to see what is cleanable."
            try? await center.add(UNNotificationRequest(identifier: "low-disk", content: c, trigger: nil))
        }
    }
}

struct BackgroundSettings: View {
    @State private var enabled = SMAppService.mainApp.status == .enabled
    @State private var error = ""

    var body: some View {
        Form {
            Toggle("Open at login to keep the index fresh (menu bar only)", isOn: $enabled)
                .onChange(of: enabled) { _, on in
                    do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister(); error = "" }
                    catch { self.error = error.localizedDescription }
                }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
    }
}

/// What past cleans removed, for the menu bar panel.
struct CleanRecord: Codable, Identifiable {
    struct Line: Codable { var name: String; var bytes: UInt64; var count: Int }
    var id: Date { date }
    var date: Date
    var freed: UInt64
    var lines: [Line]
}

enum CleanLog {
    static var records: [CleanRecord] {
        UserDefaults.standard.data(forKey: "cleanLog").flatMap { try? JSONDecoder().decode([CleanRecord].self, from: $0) } ?? []
    }
    static var total: UInt64 { UInt64(UserDefaults.standard.double(forKey: "freedTotal")) }

    static func add(_ results: [CleanResult], freed: UInt64) {
        guard freed > 0 else { return }
        let lines = Dictionary(grouping: results.filter { $0.error == nil }, by: { $0.item.rule.name })
            .map { CleanRecord.Line(name: $0.key, bytes: $0.value.reduce(0) { $0 + $1.item.bytes }, count: $0.value.count) }
            .sorted { $0.bytes > $1.bytes }
        // ponytail: last 30 cleans in UserDefaults; a file if more history is wanted.
        let all = Array(([CleanRecord(date: Date(), freed: freed, lines: lines)] + records).prefix(30))
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: "cleanLog")
        UserDefaults.standard.set(Double(total + freed), forKey: "freedTotal")
    }
}

/// Menu bar panel: Home, Deep Clean, History, Settings.
struct MenuPanel: View {
    let status: DiskStatus
    let model: AppModel
    @State private var page = Page.home
    @Environment(\.openWindow) private var openWindow

    enum Page: String, CaseIterable { case home = "Home", deep = "Deep Clean", history = "History", settings = "Settings" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                IconTile(tab: .overview)
                Text("DiskLens").font(.system(size: 14, weight: .bold))
            }
            Picker("Page", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            Group {
                switch page {
                case .home: home
                case .deep: deep
                case .history: history
                case .settings: settings
                }
            }
            .transition(.opacity.combined(with: .offset(x: 12)))
            .id(page)
        }
        .padding(14)
        .frame(width: 320)
        .foregroundStyle(Theme.text)
        .background(Backdrop())
        .animation(.easeOut(duration: 0.2), value: page)
        .onAppear { status.update(); model.refreshDevIndex() }
    }

    private func show(_ tab: AppTab? = nil) {
        if let tab { model.tab = tab }
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) { w.makeKeyAndOrderFront(nil) }
        else { openWindow(id: "main") }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.text2)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func line(_ name: String, _ detail: String, _ bytes: UInt64) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 12)).lineLimit(1)
                Text(detail).font(.system(size: 10)).foregroundStyle(Theme.text2)
            }
            Spacer()
            Text(formatBytes(bytes)).font(.system(size: 12, weight: .medium)).monospacedDigit()
        }
    }

    @ViewBuilder private var home: some View {
        let total = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey]))?.volumeTotalCapacity ?? 0
        section("Disk") {
            Text("\(formatBytes(status.freeBytes)) free of \(formatBytes(UInt64(total)))").font(.system(size: 12)).monospacedDigit()
            ProgressView(value: max(0, min(1, 1 - Double(status.freeBytes) / Double(max(total, 1)))))
                .tint(Theme.accent)
        }
        section("Freed so far") {
            Text(formatBytes(CleanLog.total)).font(.system(size: 28, weight: .bold)).monospacedDigit()
        }
        let safe = model.safeNodes
        HStack(spacing: 8) {
            // Opens the confirm sheet: nothing is deleted from the menu bar itself.
            Button { show(.overview); model.requestCleanSafe() } label: {
                Text(safe.isEmpty ? "Nothing Safe" : "Clean \(formatBytes(safe.reduce(0) { $0 + $1.totalBytes }))…").frame(maxWidth: .infinity)
            }
            .buttonStyle(.themed(.primary))
            .disabled(safe.isEmpty || model.busy != nil)
            Button { page = .deep } label: { Text("Deep Clean…").frame(maxWidth: .infinity) }.buttonStyle(.themed)
        }
        if let last = CleanLog.records.first { record("Last clean", last) }
        Button { show() } label: { Text("Open DiskLens").frame(maxWidth: .infinity) }.buttonStyle(.themed)
    }

    private func record(_ title: String, _ r: CleanRecord) -> some View {
        section(title) {
            HStack {
                Text(r.date.formatted(.relative(presentation: .named))).font(.system(size: 11)).foregroundStyle(Theme.text2)
                Spacer()
                Text("\(formatBytes(r.freed)) freed").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.successText)
            }
            ForEach(r.lines.prefix(3), id: \.name) { line($0.name, "\($0.count) \($0.count == 1 ? "item" : "items")", $0.bytes) }
        }
    }

    @ViewBuilder private var deep: some View {
        let tools = model.devIndex?.tools ?? []
        section("Found") {
            if tools.isEmpty { Text(model.scanning ? "Scanning…" : "No developer junk found.").font(.system(size: 12)).foregroundStyle(Theme.text2) }
            ForEach(tools.prefix(7)) { g in line(g.rule.name, g.rule.safety.label, g.total) }
        }
        Button { show(.developer) } label: { Text("Review in DiskLens").frame(maxWidth: .infinity) }.buttonStyle(.themed(.primary))
    }

    @ViewBuilder private var history: some View {
        let records = CleanLog.records
        if records.isEmpty {
            section("History") { Text("No cleans yet.").font(.system(size: 12)).foregroundStyle(Theme.text2) }
        } else {
            ScrollView { VStack(spacing: 8) { ForEach(records) { record("Clean", $0) } } }.frame(height: 320)
        }
    }

    @ViewBuilder private var settings: some View {
        section("Low disk alert") {
            Picker("Alert below", selection: Binding(get: { status.lowDiskGB }, set: { status.lowDiskGB = $0; status.update() })) {
                ForEach([5.0, 10, 20, 50], id: \.self) { Text("\(Int($0)) GB").tag($0) }
            }
            .font(.system(size: 12))
        }
        BackgroundSettings().formStyle(.columns).toggleStyle(.switch).font(.system(size: 12))
        Button { NSApp.terminate(nil) } label: { Text("Quit DiskLens").frame(maxWidth: .infinity) }.buttonStyle(.themed)
    }
}
