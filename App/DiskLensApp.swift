import AppKit
import DiskLensCore
import QuickLook
import Sparkle
import SwiftUI

@main
struct DiskLensApp: App {
    @State private var model: AppModel
    @State private var status = DiskStatus()
    // No update checks on fixture runs (UI tests, selftest).
    private let updater = SPUStandardUpdaterController(startingUpdater: !CommandLine.arguments.contains("-scanRoot"), updaterDelegate: nil, userDriverDelegate: nil)

    init() {
        // With a menu bar extra the app can quit with no windows; restoring that state would launch
        // with no map. Always open a fresh main window instead.
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false, "ApplePersistenceIgnoreState": true])
        // `-scanRoot <path>` scans a folder instead of the whole disk (UI tests, fixtures).
        let root = UserDefaults.standard.string(forKey: "scanRoot") ?? "/"
        _model = State(initialValue: AppModel(rootPath: root))
        if CommandLine.arguments.contains("-benchmark") {
            MainActor.assumeIsolated { Benchmark.run() }
        }
    }

    var body: some Scene {
        WindowGroup("DiskLens", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 900, minHeight: 560)
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates(nil) }
            }
            CommandGroup(after: .sidebar) {
                Button("Back") { model.back() }.keyboardShortcut("[", modifiers: .command)
                Button("Enclosing Folder") { model.up() }.keyboardShortcut(.upArrow, modifiers: .command)
            }
        }
        Settings {
            BackgroundSettings().padding(20).frame(width: 420)
        }
        MenuBarExtra {
            MenuPanel(status: status, model: model)
        } label: {
            Label(formatBytes(status.freeBytes), systemImage: "internaldrive")
                .labelStyle(.titleAndIcon)
        }
        .menuBarExtraStyle(.window)
    }
}

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var swipeMonitor: Any?
    @State private var columns: NavigationSplitViewVisibility = .all
    @AppStorage("fdaBannerDismissed") private var fdaDismissed = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarList(model: model)
                .navigationSplitViewColumnWidth(min: 220, ideal: 280)
        } detail: {
            Group {
            switch model.tab {
            case .files:
                VStack(spacing: 0) {
                    if model.restrictedCount > 0 && !model.diskAccess && !fdaDismissed {
                        FullDiskAccessBanner(model: model) { fdaDismissed = true }
                    }
                    BreadcrumbBar(model: model)
                    Divider()
                    TreemapView(model: model)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    HStack {
                        LegendBar()
                        Spacer(minLength: 12)
                        Text(model.statusText).font(.caption).foregroundStyle(Theme.text2)
                            .accessibilityIdentifier("scan-status")
                    }
                    .padding(.horizontal, 16).padding(.bottom, 10)
                }
                .navigationTitle("Files")
            case .overview: OverviewView(model: model).navigationTitle("Overview")
            case .clutter: ClutterView(model: model).navigationTitle("Clutter")
            case .apps: AppsView(model: model).navigationTitle("Apps")
            case .developer: DeveloperView(model: model).navigationTitle("Developer")
            case .system: DeveloperView(model: model, system: true).navigationTitle(AppTab.system.title)
            case .projects: ProjectsView(model: model).navigationTitle("Projects")
            case .mobile: MobilePackView(model: model).navigationTitle("Mobile")
            case .quarantine: QuarantineView(model: model).navigationTitle("Quarantine")
            case .growth: GrowthView(model: model).navigationTitle("Growth")
            case .activity: ActivityView(model: model).navigationTitle(AppTab.activity.title)
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Theme.text)
            .id(model.tab)
            .transition(.opacity.combined(with: .offset(y: 10)))
            .animation(.easeOut(duration: 0.22), value: model.tab)
            .background(Backdrop())
            .overlay { JobOverlay(model: model) }
            .safeAreaInset(edge: .bottom, spacing: 0) { MessageBar(model: model) }
        }
        .tint(Theme.accent)
        .toolbarBackground(.hidden, for: .windowToolbar)
        .quickLookPreview($model.previewURL, in: model.previewURLs)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { model.back() } label: { Image(systemName: "chevron.left") }
                    .help("Back (Esc, ⌘[)")
                    .disabled(model.backStack.isEmpty)
                    .accessibilityIdentifier("back")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.manualRefresh() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh")
                    .disabled(model.refreshing)
                    .accessibilityIdentifier("refresh")
            }
        }
        .onChange(of: model.cleanPlan != nil || model.smallerItems != nil) { _, sheet in
            if sheet { model.hovered = nil }
        }
        .sheet(isPresented: Binding(get: { model.cleanPlan != nil }, set: { if !$0 { model.cleanPlan = nil } })) {
            CleanSheet(model: model, plan: model.cleanPlan ?? [])
        }
        .background {
            // Esc goes back.
            Button("") { model.back() }.keyboardShortcut(.cancelAction).hidden()
        }
        .sheet(isPresented: Binding(get: { model.smallerItems != nil }, set: { if !$0 { model.smallerItems = nil } })) {
            SmallerItemsSheet(model: model, items: model.smallerItems ?? [])
        }
        .confirmationDialog("Move “\(model.trashCandidate?.name ?? "")” to the Trash?",
                            isPresented: Binding(get: { model.trashCandidate != nil }, set: { if !$0 { model.trashCandidate = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let n = model.trashCandidate { model.moveToTrash(n) }
            }
        } message: {
            Text(model.trashCandidate.map { "\(model.path($0)) · \(sizeLabel($0))" } ?? "")
        }
        .onAppear {
            model.start(openPath: UserDefaults.standard.string(forKey: "openPath"))
            if CommandLine.arguments.contains("-selftest") { SelfTest.run(model) }
            // Two-finger swipe right goes back.
            swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .swipe) { e in
                if e.deltaX > 0 { MainActor.assumeIsolated { model.back() } }
                return e
            }
        }
    }
}

