import Charts
import DiskLensCore
import ServiceManagement
import SwiftUI
import UserNotifications

/// Mobile pack: AVDs, system images, NDKs, simulator runtimes, unavailable simulators.
struct MobilePackView: View {
    @Bindable var model: AppModel
    @State private var items: [MobileItem]?
    @State private var confirm: MobileItem?
    @AppStorage("boxesMode") private var boxesMode = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(title: "Mobile", subtitle: "Emulators, system images, NDKs and simulator runtimes. Items in use are protected.") {
                if !License.proEnabled {
                    Text("PRO").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.accentText).padding(.horizontal, 6).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.accentText)).help("Your trial has ended. Activate a license in Settings.")
                }
                ViewModePicker()
                HeroNumber(value: formatBytes((items ?? []).reduce(0) { $0 + $1.bytes }), label: "total")
            }
            if let items, items.isEmpty {
                EmptyState(icon: AppTab.mobile.icon, title: "No mobile runtimes found", detail: "No simulators, Android emulators or NDKs detected.")
            } else if let items, boxesMode {
                BoxesView(items: items.map { i in
                    BoxItem(id: i.id, title: i.name, subtitle: i.inUse ? "in use" : "", bytes: i.bytes,
                            color: (i.kind == .simRuntime || i.kind == .unavailableSimulators ? Category.apple : .android).color,
                            path: i.path, clean: i.inUse || !License.proEnabled ? nil : { confirm = i })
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
        .task {
            let projects = Projects.collect(store: model.store, rules: model.rules).map(\.path)
            items = await Task.detached { MobilePack(projectPaths: projects).items() }.value
        }
        .alert("Run \(confirm?.command.joined(separator: " ") ?? "")?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("Run", role: .destructive) {
                if let c = confirm {
                    Task { if await model.removeMobile(c) { items?.removeAll { $0.id == c.id } } }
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
            Button("Remove…") { confirm = i }.buttonStyle(.themed(.normal, small: true)).disabled(i.inUse || !License.proEnabled || model.busy != nil)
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

struct MenuBarContent: View {
    let status: DiskStatus
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("\(formatBytes(status.freeBytes)) free on Macintosh HD")
        let cleanable = model.store.ruleTaggedNodes().reduce(UInt64(0)) { $0 + $1.totalBytes }
        if cleanable > 0 { Text("Up to \(formatBytes(cleanable)) cleanable") }
        Divider()
        Button("Open DiskLens") { NSApp.activate(ignoringOtherApps: true); openWindow(id: "main") }
        Menu("Alert when free space is below") {
            ForEach([5.0, 10, 20, 50], id: \.self) { gb in
                Button("\(Int(gb)) GB\(status.lowDiskGB == gb ? " ✓" : "")") { status.lowDiskGB = gb; status.update() }
            }
        }
        Divider()
        Button("Quit DiskLens") { NSApp.terminate(nil) }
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
        .padding(20)
        .frame(width: 420)
    }
}
