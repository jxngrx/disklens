import CryptoKit
import Darwin
import Foundation

public struct ClutterFile: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public var path: String
    public var bytes: UInt64
    public var modified: Date
}

public struct ClutterGroup: Identifiable, Hashable, Sendable {
    /// Bundle ID, SHA-256 of the content, or the installer's path.
    public var id: String
    public var title: String
    public var note: String
    public var files: [ClutterFile]
    /// Identical copies: at least one must stay.
    public var keepOne = false
    /// What removing everything allowed would free.
    public var bytes: UInt64 { files.dropFirst(keepOne ? 1 : 0).reduce(0) { $0 + $1.bytes } }
}

/// Files people forget about: leftovers of removed apps, identical copies and old installers.
/// Finding is read-only. Removal goes to the Trash and only through `trash`.
public enum Clutter {
    // MARK: Leftovers of removed apps

    static let libraryDirs = ["Application Support", "Caches", "Containers", "Preferences", "Saved Application State", "HTTPStorages",
                              "WebKit", "Logs", "Application Scripts", "Group Containers", "Cookies"]
    static let domains: Set<String> = ["com", "org", "net", "io", "app", "dev", "co", "me", "ai", "de", "fr", "uk", "jp", "cn", "ru", "eu", "us", "edu"]

    /// `com.vendor.App.helper.plist` -> `com.vendor.app`. nil when the name is not a bundle ID.
    static func bundleRoot(_ entry: String) -> String? {
        var n = entry.lowercased()
        for ext in [".plist", ".savedstate", ".binarycookies"] where n.hasSuffix(ext) { n = String(n.dropLast(ext.count)) }
        let parts = n.split(separator: ".").map(String.init)
        // Group containers start with "group." or a team ID.
        guard let i = parts.firstIndex(where: domains.contains), i <= 1, parts.count - i >= 3 else { return nil }
        return parts[i...].prefix(3).joined(separator: ".")
    }

