#if DEBUG && (os(iOS) || os(macOS))
import Foundation
import Security

/// Debug builds may carry one public CA for the configured Mac. This does not
/// add a trust root to the phone or change trust for other hosts or URLSessions.
struct DevelopmentLANTrust {
    let host: String
    let port: Int
    let anchor: SecCertificate

    static func configured(origin: String, root: String?) throws -> Self? {
        guard let root, !root.isEmpty else { return nil }
        let encoded = root.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let url = URL(string: origin), url.scheme == "https",
              let host = url.host,
              host.range(of: "^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.local$", options: .regularExpression) != nil,
              let data = Data(base64Encoded: encoded),
              let cert = SecCertificateCreateWithData(nil, data as CFData) else {
            throw APIError(code: "INVALID_LAN_CONFIGURATION")
        }
        return Self(host: host, port: url.port ?? 443, anchor: cert)
    }

    func accepts(_ trust: SecTrust, host: String, port: Int) -> Bool {
        guard host.lowercased() == self.host, port == self.port,
              SecTrustSetAnchorCertificates(trust, [anchor] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess else { return false }
        // Keep URLSession's SSL policy, including hostname and certificate lifetime.
        return SecTrustEvaluateWithError(trust, nil)
    }
}
#endif
