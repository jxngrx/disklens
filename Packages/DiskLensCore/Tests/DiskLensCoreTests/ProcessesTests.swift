import Darwin
import Foundation
import Testing
@testable import DiskLensCore

struct ProcessesTests {
    @Test func groupsHelpersIntoTheirApp() throws {
        let ps = """
          900001 0   1.5  1000 /Applications/Big App.app/Contents/MacOS/Big App
          900002 0  20.0  2000 /Applications/Big App.app/Contents/Frameworks/Big Helper.app/Contents/MacOS/Big Helper
          900003 0 120.0   500 /usr/local/bin/node
        garbage
        """
        let g = Processes.group(ps).sorted { $0.cpu < $1.cpu }
        #expect(g.map(\.name) == ["Big App", "node"])
        #expect(g[0].cpu == 21.5)
        #expect(g[0].memory == 3000 * 1024)
        #expect(g[0].processCount == 2)
        #expect(g[0].isApp && !g[1].isApp)
        #expect(g.allSatisfy { $0.quittable.isEmpty }) // another user's
    }

    @Test func systemAndSelfAreNotQuittable() {
        for p in ["/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", "/usr/libexec/trustd", "/sbin/launchd"] { #expect(Processes.isSystem(p)) }
        for p in ["/System/Applications/Music.app/Contents/MacOS/Music", "/Applications/Xcode.app/Contents/MacOS/Xcode", "/opt/homebrew/bin/node"] { #expect(!Processes.isSystem(p)) }
        let me = "\(getpid()) \(getuid()) 1.0 100 /opt/me"
        #expect(Processes.group(me).first?.quittable.isEmpty == true)
        #expect(Processes.group(me, own: 0).first?.quittable.count == 1)
    }

    @Test func stopsOnlyTheSameProcess() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["60"]
        try p.run()
        defer { if p.isRunning { p.terminate() } }
        let load = Processes.sample()
        #expect(load.memoryUsed > 0 && load.memoryUsed <= load.memoryTotal)
        let m = try #require(load.groups.flatMap(\.quittable).first { $0.pid == p.processIdentifier })
        // Same pid, other start time: a reused pid must be left alone.
        Processes.stop([.init(pid: m.pid, start: m.start + 1)], force: true)
        #expect(Processes.alive([m]) == [m])
        Processes.stop([m], force: false)
        p.waitUntilExit()
        #expect(p.terminationReason == .uncaughtSignal && p.terminationStatus == SIGTERM)
        #expect(Processes.alive([m]).isEmpty)
    }
}
