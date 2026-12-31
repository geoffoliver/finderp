import Foundation
import NetFS
import Synchronization

public enum ServerError: LocalizedError, Sendable, Equatable {
    case unreachable, noSuchShare, notAccepted, noShares, accountRestricted, passwordExpired, unsupported
    case other(Int32)

    public var errorDescription: String? {
        switch self {
        case .unreachable: "The server did not answer. Check the address, and that the server is on and on the same network."
        case .noSuchShare: "The server or share could not be found. Check the address."
        case .notAccepted: "The server did not accept that name and password, or does not let you use this share."
        case .noShares: "The server has nothing shared with you."
        case .accountRestricted: "The server does not let this account connect now. It may be locked."
        case .passwordExpired: "The server wants this account’s password to be changed first."
        case .unsupported: "The server uses a kind of connection or sign-in that macOS does not support."
        case .other(let status): status > 0 ? "The server could not be connected to. \(String(cString: strerror(status)))." : "The server could not be connected to (error \(status))."
        }
    }
}

/// Connects to servers. macOS does the work, and asks for names, passwords and shares.
public struct ServerConnector: Sendable {
    /// Returns where the shares are mounted. Throws `CancellationError` if the
    /// person changed their mind, or if the task was cancelled.
    public let connect: @Sendable (URL) async throws -> [URL]

    public init(connect: @escaping @Sendable (URL) async throws -> [URL]) { self.connect = connect }

    /// Refuses, so that nothing connects unless given `system` on purpose.
    public static let none = ServerConnector { _ in throw ServerError.unsupported }
    public static let system = netFS(asks: true)

    /// Without `asks`, macOS shows no windows, and fails instead.
    static func netFS(asks: Bool) -> ServerConnector {
        ServerConnector { url in
            let request = MountRequest(url: url, asks: asks)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { request.start($0) }
            } onCancel: { request.cancel() }
        }
    }

    static func result(status: Int32, points: [String], for url: URL, mounts: @autoclosure () -> [MountedDisks.Mount]) throws -> [URL] {
        var points = points
        // Already connected. macOS usually says where.
        if status == EEXIST, points.isEmpty { points = mounts().filter { isShare(url, $0.source) }.map(\.path) }
        if [0, EEXIST].contains(status), !points.isEmpty { return points.map { URL(fileURLWithPath: $0, isDirectory: true) } }
        switch status {
        // The first is what older parts of macOS call it.
        case -128, ECANCELED: throw CancellationError()
        case ECONNREFUSED, EHOSTUNREACH, EHOSTDOWN, ENETUNREACH, ENETDOWN, ETIMEDOUT: throw ServerError.unreachable
        case ENOENT: throw ServerError.noSuchShare
        case EAUTH, EACCES, EPERM: throw ServerError.notAccepted
        case ENETFSNOSHARESAVAIL, -6003: throw ServerError.noShares
        case ENETFSACCOUNTRESTRICTED: throw ServerError.accountRestricted
        case ENETFSPWDNEEDSCHANGE: throw ServerError.passwordExpired
        case ENETFSNOAUTHMECHSUPP, ENETFSNOPROTOVERSSUPP: throw ServerError.unsupported
        default: throw ServerError.other(status)
        }
    }

    /// Whether a mounted disk's source, such as "//geoff@nas/My%20Share", is what `url` asks for.
    private static func isShare(_ url: URL, _ source: String) -> Bool {
        guard source.hasPrefix("//"), let mounted = URL(string: "smb:" + source) else { return false }
        func place(_ url: URL) -> [String] { [url.host(percentEncoded: false) ?? ""] + url.pathComponents.filter { $0 != "/" }.prefix(1) }
        let wanted = place(url), found = place(mounted)
        return wanted.count == 2 && found.count == 2 && zip(wanted, found).allSatisfy { $0.caseInsensitiveCompare($1) == .orderedSame }
    }
}

/// One request to macOS. It never calls back if it is cancelled, so this answers instead.
private final class MountRequest: Sendable {
    private struct State {
        var waiting: CheckedContinuation<[URL], any Error>?
        var isCancelled = false
        /// macOS has answered, so there is nothing left to cancel.
        var isAnswered = false
        /// What macOS calls the request. It is a pointer, kept as a number.
        var id: UInt?
    }
    private let state = Mutex(State())
    private let url: URL
    private let asks: Bool
    /// Everything said to macOS, and its answer, take turns here.
    private let queue = DispatchQueue(label: "finderp.server-connector", qos: .userInitiated)

    init(url: URL, asks: Bool) {
        self.url = url
        self.asks = asks
    }

    func start(_ waiting: CheckedContinuation<[URL], any Error>) {
        let isCancelled = state.withLock { state in
            if !state.isCancelled { state.waiting = waiting }
            return state.isCancelled
        }
        if isCancelled { waiting.resume(throwing: CancellationError()) } else { queue.async { self.ask() } }
    }

    func cancel() {
        let waiting = state.withLock { state in
            state.isCancelled = true
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume(throwing: CancellationError())
        queue.async { self.withdraw() }
    }

    private func ask() {
        if state.withLock({ $0.isCancelled }) { return }
        let options = NSMutableDictionary()
        if !asks { options[kNAUIOptionKey] = kNAUIOptionNoUI }
        var id: AsyncRequestID?
        let status = NetFSMountURLAsync(url as CFURL, nil, nil, nil, options, nil, &id, queue) { status, _, points in
            self.answer(status, points as? [String] ?? [])
        }
        if status != 0 { answer(status, []) } else { state.withLock { $0.id = id.map { UInt(bitPattern: $0) } } }
    }

    private func answer(_ status: Int32, _ points: [String]) {
        let result = Result { try ServerConnector.result(status: status, points: points, for: url, mounts: MountedDisks.mounts()) }
        let waiting = state.withLock { state in
            state.isAnswered = true
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume(with: result)
    }

    private func withdraw() {
        let id = state.withLock { state in
            defer { state.id = nil }
            return state.isAnswered ? nil : state.id
        }
        if let id, let pointer = AsyncRequestID(bitPattern: id) { _ = NetFSMountURLCancel(pointer) }
    }
}
