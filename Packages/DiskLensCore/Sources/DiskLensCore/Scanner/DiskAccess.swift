import Darwin
import Foundation

public enum DiskAccess {
    /// Whether this process has Full Disk Access. macOS has no API for it, so this opens (never reads) a file
    /// only Full Disk Access unlocks. Counting denied folders does not work: some are root-only and stay
    /// unreadable even with access.
    public static func isGranted(probe: String = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db") -> Bool {
        let fd = open(probe, O_RDONLY | O_CLOEXEC)
        if fd >= 0 { close(fd); return true }
        return errno != EPERM && errno != EACCES
    }
}
