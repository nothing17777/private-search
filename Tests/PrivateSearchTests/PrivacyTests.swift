import Foundation
import Testing

/// The promise is that nothing leaves the machine, so the build fails if networking code appears.
@Suite struct PrivacyTests {
    static let forbidden = [
        "URLSession", "URLRequest", "NSURLConnection", "import Network", "NWConnection", "NWListener",
        "NWPathMonitor", "CFSocket", "CFStream", "socket(", "connect(", "getaddrinfo", "getStreamsToHost",
        "import WebKit", "WKWebView", "AsyncImage", "MultipeerConnectivity", "CloudKit", "http://", "https://",
    ]

    @Test func sourcesContainNoNetworkingCode() throws {
        let sources = repository.appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(atPath: sources.path))
            .compactMap { $0 as? String }.filter { $0.hasSuffix(".swift") }
        #expect(files.count > 10)
        for file in files {
            let code = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for word in Self.forbidden {
                #expect(!code.contains(word), "\(file) contains \(word)")
            }
        }
    }

    @Test func thereAreNoPackageDependencies() throws {
        let manifest = try String(contentsOf: repository.appendingPathComponent("Package.swift"), encoding: .utf8)
        #expect(!manifest.contains(".package("))
    }
}
