import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct APIError: Error, Equatable, Sendable {
    public let code: String
    public let status: Int
    public let retryable: Bool
    public let retryAfterUntil: Date?
    public init(code: String, status: Int = 0, retryable: Bool = false, retryAfterUntil: Date? = nil) {
        self.code = code; self.status = status; self.retryable = retryable; self.retryAfterUntil = retryAfterUntil
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    #if DEBUG && (os(iOS) || os(macOS))
    let lan: DevelopmentLANTrust?
    init(origin: String) throws {
        lan = try DevelopmentLANTrust.configured(origin: origin,
            root: Bundle.main.object(forInfoDictionaryKey: "PhoneLANAnchor") as? String)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard let lan, space.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard let trust = space.serverTrust, space.protocol == "https",
              lan.accepts(trust, host: space.host, port: space.port) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    #else
    init(origin: String) throws {}
    #endif

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct PairingRequest: Codable, Sendable {
    public let pairingRequestID: String
    public let deviceSecretHash: String
    public let deviceName: String
    enum CodingKeys: String, CodingKey {
        case pairingRequestID = "pairing_request_id", deviceSecretHash = "device_secret_hash", deviceName = "device_name"
    }
    public init(pairingRequestID: String, deviceSecretHash: String, deviceName: String) {
        self.pairingRequestID = pairingRequestID; self.deviceSecretHash = deviceSecretHash; self.deviceName = deviceName
    }
}

public struct Diagnostics: Codable, Sendable {
    public let schemaVersion: String
    public let version: String
    public let requestID: String
    enum CodingKeys: String, CodingKey { case schemaVersion = "schema_version", version, requestID = "request_id" }
}

public final class APIClient: @unchecked Sendable {
    private struct ErrorEnvelope: Decodable {
        struct Detail: Decodable { let code: String; let retryable: Bool }
        let error: Detail
    }

    public let origin: String
    private let session: URLSession
    public init(origin: String, session: URLSession? = nil) throws {
        self.origin = try BackendIdentity.normalizedOrigin(origin)
        if let session { self.session = session } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 20
            config.urlCache = nil
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCredentialStorage = nil
            self.session = URLSession(configuration: config, delegate: try NoRedirect(origin: self.origin), delegateQueue: nil)
        }
    }

    public func diagnostics() async throws -> Diagnostics {
        let result: Diagnostics = try await request("/api/v1/diagnostics")
        guard result.schemaVersion == "1", !result.version.isEmpty, !result.requestID.isEmpty else {
            throw APIError(code: "INVALID_RESPONSE")
        }
        return result
    }
    /// A local cancellation does not establish whether an earlier POST reached the server.
    public func cancelRequests() { session.invalidateAndCancel() }
    public func pair(_ body: PairingRequest) async throws -> PairingResponse {
        try await request("/api/v1/pairings", method: "POST", body: JSONEncoder().encode(body))
    }
    public func pairingStatus(id: String, secret: String) async throws -> PairingResponse {
        // Server pairing IDs are pair_<lowercase UUID>. Validate rather than encoding the
        // underscore/hyphens: Node's URL.pathname preserves those percent escapes and the
        // server deliberately matches only the canonical ID path.
        guard id.utf8.count == 41,
              id.range(of: "^pair_[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$", options: .regularExpression) != nil,
              UUID(uuidString: String(id.dropFirst(5))) != nil else {
            throw APIError(code: "INVALID_PAIRING_ID")
        }
        return try await request("/api/v1/pairings/\(id)", secret: secret)
    }
    public func me(secret: String) async throws -> DeviceIdentityResponse {
        try await request("/api/v1/watch/me", secret: secret)
    }
    public func feed(secret: String, cursor: String? = nil) async throws -> FeedResponse {
        var parts = URLComponents()
        parts.path = "/api/v1/watch/feed"
        parts.queryItems = [URLQueryItem(name: "limit", value: "20")]
        if let cursor {
            guard cursor.utf8.count <= 2048 else { throw APIError(code: "INVALID_CURSOR") }
            parts.queryItems?.append(URLQueryItem(name: "cursor", value: cursor))
        }
        // URLSearchParams on the Node server treats '+' as space. Keep opaque cursors exact.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return try await request(parts.string!, secret: secret)
    }
    public func capture(_ item: OutboxItem, secret: String) async throws -> CaptureReceipt {
        guard item.operation == "capture", item.identity.backendOrigin == origin, item.state == .submissionUnknown else {
            throw WatchCoreError.identityChanged
        }
        return try await request("/api/v1/watch/captures", method: "POST", secret: secret,
            body: item.requestBody, idempotencyKey: item.clientRequestID.uuidString.lowercased())
    }

    public func ask(_ item: OutboxItem, secret: String) async throws -> AskReceipt {
        guard item.operation == "ask", item.identity.backendOrigin == origin, item.state == .submissionUnknown else {
            throw WatchCoreError.identityChanged
        }
        return try await request("/api/v1/watch/asks", method: "POST", secret: secret,
            body: item.requestBody, idempotencyKey: item.clientRequestID.uuidString.lowercased())
    }
    public func jobStatus(id: String, secret: String) async throws -> JobStatus {
        try validateJobID(id)
        let result: JobStatus = try await request("/api/v1/watch/jobs/\(id)", secret: secret)
        guard result.schemaVersion == "1", result.jobID == id else { throw APIError(code: "INVALID_RESPONSE") }
        return result
    }
    public func jobBrief(id: String, secret: String) async throws -> BriefResponse {
        try validateJobID(id)
        let result: BriefResponse = try await request("/api/v1/watch/jobs/\(id)/brief", secret: secret)
        if case .ready(let brief) = result {
            guard brief.schemaVersion == "1", brief.jobID == id, brief.watchBrief.bullets.count <= 3,
                  brief.sourceCount >= 0 else { throw APIError(code: "INVALID_RESPONSE") }
        }
        return result
    }
    public func search(workspace: String, query: String, secret: String) async throws -> EvidenceSearch {
        guard !workspace.isEmpty, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              query.unicodeScalars.count <= 1000 else { throw WatchCoreError.invalidText }
        let body = try JSONEncoder().encode(["workspace_id": workspace, "question": query])
        let value: EvidenceSearch = try await request("/api/v1/watch/search", method: "POST", secret: secret, body: body)
        try value.validate(workspace: workspace)
        return value
    }

    public func report(workspace: String, brief: BriefResult, secret: String) async throws -> EvidenceReport {
        try validateJobID(brief.jobID)
        let value: EvidenceReport = try await request("/api/v1/watch/jobs/\(brief.jobID)/report", secret: secret)
        try value.validate(workspace: workspace, brief: brief)
        return value
    }

    private func validateJobID(_ id: String) throws {
        guard id.utf8.count == 40, id.hasPrefix("job_"),
              UUID(uuidString: String(id.dropFirst(4)))?.uuidString.lowercased() == String(id.dropFirst(4)) else {
            throw APIError(code: "INVALID_JOB_ID")
        }
    }

    private func request<Response: Decodable>(_ path: String, method: String = "GET", secret: String? = nil,
                                               body: Data? = nil, idempotencyKey: String? = nil) async throws -> Response {
        guard let url = URL(string: origin + path) else { throw WatchCoreError.invalidOrigin }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let secret { request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        if let idempotencyKey { request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key") }
        let data: Data; let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch let failure as URLError {
            switch failure.code {
            case .timedOut: throw APIError(code: "CONNECTION_TIMEOUT", retryable: true)
            case .cannotFindHost, .dnsLookupFailed: throw APIError(code: "HOST_NOT_FOUND", retryable: true)
            case .cannotConnectToHost: throw APIError(code: "HOST_UNREACHABLE", retryable: true)
            case .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid, .secureConnectionFailed, .userCancelledAuthentication:
                throw APIError(code: "TLS_CHECK_FAILED")
            default: throw APIError(code: "NETWORK_UNAVAILABLE", retryable: true)
            }
        }
        catch { throw APIError(code: "NETWORK_UNAVAILABLE", retryable: true) }
        guard let http = response as? HTTPURLResponse else { throw APIError(code: "INVALID_RESPONSE") }
        guard (200..<300).contains(http.statusCode) else {
            let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
            let code = envelope?.error.code ?? "HTTP_\(http.statusCode)"
            // Only structured codes leave this layer, never raw upstream bodies or credentials.
            throw APIError(code: code, status: http.statusCode,
                retryable: envelope?.error.retryable ?? (http.statusCode == 429 || http.statusCode >= 500),
                retryAfterUntil: http.statusCode == 429 ? RetryAfter.deadline(http.value(forHTTPHeaderField: "Retry-After")) : nil)
        }
        guard data.count <= 1_048_576 else { throw APIError(code: "RESPONSE_TOO_LARGE") }
        do { return try JSONDecoder().decode(Response.self, from: data) }
        catch { throw APIError(code: "INVALID_RESPONSE", status: http.statusCode) }
    }
}
