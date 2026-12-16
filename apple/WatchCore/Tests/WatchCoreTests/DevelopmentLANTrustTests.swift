#if DEBUG && os(macOS)
import Foundation
import Security
import XCTest
@testable import WatchCore

final class DevelopmentLANTrustTests: XCTestCase {
    func testMissingConfigurationUsesSystemTrustAndMalformedSettingsFailClosed() throws {
        XCTAssertNil(try DevelopmentLANTrust.configured(origin: "https://example.org", root: ""))
        XCTAssertThrowsError(try DevelopmentLANTrust.configured(origin: "https://mac.local", root: "not-a-certificate"))
        XCTAssertThrowsError(try BackendIdentity.normalizedOrigin("https://mac.local:65536"))
    }

    func testLocalCAHostnamePortLifetimeAndForeignRoot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func openssl(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            process.arguments = arguments
            process.currentDirectoryURL = directory
            process.standardError = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            try XCTSkipIf(process.terminationStatus == 127, "No OpenSSL")
            XCTAssertEqual(process.terminationStatus, 0)
        }
        func data(_ name: String) throws -> Data { try Data(contentsOf: directory.appendingPathComponent(name)) }
        let name = "research.local"
        try "subjectAltName=DNS:research.local\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n"
            .write(to: directory.appendingPathComponent("leaf.conf"), atomically: true, encoding: .utf8)
        for root in ["own", "other"] {
            try openssl("req", "-new", "-x509", "-nodes", "-subj", "/CN=\(root)", "-newkey", "rsa:2048",
                        "-keyout", "\(root).key", "-sha256", "-days", "3", "-out", "\(root).crt")
            try openssl("x509", "-in", "\(root).crt", "-outform", "DER", "-out", "\(root).der")
        }
        try openssl("req", "-new", "-nodes", "-newkey", "rsa:2048", "-subj", "/CN=research.local",
                    "-keyout", "server.key", "-out", "server.csr")
        try openssl("x509", "-req", "-in", "server.csr", "-CA", "own.crt", "-CAkey", "own.key",
                    "-set_serial", "1", "-sha256", "-days", "1", "-extfile", "leaf.conf", "-outform", "DER", "-out", "server.der")
        let leaf = try XCTUnwrap(SecCertificateCreateWithData(nil, data("server.der") as CFData))
        func trust(_ dns: String, after: TimeInterval = 0) throws -> SecTrust {
            var result: SecTrust?
            let policy = SecPolicyCreateSSL(true, dns as CFString)
            XCTAssertEqual(SecTrustCreateWithCertificates(leaf, policy, &result), errSecSuccess)
            let value = try XCTUnwrap(result)
            SecTrustSetVerifyDate(value, Date().addingTimeInterval(after) as CFDate)
            return value
        }
        let origin = "https://research.local:4443"
        let root = try data("own.der").base64EncodedString()
        let lan = try XCTUnwrap(DevelopmentLANTrust.configured(origin: origin, root: root))
        let other = try XCTUnwrap(DevelopmentLANTrust.configured(origin: origin, root: data("other.der").base64EncodedString()))
        XCTAssertTrue(try lan.accepts(trust(name), host: name, port: 4443))
        XCTAssertFalse(try lan.accepts(trust(name), host: name, port: 443))
        XCTAssertFalse(try lan.accepts(trust(name), host: "other.local", port: 4443))
        XCTAssertFalse(try lan.accepts(trust("wrong.local"), host: name, port: 4443))
        XCTAssertFalse(try lan.accepts(trust(name, after: 172800), host: name, port: 4443))
        XCTAssertFalse(try other.accepts(trust(name), host: name, port: 4443))
        XCTAssertThrowsError(try DevelopmentLANTrust.configured(origin: "https://research.local.example.org", root: root))
    }
}
#endif
