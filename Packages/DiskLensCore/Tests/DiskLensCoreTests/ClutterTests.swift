import Foundation
import Testing
@testable import DiskLensCore

struct ClutterTests {
    /// Test stand-in for the Trash: a folder inside the fixture.
    func bin(_ root: URL) -> (String) -> Bool {
        { p in (try? FileManager.default.moveItem(atPath: p, toPath: root.path + "/bin-" + UUID().uuidString)) != nil }
    }

    @Test func protectRefusesPersonalData() {
        let h = "/Users/x"
        for p in ["/Library/Keychains/login.keychain-db", "/.ssh", "/.ssh/config", "/Library/Mobile Documents/com~apple~CloudDocs/a", "/Documents",
                  "/Documents/", "", "/Pictures/Photos Library.photoslibrary", "/Library/Messages/chat.db", "/library/messages/chat.db",
                  "/Library/Application Support/MobileSync/Backup/abc", "/Library/Application Support/Exodus", "/certs/dev.p12",
                  "/Library/Caches/../Keychains"] {
            #expect(Protect.reason(h + p, home: h) != nil, "\(p)")
        }
        #expect(Protect.reason("/System/Library/x", home: h) != nil && Protect.reason("relative", home: h) != nil)
        for p in ["/Library/Caches/com.foo.bar", "/Downloads/setup.dmg", "/Documents/notes/a.txt", "/Documents/talk.key"] {
            #expect(Protect.reason(h + p, home: h) == nil, "\(p)")
        }
    }

    @Test func uninstallKeepsProtectedData() throws {
        let root = try Fixtures.makeRoot("protect")
        defer { Fixtures.remove(root) }
        let wallet = root.path + "/Library/Application Support/Exodus"
        try Fixtures.writeFile(URL(fileURLWithPath: wallet + "/seed"), bytes: 100)
        let out = Uninstaller.remove([wallet], home: root.path, appRoots: [], cacheDirs: [], admin: { _ in Issue.record("asked for admin"); return false })
        #expect(out.failed == [wallet] && FileManager.default.fileExists(atPath: wallet + "/seed"))
    }

    @Test func leftoversSkipInstalledAppsAndApple() throws {
        let root = try Fixtures.makeRoot("leftovers")
        defer { Fixtures.remove(root) }
        for r in ["Caches/com.gone.app/x", "Preferences/com.gone.App.plist", "Group Containers/AB12CD34EF.com.gone.app/x",
                  "Application Support/com.live.tool/x", "Caches/com.live.tool.helper/x", "Caches/com.elsewhere.app/x",
                  "Caches/com.apple.Safari/x", "Caches/plainname/x", "Caches/com.live.old/x"] {
            try Fixtures.writeFile(root.appendingPathComponent("Library/" + r), bytes: 1_000)
        }
        let g = try #require(Clutter.leftovers(home: root.path, known: ["com.live.Tool", "com.elsewhere.app"]))
        // com.live.old stays off the list too: its maker still has an app here.
        #expect(g.map(\.id) == ["com.gone.app"] && g[0].files.count == 3)
        // Spotlight off: say nothing instead of listing every app's data.
        #expect(Clutter.leftovers(home: root.path, known: nil) == nil)
        #expect(Clutter.knownApps()?.allSatisfy { !$0.contains("/") } != false)
    }

    @Test func duplicatesIgnoreHardLinksAndUnreadableFiles() throws {
        let root = try Fixtures.makeRoot("dups")
        defer { Fixtures.remove(root) }
        let fm = FileManager.default
        let a = root.appendingPathComponent("a.bin"), b = root.appendingPathComponent("sub/b.bin")
        try Fixtures.writeFile(a, bytes: 200_000)
        try Fixtures.writeFile(b, bytes: 200_000)
        try Data(repeating: 0x5A, count: 200_000).write(to: root.appendingPathComponent("c.bin")) // same size, other content
        var late = Data(repeating: 0xA5, count: 200_000); late[199_999] = 0                        // differs only in the last byte
        try late.write(to: root.appendingPathComponent("d.bin"))
        try fm.linkItem(at: a, to: root.appendingPathComponent("link.bin"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("sym.bin"), withDestinationURL: b)
        for n in ["locked1.bin", "locked2.bin"] {
            try Data(repeating: 3, count: 200_000).write(to: root.appendingPathComponent(n))
            try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path + "/" + n)
        }
        let g = Clutter.duplicates(home: "/nope", roots: [root.path], minBytes: 100_000)
        #expect(g.count == 1 && g[0].files.count == 2 && g[0].keepOne)
        #expect(g[0].files.contains { $0.path == b.path })
    }

    @Test func trashKeepsOneCopyAndRechecksContent() throws {
        let root = try Fixtures.makeRoot("trash")
        defer { Fixtures.remove(root) }
        let paths = ["a.bin", "b.bin", "c.bin"].map { root.path + "/files/" + $0 }
        for p in paths { try Fixtures.writeFile(URL(fileURLWithPath: p), bytes: 200_000) }
        let g = Clutter.duplicates(home: "/nope", roots: [root.path + "/files"], minBytes: 100_000)
        // All copies picked: refused.
        #expect(Clutter.trash(Set(paths), from: g, home: "/nope", move: bin(root)).removed.isEmpty)
        // b changed since the scan: it stays, c goes.
        try Data(repeating: 1, count: 200_000).write(to: URL(fileURLWithPath: paths[1]))
        let out = Clutter.trash([paths[1], paths[2], root.path + "/not-listed"], from: g, home: "/nope", move: bin(root))
        #expect(out.removed == [paths[2]] && out.failed == [paths[1]])
        // The only copy meant to stay has changed: nothing moves.
        try Data(repeating: 2, count: 200_000).write(to: URL(fileURLWithPath: paths[0]))
        #expect(Clutter.trash([paths[2]], from: g, home: "/nope", move: bin(root)).removed.isEmpty)
    }

    @Test func installersInDownloadPlacesOnly() throws {
        let root = try Fixtures.makeRoot("installers")
        defer { Fixtures.remove(root) }
        for r in ["Downloads/App.dmg", "Desktop/old/Tool.PKG", "Documents/report.pdf", "Movies/disk.iso", "Downloads/a/b/c/deep.dmg", "Downloads/Some.app/x.dmg"] {
            try Fixtures.writeFile(root.appendingPathComponent(r), bytes: 5_000)
        }
        #expect(Set(Clutter.installers(home: root.path).map(\.title)) == ["App.dmg", "Tool.PKG"])
    }
}
