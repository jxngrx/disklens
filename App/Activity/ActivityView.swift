import AppKit
import DiskLensCore
import SwiftUI

/// Heaviest apps and processes, live, with a way to quit them.
struct ActivityView: View {
    @Bindable var model: AppModel
    @State private var load: SystemLoad?
    @State private var byMemory = true
    @State private var confirm: ProcessGroup?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(title: AppTab.activity.title, subtitle: "Heaviest apps and processes right now. Quitting one frees its memory.") {
                Picker("Sort", selection: $byMemory) {
                    Text("Memory").tag(true)
                    Text("CPU").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 140)
                .accessibilityIdentifier("activity-sort")
            }
            if let load {
                HStack(spacing: 12) {
                    meter("Memory", "\(ram(load.memoryUsed)) of \(ram(load.memoryTotal))", "Swap \(ram(load.swapUsed))",
                          Double(load.memoryUsed) / Double(max(load.memoryTotal, 1)))
                    meter("CPU", "\(Int(load.cpu.rounded()))%", "\(load.cores) cores", load.cpu / 100)
                }
                // ponytail: top 40 only; nothing below that is heavy.
                List(load.groups.sorted { byMemory ? $0.memory > $1.memory : $0.cpu > $1.cpu }.prefix(40)) { row($0) }
                    .themedList()
                    .accessibilityIdentifier("activity-list")
            } else {
                VStack(spacing: 12) { IconLoader(size: 56); Text("Reading running processes…").foregroundStyle(Theme.text2) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .screen()
        // Runs only while this tab is open.
        .task {
            while !Task.isCancelled {
                var next = await Task.detached(priority: .userInitiated) { Processes.sample() }.value
                // Screenshot helper: `-processesFile <json>` shows made-up rows instead of this Mac's.
                if let f = UserDefaults.standard.string(forKey: "processesFile"), let d = FileManager.default.contents(atPath: f),
                   let demo = try? JSONDecoder().decode([ProcessGroup].self, from: d) { next.groups = demo }
                load = next
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .confirmationDialog("Quit “\(confirm?.name ?? "")”?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { g in
            Button("Quit") { model.quit(g, force: false) }
            Button("Force Quit", role: .destructive) { model.quit(g, force: true) }
        } message: { g in
            Text((g.isApp ? "" : "Process \(g.quittable.first?.pid ?? 0)\(g.folder.map { " in \(short($0))" } ?? ""). ")
                 + "It uses \(ram(g.memory)). Force Quit loses unsaved changes.")
        }
    }

    /// Memory is counted in 1024s, as Activity Monitor and Apple's specs do; files are in 1000s.
    func ram(_ b: UInt64) -> String { b == 0 ? "0 MB" : ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .memory) }
    func short(_ p: String) -> String { (p as NSString).abbreviatingWithTildeInPath }

    func meter(_ title: String, _ value: String, _ detail: String, _ part: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 11)).foregroundStyle(Theme.text2)
                Spacer()
                Text(detail).font(.system(size: 11)).foregroundStyle(Theme.text2)
            }
            Text(value).font(.system(size: 18, weight: .bold))
            GeometryReader { g in
                Capsule().fill(Theme.raised)
                    .overlay(alignment: .leading) { Capsule().fill(Theme.bar).frame(width: g.size.width * min(1, max(0, part))) }
            }
            .frame(height: 6)
        }
        .monospacedDigit()
        .padding(14)
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(value), \(detail)")
    }

    func row(_ g: ProcessGroup) -> some View {
        let detail = g.isApp ? (g.processCount == 1 ? "1 process" : "\(g.processCount) processes") : short(g.folder ?? g.path)
        return HStack(spacing: 10) {
            if g.isApp {
                Image(nsImage: NSWorkspace.shared.icon(forFile: g.path)).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
            } else {
                Image(systemName: "terminal").frame(width: 28, height: 28).foregroundStyle(Theme.accentText).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(g.name).fontWeight(.semibold).lineLimit(1)
                Text(detail).font(.system(size: 11)).foregroundStyle(Theme.text2).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            number("\(g.cpu.formatted(.number.precision(.fractionLength(1))))%", heavy: g.cpu >= 80, main: !byMemory).frame(width: 70, alignment: .trailing)
            number(ram(g.memory), heavy: g.memory >= 2 << 30, main: byMemory).frame(width: 84, alignment: .trailing)
            Group {
                if g.quittable.isEmpty {
                    Text("Protected").font(.system(size: 11)).foregroundStyle(Theme.text2)
                        .help("Part of macOS, another user's, or DiskLens itself")
                } else {
                    Button("Quit…") { confirm = g }.buttonStyle(.themed(.normal, small: true)).disabled(model.busy != nil)
                        .accessibilityLabel("Quit \(g.name)")
                }
            }
            .frame(width: 70, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .help(g.path)
    }

    func number(_ s: String, heavy: Bool, main: Bool) -> some View {
        Text(s).monospacedDigit().fontWeight(main ? .bold : .regular).foregroundStyle(heavy ? Theme.warningText : main ? Theme.text : Theme.text2)
    }
}
