import DiskLensCore
import SwiftUI

/// First screen: how full the disk is, what can go, and where to go next.
struct OverviewView: View {
    @Bindable var model: AppModel
    @State private var volume: (name: String, total: UInt64, free: UInt64)?

    private var tools: [DeveloperGroup] { model.devIndex?.tools ?? [] }
    private var projectBytes: UInt64 { (model.devIndex?.projects ?? []).reduce(0) { $0 + $1.reclaimable } }
    private var cleanable: UInt64 { tools.reduce(0) { $0 + $1.total } + projectBytes }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                hero
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12)], spacing: 12) {
                    card(.files, "See every folder as a box")
                    card(.developer, "Xcode, simulators, caches, Docker", tools.reduce(0) { $0 + $1.total })
                    card(.projects, "node_modules, Pods, build folders", projectBytes)
                    card(.clutter, "Leftovers, copies, old installers")
                    card(.apps, "Remove an app and its files")
                    card(.activity, "What is slowing this Mac down")
                }
                if !tools.isEmpty { biggest }
            }
            .padding(20)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("overview")
        .onAppear(perform: measure)
        .onChange(of: model.store.version) { measure() }
    }

    private func measure() {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        if let v { volume = (v.volumeName ?? "Macintosh HD", UInt64(v.volumeTotalCapacity ?? 0), UInt64(max(0, v.volumeAvailableCapacity ?? 0))) }
    }

    // MARK: Ring and totals

    private var hero: some View {
        let total = Double(max(volume?.total ?? 1, 1))
        let used = 1 - Double(volume?.free ?? 0) / total
        let junk = min(Double(cleanable) / total, used)
        return HStack(spacing: 32) {
            ZStack {
                Circle().stroke(Theme.raised, lineWidth: 18)
                arc(0, used, Theme.bar)
                arc(used - junk, used, Theme.outlineCleanable)
                VStack(spacing: 0) {
                    Text("\(Int((used * 100).rounded()))%").font(.system(size: 34, weight: .bold)).monospacedDigit()
                    Text("full").font(.system(size: 12)).foregroundStyle(Theme.text2)
                }
            }
            .padding(9)
            .frame(width: 170, height: 170)
            .animation(.easeOut(duration: 0.6), value: used)
            .animation(.easeOut(duration: 0.6), value: junk)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Disk \(Int((used * 100).rounded())) percent full")
            VStack(alignment: .leading, spacing: 4) {
                Text(volume?.name ?? "").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2)
                Text("\(formatBytes(volume?.free ?? 0)) free").font(.system(size: 32, weight: .bold)).monospacedDigit()
                    .accessibilityAddTraits(.isHeader)
                Text("of \(formatBytes(volume?.total ?? 0))").font(.system(size: 13)).foregroundStyle(Theme.text2).monospacedDigit()
                HStack(spacing: 16) {
                    key(Theme.accent, "Used")
                    key(Theme.outlineCleanable, model.scanning ? "Looking for developer junk…" : "\(formatBytes(cleanable)) of developer junk")
                }
                .padding(.top, 12)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .card(radius: 16)
    }

    private func arc(_ from: Double, _ to: Double, _ style: some ShapeStyle) -> some View {
        Circle().trim(from: from, to: to).stroke(style, style: StrokeStyle(lineWidth: 18)).rotationEffect(.degrees(-90))
    }

    private func key(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 6) { Circle().fill(color).frame(width: 8, height: 8); Text(label).font(.system(size: 12)).monospacedDigit() }
    }

    // MARK: Ways in

    private func card(_ tab: AppTab, _ detail: String, _ bytes: UInt64 = 0) -> some View {
        OverviewCard(tab: tab, detail: detail, value: bytes > 0 ? formatBytes(bytes) : nil) { model.tab = tab }
    }

    // MARK: Biggest junk

    private var biggest: some View {
        let top = tools.prefix(5)
        let most = Double(max(top.first?.total ?? 1, 1))
        return VStack(alignment: .leading, spacing: 12) {
            Text("Biggest developer junk").font(.system(size: 14, weight: .bold)).accessibilityAddTraits(.isHeader)
            ForEach(top) { g in
                HStack(spacing: 12) {
                    Text(g.rule.name).lineLimit(1).frame(width: 170, alignment: .leading)
                    GeometryReader { r in
                        Capsule().fill(Theme.bar).frame(width: max(6, r.size.width * Double(g.total) / most))
                    }
                    .frame(height: 8)
                    Text(formatBytes(g.total)).monospacedDigit().foregroundStyle(Theme.text2).frame(width: 80, alignment: .trailing)
                }
                .font(.system(size: 12))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(20)
        .card(radius: 16)
    }
}

private struct OverviewCard: View {
    let tab: AppTab
    let detail: String
    let value: String?
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: tab.icon).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.accentText)
                        .frame(width: 34, height: 34).background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 9))
                    Spacer()
                    if let value { Text(value).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(Theme.accentText) }
                }
                Text(tab.title).font(.system(size: 14, weight: .bold)).padding(.top, 8)
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.text2).lineLimit(1)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(hovering ? Theme.raised : Theme.surface, radius: 14)
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("open-\(tab.rawValue)")
    }
}