    /// `known`: bundle IDs of every app on this Mac. nil in, nil out: without a full list, apps kept outside the Applications
    /// folders would look removed. A maker with any app left is skipped, because its apps share files.
    public static func leftovers(home: String = NSHomeDirectory(), known: Set<String>? = Clutter.knownApps()) -> [ClutterGroup]? {
        func maker(_ id: String) -> String { id.lowercased().split(separator: ".").prefix(2).joined(separator: ".") }
        guard let known else { return nil }
        let makers = Set(known.map(maker)).union(["com.apple"])
        var byRoot: [String: [String]] = [:]
        for d in libraryDirs {
            let dir = home + "/Library/" + d
            for e in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] {
                guard let root = bundleRoot(e), !makers.contains(maker(root)), Protect.reason(dir + "/" + e, home: home) == nil else { continue }
                byRoot[root, default: []].append(dir + "/" + e)
            }
        }
        return byRoot.map { root, paths in
            ClutterGroup(id: root, title: root.split(separator: ".").last.map(String.init) ?? root,
                         note: "No app here is called \(root). A command line tool may still use it.",
                         files: paths.map { file($0) }.sorted { $0.bytes > $1.bytes })
        }.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
    }

    /// Apps in the Applications folders plus every app Spotlight has indexed anywhere. nil when Spotlight is not answering.
    public static func knownApps() -> Set<String>? {
        let found = CommandRunner.query(["mdfind", "-attr", "kMDItemCFBundleIdentifier", "kMDItemContentType == 'com.apple.application-bundle'"]) ?? ""
        let indexed = Set(found.split(separator: "\n").compactMap { $0.components(separatedBy: "kMDItemCFBundleIdentifier = ").last }.filter { $0 != "(null)" && !$0.hasPrefix("/") })
        // Every Mac has indexed Apple apps, so none means Spotlight is off or still indexing.
        guard indexed.contains(where: { $0.hasPrefix("com.apple.") }) else { return nil }
        return indexed.union(Apps.installed(size: { _ in 0 }).compactMap(\.bundleID))
    }

    // MARK: Duplicates

    static let skipDirs: Set<String> = ["node_modules", "Pods", "DerivedData", "Library", "Caches", "target"]

    /// Byte-identical files in personal folders: same size, then same first 64 KB, then same SHA-256. Oldest copy first.
    /// ponytail: APFS clones look like full copies, so the space freed can be less than shown.
    public static func duplicates(home: String = NSHomeDirectory(), roots: [String]? = nil, minBytes: UInt64 = 10 << 20) -> [ClutterGroup] {
        var bySize: [Int64: [String]] = [:]
        var seen = Set<[UInt64]>()
        var stack = roots ?? ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"].map { home + "/" + $0 }
        while let dir = stack.popLast() {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where !name.hasPrefix(".") {
                let p = dir + "/" + name
                var st = stat()
                // Never open files that are only in iCloud: reading them would download them.
                guard lstat(p, &st) == 0, st.st_flags & UInt32(SF_DATALESS) == 0 else { continue }
                if st.st_mode & S_IFMT == S_IFDIR {
                    // Packages (apps, photo libraries) are one item to the user, not a folder of files.
                    let ext = (name as NSString).pathExtension.lowercased()
                    let package = ["app", "bundle", "framework", "fcpbundle", "logicx", "band"].contains(ext) || ext.hasSuffix("library")
                    if !package && !skipDirs.contains(name) { stack.append(p) }
                } else if st.st_mode & S_IFMT == S_IFREG, UInt64(st.st_size) >= minBytes, Protect.reason(p, home: home) == nil,
                          seen.insert([UInt64(bitPattern: Int64(st.st_dev)), st.st_ino]).inserted { // hard links are one file
                    bySize[st.st_size, default: []].append(p)
                }
            }
        }
        var groups: [ClutterGroup] = []
        for same in bySize.values where same.count > 1 {
            for head in Dictionary(grouping: same, by: { hash($0, limit: 65_536) }) where head.key != nil && head.value.count > 1 {
                for full in Dictionary(grouping: head.value, by: { hash($0) }) where full.value.count > 1 {
                    guard let h = full.key else { continue }
                    let files = full.value.map { file($0) }.sorted { ($0.modified, $0.path) < ($1.modified, $1.path) }
                    groups.append(ClutterGroup(id: h, title: (files[0].path as NSString).lastPathComponent, note: "\(files.count) identical copies",
                                               files: files, keepOne: true))
                }
            }
        }
        return groups.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
    }

    /// nil when the file cannot be read to the end, so an unreadable file never counts as a copy.
    static func hash(_ path: String, limit: Int = .max) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var sha = SHA256()
        var left = limit
        do {
            while left > 0, let chunk = try h.read(upToCount: min(1 << 20, left)), !chunk.isEmpty {
                sha.update(data: chunk)
                left -= chunk.count
            }
        } catch { return nil }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Installers

    static let installerTypes: Set<String> = ["dmg", "pkg", "mpkg", "iso", "xip"]

    /// Disk images and packages up to three folders deep in the usual download places.
    public static func installers(home: String = NSHomeDirectory()) -> [ClutterGroup] {
        ["Downloads", "Desktop", "Documents"].flatMap { d -> [ClutterGroup] in
            guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: home + "/" + d), includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
            var out: [ClutterGroup] = []
            for case let u as URL in en {
                if en.level >= 3 { en.skipDescendants() }
                var st = stat()
                guard installerTypes.contains(u.pathExtension.lowercased()), lstat(u.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { continue }
                out.append(ClutterGroup(id: u.path, title: u.lastPathComponent, note: "In \(d)", files: [file(u.path)]))
            }
            return out
        }.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
    }

    // MARK: Removal

    static func file(_ path: String) -> ClutterFile {
        var st = stat()
        lstat(path, &st)
        return ClutterFile(path: path, bytes: Apps.diskSize(path), modified: Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)))
    }

    public static func moveToTrash(_ path: String) -> Bool {
        (try? FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)) != nil
    }

    /// Moves the picked files to the Trash. Checks again right before: nothing protected, nothing outside `groups`,
    /// and for copies the content must still match one that stays.
    public static func trash(_ picked: Set<String>, from groups: [ClutterGroup], home: String = NSHomeDirectory(),
                             move: (String) -> Bool = Clutter.moveToTrash) -> Uninstaller.Outcome {
        var out = Uninstaller.Outcome()
        for g in groups {
            let going = g.files.map(\.path).filter(picked.contains)
            guard !going.isEmpty else { continue }
            if g.keepOne, !g.files.contains(where: { !picked.contains($0.path) && hash($0.path) == g.id }) {
                out.failed += going
                continue
            }
            for p in going {
                let ok = Protect.reason(p, home: home) == nil && (!g.keepOne || hash(p) == g.id) && move(p)
                if ok { out.removed.append(p) } else { out.failed.append(p) }
            }
        }
        return out
    }
}
