import Darwin
import Foundation

/// One running app (with all its helpers) or one standalone process.
public struct ProcessGroup: Codable, Sendable, Identifiable {
    /// `start` tells a process apart from a later one that reuses its pid.
    public struct Member: Codable, Sendable, Hashable {
        public var pid: pid_t
        public var start: UInt64
    }
    public var id: String
    public var name: String
    /// The `.app` bundle, or the executable for standalone processes.
    public var path: String
    public var isApp: Bool
    /// Percent of one core, so it can pass 100 (same as Activity Monitor).
    public var cpu: Double
    public var memory: UInt64
    public var processCount: Int
    /// Processes of this user that may be quit. Empty for macOS, other users and DiskLens itself.
    public var quittable: [Member]
    /// Working folder of a standalone process: tells one `node` from another.
    public var folder: String?
}

public struct SystemLoad: Sendable {
    public var groups: [ProcessGroup] = []
    /// Percent of all cores together, 0...100.
    public var cpu = 0.0
    public var cores = ProcessInfo.processInfo.activeProcessorCount
    public var memoryUsed: UInt64 = 0
    public var memoryTotal = ProcessInfo.processInfo.physicalMemory
    public var swapUsed: UInt64 = 0
}

public enum Processes {
    public static func sample() -> SystemLoad {
        var load = SystemLoad()
        load.groups = group(CommandRunner.query(["ps", "-axo", "pid=,uid=,pcpu=,rss=,comm="]) ?? "")
        load.cpu = min(100, load.groups.reduce(0) { $0 + $1.cpu } / Double(max(load.cores, 1)))
        (load.memoryUsed, load.swapUsed) = memory()
        return load
    }

    /// Parses `ps` rows and folds helpers into the outermost `.app` they live in.
    static func group(_ ps: String, uid: uid_t = getuid(), own: pid_t = getpid()) -> [ProcessGroup] {
        var groups: [String: ProcessGroup] = [:]
        var ownID: String?
        for line in ps.split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard f.count == 5, let pid = pid_t(f[0]), let owner = uid_t(f[1]),
                  let cpu = Double(f[2].replacingOccurrences(of: ",", with: ".")), let rss = UInt64(f[3]) else { continue }
            let path = f[4].trimmingCharacters(in: .whitespaces)
            let bundle = path.range(of: ".app/").map { String(path[..<path.index(before: $0.upperBound)]) }
            let start = owner == uid ? startTime(pid) : nil
            let id = bundle ?? "\(pid):\(start ?? 0)"
            if pid == own { ownID = id }

            var g = groups[id] ?? ProcessGroup(id: id, name: name(bundle ?? path), path: bundle ?? path, isApp: bundle != nil, cpu: 0, memory: 0,
                                               processCount: 0, quittable: [], folder: nil)
            g.cpu += cpu
            g.memory += (owner == uid ? footprint(pid) : nil) ?? rss * 1024
            g.processCount += 1
            if let start, !isSystem(path) {
                g.quittable.append(.init(pid: pid, start: start))
                if bundle == nil { g.folder = workingFolder(pid) }
            }
            groups[id] = g
        }
        if let ownID { groups[ownID]?.quittable = [] }
        return Array(groups.values)
    }

    /// Parts of macOS that must not be offered for quitting. Apple's normal apps (Music, Mail…) are fine.
    static func isSystem(_ path: String) -> Bool {
        if path.hasPrefix("/System/Applications/") || path.hasPrefix("/System/Cryptexes/App/System/Applications/") { return false }
        return ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }

    /// Members that are still the same process as when they were listed.
    public static func alive(_ members: [ProcessGroup.Member]) -> [ProcessGroup.Member] {
        members.filter { $0.pid > 1 && $0.pid != getpid() && startTime($0.pid) == $0.start }
    }

    /// Asks processes to stop, or kills them with `force`. A pid that now belongs to another process is skipped.
    public static func stop(_ members: [ProcessGroup.Member], force: Bool) {
        for m in alive(members) { kill(m.pid, force ? SIGKILL : SIGTERM) }
    }

    private static func name(_ path: String) -> String {
        let n = (path as NSString).lastPathComponent
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }

    /// Start time in microseconds; nil when gone, a zombie, or not owned by this user.
    static func startTime(_ pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid(), info.pbi_status != UInt32(SZOMB) else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    /// The "Memory" number of Activity Monitor. Resident size counts shared pages once per helper, so it reads too high.
    private static func footprint(_ pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return ok == 0 ? info.ri_phys_footprint : nil
    }

    private static func workingFolder(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty || path == "/" ? nil : path
    }

    /// Used memory as Activity Monitor counts it (app + wired + compressed), and swap.
    private static func memory() -> (used: UInt64, swap: UInt64) {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ok = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        let app = UInt64(vm.internal_page_count) - min(UInt64(vm.internal_page_count), UInt64(vm.purgeable_count))
        let pages = app + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        return (ok == KERN_SUCCESS ? pages * UInt64(getpagesize()) : 0, swap.xsu_used)
    }
}