/// Result of the last action, or progress while one runs.
struct MessageBar: View {
    @Bindable var model: AppModel

    var body: some View {
        if model.busy != nil || model.cleanMessage != nil {
            HStack(spacing: 8) {
                if let busy = model.busy {
                    ProgressView().controlSize(.small)
                    Text(busy).lineLimit(1).truncationMode(.middle)
                    Spacer()
                } else if let msg = model.cleanMessage {
                    let failed = msg.localizedCaseInsensitiveContains("failed") || msg.localizedCaseInsensitiveContains("could not")
                    Image(systemName: failed ? "exclamationmark.triangle" : "checkmark.circle")
                        .foregroundStyle(failed ? Theme.warningText : Theme.successText).accessibilityHidden(true)
                    Text(msg).lineLimit(3).textSelection(.enabled).accessibilityIdentifier("clean-message")
                    Spacer()
                    if model.cleanNeedsPermission {
                        Button("Grant Permission…") { model.openDiskAccessSettings() }.buttonStyle(.themed(.normal, small: true))
                            .accessibilityIdentifier("grant-permission")
                    }
                    Button { model.cleanMessage = nil } label: { Image(systemName: "xmark") }.buttonStyle(.themed(.ghost, small: true))
                        .accessibilityLabel("Dismiss")
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Theme.raised)
            .overlay(alignment: .top) { Rectangle().fill(Theme.borderStrong).frame(height: 1) }
        }
    }
}

/// Shown while Full Disk Access is off and folders could not be sized.
struct FullDiskAccessBanner: View {
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    let model: AppModel
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            WarningLabel(text: model.askedForAccess ? "Turned it on? Relaunch DiskLens so macOS applies it."
                                                    : model.restrictedCount == 1 ? "1 folder needs Full Disk Access to be sized"
                                                    : "\(model.restrictedCount) folders need Full Disk Access to be sized")
            Spacer()
            if model.askedForAccess {
                Button("Relaunch") { model.relaunch() }.buttonStyle(.themed(.primary, small: true))
            }
            Button("Grant Permission…") { model.openDiskAccessSettings() }.buttonStyle(.themed(.normal, small: true))
            Button("Dismiss", action: dismiss).buttonStyle(.themed(.ghost, small: true))
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Theme.warningTint)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.warningBorder).frame(height: 1) }
        .accessibilityIdentifier("fda-banner")
    }
}
