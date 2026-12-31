import Foundation

/// Recognises the errors that mean a server went away, not that a file is wrong.
enum LostConnection {
    static let codes: Set<Int32> = [ETIMEDOUT, ENOTCONN, ECONNRESET, ECONNABORTED, ECONNREFUSED, EHOSTDOWN, EHOSTUNREACH, ENETDOWN, ENETUNREACH, ENETRESET, EPIPE, ENXIO]

    static func caused(_ error: any Error) -> Bool { posixCode(error).map(codes.contains) ?? false }

    /// The system's own error, which Foundation often wraps in one of its own.
    static func posixCode(_ error: any Error) -> Int32? {
        if let error = error as? SystemError { return error.code }
        let error = error as NSError
        if error.domain == NSPOSIXErrorDomain { return Int32(error.code) }
        guard let inner = error.userInfo[NSUnderlyingErrorKey] as? NSError, inner.domain == NSPOSIXErrorDomain else { return nil }
        return Int32(inner.code)
    }
}
