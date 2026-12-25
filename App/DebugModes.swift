import AppKit
import DiskLensCore
import SwiftUI

/// `DiskLens -benchmark`: renders 5,000 boxes through the real Canvas renderer and prints frame times.
@MainActor
enum Benchmark {
    static func run() {
        let size = CGSize(width: 1600, height: 1000)
        let sizes = (0..<5000).map { Double(5000 - $0) * 1000 }
        let clock = ContinuousClock()
        var rects: [TreemapRect] = []
        let layoutTime = clock.measure {
            rects = Squarify.layout(sizes: sizes, in: CGRect(origin: .zero, size: size), minFraction: 0, minSide: 0)
        }
        let cats = Category.allCases
        var boxes: [Box] = []
        for (i, r) in rects.enumerated() {
            let n = NodeInfo(id: NodeID(Int32(i + 1)), name: "item\(i)", kind: .dir, totalBytes: UInt64(sizes[i]))
            boxes.append(Box(node: n, rect: r.rect, category: cats[i % cats.count]))
        }
        let frames = 120
        var worst = Duration.zero
        let total = clock.measure {
            for f in 0..<frames {
                // New renderer and hover target each frame so nothing is cached.
                let view = Canvas { ctx, s in
                    TreemapRenderer.draw(&ctx, size: s, boxes: boxes, hovered: Int32(f + 1), zoom: nil, now: Date())
                }.frame(width: size.width, height: size.height)
                let t = clock.measure { _ = ImageRenderer(content: view).cgImage }
                worst = max(worst, t)
            }
        }
        let totalMs = Double(total.components.seconds) * 1000 + Double(total.components.attoseconds) / 1e15
        let avgMs = totalMs / Double(frames)
        print(String(format: "BENCHMARK boxes=%d layout=%@ avgFrame=%.2fms fps=%.1f worst=%@",
                     boxes.count, "\(layoutTime)", avgMs, 1000 / avgMs, "\(worst)"))
        fflush(stdout)
        exit(0)
    }
}

/// `DiskLens -selftest -scanRoot <fixture>`: drives the same model calls the clicks and keys use
/// (hit test → activate, breadcrumb jump, back, parent) and exits 0 on success.
/// Fallback for machines where XCUITest cannot enable automation mode.
@MainActor
enum SelfTest {
    static func run(_ model: AppModel) {
        model.canvasSize = CGSize(width: 1000, height: 700)
        Task { @MainActor in
            while model.scanning { try? await Task.sleep(for: .milliseconds(50)) }
            var failures: [String] = []
            @MainActor func check(_ ok: Bool, _ what: String) { print(ok ? "PASS" : "FAIL", what); if !ok { failures.append(what) } }
            print("INFO disk access \(model.diskAccess), restricted folders \(model.restrictedCount)")
            @MainActor func crumbNames() -> [String] { model.crumbs.map(\.name) }

            // Every box's centre opens that exact folder.
            for b in model.boxes where b.node?.isDirectory == true {
                model.jump(to: .root)
                guard let hit = model.box(at: CGPoint(x: b.rect.midX, y: b.rect.midY)) else { check(false, "hit \(b.node!.name)"); continue }
                model.activate(hit)
                check(crumbNames().last == b.node!.name, "click box \(b.node!.name) opens it")
            }
            model.jump(to: .root)
            let rootName = crumbNames().first ?? ""
            // Drill three levels through the biggest folder each time.
            var path: [String] = []
            for _ in 0..<3 {
                guard let b = model.boxes.first(where: { $0.node?.isDirectory == true }) else { break }
                model.activate(model.box(at: CGPoint(x: b.rect.midX, y: b.rect.midY))!)
                path.append(b.node!.name)
            }
            check(crumbNames() == [rootName] + path, "drill-down breadcrumb \(crumbNames())")
            check(model.zoom != nil, "zoom animation started")
            if path.count >= 2 {
                model.jump(to: model.crumbs[1].id)
                check(crumbNames() == [rootName, path[0]], "breadcrumb jump")
                model.back()
                check(crumbNames() == [rootName] + path, "back returns")
                model.up()
                check(crumbNames() == [rootName] + path.dropLast(), "parent (⌘↑)")
            }
            // Clean flow: fixtures only, for real (dry-run deletes nothing).
            let root = model.store.rootPath
            if root.contains("/disklens-fixtures/"), !model.cleaner.runner.dryRun,
               let id = model.store.find(path: root + "/Projects/web-shop/node_modules") {
                let n = model.store.node(id)
                check(n.ruleID == model.rules.artifactRule.id, "node_modules tagged as artifact")
                let before = model.store.node(.root).totalBytes
                model.requestClean([model.store.node(model.store.find(path: root + "/Projects/web-shop")!)])
                check(model.cleanPlan == nil && model.cleanMessage?.hasPrefix("Nothing to clean") == true, "project folder refused")
                model.requestClean([n])
                check(model.cleanPlan?.count == 1, "confirm sheet plan")
                model.performClean()
                await model.cleanTask?.value
                check(!FileManager.default.fileExists(atPath: root + "/Projects/web-shop/node_modules"), "node_modules deleted")
                check(FileManager.default.fileExists(atPath: root + "/Projects/web-shop/package.json"), "source files kept")
                check(model.store.node(.root).totalBytes == before - n.totalBytes, "tree subtracted")
                for _ in 0..<100 where model.devIndex?.version != model.store.version { try? await Task.sleep(for: .milliseconds(50)) }
                let listed = (model.devIndex?.projects ?? []).flatMap(\.artifacts).map(\.path)
                check(!listed.isEmpty && !listed.contains(root + "/Projects/web-shop/node_modules"), "cleaned item gone from project lists")
                // Deleted behind the app's back: gone after opening the folder, not a "not found" error later.
                try? FileManager.default.removeItem(atPath: root + "/Projects/web-shop/.next")
                model.jump(to: .root)
                model.jump(to: model.store.find(path: root + "/Projects/web-shop")!)
                for _ in 0..<100 where model.store.find(path: root + "/Projects/web-shop/.next") != nil { try? await Task.sleep(for: .milliseconds(50)) }
                check(model.store.find(path: root + "/Projects/web-shop/.next") == nil, "outside deletion picked up")
            }
            // Memory & CPU tab: quit a throwaway process, and an app that was not already open.
            @MainActor func quits(_ find: (ProcessGroup) -> Bool, _ what: String) async {
                guard let g = Processes.sample().groups.first(where: find) else { return check(false, "\(what) listed") }
                model.quit(g, force: false)
                while model.busy != nil { try? await Task.sleep(for: .milliseconds(50)) }
                check(Processes.alive(g.quittable).isEmpty && model.cleanMessage == "Quit \(g.name).", "\(what) quit")
            }
            let burner = Process()
            burner.executableURL = URL(fileURLWithPath: "/usr/bin/yes")
            burner.standardOutput = FileHandle.nullDevice
            try? burner.run()
            await quits({ $0.quittable.contains { $0.pid == burner.processIdentifier } }, "process")
            let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")
            if NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").isEmpty,
               (try? await NSWorkspace.shared.openApplication(at: calculator, configuration: .init())) != nil {
                try? await Task.sleep(for: .seconds(1))
                await quits({ $0.path == calculator.path }, "app")
            }
            print(failures.isEmpty ? "SELFTEST OK" : "SELFTEST FAILED \(failures.count)")
            fflush(stdout)
            exit(failures.isEmpty ? 0 : 1)
        }
    }
}
