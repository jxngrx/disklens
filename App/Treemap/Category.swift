import DiskLensCore
import SwiftUI

/// Colour category of a box. Dev artifacts are split by ecosystem.
enum Category: String, CaseIterable {
    case node, apple, android, rust, otherDev, media, apps, system, folder, file

    static let nodeNames: Set<String> = ["node_modules", ".npm", ".next", ".yarn", ".pnpm-store", "pnpm", "Yarn", ".nuxt", "bower_components"]
    static let appleNames: Set<String> = ["DerivedData", "Pods", "CocoaPods", "Archives", "iOS DeviceSupport", "CoreSimulator",
                                          "Xcode", "Developer", ".build", "Carthage", "XCPGDevices"]
    static let androidNames: Set<String> = [".gradle", ".android", "Android", ".cxx", "system-images", "ndk", "avd", "caches", ".m2", ".konan"]
    static let rustNames: Set<String> = ["target", ".cargo", ".rustup", ".dart_tool", ".pub-cache", "go", ".go"]
    static let otherDevNames: Set<String> = ["build", "dist", ".cache", "venv", ".venv", "__pycache__", "Homebrew", ".docker", "Docker"]
    static let mediaNames: Set<String> = ["Movies", "Music", "Pictures", "Photos Library.photoslibrary"]
    static let mediaExt: Set<String> = ["mp4", "mov", "mkv", "avi", "m4v", "mp3", "wav", "aac", "flac", "m4a", "jpg", "jpeg",
                                        "png", "heic", "gif", "raw", "cr2", "dng", "psd", "photoslibrary"]
    static let systemNames: Set<String> = ["System", "Library", "usr", "private", "bin", "sbin", "opt", "cores", "var", "etc"]

    static func of(_ n: NodeInfo, ruleEcosystem: String? = nil) -> Category {
        if let eco = ruleEcosystem, let c = Category(rawValue: eco) { return c }
        switch n.kind {
        case .systemOther, .restricted: return .system
        case .otherFiles: return .file
        default: break
        }
        let ext = (n.name as NSString).pathExtension.lowercased()
        if ext == "app" || n.name == "Applications" { return .apps }
        if nodeNames.contains(n.name) { return .node }
        if appleNames.contains(n.name) || ext == "xcarchive" || ext == "simruntime" { return .apple }
        if androidNames.contains(n.name) || ext == "avd" { return .android }
        if rustNames.contains(n.name) { return .rust }
        if otherDevNames.contains(n.name) { return .otherDev }
        if mediaNames.contains(n.name) || mediaExt.contains(ext) { return .media }
        if systemNames.contains(n.name) { return .system }
        return n.kind == .file ? .file : .folder
    }

    var color: Color {
        switch self {
        case .node: Self.nodeColor
        case .apple: Self.appleColor
        case .android: Self.androidColor
        case .rust: Self.rustColor
        case .otherDev: Self.otherDevColor
        case .media: Self.mediaColor
        case .apps: Self.appsColor
        case .system: Self.systemColor
        case .folder: Self.folderColor
        case .file: Self.fileColor
        }
    }

    private static let nodeColor = Theme.dyn(0xA8D5BA, 0x0F7A55)
    private static let appleColor = Theme.dyn(0xA9C8EE, 0x2563EB)
    private static let androidColor = Theme.dyn(0x9FD8D2, 0x0E7490)
    private static let rustColor = Theme.dyn(0xF6B99A, 0xB4481E)
    private static let otherDevColor = Theme.dyn(0xEAD699, 0x9A6700)
    private static let mediaColor = Theme.dyn(0xF59BB8, 0xBE2D83)
    private static let appsColor = Theme.dyn(0xB9B8F2, 0x4F46E5)
    private static let systemColor = Theme.dyn(0xD3C5CB, 0x3F4260)
    private static let folderColor = Theme.dyn(0xF3CBD6, 0x343A78)
    private static let fileColor = Theme.dyn(0xE6DADF, 0x4A4F73)

    var label: String {
        switch self {
        case .node: "Node / JS"
        case .apple: "Xcode / iOS"
        case .android: "Android / Gradle"
        case .rust: "Rust / Dart / Go"
        case .otherDev: "Other dev"
        case .media: "Media"
        case .apps: "Apps"
        case .system: "System & other"
        case .folder: "Folder"
        case .file: "Files"
        }
    }
}

func formatBytes(_ b: UInt64) -> String {
    b == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)
}

/// "1.8 GB", or "≥ 1.8 GB" while the size is still growing.
func sizeLabel(_ n: NodeInfo) -> String {
    if n.kind == .restricted { return "unknown size" }
    return (n.state == .complete ? "" : "≥ ") + formatBytes(n.totalBytes)
}
