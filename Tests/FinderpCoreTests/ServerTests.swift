import Foundation
import Testing
@testable import FinderpCore

@Suite struct ServerTests {
    // MARK: Addresses

    @Test(arguments: [
        ("nas", "smb://nas"), ("  nas/Public \n", "smb://nas/Public"), ("smb://nas/My Share", "smb://nas/My%20Share"),
        ("geoff@nas:1445/a", "smb://geoff@nas:1445/a"), ("\\\\nas\\My Share\\sub", "smb://nas/My%20Share/sub"), ("//nas/a", "smb://nas/a"),
        ("SMB://nas/a#b?", "smb://nas/a%23b%3F"), ("smb://[fe80::1]/a", "smb://[fe80::1]/a"), ("https://dav.example.com/x", "https://dav.example.com/x"),
        ("nfs://nas/export", "nfs://nas/export"), ("smb://WORK;geoff@nas/a", "smb://WORK;geoff@nas/a"),
    ]) func whatIsTypedBecomesAnAddress(typed: String, expected: String) throws {
        let address = try ServerAddress(typed: typed)
        #expect(address.url.absoluteString == expected && address.text == expected)
    }

    @Test(arguments: ["smb://", "smb:///share", "file:///etc", "ssh://nas", "http://", "a b://c"]) func otherThingsAreRefused(typed: String) {
        #expect(throws: ServerAddress.Problem.self) { try ServerAddress(typed: typed) }
    }
    @Test func nothingTypedIsRefused() { #expect(throws: ServerAddress.Problem.empty) { try ServerAddress(typed: "  ") } }

    /// `text` is what is shown and remembered.
    @Test(arguments: ["geoff:secret@nas/a", "smb://geoff:sec#ret?@nas/a", "smb://geoff:12#secret@nas/a", "smb://geoff:s@cret@nas/a"])
    func passwordsAreUsedButNotKept(typed: String) throws {
        let address = try ServerAddress(typed: typed)
        #expect(address.text == "smb://geoff@nas/a" && address.name == "nas")
        #expect(address.url.password(percentEncoded: false)?.isEmpty == false)
    }

    /// "12" would be taken for a port, and the rest of the password for a folder.
    @Test(arguments: ["geoff:12/secret@nas/a", "geoff:se/cret@nas/a"]) func passwordsWithSlashesAreRefused(typed: String) {
        #expect(throws: ServerAddress.Problem.self) { try ServerAddress(typed: typed) }
    }

    @Test func nearbyServersHaveAddresses() throws {
        for name in ["nas", "Geoff’s Mac", "a.b/c:d@e#f", "Büro (2)"] {
            let server = NearbyServer(name: name, domain: "local.")
            let address = try ServerAddress(typed: server.address)
            #expect(address.url.host(percentEncoded: false) == "\(name)._smb._tcp.local" && address.name == name)
            #expect(address.text == server.address)
        }
    }

    // MARK: Results from macOS

    private func result(_ status: Int32, _ points: [String] = [], mounts: [MountedDisks.Mount] = []) throws -> [String] {
        try ServerConnector.result(status: status, points: points, for: ServerAddress(typed: "smb://geoff@nas/My Share").url, mounts: mounts).map(\.path)
    }

    @Test func mountedSharesAreReturned() throws {
        #expect(try result(0, ["/Volumes/a", "/Volumes/b"]) == ["/Volumes/a", "/Volumes/b"])
    }

    @Test func sharesAlreadyConnectedAreFound() throws {
        #expect(try result(EEXIST, ["/Volumes/a"]) == ["/Volumes/a"])
        func mount(_ path: String, _ source: String) -> MountedDisks.Mount { .init(path: path, source: source, isLocal: false, isShown: true) }
        let mounts = [mount("/Volumes/x", "//geoff@other/My%20Share"), mount("/Volumes/y", "//geoff@nas/Else"), mount("/Volumes/z", "//geoff@NAS/My%20Share")]
        #expect(try result(EEXIST, mounts: mounts) == ["/Volumes/z"])
        #expect(throws: ServerError.self) { try result(EEXIST) }
    }

    @Test func cancellingIsNotAnError() {
        #expect(throws: CancellationError.self) { try result(-128) }
        #expect(throws: CancellationError.self) { try result(ECANCELED) }
    }

    @Test func failuresAreExplained() {
        for (status, error) in [(ECONNREFUSED, ServerError.unreachable), (EHOSTUNREACH, .unreachable), (ETIMEDOUT, .unreachable), (ENOENT, .noSuchShare),
                                (EAUTH, .notAccepted), (EACCES, .notAccepted), (-5998, .noShares), (-6003, .noShares), (-5999, .accountRestricted), (-5045, .passwordExpired),
                                (-5997, .unsupported), (-6602, .other(-6602)), (EIO, .other(EIO))] {
            #expect(throws: error) { try result(status) }
            #expect(error.errorDescription?.isEmpty == false)
        }
        #expect(throws: ServerError.other(0)) { try result(0) }
    }

    // MARK: macOS itself. Nothing listens at this address, and no window may appear.

    @Test func aRealRefusalIsReported() async throws {
        let connector = ServerConnector.netFS(asks: false)
        await #expect(throws: ServerError.unreachable) { try await connector.connect(URL(string: "smb://127.0.0.1:1/x")!) }
    }

    @Test func cancellingARealRequestReturnsAtOnce() async throws {
        // Takes connections and never replies, so the request is still waiting.
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(listener) }
        var place = sockaddr_in()
        place.sin_family = sa_family_t(AF_INET)
        place.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isReady = withUnsafeMutablePointer(to: &place) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) == 0 && listen(listener, 8) == 0 && getsockname(listener, $0, &size) == 0 }
        }
        try #require(isReady)
        let url = try #require(URL(string: "smb://127.0.0.1:\(UInt16(bigEndian: place.sin_port))/x"))
        let connector = ServerConnector.netFS(asks: false)
        for delay in [0, 1, 300] {
            let task = Task { try await connector.connect(url) }
            try await Task.sleep(for: .milliseconds(delay))
            let start = ContinuousClock.now
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(ContinuousClock.now - start < .seconds(1))
        }
    }
}
