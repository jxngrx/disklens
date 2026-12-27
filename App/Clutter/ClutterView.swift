import AppKit
import DiskLensCore
import SwiftUI

enum ClutterKind: String, CaseIterable, Identifiable {
    case leftovers, duplicates, installers
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var subtitle: String {
        switch self {
        case .leftovers: "Files from apps that are no longer on this Mac"
        case .duplicates: "Identical files over 10 MB in your personal folders. One copy always stays."
        case .installers: "Disk images and packages in Downloads, Desktop and Documents"
        }
    }
}

/// State of the Clutter tab, kept while other tabs are open.
@MainActor @Observable
final class ClutterState {
    var kind = ClutterKind.leftovers
    private(set) var groups: [ClutterKind: [ClutterGroup]] = [:]
    private(set) var loading = Set<ClutterKind>()
    /// Spotlight is off, so removed apps cannot be told from installed ones.
    private(set) var spotlightOff = false
    /// Nothing is ever picked for the user.
    var picked = Set<String>()

    var shown: [ClutterGroup]? { groups[kind] }
    var pickedBytes: UInt64 { (shown ?? []).flatMap(\.files).filter { picked.contains($0.path) }.reduce(0) { $0 + $1.bytes } }

    func load(_ model: AppModel, force: Bool = false, kind wanted: ClutterKind? = nil) {
        let kind = wanted ?? self.kind, home = model.home
        guard !loading.contains(kind), force || groups[kind] == nil else { return }
        loading.insert(kind)
        if kind == self.kind { picked = [] }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier) + [Bundle.main.bundleIdentifier].compactMap { $0 })
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> [ClutterGroup]? in
                switch kind {
                case .leftovers: Clutter.leftovers(home: home, known: Clutter.knownApps()?.union(running))
                case .duplicates: Clutter.duplicates(home: home)
                case .installers: Clutter.installers(home: home)
                }
            }.value
            if kind == .leftovers { spotlightOff = found == nil }
            groups[kind] = found ?? []
            loading.remove(kind)
        }
    }

    /// The last copy of a duplicate cannot be picked.
    func canPick(_ f: ClutterFile, in g: ClutterGroup) -> Bool {
        picked.contains(f.path) || !g.keepOne || g.files.filter { picked.contains($0.path) }.count < g.files.count - 1
    }

    func trashPicked(_ model: AppModel) {
        let groups = shown ?? [], picked = self.picked, bytes = pickedBytes
        Task {
            await model.trashClutter(picked, from: groups, bytes: bytes)
            load(model, force: true)
        }
    }
}

struct ClutterView: View {
    @Bindable var model: AppModel
    @State private var confirm = false
    private var state: ClutterState { model.clutter }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(title: "Clutter", subtitle: state.kind.subtitle) {
                Picker("Kind", selection: Binding(get: { state.kind }, set: { state.kind = $0; state.picked = [] })) {
                    ForEach(ClutterKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 290)
                .accessibilityIdentifier("clutter-kind")
            }
            content
            footer
        }
        .screen()
        .task(id: state.kind) { if state.kind != .duplicates { state.load(model) } }
        .confirmationDialog("Move \(state.picked.count) \(state.picked.count == 1 ? "item" : "items") (\(formatBytes(state.pickedBytes))) to the Trash?", isPresented: $confirm) {
            Button("Move to Trash", role: .destructive) { state.trashPicked(model) }
        } message: {
            Text("You can put them back until you empty the Trash. Space is freed when you empty it.")
        }
    }

    @ViewBuilder private var content: some View {
        if state.loading.contains(state.kind) {
            VStack(spacing: 12) {
                IconLoader(size: 56)
                Text(state.kind == .duplicates ? "Comparing files. This can take a few minutes…" : "Looking…").foregroundStyle(Theme.text2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let groups = state.shown {
            if groups.isEmpty {
                if state.kind == .leftovers && state.spotlightOff {
                    EmptyState(icon: "magnifyingglass", title: "Spotlight is not answering",
                               detail: "DiskLens needs it to tell which apps are gone. Turn Spotlight on, then press Refresh.")
                } else {
                    EmptyState(icon: "checkmark.circle", title: "Nothing found", detail: "No \(state.kind.rawValue) here.")
                }
            } else {
                List(groups) { g in
                    if state.kind == .installers { row(g.files[0], g, title: g.title, detail: g.note) } else {
                        // Not a DisclosureGroup: its label hides the select button from VoiceOver.
                        Section {
                            ForEach(g.files) { row($0, g, title: ($0.path as NSString).lastPathComponent, detail: ($0.path as NSString).abbreviatingWithTildeInPath) }
                        } header: { header(g) }
                    }
                }
                .themedList()
                .accessibilityIdentifier("clutter-list")
            }
        } else if state.kind == .duplicates {
            VStack(spacing: 16) {
                EmptyState(icon: "doc.on.doc", title: "Find identical files",
                           detail: "DiskLens reads files of the same size to compare them. Files stored only in iCloud are skipped.").fixedSize(horizontal: false, vertical: true)
                Button("Find Duplicates") { state.load(model) }.buttonStyle(.themed(.primary)).accessibilityIdentifier("find-duplicates")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else { Spacer() }
    }

    private func header(_ g: ClutterGroup) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(g.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(g.note).font(.system(size: 11)).foregroundStyle(Theme.text2).lineLimit(1)
            }
            Spacer()
            Text(formatBytes(g.bytes)).fontWeight(.bold).monospacedDigit()
            // For copies this picks all but the oldest.
            let extra = Set(g.files.dropFirst(g.keepOne ? 1 : 0).map(\.path))
            let on = extra.isSubset(of: state.picked)
            Button(on ? "Deselect" : g.keepOne ? "Select extras" : "Select all") {
                state.picked.subtract(g.files.map(\.path))
                if !on { state.picked.formUnion(extra) }
            }
            .buttonStyle(.themed(.normal, small: true))
            .accessibilityLabel("\(on ? "Deselect" : "Select") \(g.title)")
        }
        .padding(.vertical, 4)
    }

    private func row(_ f: ClutterFile, _ g: ClutterGroup, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Toggle(title, isOn: Binding(get: { state.picked.contains(f.path) },
                                        set: { if !$0 { state.picked.remove(f.path) } else if state.canPick(f, in: g) { state.picked.insert(f.path) } }))
                .toggleStyle(.checkbox).labelsHidden().disabled(!state.canPick(f, in: g))
                .help(state.canPick(f, in: g) ? "" : "One copy has to stay")
            Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.system(size: 11)).foregroundStyle(Theme.text2).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(f.modified.formatted(.relative(presentation: .named))).font(.system(size: 11)).foregroundStyle(Theme.text2)
            Text(formatBytes(f.bytes)).monospacedDigit().frame(width: 80, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .help(f.path)
        .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.path)]) } }
    }

    @ViewBuilder private var footer: some View {
        if let groups = state.shown, !groups.isEmpty, !state.loading.contains(state.kind) {
            HStack {
                Text(state.picked.isEmpty ? "Nothing selected" : "\(state.picked.count) selected · \(formatBytes(state.pickedBytes))")
                    .fontWeight(.semibold).monospacedDigit().foregroundStyle(state.picked.isEmpty ? Theme.text2 : Theme.accentText)
                    .accessibilityIdentifier("clutter-selected")
                Spacer()
                Button("Move to Trash…") { confirm = true }.buttonStyle(.themed(.danger))
                    .disabled(state.picked.isEmpty || model.busy != nil).accessibilityIdentifier("clutter-trash")
            }
        }
    }
}
