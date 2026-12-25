import Foundation

/// Personal data no uninstall or clutter removal may touch, whatever was selected.
public enum Protect {
    private static let inside: [(reason: String, places: [String])] = [
        ("Synced cloud data", ["/Library/Mobile Documents/", "/Library/CloudStorage/"]),
        ("Passwords and keys", ["/Library/Keychains/", "/.ssh/", "/.gnupg/"]),
        ("Personal data", ["/Library/Mail/", "/Library/Messages/", "/Library/Safari/", "/Library/Containers/com.apple.Safari/",
                           "/Library/Application Support/AddressBook/", "/Library/Calendars/", "/Library/Application Support/CallHistoryDB/",
                           "/Library/Group Containers/group.com.apple.notes/", "/Library/Containers/com.apple.Notes/",
                           "/Library/Application Support/Knowledge/"]),
        ("iPhone or iPad backup", ["/Library/Application Support/MobileSync/"]),
        ("Photo, music or video library", [".photoslibrary/", ".musiclibrary/", ".tvlibrary/", ".imovielibrary/", ".fcpbundle/", ".logicx/"]),
        ("Crypto wallet", ["Bitcoin", "Ethereum", "Exodus", "Electrum", "Monero", "Atomic"].map { "/Library/Application Support/\($0)/" }
            + ["/.bitcoin/", "/.electrum/", "/.monero/"]),
    ]
    private static let keyFiles = [".p12", ".pfx", ".pem", ".mobileprovision", ".keystore", ".jks", "id_rsa", "id_ed25519", "id_ecdsa"]

    /// Why the path is off limits, or nil when it may be removed.
    public static func reason(_ path: String, home: String = NSHomeDirectory()) -> String? {
        let p = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        guard p.hasPrefix("/"), !p.split(separator: "/").contains("..") else { return "Not a full path" }
        let folders = ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public", "Applications"]
        if ["/", "/Applications", "/Library", "/Users", "/private", "/var", "/opt", home].contains(p) || folders.contains(where: { p == home + "/" + $0 }) {
            return "Top-level folder"
        }
        if ["/System", "/usr", "/bin", "/sbin"].contains(where: { p == $0 || p.hasPrefix($0 + "/") }) { return "Part of macOS" }
        // The file system ignores case, so the check must too.
        let l = p.lowercased() + "/"
        if let hit = inside.first(where: { $0.places.contains { l.contains($0.lowercased()) } }) { return hit.reason }
        let name = (p as NSString).lastPathComponent.lowercased()
        return keyFiles.contains(where: name.hasSuffix) ? "Key or signing file" : nil
    }
}
