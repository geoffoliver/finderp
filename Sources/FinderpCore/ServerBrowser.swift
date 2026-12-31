import Foundation
import Network
import SystemConfiguration

/// A server that announces itself on the local network.
public struct NearbyServer: Sendable, Hashable {
    public let name: String
    public let domain: String

    public init(name: String, domain: String) {
        self.name = name
        self.domain = domain
    }

    /// macOS finds the server by its announced name, so its network address is not needed.
    public var address: String {
        // A name can have any character, including those that mean something in an address.
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let name = name.addingPercentEncoding(withAllowedCharacters: plain) ?? name
        return "smb://\(name)._smb._tcp.\(domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")))"
    }
}

public enum NearbyServers: Sendable, Equatable {
    case found([NearbyServer])
    /// The person has not let Finderp use the local network.
    case notAllowed
}

/// Looks for servers nearby, until the stream it gives is no longer read.
public struct ServerBrowser: Sendable {
    public let servers: @Sendable () -> AsyncStream<NearbyServers>

    public init(servers: @escaping @Sendable () -> AsyncStream<NearbyServers>) { self.servers = servers }

    public static let none = ServerBrowser { AsyncStream { _ in } }

    public static let bonjour = ServerBrowser {
        AsyncStream { continuation in
            let browser = NWBrowser(for: .bonjour(type: "_smb._tcp", domain: nil), using: NWParameters())
            // macOS will not connect to the Mac it is running on.
            let thisMac = SCDynamicStoreCopyComputerName(nil, nil) as String?
            browser.browseResultsChangedHandler = { results, _ in
                // A server on both Wi-Fi and Ethernet is found twice.
                let servers = Set(results.compactMap { result -> NearbyServer? in
                    guard case .service(let name, _, let domain, _) = result.endpoint, name != thisMac else { return nil }
                    return NearbyServer(name: name, domain: domain)
                })
                continuation.yield(.found(Array(servers)))
            }
            browser.stateUpdateHandler = { state in
                switch state {
                case .waiting(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))), .failed(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))):
                    continuation.yield(.notAllowed)
                default: break
                }
            }
            continuation.onTermination = { _ in browser.cancel() }
            browser.start(queue: DispatchQueue(label: "finderp.server-browser"))
        }
    }
}
