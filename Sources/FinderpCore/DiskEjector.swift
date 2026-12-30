import Darwin
import Foundation
import IOKit

public enum EjectError: Error, Equatable {
    case startupDisk
    /// Something has a file open on it. The name is missing if macOS did not say what.
    case inUse(by: String?)
    case failed(String)
}

/// Ejects disks and disconnects from servers. macOS does the work.
public struct DiskEjector: Sendable {
    /// Other disks that would go too, because they are parts of the same device.
    public let neighbours: @Sendable (URL) async -> [URL]
    public let eject: @Sendable (URL) async throws -> Void

    public init(neighbours: @escaping @Sendable (URL) async -> [URL], eject: @escaping @Sendable (URL) async throws -> Void) {
        self.neighbours = neighbours
        self.eject = eject
    }

    /// Refuses, so that nothing ejects a real disk unless given `system` on purpose.
    public static let none = DiskEjector(neighbours: { _ in [] }, eject: { _ in throw EjectError.failed("macOS was not asked.") })

    public static let system = DiskEjector(
        neighbours: { url in await currentPlan(for: url).neighbours.map { URL(fileURLWithPath: $0, isDirectory: true) } },
        eject: { url in
            if url.standardizedFileURL.path == "/" { throw EjectError.startupDisk }
            let options: FileManager.UnmountOptions = await currentPlan(for: url).ejectsDevice ? [.allPartitionsAndEjectDisk, .withoutUI] : [.withoutUI]
            do { try await FileManager.default.unmountVolume(at: url, options: options) } catch { throw explain(error) }
        })

    // MARK: What goes together

    struct Plan: Equatable {
        var neighbours: [String]
        /// Whether to eject the whole device, or only unmount this one.
        var ejectsDevice: Bool
    }

    private static let queue = DispatchQueue(label: "finderp.disk-ejector", qos: .userInitiated)

    private static func currentPlan(for url: URL) async -> Plan {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: plan(for: url.standardizedFileURL.path, mounts: MountedDisks.mounts(), device: device)) }
        }
    }

    static func plan(for path: String, mounts: [MountedDisks.Mount], device: (String) -> UInt64?) -> Plan {
        let only = Plan(neighbours: [], ejectsDevice: false)
        // Foundation leaves "/private" out of paths, and the system's list does not.
        guard let mount = mounts.first(where: { $0.path == path || $0.path == "/private" + path }), let id = device(mount.source) else { return only }
        let others = mounts.filter { $0 != mount && device($0.source) == id }
        if others.contains(where: { $0.path == "/" }) { return only }
        return Plan(neighbours: others.filter(\.isShown).map(\.path).sorted(), ejectsDevice: true)
    }

    /// Identifies the physical device, or disk image, behind something like
    /// "/dev/disk7s1". The numbers alone do not, as APFS disks get their own.
    static func device(_ source: String) -> UInt64? {
        guard source.hasPrefix("/dev/"), let matching = IOBSDNameMatching(kIOMainPortDefault, 0, String(source.dropFirst(5))) else { return nil }
        var entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        while entry != 0 {
            if IOObjectConformsTo(entry, "IOBlockStorageDevice") != 0 {
                defer { IOObjectRelease(entry) }
                var id: UInt64 = 0
                return IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS ? id : nil
            }
            var parent: io_registry_entry_t = 0
            let found = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS
            IOObjectRelease(entry)
            entry = found ? parent : 0
        }
        return nil
    }

    /// macOS's own words for this are not meant for people.
    private static func explain(_ error: any Error) -> EjectError {
        let error = error as NSError
        guard error.domain == NSCocoaErrorDomain, error.code == NSFileManagerUnmountBusyError else { return .failed(error.localizedDescription) }
        let id = (error.userInfo[NSFileManagerUnmountDissentingProcessIdentifierErrorKey] as? NSNumber)?.int32Value
        var name = [CChar](repeating: 0, count: 256)
        guard let id, proc_name(id, &name, UInt32(name.count)) > 0 else { return .inUse(by: nil) }
        return .inUse(by: String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self))
    }
}
