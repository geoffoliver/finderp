import AppKit

enum EmptyTrashError: Error, Equatable {
    /// Finderp may not control Finder.
    case notAllowed
    /// Someone answered Finder's own question with Cancel.
    case cancelled
    case failed(String)

    /// Nil if the code means success.
    init?(code: Int, reason: String?) {
        switch code {
        case 0: return nil
        case Int(userCanceledErr): self = .cancelled
        case errAEEventNotPermitted: self = .notAllowed
        default: self = .failed(reason ?? "Finder reported error \(code).")
        }
    }
}

/// Empties the Trash of every disk, for good. Finder does the deleting, as it
/// knows about every disk and locked items.
struct TrashEmptier: Sendable {
    let empty: @Sendable () async throws -> Void

    /// Refuses, so that nothing empties the real Trash unless given `finder` on purpose.
    static let none = TrashEmptier { throw EmptyTrashError.failed("Finder was not asked.") }

    static let finder = TrashEmptier {
        // Waiting for Finder can take a while, so it needs a thread of its own.
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            queue.async { done.resume(with: Result { try ask() }) }
        }
    }

    private static let queue = DispatchQueue(label: "finderp.empty-trash", qos: .userInitiated)

    /// The "empty" command in Finder's scripting dictionary.
    static func event() -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(eventClass: 0x666E_6472 /* fndr */, eventID: 0x656D_7074 /* empt */,
                               targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder"),
                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    private static func ask() throws {
        let reply: NSAppleEventDescriptor
        do { reply = try event().sendEvent(options: [.waitForReply, .canInteract, .canSwitchLayer], timeout: 60 * 60) } catch {
            throw EmptyTrashError(code: (error as NSError).code, reason: error.localizedDescription) ?? .failed(error.localizedDescription)
        }
        let code = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0
        if let error = EmptyTrashError(code: Int(code), reason: reply.paramDescriptor(forKeyword: AEKeyword(keyErrorString))?.stringValue) { throw error }
    }
}
