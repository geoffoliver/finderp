import Foundation
import Testing
@testable import FinderpCore

/// Only ever ejects disk images that a test made itself.
@Suite struct DiskEjectorTests {
    func isMounted(_ disk: TemporaryDisk) -> Bool { MountedDisks.mounts().contains { $0.path == disk.url.path || $0.path == "/private" + disk.url.path } }

    /// One disk image serves for all of this, because making them is slow.
    @Test func readsADisksSpaceThenEjectsIt() async throws {
        let disk = try TemporaryDisk(megabytes: 10), item = try FileItem(url: disk.url), capacity = try #require(item.capacity)
        #expect(item.isVolume && item.isEjectable && item.size == nil && item.sizeToShow == capacity)
        let free = try #require(await DirectoryLoader.space(at: disk.url)?.available)
        #expect(capacity > 5_000_000 && capacity < 11_000_000 && free > 0 && free <= capacity)
        #expect(try FileItem(url: disk.url.deletingLastPathComponent()).capacity == nil)
        // Nothing is ejected unless asked for on purpose.
        await #expect(throws: EjectError.self) { try await DiskEjector.none.eject(disk.url) }
        #expect(isMounted(disk))
        #expect(await DiskEjector.system.neighbours(disk.url).isEmpty)
        try await DiskEjector.system.eject(disk.url)
        #expect(!isMounted(disk))
    }

    @Test func aDiskInUseStaysAndSaysWhatIsUsingIt() async throws {
        let disk = try TemporaryDisk(megabytes: 10), file = disk.url.appendingPathComponent("file")
        try Data("text".utf8).write(to: file)
        let user = Process()
        user.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        user.arguments = ["-f", file.path]
        user.standardOutput = FileHandle.nullDevice
        try user.run()
        defer {
            user.terminate()
            // `waitUntilExit` can miss the exit here, and then waits for ever.
            for _ in 0..<200 where user.isRunning { usleep(10_000) }
        }
        try await Task.sleep(for: .milliseconds(500))
        await #expect(throws: EjectError.inUse(by: "tail")) { try await DiskEjector.system.eject(disk.url) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "text")
    }

    @Test func theStartupDiskIsRefused() async throws {
        await #expect(throws: EjectError.startupDisk) { try await DiskEjector.system.eject(URL(fileURLWithPath: "/")) }
    }

    /// Ejecting one volume ejects every volume on its device, so these must be right.
    @Test func volumesOnOneDeviceAreNeighbours() {
        let mounts = [("/", "/dev/disk3s1s1", true), ("/Volumes/Inside", "/dev/disk3s7", true), ("/Volumes/A", "/dev/disk7s1", true),
                      ("/Volumes/B", "/dev/disk8s1", true), ("/Volumes/Hidden", "/dev/disk7s3", false), ("/Volumes/Other", "/dev/disk9s1", true),
                      ("/Volumes/share", "//me@server/share", true), ("/Volumes/share-1", "//me@server/other", true)]
            .map { MountedDisks.Mount(path: $0.0, source: $0.1, isLocal: $0.1.hasPrefix("/dev"), isShown: $0.2) }
        // A and B are on one stick, though macOS gives them different disk numbers.
        let devices: [String: UInt64] = ["/dev/disk3s1s1": 1, "/dev/disk3s7": 1, "/dev/disk7s1": 2, "/dev/disk7s3": 2, "/dev/disk8s1": 2, "/dev/disk9s1": 3]
        func plan(_ path: String) -> DiskEjector.Plan { DiskEjector.plan(for: path, mounts: mounts) { devices[$0] } }
        #expect(plan("/Volumes/A") == .init(neighbours: ["/Volumes/B"], ejectsDevice: true))
        #expect(plan("/Volumes/Other") == .init(neighbours: [], ejectsDevice: true))
        // Never the whole device when the Mac is running from it, or when it is unknown.
        #expect(plan("/Volumes/Inside") == .init(neighbours: [], ejectsDevice: false))
        #expect(plan("/Volumes/share") == .init(neighbours: [], ejectsDevice: false))
        #expect(DiskEjector.plan(for: "/Volumes/A", mounts: mounts) { _ in nil } == .init(neighbours: [], ejectsDevice: false))
        let temporary = [MountedDisks.Mount(path: "/private/var/Disk", source: "/dev/disk9s1", isLocal: true, isShown: true)]
        #expect(DiskEjector.plan(for: "/var/Disk", mounts: temporary) { devices[$0] } == .init(neighbours: [], ejectsDevice: true))
        #expect(plan("/Volumes/Gone") == .init(neighbours: [], ejectsDevice: false))
    }

    @Test func theStartupDisksDeviceIsKnown() throws {
        let source = try #require(MountedDisks.mounts().first { $0.path == "/" }).source
        #expect(DiskEjector.device(source) != nil)
        #expect(DiskEjector.device("//me@server/share") == nil)
    }

    // MARK: Space

    @Test func theStartupDiskHasASizeButCannotBeEjected() throws {
        let startup = try FileItem(url: URL(fileURLWithPath: "/"))
        #expect(startup.isVolume && !startup.isEjectable && startup.capacity != nil)
    }

    @Test func disksSortByHowMuchTheyHold() {
        func disk(_ name: String, _ capacity: Int64?) -> FileItem {
            FileItem(url: URL(fileURLWithPath: "/Volumes/\(name)"), name: name, kind: .folder, kindDescription: "Volume", isVolume: true, capacity: capacity)
        }
        let items = [disk("big", 300), disk("unknown", nil), disk("small", 20)]
        #expect(FolderSort(key: .size).sorted(items).map(\.name) == ["unknown", "small", "big"])
    }
}
