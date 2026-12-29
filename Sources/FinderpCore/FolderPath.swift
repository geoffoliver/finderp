import Foundation

/// Where folders are, judged by path alone, so it never waits for a server.
public enum FolderPath {
    /// Stands for the Mac itself, and lists its disks and servers.
    public static let computer = URL(fileURLWithPath: "/Volumes", isDirectory: true)

    public static func isComputer(_ folder: URL) -> Bool { folder.standardizedFileURL.path == computer.path }

    public static func isDisk(_ folder: URL) -> Bool {
        let parts = folder.standardizedFileURL.pathComponents
        return parts.count <= 1 || parts.count == 3 && parts[1] == "Volumes"
    }

    /// The folder this one is in. Disks are in the computer, which is in nothing.
    public static func enclosing(_ folder: URL) -> URL? {
        if isComputer(folder) { return nil }
        return isDisk(folder) ? computer : folder.deletingLastPathComponent().standardizedFileURL
    }

    /// A folder and everything above it, up to the computer.
    public static func hierarchy(of folder: URL) -> [URL] {
        var all = [folder.standardizedFileURL]
        while let next = enclosing(all[all.count - 1]) { all.append(next) }
        return all
    }
}
