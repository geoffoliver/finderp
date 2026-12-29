import Foundation

public enum FolderPath {
    /// A folder and everything above it, up to the disk it is on.
    public static func hierarchy(of folder: URL) -> [URL] {
        var current = folder.standardizedFileURL, all = [current]
        while !isDisk(current) {
            current = current.deletingLastPathComponent().standardizedFileURL
            all.append(current)
        }
        return all
    }

    /// Judged by path alone, so it never waits for a server.
    public static func isDisk(_ folder: URL) -> Bool {
        let parts = folder.standardizedFileURL.pathComponents
        return parts.count <= 1 || parts.count == 3 && parts[1] == "Volumes"
    }
}
